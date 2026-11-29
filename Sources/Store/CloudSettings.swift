import Foundation

/// Keeps the settings stored in UserDefaults (`@AppStorage`) in step with iCloud Key-Value Store, so they follow
/// the user to their other devices. iCloud wins at launch when it has a value; a setting changed here is sent to
/// iCloud; one changed on another device is written back to UserDefaults, which refreshes `@AppStorage` views.
/// The audio delay stays on each device: it depends on the speakers or headphones used there.
final class CloudSettings {
    static let shared = CloudSettings()

    static let keys = [
        TMDB.key,
        EncryptedDNS.key, EncryptedDNS.customKey,
        FallbackGuideSource.key, FallbackGuideSource.customKey,
    ]

    private let kvs = NSUbiquitousKeyValueStore.default
    private let defaults = UserDefaults.standard
    private var observers: [NSObjectProtocol] = []

    private init() {}

    func start() {
        guard observers.isEmpty, !Demo.isOn else { return }
        kvs.synchronize()
        for key in Self.keys {
            if let value = kvs.object(forKey: key) {
                defaults.set(value, forKey: key)
            } else if let value = defaults.object(forKey: key) {
                kvs.set(value, forKey: key)
            }
        }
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

    private func pull(_ keys: [String]) {
        for key in keys where Self.keys.contains(key) {
            let value = kvs.object(forKey: key)
            guard !same(value, defaults.object(forKey: key)) else { continue }
            if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
    }

    private func push() {
        for key in Self.keys {
            let value = defaults.object(forKey: key)
            guard !same(value, kvs.object(forKey: key)) else { continue }
            if let value { kvs.set(value, forKey: key) } else { kvs.removeObject(forKey: key) }
        }
    }

    private func same(_ lhs: Any?, _ rhs: Any?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): true
        case let (lhs as NSObject, rhs as NSObject): lhs.isEqual(rhs)
        default: false
        }
    }
}
