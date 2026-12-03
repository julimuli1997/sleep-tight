import Combine
import Foundation
import Security

/// The app's single auth state. Tokens live in the Keychain; the only thing this
/// store persists in UserDefaults is the explicit offline-mode choice.
@MainActor
final class AuthStore: ObservableObject {
    @Published private(set) var user: AuthUser?
    @Published private(set) var isWorking = false
    @Published var errorMessage: String?
    @Published private(set) var isOffline = false

    var isAuthenticated: Bool { user != nil }

    private let api: AuthAPI
    private let defaults: UserDefaults
    private static let offlineKey = "auth.offlineMode"
    private var cachedDeviceId: String?

    init(api: AuthAPI = AuthAPI(), defaults: UserDefaults = .standard) {
        self.api = api
        self.defaults = defaults
    }

    private var deviceId: String {
        if let cachedDeviceId { return cachedDeviceId }
        let id = KeychainHelper.loadOrCreateDeviceId()
        cachedDeviceId = id
        return id
    }

    /// Restores a session on launch. A 401 from `/auth/me` gets exactly one
    /// refresh; a terminal 401 clears the Keychain. Network errors keep the
    /// tokens and fall back to offline use, so recording never blocks on a server.
    func bootstrap() async {
        guard let session = KeychainHelper.loadAuthSession() else {
            isOffline = defaults.bool(forKey: Self.offlineKey)
            return
        }

        do {
            let me = try await api.me(accessToken: session.accessToken)
            user = me.user
            isOffline = false
            defaults.set(false, forKey: Self.offlineKey)
        } catch let error as AuthAPIError where error.status == 401 {
            do {
                let refreshed = try await api.refresh(
                    refreshToken: session.refreshToken,
                    deviceId: deviceId
                )
                if store(refreshed.tokens) {
                    let me = try await api.me(accessToken: refreshed.tokens.accessToken)
                    user = me.user
                    isOffline = false
                    defaults.set(false, forKey: Self.offlineKey)
                }
            } catch let refreshError as AuthAPIError where refreshError.status == 401 {
                clearLocalSession()
            } catch {
                // Refresh failed for a reason other than rejection: keep the
                // tokens for the next launch and keep the app usable offline.
                isOffline = true
            }
        } catch {
            isOffline = true
        }
    }

    func login(email: String, password: String) async {
        await authenticate {
            try await api.login(email: email, password: password, deviceId: deviceId)
        }
    }

    func signup(email: String, password: String) async {
        await authenticate {
            try await api.register(email: email, password: password, deviceId: deviceId)
        }
    }

    func signInWithApple(identityToken: String) async {
        await authenticate {
            try await api.apple(identityToken: identityToken, deviceId: deviceId)
        }
    }

    /// Minimal refresh entry point for callers that know a token may be stale.
    func refreshIfNeeded() async {
        guard let session = KeychainHelper.loadAuthSession() else { return }
        do {
            let refreshed = try await api.refresh(
                refreshToken: session.refreshToken,
                deviceId: deviceId
            )
            if store(refreshed.tokens) { user = refreshed.user }
        } catch let error as AuthAPIError where error.status == 401 {
            clearLocalSession()
        } catch {
            // Leave the tokens alone; an offline launch is still possible.
        }
    }

    /// Server logout is best-effort: a flight or a dead server must not keep the
    /// user signed in on this phone. Offline mode is cleared explicitly.
    func logout() async {
        if let session = KeychainHelper.loadAuthSession() {
            try? await api.logout(
                accessToken: session.accessToken,
                refreshToken: session.refreshToken
            )
        }
        clearLocalSession()
        isOffline = false
        defaults.set(false, forKey: Self.offlineKey)
        errorMessage = nil
    }

    func continueOffline() {
        defaults.set(true, forKey: Self.offlineKey)
        isOffline = true
        user = nil
        errorMessage = nil
    }

    func leaveOffline() {
        defaults.set(false, forKey: Self.offlineKey)
        isOffline = false
    }

    func linkApple(identityToken: String) async {
        guard let session = KeychainHelper.loadAuthSession() else {
            errorMessage = "Sign in again before linking Apple."
            return
        }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            let response = try await api.linkApple(
                accessToken: session.accessToken,
                identityToken: identityToken
            )
            user = response.user
        } catch {
            errorMessage = message(for: error)
        }
    }

    private func authenticate(_ operation: () async throws -> AuthResponse) async {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            let response = try await operation()
            guard store(response.tokens) else { return }
            user = response.user
            isOffline = false
            defaults.set(false, forKey: Self.offlineKey)
        } catch {
            errorMessage = message(for: error)
        }
    }

    /// Returns false (and sets a user-facing message) when the Keychain refuses
    /// the write. Reporting success over an empty Keychain would sign the user
    /// out at the next launch without explanation.
    private func store(_ tokens: TokenPair) -> Bool {
        let status = KeychainHelper.saveAuthSession(
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken
        )
        guard status == errSecSuccess else {
            errorMessage = KeychainHelper.describe(status)
                ?? "The session could not be stored in the Keychain."
            return false
        }
        return true
    }

    private func clearLocalSession() {
        KeychainHelper.clearAuthSession()
        user = nil
        isOffline = false
        errorMessage = nil
    }

    private func message(for error: Error) -> String {
        if let apiError = error as? AuthAPIError {
            return apiError.message
        }
        return "Something went wrong. Try again."
    }
}
