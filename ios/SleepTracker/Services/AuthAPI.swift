import Foundation

struct AuthUser: Codable, Equatable, Identifiable {
    let id: String
    let email: String
    let hasPassword: Bool
    let appleLinked: Bool
    let createdAt: String
    let lastLoginAt: String?
}

struct TokenPair: Codable, Equatable {
    let accessToken: String
    let refreshToken: String
    let tokenType: String
    let expiresIn: Int
    let refreshExpiresAt: String
}

struct AuthResponse: Codable, Equatable {
    let user: AuthUser
    let tokens: TokenPair
}

struct MeResponse: Codable, Equatable {
    let user: AuthUser
}

struct AuthAPIError: LocalizedError, Equatable {
    let status: Int
    let code: String
    let message: String

    var errorDescription: String? { message }
}

/// The HTTP client for `/api/v1/auth`. It never logs a request body: every body
/// here carries a password, identity token or refresh token.
struct AuthAPI {
    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 15
            configuration.timeoutIntervalForResource = 15
            self.session = URLSession(configuration: configuration)
        }
    }

    private struct Credentials: Encodable {
        let email: String
        let password: String
        let deviceId: String?
    }

    private struct AppleBody: Encodable {
        let identityToken: String
        let nonce: String
        let deviceId: String?
    }

    private struct ForgotPasswordBody: Encodable {
        let email: String
    }

    private struct RefreshBody: Encodable {
        let refreshToken: String
        let deviceId: String?
    }

    private struct LogoutBody: Encodable {
        let refreshToken: String
    }

    private struct ErrorEnvelope: Decodable {
        struct Body: Decodable {
            let code: String
            let message: String
        }
        let error: Body
    }

    func register(email: String, password: String, deviceId: String?) async throws -> AuthResponse {
        try await send(
            "auth/email/register",
            method: "POST",
            body: Credentials(email: email, password: password, deviceId: deviceId)
        )
    }

    func login(email: String, password: String, deviceId: String?) async throws -> AuthResponse {
        try await send(
            "auth/email/login",
            method: "POST",
            body: Credentials(email: email, password: password, deviceId: deviceId)
        )
    }

    func apple(identityToken: String, nonce: String, deviceId: String?) async throws -> AuthResponse {
        try await send(
            "auth/apple",
            method: "POST",
            body: AppleBody(identityToken: identityToken, nonce: nonce, deviceId: deviceId)
        )
    }

    func refresh(refreshToken: String, deviceId: String?) async throws -> AuthResponse {
        try await send(
            "auth/refresh",
            method: "POST",
            body: RefreshBody(refreshToken: refreshToken, deviceId: deviceId)
        )
    }

    func me(accessToken: String) async throws -> MeResponse {
        try await send("auth/me", method: "GET", accessToken: accessToken)
    }

    func logout(accessToken: String, refreshToken: String) async throws {
        let request = try makeRequest(
            "auth/logout",
            method: "POST",
            body: LogoutBody(refreshToken: refreshToken),
            accessToken: accessToken
        )
        _ = try await perform(request)
    }

    func linkApple(
        accessToken: String,
        identityToken: String,
        nonce: String
    ) async throws -> MeResponse {
        try await send(
            "auth/link-apple",
            method: "PUT",
            body: AppleBody(identityToken: identityToken, nonce: nonce, deviceId: nil),
            accessToken: accessToken
        )
    }

    func deleteAccount(accessToken: String) async throws {
        let request = try makeRequest("auth/me", method: "DELETE", accessToken: accessToken)
        _ = try await perform(request)
    }

    func forgotPassword(email: String) async throws {
        let request = try makeRequest(
            "auth/forgot-password",
            method: "POST",
            body: ForgotPasswordBody(email: email)
        )
        _ = try await perform(request)
    }

    private func send<T: Decodable>(
        _ path: String,
        method: String,
        body: (any Encodable)? = nil,
        accessToken: String? = nil
    ) async throws -> T {
        let request = try makeRequest(path, method: method, body: body, accessToken: accessToken)
        let data = try await perform(request)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw AuthAPIError(status: 0, code: "invalid_response", message: "The server sent an unreadable response.")
        }
    }

    private func makeRequest(
        _ path: String,
        method: String,
        body: (any Encodable)? = nil,
        accessToken: String? = nil
    ) throws -> URLRequest {
        var request = URLRequest(url: ServerConfig.authURL(path))
        request.httpMethod = method
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let accessToken {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(AnyEncodable(body))
        }
        return request
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw AuthAPIError(status: 0, code: "network", message: networkMessage(error))
        }

        guard let http = response as? HTTPURLResponse else {
            throw AuthAPIError(status: 0, code: "network", message: "The server did not answer.")
        }
        guard (200..<300).contains(http.statusCode) else {
            if let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: data) {
                throw AuthAPIError(
                    status: http.statusCode,
                    code: envelope.error.code,
                    message: envelope.error.message
                )
            }
            throw AuthAPIError(
                status: http.statusCode,
                code: "http_error",
                message: "The server rejected the request (\(http.statusCode))."
            )
        }
        return data
    }

    private func networkMessage(_ error: URLError) -> String {
        switch error.code {
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .notConnectedToInternet:
            return "Cannot reach the server. Check the address in Settings and your connection."
        case .timedOut:
            return "The server took too long to answer. Try again."
        default:
            return "The network request failed. Try again."
        }
    }
}

/// Type-erases the small request bodies so one `makeRequest` handles all of them.
private struct AnyEncodable: Encodable {
    private let encodeValue: (Encoder) throws -> Void

    init(_ wrapped: any Encodable) {
        encodeValue = wrapped.encode
    }

    func encode(to encoder: Encoder) throws {
        try encodeValue(encoder)
    }
}
