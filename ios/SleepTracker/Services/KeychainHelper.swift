import Foundation
import OSLog
import Security

/// The app's secrets, in the iOS Keychain.
///
/// The model provider key and the manual speech endpoint key are separate accounts and
/// never share a value. The account token and the backend URL used to live here too;
/// both went with the server. Deliberately kept under the same service identifier, so
/// the provider key written by an earlier build is still found after an update.
enum KeychainHelper {
    private static let service = "com.julimuli1997.SleepTracker"

    /// The app's own keychain access group, from the application-identifier entitlement.
    /// App-owned secrets are written here; the widget extension is not a member, so
    /// widget-process code cannot read them. This must stay the first group in
    /// `ios/SleepTight.entitlements`.
    static let privateAccessGroup = "MGUHXFAC67.com.julimuli1997.SleepTracker"

    /// The group the widget bridge uses for its non-secret snapshot and command. It is
    /// also where an older build wrote the provider key (the shared group used to be
    /// first in the app's entitlements). Migration reads that copy once and removes it.
    static let sharedAccessGroup = "MGUHXFAC67.com.julimuli1997.SleepTracker.shared"

    private static let providerAccount = "providerKey"
    /// The manual speech endpoint key. A distinct account, never derived from or
    /// migrated with `providerKey`: the two providers are separate destinations with
    /// separate credentials.
    private static let speechAccount = "speechKey"

    /// Backend session material. Separate accounts, same private group and the same
    /// `AfterFirstUnlock` class as the provider key. Tokens never go to UserDefaults.
    private static let accessTokenAccount = "auth.accessToken"
    private static let refreshTokenAccount = "auth.refreshToken"
    private static let deviceIdAccount = "auth.deviceId"

    #if DEBUG
    /// Simulator-only fallback. Unsigned simulator builds have no keychain
    /// entitlement (`errSecMissingEntitlement`); this keeps the probe runnable.
    /// Release builds never contain this path, and these keys are deliberately
    /// separate from the Keychain account names.
    private static let debugAccessKey = "debug.auth.accessToken"
    private static let debugRefreshKey = "debug.auth.refreshToken"
    private static let debugDeviceKey = "debug.auth.deviceId"
    #endif

    /// Accounts earlier builds wrote under the same service. `authToken` is the retired
    /// server credential; `apiURL` is its configuration. Both are app-owned and must not
    /// stay in the group the widget can read.
    private static let migrationAccounts = [providerAccount, "authToken", "apiURL"]

    private static let log = Logger(subsystem: service, category: "keychain")

