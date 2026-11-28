import Foundation
import Network

/// Name resolution through an encrypted DNS resolver (DNS over HTTPS) instead of the network's, for
/// providers blocked by the internet provider's DNS. Kept per device, as it depends on the network.
///
/// Applied to the whole app through Network's default privacy context: the app's requests, the guide and
/// the system player resolve through it, HTTPS included. VLC resolves names on its own, so its HTTP stream
/// URLs are looked up here and played by address when the network's DNS blocks them.
enum EncryptedDNS: String, CaseIterable, Identifiable {
    case system
    case cloudflare
    case quad9
    case google
    case custom

    static let key = "encryptedDNS"
    static let customKey = "encryptedDNSCustomURL"

    var id: String { rawValue }

    static var current: EncryptedDNS {
        UserDefaults.standard.string(forKey: key).flatMap(EncryptedDNS.init(rawValue:)) ?? .system
    }

    var label: LocalizedStringResource {
        switch self {
        case .system: "Network's (default)"
        case .cloudflare: "Cloudflare (1.1.1.1)"
        case .quad9: "Quad9 (9.9.9.9)"
        case .google: "Google (8.8.8.8)"
        case .custom: "Custom (DNS over HTTPS)"
        }
    }

    /// The DNS-over-HTTPS endpoint and the addresses that reach it without a lookup.
    private var resolver: (url: URL, addresses: [String])? {
        switch self {
        case .system: return nil
        case .cloudflare: return (URL(string: "https://cloudflare-dns.com/dns-query")!, ["1.1.1.1", "1.0.0.1"])
        case .quad9: return (URL(string: "https://dns.quad9.net/dns-query")!, ["9.9.9.9", "149.112.112.112"])
        case .google: return (URL(string: "https://dns.google/dns-query")!, ["8.8.8.8", "8.8.4.4"])
        case .custom:
            let text = UserDefaults.standard.string(forKey: Self.customKey) ?? ""
            guard let url = URL(string: text.trimmingCharacters(in: .whitespaces)), url.scheme == "https",
                  url.host != nil else { return nil }
            return (url, [])
        }
    }

    /// The same resolver's JSON API (`application/dns-json`), by address, for VLC's lookups.
    private var jsonURL: URL? {
        switch self {
        case .system: return nil
        case .cloudflare: return URL(string: "https://1.1.1.1/dns-query")
        case .quad9: return URL(string: "https://9.9.9.9:5053/dns-query")
        case .google: return URL(string: "https://8.8.8.8/resolve")
        case .custom: return resolver?.url
        }
    }

    /// Applies the current choice to every new connection of the app. Called at launch and when it changes.
    static func apply() {
        let context = NWParameters.PrivacyContext.default
        if let resolver = current.resolver {
            let endpoints = resolver.addresses.map { NWEndpoint.hostPort(host: .init($0), port: 443) }
            context.requireEncryptedNameResolution(
                true, fallbackResolver: .https(resolver.url, serverAddresses: endpoints))
        } else {
            context.requireEncryptedNameResolution(false, fallbackResolver: nil)
        }
        cache.clear()
    }

    /// `url` with its host replaced by an address from the encrypted resolver, for VLC, but only when the
    /// network's DNS doesn't find the host or answers other addresses (a block): VLC then sends the address
    /// as the host name, which servers behind a CDN or a reverse proxy refuse. HTTP only (an HTTPS
    /// certificate wouldn't match an address); unchanged for local names and when a lookup fails.
    static func playableByVLC(_ url: URL) async -> URL {
        guard url.scheme?.lowercased() == "http", let host = url.host, !isAddress(host),
              host.contains("."), !host.lowercased().hasSuffix(".local"),
              let jsonURL = current.jsonURL,
              let encrypted = await addresses(of: host, using: jsonURL), !encrypted.isEmpty else { return url }
        let network = await networkAddresses(of: host)
        let blocked = network.isEmpty || network.isDisjoint(with: encrypted)
            || network.contains { $0.hasPrefix("127.") || $0 == "0.0.0.0" }
        guard blocked, let address = encrypted.sorted().first,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.host = address
        return components.url ?? url
    }

    /// The host's IPv4 addresses from the network's DNS (`getaddrinfo`, as VLC resolves them).
    private static func networkAddresses(of host: String) async -> Set<String> {
        await Task.detached(priority: .userInitiated) {
            var hints = addrinfo()
            hints.ai_family = AF_INET
            hints.ai_socktype = SOCK_STREAM
            var result: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else { return [] }
            defer { freeaddrinfo(first) }
            var addresses = Set<String>()
            for info in sequence(first: first, next: { $0.pointee.ai_next }) {
                guard let socketAddress = info.pointee.ai_addr else { continue }
                var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(socketAddress, info.pointee.ai_addrlen, &name, socklen_t(name.count),
                               nil, 0, NI_NUMERICHOST) == 0 {
                    addresses.insert(String(cString: name))
                }
            }
            return addresses
        }.value
    }

    private static func isAddress(_ host: String) -> Bool {
        IPv4Address(host) != nil || IPv6Address(host) != nil
    }

    private static let cache = AddressCache()

    private static func addresses(of host: String, using jsonURL: URL) async -> Set<String>? {
        if let cached = await cache.addresses(for: host) { return cached }
        guard var components = URLComponents(url: jsonURL, resolvingAgainstBaseURL: false) else { return nil }
        components.queryItems = [URLQueryItem(name: "name", value: host), URLQueryItem(name: "type", value: "A")]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.setValue("application/dns-json", forHTTPHeaderField: "Accept")
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let answers = json["Answer"] as? [[String: Any]] else { return nil }
        // Type 1: an IPv4 address (CNAMEs come first in the answer).
        let records = answers.filter { ($0["type"] as? Int) == 1 }
        let addresses = Set(records.compactMap { $0["data"] as? String })
        guard !addresses.isEmpty else { return nil }
        let ttl = records.compactMap { $0["TTL"] as? Int }.min().map(TimeInterval.init) ?? 300
        await cache.store(addresses, for: host, ttl: max(ttl, 60))
        return addresses
    }
}

private actor AddressCache {
    private var entries: [String: (addresses: Set<String>, expires: Date)] = [:]

    func addresses(for host: String) -> Set<String>? {
        guard let entry = entries[host], entry.expires > Date() else { return nil }
        return entry.addresses
    }

    func store(_ addresses: Set<String>, for host: String, ttl: TimeInterval) {
        entries[host] = (addresses, Date().addingTimeInterval(ttl))
    }

    nonisolated func clear() {
        Task { await reset() }
    }

    private func reset() { entries = [:] }
}
