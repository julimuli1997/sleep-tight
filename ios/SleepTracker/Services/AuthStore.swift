import Combine
import Foundation
import Security

/// The app's single auth state. Tokens live in the Keychain; UserDefaults holds
/// only the explicit offline choice and the last email (for offline identity).
@MainActor
final class AuthStore: ObservableObject {
    @Published private(set) var user: AuthUser?
    @Published private(set) var isWorking = false
    @Published var errorMessage: String?
    @Published private(set) var isOffline = false
    @Published private(set) var isBootstrapping = true
    @Published private(set) var lastKnownEmail: String?

    var isAuthenticated: Bool { user != nil }

    private let api: AuthAPI
    private let defaults: UserDefaults
    private static let offlineKey = "auth.offlineMode"
    private static let lastEmailKey = "auth.lastEmail"
    private var cachedDeviceId: String?
    private var refreshTask: Task<Bool, Never>?
    /// True after the user chooses "Continue offline" while bootstrap is running.
    private var bootstrapSkipped = false

    init(api: AuthAPI = AuthAPI(), defaults: UserDefaults = .standard) {
        self.api = api
        self.defaults = defaults
        self.lastKnownEmail = defaults.string(forKey: Self.lastEmailKey)
        // A fresh install is a local app first. The login screen is opt-in.
        self.isOffline = defaults.object(forKey: Self.offlineKey) as? Bool ?? true
    }

    private var deviceId: String {
        if let cachedDeviceId { return cachedDeviceId }
        let id = KeychainHelper.loadOrCreateDeviceId()
        cachedDeviceId = id
        return id
    }

    /// Restores a session on launch. A 401 from `/auth/me` gets exactly one
    /// serialized refresh; a 401/403 from refresh clears the session. Network
    /// failures keep the tokens and fall back to offline use.
    func bootstrap() async {
        isBootstrapping = true
        defer { isBootstrapping = false }

        guard let session = KeychainHelper.loadAuthSession() else {
            #if DEBUG
            if await debugLoginIfRequested() { return }
            #endif
            isOffline = defaults.object(forKey: Self.offlineKey) as? Bool ?? true
            return
        }

        do {
            let me = try await api.me(accessToken: session.accessToken)
            accept(me.user)
        } catch let error as AuthAPIError where error.status == 401 {
            guard await refreshSession() else { return }
            guard let refreshed = KeychainHelper.loadAuthSession() else { return }
            do {
                let me = try await api.me(accessToken: refreshed.accessToken)
                accept(me.user)
            } catch let retryError as AuthAPIError where retryError.status == 401 || retryError.status == 403 {
                if bootstrapSkipped { return }
                clearLocalSession()
            } catch {
                markOffline()
            }
        } catch {
            markOffline()
        }
    }

    func login(email: String, password: String) async {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        await authenticate {
            try await api.login(email: trimmed, password: password, deviceId: deviceId)
        }
    }

    func signup(email: String, password: String) async {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        await authenticate {
            try await api.register(email: trimmed, password: password, deviceId: deviceId)
        }
    }

    func signInWithApple(identityToken: String, nonce: String) async {
        await authenticate {
            try await api.apple(identityToken: identityToken, nonce: nonce, deviceId: deviceId)
        }
    }

    /// Serialized so bootstrap and a manual refresh can never rotate the same
    /// token twice (which the server treats as replay and revokes the family).
    func refreshIfNeeded() async {
        bootstrapSkipped = false
        _ = await refreshSession()
    }

    func logout() async {
        bootstrapSkipped = false
        if let session = KeychainHelper.loadAuthSession() {
            try? await api.logout(
                accessToken: session.accessToken,
                refreshToken: session.refreshToken
            )
        }
        clearLocalSession(clearEmail: true)
        isOffline = true
        defaults.set(true, forKey: Self.offlineKey)
        errorMessage = nil
    }