    /// Every entry point that can read, write, delete or migrate the provider key takes
    /// this one lock. A migration reads the shared copy, writes the private one and then
    /// deletes the shared copy; without the lock a save that lands in the middle of that
    /// sequence can be overwritten by the migration and its shared copy deleted. Recursive
    /// so a locked read can retry migration without deadlocking.
    private static let migrationLock = NSRecursiveLock()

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
        migrationLock.lock()
        defer { migrationLock.unlock() }
        let status = save(key: providerAccount, value: key, group: privateAccessGroup)
        if status == errSecSuccess {
            // A pre-migration copy in the shared group is now stale. Remove it so the
            // widget process cannot keep reading a secret the user just replaced.
            let cleanup = delete(key: providerAccount, group: sharedAccessGroup)
            if cleanup != errSecSuccess && cleanup != errSecItemNotFound {
                log.warning("provider key: could not remove old shared copy, OSStatus \(Int(cleanup))")
            }
        }
        return status
    }

    /// Human text for a failed save, for the settings screen. `nil` on success.
    static func describe(_ status: OSStatus) -> String? {
        guard status != errSecSuccess else { return nil }
        let detail = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
        return "The key could not be stored in the Keychain: \(detail)"
    }

    /// Reads the private copy. If a pre-migration build left the only copy in the shared
    /// group, uses that value for this call, retries migration, and then prefers the
    /// private item. The fallback exists so an update never loses a configured key.
    static func loadProviderKey() -> String? {
        migrationLock.lock()
        defer { migrationLock.unlock() }
        if let key = read(key: providerAccount, group: privateAccessGroup) {
            return key
        }
        guard let shared = read(key: providerAccount, group: sharedAccessGroup) else { return nil }
        migrateProviderKeysIfNeeded()
        return read(key: providerAccount, group: privateAccessGroup) ?? shared
    }

    static func deleteProviderKey() {
        migrationLock.lock()
        defer { migrationLock.unlock() }
        delete(key: providerAccount, group: privateAccessGroup)
        // Also remove a pre-migration copy, or the fallback read would resurrect a key
        // the user explicitly deleted.
        delete(key: providerAccount, group: sharedAccessGroup)
    }

    // MARK: - Speech endpoint key

    /// Same accessibility as the provider key: the manual Transcribe action is a
    /// foreground tap, and `AfterFirstUnlock` is the narrowest class that survives it.
    @discardableResult
    static func saveSpeechKey(_ key: String) -> OSStatus {
        save(key: speechAccount, value: key, group: privateAccessGroup)
    }

    static func loadSpeechKey() -> String? {
        read(key: speechAccount, group: privateAccessGroup)
    }

    static func deleteSpeechKey() {
        delete(key: speechAccount, group: privateAccessGroup)
    }

    // MARK: - Backend session

    /// Writes both tokens. Access first: if the second write fails the caller
    /// reports the OSStatus and clears the pair rather than keeping half a session.
    @discardableResult
    static func saveAuthSession(accessToken: String, refreshToken: String) -> OSStatus {
        let access = save(key: accessTokenAccount, value: accessToken, group: privateAccessGroup)
        let refresh = save(key: refreshTokenAccount, value: refreshToken, group: privateAccessGroup)

        #if DEBUG
        if access == errSecMissingEntitlement || refresh == errSecMissingEntitlement {
            delete(key: accessTokenAccount, group: privateAccessGroup)
            delete(key: refreshTokenAccount, group: privateAccessGroup)
            UserDefaults.standard.set(accessToken, forKey: debugAccessKey)
            UserDefaults.standard.set(refreshToken, forKey: debugRefreshKey)
            return errSecSuccess
        }
        #endif

        guard access == errSecSuccess else { return access }
        if refresh != errSecSuccess {
            delete(key: accessTokenAccount, group: privateAccessGroup)
        }
        return refresh
    }

    /// Both tokens or nothing: a refresh token without an access token cannot start.
    static func loadAuthSession() -> (accessToken: String, refreshToken: String)? {
        if let access = read(key: accessTokenAccount, group: privateAccessGroup),
           let refresh = read(key: refreshTokenAccount, group: privateAccessGroup) {
            return (access, refresh)
        }
        #if DEBUG
        let defaults = UserDefaults.standard
        if let access = defaults.string(forKey: debugAccessKey),
           let refresh = defaults.string(forKey: debugRefreshKey) {
            return (access, refresh)
        }
        #endif
        return nil
    }

    static func clearAuthSession() {
        delete(key: accessTokenAccount, group: privateAccessGroup)
        delete(key: refreshTokenAccount, group: privateAccessGroup)
        #if DEBUG
        UserDefaults.standard.removeObject(forKey: debugAccessKey)
        UserDefaults.standard.removeObject(forKey: debugRefreshKey)
        #endif
    }

    /// One stable UUID for the install. A failed write still returns the value for
    /// this launch; the next launch generates another rather than reusing nothing.
    static func loadOrCreateDeviceId() -> String {
        if let existing = read(key: deviceIdAccount, group: privateAccessGroup),
           !existing.isEmpty {
            return existing
        }
        #if DEBUG
        if let existing = UserDefaults.standard.string(forKey: debugDeviceKey),
           !existing.isEmpty {
            return existing
        }
        #endif
        let generated = UUID().uuidString
        let status = save(key: deviceIdAccount, value: generated, group: privateAccessGroup)
        if status == errSecMissingEntitlement {
            #if DEBUG
            UserDefaults.standard.set(generated, forKey: debugDeviceKey)
            return generated
            #endif
        }
        if status == errSecDuplicateItem,
           let stored = read(key: deviceIdAccount, group: privateAccessGroup),
           !stored.isEmpty {
            return stored
        }
        if status != errSecSuccess && status != errSecDuplicateItem {
            log.warning("auth device id: could not persist, OSStatus \(Int(status))")
        }
        return generated
    }

    // MARK: - Migration

    /// One-time, idempotent move of every app-owned keychain account out of the group
    /// the widget can read. Safe to call on every launch and from the read fallback: it
    /// only acts when the shared item exists, and it never deletes a shared item unless
    /// the private value was just read back and compared.
    ///
    /// Never call this from the widget extension. The compile guard is the second line
    /// of defence; `KeychainHelper` is not part of the widget target either.
    static func migrateProviderKeysIfNeeded() {
        #if SLEEP_TRACKER_APP
        migrationLock.lock()
        defer { migrationLock.unlock() }
        for account in migrationAccounts {
            migrate(account: account)
        }
        #endif
    }

    #if SLEEP_TRACKER_APP
    private static func migrate(account: String) {
        // No pre-migration copy: nothing to do. This is the steady state after the
        // first successful migration, so re-running on every launch is cheap.
        guard let shared = read(key: account, group: sharedAccessGroup) else { return }

        if let privateValue = read(key: account, group: privateAccessGroup) {
            if privateValue == shared {
                // Both copies agree: the private one is authoritative, drop the shared
                // one. A failure is logged and retried on the next launch.
                deleteSharedCopy(account: account, reason: "duplicate")
            } else {
                // Two different values. The private one stays in use; keep both rather
                // than silently destroying the value the user may still need.
                log.warning("keychain item \(account) exists in both groups with different values; kept both")
            }
            return
        }

        let written = save(key: account, value: shared, group: privateAccessGroup)
        guard written == errSecSuccess else {
            log.warning("keychain migration: private write failed for \(account), OSStatus \(Int(written))")
            return
        }
        // Verify before deleting: a write that reported success but read back differently
        // must not take the only copy with it.
        guard let readBack = read(key: account, group: privateAccessGroup), readBack == shared else {
            log.warning("keychain migration: private read-back did not match for \(account); kept shared copy")
            return
        }
        deleteSharedCopy(account: account, reason: "verified move")
    }

    private static func deleteSharedCopy(account: String, reason: String) {
        let status = delete(key: account, group: sharedAccessGroup)
        if status != errSecSuccess && status != errSecItemNotFound {
            log.warning("keychain migration: shared delete failed for \(account) (\(reason)), OSStatus \(Int(status))")
        }
    }
    #endif

    // MARK: - Private

    /// Update first, add second.
    ///
    /// Delete-then-add was not atomic: a crash (or a killed process) between the two
    /// steps left no key at all, and the app could not tell that from "the user never
    /// stored one".
    private static func save(key: String, value: String, group: String) -> OSStatus {
        guard let data = value.data(using: .utf8) else { return errSecParam }
        let query = baseQuery(key: key, group: group)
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

    private static func read(key: String, group: String) -> String? {
        var query = baseQuery(key: key, group: group)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    private static func delete(key: String, group: String) -> OSStatus {
        SecItemDelete(baseQuery(key: key, group: group) as CFDictionary)
    }

    /// The access group is explicit on every query. A missing `kSecAttrAccessGroup`
    /// selects the first group in the entitlements, which is how the provider key ended
    /// up in the widget-readable group in the first place.
    private static func baseQuery(key: String, group: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecAttrAccessGroup as String: group,
        ]
    }
}
