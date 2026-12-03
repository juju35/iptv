import Foundation

/// Keeps the settings stored in UserDefaults (`@AppStorage`) in step with iCloud Key-Value Store, so they follow
/// the user to their other devices. Only a setting changed on this device is sent to iCloud: the value last synced
/// for each key is kept, so a device that hasn't heard of another's change yet doesn't send its old value back
/// over it (which undid the change everywhere). One changed on another device is written back to UserDefaults,
/// which refreshes `@AppStorage` views. The audio delay stays on each device: it depends on the speakers or
/// headphones used there.
final class CloudSettings {
    static let shared = CloudSettings()

    /// The TMDB key isn't one of them any more: it syncs through the iCloud Keychain (`TMDB.storedKey`).
    static let keys = [
        EncryptedDNS.key, EncryptedDNS.customKey,
        FallbackGuideSource.key, FallbackGuideSource.customKey,
    ]

    /// Key → the value it had when last sent to or received from iCloud.
    private static let syncedKey = "iptv.cloudSettings.synced"

    private let kvs = NSUbiquitousKeyValueStore.default
    private let defaults = UserDefaults.standard
    private var observers: [NSObjectProtocol] = []

    private init() {}

    private var synced: [String: Any] {
        get { defaults.dictionary(forKey: Self.syncedKey) ?? [:] }
        set { defaults.set(newValue, forKey: Self.syncedKey) }
    }

    func start() {
        guard observers.isEmpty, !Demo.isOn else { return }
        kvs.synchronize()
        var synced = self.synced
        for key in Self.keys {
            let local = defaults.object(forKey: key)
            let remote = kvs.object(forKey: key)
            let changedHere = synced.keys.contains(key) ? !same(local, synced[key]) : remote == nil && local != nil
            if changedHere {
                send(local, for: key)
                synced[key] = local
            } else if let remote, !same(remote, local) {
                synced[key] = remote
                self.synced = synced
                defaults.set(remote, forKey: key)
            }
        }
        self.synced = synced
        observers.append(NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: kvs, queue: .main
        ) { [weak self] notification in
            let changed = notification.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String]
            self?.pull(changed ?? Self.keys)
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: defaults, queue: .main
        ) { [weak self] _ in
            self?.push()
        })
    }

    /// Settings changed on another device.
    private func pull(_ keys: [String]) {
        var synced = self.synced
        var dnsChanged = false
        for key in keys where Self.keys.contains(key) {
            let value = kvs.object(forKey: key)
            // Recorded before UserDefaults changes, so push() doesn't send it back.
            synced[key] = value
            self.synced = synced
            guard !same(value, defaults.object(forKey: key)) else { continue }
            if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            dnsChanged = dnsChanged || key == EncryptedDNS.key || key == EncryptedDNS.customKey
        }
        // The resolver follows at once, as when it's picked here.
        if dnsChanged { EncryptedDNS.apply() }
    }

    /// Settings changed here since they were last synced.
    private func push() {
        var synced = self.synced
        var sent = false
        for key in Self.keys {
            let value = defaults.object(forKey: key)
            guard !same(value, synced[key]) else { continue }
            send(value, for: key)
            synced[key] = value
            sent = true
        }
        if sent { self.synced = synced }
    }

    private func send(_ value: Any?, for key: String) {
        if let value { kvs.set(value, forKey: key) } else { kvs.removeObject(forKey: key) }
    }

    private func same(_ lhs: Any?, _ rhs: Any?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): true
        case let (lhs as NSObject, rhs as NSObject): lhs.isEqual(rhs)
        default: false
        }
    }
}
