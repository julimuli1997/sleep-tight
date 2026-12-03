import Foundation
import Security

/// The one auth-session seam. Production delegates to the Keychain; the
/// `AUTH_TEST` configuration keeps tokens in memory only so a simulator E2E can
/// run without an entitlement. No file, UserDefaults or log fallback exists.
enum AuthSessionStore {
    #if AUTH_TEST
    /// Seeded once from the launch environment; save/clear only mutate memory.
    nonisolated(unsafe) private static var tokens: (accessToken: String, refreshToken: String)? = {
        let environment = ProcessInfo.processInfo.environment
        guard let access = environment["AUTH_TEST_ACCESS_TOKEN"], !access.isEmpty,
              let refresh = environment["AUTH_TEST_REFRESH_TOKEN"], !refresh.isEmpty
        else { return nil }
        return (access, refresh)
    }()

    static func save(accessToken: String, refreshToken: String) -> OSStatus {
        tokens = (accessToken, refreshToken)
        return errSecSuccess
    }

    static func load() -> (accessToken: String, refreshToken: String)? {
        tokens
    }

    static func clear() {
        tokens = nil
    }

    static func deviceId() -> String {
        let configured = ProcessInfo.processInfo.environment["AUTH_TEST_DEVICE_ID"]
        return (configured?.isEmpty == false) ? configured! : "auth-test-device"
    }
    #else
    static func save(accessToken: String, refreshToken: String) -> OSStatus {
        KeychainHelper.saveAuthSession(accessToken: accessToken, refreshToken: refreshToken)
    }

    static func load() -> (accessToken: String, refreshToken: String)? {
        KeychainHelper.loadAuthSession()
    }

    static func clear() {
        KeychainHelper.clearAuthSession()
    }

    static func deviceId() -> String {
        KeychainHelper.loadOrCreateDeviceId()
    }
    #endif
}
