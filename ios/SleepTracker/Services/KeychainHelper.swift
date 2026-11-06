import Foundation
import Security

/// Stores the JWT token and API URL in the iOS Keychain.
enum KeychainHelper {
    private static let service = "com.julimuli1997.SleepTracker"

    static func saveToken(_ token: String) {
        save(key: "authToken", value: token)
    }

    static func loadToken() -> String? {
        load(key: "authToken")
    }

    static func deleteToken() {
        delete(key: "authToken")
    }

    static func saveAPIURL(_ url: String) {
        save(key: "apiURL", value: url)
    }

    static func loadAPIURL() -> String? {
        load(key: "apiURL")
    }

    // MARK: - Model provider key

    /// The app's only secret now that the backend is gone: the model provider key.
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