    /// Deletes the account and its server-side data. Local state is cleared only
    /// after the server confirms with 204; a failure leaves the user signed in.
    func deleteAccount() async {
        guard let session = KeychainHelper.loadAuthSession() else {
            errorMessage = "Sign in again before deleting the account."
            return
        }
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try await api.deleteAccount(accessToken: session.accessToken)
            clearLocalSession(clearEmail: true)
            isOffline = true
            defaults.set(true, forKey: Self.offlineKey)
        } catch {
            errorMessage = message(for: error)
        }
    }

    func continueOffline() {
        defaults.set(true, forKey: Self.offlineKey)
        isOffline = true
        user = nil
        errorMessage = nil
    }

    /// Escape hatch for a bootstrap that hangs on the network. It must win over
    /// any `/auth/me` or refresh result that lands later.
    func skipBootstrap() {
        bootstrapSkipped = true
        isBootstrapping = false
        isOffline = true
        defaults.set(true, forKey: Self.offlineKey)
    }

    /// Leaves the explicit offline choice but keeps any stored tokens.
    func leaveOffline() {
        bootstrapSkipped = false
        defaults.set(false, forKey: Self.offlineKey)
        isOffline = false
    }

    func linkApple(identityToken: String, nonce: String) async {
        guard let session = KeychainHelper.loadAuthSession() else {
            errorMessage = "Sign in again before linking an Apple Account."
            return
        }
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            let response = try await api.linkApple(
                accessToken: session.accessToken,
                identityToken: identityToken,
                nonce: nonce
            )
            user = response.user
            remember(response.user.email)
        } catch {
            errorMessage = message(for: error)
        }
    }

    /// Generic on purpose: the server answers 202 whether or not the account
    /// exists, so the UI cannot be used to enumerate emails.
    func requestPasswordReset(email: String) async -> Bool {
        errorMessage = nil
        do {
            try await api.forgotPassword(email: email.trimmingCharacters(in: .whitespacesAndNewlines))
            return true
        } catch {
            errorMessage = message(for: error)
            return false
        }
    }

    // MARK: - Private

    #if DEBUG
    /// Probe-only login. The values come from launch arguments
    /// (`-auth.probeEmail … -auth.probePassword …`) and are never logged.
    private func debugLoginIfRequested() async -> Bool {
        guard let email = defaults.string(forKey: "auth.probeEmail"),
              let password = defaults.string(forKey: "auth.probePassword"),
              !email.isEmpty, !password.isEmpty
        else { return false }
        do {
            let response = try await api.login(
                email: email,
                password: password,
                deviceId: deviceId
            )
            guard store(response.tokens) else { return false }
            accept(response.user)
            return true
        } catch {
            errorMessage = message(for: error)
            return false
        }
    }
    #endif

    private func authenticate(_ operation: () async throws -> AuthResponse) async {
        guard !isWorking else { return }
        bootstrapSkipped = false
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            let response = try await operation()
            guard store(response.tokens) else { return }
            accept(response.user)
        } catch {
            errorMessage = message(for: error)
        }
    }

    private func refreshSession() async -> Bool {
        if let refreshTask { return await refreshTask.value }
        let task = Task { [weak self] in
            await self?.refreshNow() ?? false
        }
        refreshTask = task
        let result = await task.value
        refreshTask = nil
        return result
    }

    private func refreshNow() async -> Bool {
        guard let session = KeychainHelper.loadAuthSession() else { return false }
        do {
            let response = try await api.refresh(
                refreshToken: session.refreshToken,
                deviceId: deviceId
            )
            guard store(response.tokens) else {
                // A successful refresh we cannot persist must not leave tokens
                // in the Keychain with no `user` in memory.
                clearLocalSession(clearError: false)
                return false
            }
            accept(response.user)
            return true
        } catch let error as AuthAPIError where error.status == 401 || error.status == 403 {
            if bootstrapSkipped { return false }
            clearLocalSession()
            return false
        } catch {
            // Network error: keep the tokens for the next launch.
            markOffline()
            return false
        }
    }

    private func accept(_ user: AuthUser) {
        guard !bootstrapSkipped else { return }
        self.user = user
        remember(user.email)
        isOffline = false
        defaults.set(false, forKey: Self.offlineKey)
    }

    private func remember(_ email: String) {
        lastKnownEmail = email
        defaults.set(email, forKey: Self.lastEmailKey)
    }

    private func markOffline() {
        guard !bootstrapSkipped else { return }
        isOffline = true
        user = nil
    }

    /// Returns false (and sets a user-facing message) when the Keychain refuses
    /// the write, so the caller never continues with an unusable session.
    private func store(_ tokens: TokenPair) -> Bool {
        let status = KeychainHelper.saveAuthSession(
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken
        )
        guard status == errSecSuccess else {
            KeychainHelper.clearAuthSession()
            errorMessage = KeychainHelper.describe(status)
                ?? "The session could not be stored in the Keychain."
            return false
        }
        return true
    }

    private func clearLocalSession(clearError: Bool = true, clearEmail: Bool = false) {
        KeychainHelper.clearAuthSession()
        user = nil
        // An expired or unreadable session returns to local use, never a forced
        // login screen.
        isOffline = true
        defaults.set(true, forKey: Self.offlineKey)
        if clearError { errorMessage = nil }
        if clearEmail {
            lastKnownEmail = nil
            defaults.removeObject(forKey: Self.lastEmailKey)
        }
    }

    private func message(for error: Error) -> String {
        if let apiError = error as? AuthAPIError {
            return apiError.message
        }
        return "Something went wrong. Try again."
    }
}
