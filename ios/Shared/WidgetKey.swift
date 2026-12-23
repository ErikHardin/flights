import Foundation
import Security

/// The key the widget reads its user's updates with. The page hands it to the
/// app when someone signs in; it sits in a keychain group both can read
/// (keychain-access-groups in the two .entitlements files).
enum WidgetKey {
    private static let item: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "widget-key",
        kSecAttrAccount as String: "afss",
    ]

    static func load() -> String? {
        var query = item
        query[kSecReturnData as String] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess,
              let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// An empty key removes it.
    static func save(_ key: String) {
        SecItemDelete(item as CFDictionary)
        guard !key.isEmpty else { return }
        var new = item
        new[kSecValueData as String] = Data(key.utf8)
        // Widgets update while the phone is locked.
        new[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(new as CFDictionary, nil)
    }
}
