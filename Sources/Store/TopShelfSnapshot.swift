#if os(tvOS)
import Foundation

/// Continue Watching as the Top Shelf extension shows it, written by the app (`TopShelfPublisher`) to the App Group
/// both share. Compiled into the tvOS app and its Top Shelf extension.
struct TopShelfSnapshot: Codable, Equatable {
    struct Entry: Codable, Equatable {
        /// `MediaItem.id` of the movie or series.
        let itemId: String
        /// The title, with the episode for a series ("Name · S1 E3").
        let title: String
        /// A copy of the poster in the App Group, else the provider's URL.
        let imageURL: URL?
        /// 0…1.
        let progress: Double
    }

    /// The section's title, in the app's language.
    var title: String
    var entries: [Entry]

    static let appGroup = "group.me.jstephan.iptv"
    private static let defaultsKey = "iptv.topShelf"
    private static let urlScheme = "me.jstephan.iptv"

    static func load() -> TopShelfSnapshot? {
        guard let data = UserDefaults(suiteName: appGroup)?.data(forKey: defaultsKey) else { return nil }
        return try? JSONDecoder().decode(TopShelfSnapshot.self, from: data)
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults(suiteName: Self.appGroup)?.set(data, forKey: Self.defaultsKey)
    }

    /// Opens the title's detail; `play` resumes it where it was left.
    static func link(itemId: String, play: Bool) -> URL? {
        var components = URLComponents()
        components.scheme = urlScheme
        components.host = play ? "play" : "open"
        components.queryItems = [URLQueryItem(name: "item", value: itemId)]
        return components.url
    }

    /// The title and the action of a link made by `link(itemId:play:)`.
    static func parse(_ url: URL) -> (itemId: String, play: Bool)? {
        guard url.scheme == urlScheme, let host = url.host(), host == "play" || host == "open",
              let itemId = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "item" })?.value, !itemId.isEmpty
        else { return nil }
        return (itemId, host == "play")
    }
}
#endif
