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
    /// Stores the key and reports the OSStatus.
    ///
    /// The report is the whole point: this used to delete the old item and add the new
    /// one without looking at either result, so a failed add (locked device, wrong
    /// entitlement, keychain unavailable) deleted the user's key and said nothing. The
    /// settings screen showed "Saved" over an empty Keychain.
    @discardableResult
    static func saveProviderKey(_ key: String) -> OSStatus {
        save(key: "providerKey", value: key)
    }

    /// Human text for a failed save, for the settings screen. `nil` on success.
    static func describe(_ status: OSStatus) -> String? {
        guard status != errSecSuccess else { return nil }
        let detail = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
        return "The key could not be stored in the Keychain: \(detail)"
    }

    static func loadProviderKey() -> String? {
        load(key: "providerKey")
    }

    static func deleteProviderKey() {
        delete(key: "providerKey")
    }

    // MARK: - Private

    /// Update first, add second.
    ///
    /// Delete-then-add was not atomic: a crash (or a killed process) between the two
    /// steps left no key at all, and the app could not tell that from "the user never
    /// stored one".
    private static func save(key: String, value: String) -> OSStatus {
        guard let data = value.data(using: .utf8) else { return errSecParam }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let updated = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updated == errSecSuccess { return errSecSuccess }
        guard updated == errSecItemNotFound else { return updated }
        var item = query
        item.merge(attributes) { _, new in new }
        return SecItemAdd(item as CFDictionary, nil)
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
