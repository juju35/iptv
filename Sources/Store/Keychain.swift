import Foundation
import Security

/// Secrets (provider passwords, the TMDB key) in the iCloud Keychain: encrypted and synced end to end across the
/// user's devices, where iCloud Key-Value Store and UserDefaults kept them as plain text.
enum Keychain {
    private static let service = "me.jstephan.iptv"

    private static func query(_ account: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanTrue as Any,
        ]
        #if os(macOS)
        // The iOS-style keychain, the only one that syncs through iCloud.
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }

    static func string(for account: String) -> String? {
        var query = query(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Saves `value`, or deletes the item when it's nil or empty. False when the keychain refused (an unsigned
    /// or ad-hoc signed Mac build has none it can sync): the caller then keeps the secret where it was.
    @discardableResult
    static func set(_ value: String?, for account: String) -> Bool {
        guard let value, !value.isEmpty, let data = value.data(using: .utf8) else {
            let status = SecItemDelete(query(account) as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        var status = SecItemUpdate(query(account) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(account).merging(attributes) { $1 } as CFDictionary, nil)
        }
        return status == errSecSuccess
    }
}
