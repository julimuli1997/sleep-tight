import Foundation
import Security

/// The app's one secret: the model provider key, in the iOS Keychain.
///
/// The account token and the backend URL used to live here too; both went with the
/// server. Deliberately kept under the same service identifier, so the provider key
/// written by an earlier build is still found after an update.
enum KeychainHelper {
    private static let service = "com.julimuli1997.SleepTracker"

    // MARK: - Model provider key

    /// `AfterFirstUnlock` so an analysis can run right after the phone wakes up,
    /// before the user has unlocked it for the first time that morning.
    static func saveProviderKey(_ key: String) {
        save(key: "providerKey", value: key)
    }

    static func loadProviderKey() -> String? {
        load(key: "providerKey")
    }

    static func deleteProviderKey() {
        delete(key: "providerKey")
    }

    // MARK: - Private

    private static func save(key: String, value: String) {
        guard let data = value.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(attrs as CFDictionary, nil)
    }

    private static func load(key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func delete(key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
