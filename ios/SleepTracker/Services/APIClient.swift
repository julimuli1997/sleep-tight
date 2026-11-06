import Foundation

/// HTTP client for communicating with the Sleep Tight backend.
@MainActor
final class APIClient: ObservableObject {
    @Published var isAuthenticated = false
    @Published var apiBaseURL: String

    let session = URLSession.shared

    /// Single place where an expired token is noticed.
    ///
    /// Every request funnels through here, so a 401 clears the Keychain token and
    /// flips `isAuthenticated`, which drops ContentView back to the login screen.
    /// Without this, an expired token shows up as "the server is rejecting my
    /// messages" on every screen while the uploads had already gone through.
    func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode == 401 {
            logout()
        }
        return (data, response)
    }

    init() {
        // Default is the backend on the Mac, reached over the tailnet with a real
        // TLS cert (tailscale serve 8001). Works on and off the LAN, and avoids
        // ATS/cleartext issues. Override per device in Settings → Backend → API URL.
        apiBaseURL = KeychainHelper.loadAPIURL() ?? "https://your-host.tailnet.ts.net"
        isAuthenticated = KeychainHelper.loadToken() != nil
    }

    struct AuthResponse: Decodable {
        let access_token: String
        let token_type: String
    }

    struct UserResponse: Decodable {
        let id: Int
        let username: String
        let email: String
    }

    func register(username: String, email: String, password: String) async throws {
        let url = URL(string: "\(apiBaseURL)/api/auth/register")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "username": username,
            "email": email,
            "password": password,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (_, _) = try await perform(req)
        try await login(username: username, password: password)
    }

    func login(username: String, password: String) async throws {
        let url = URL(string: "\(apiBaseURL)/api/auth/token")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let bodyString = "username=\(username.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")&password=\(password.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")"
        req.httpBody = bodyString.data(using: .utf8)
        let (data, response) = try await perform(req)
        guard let httpResp = response as? HTTPURLResponse, httpResp.statusCode == 200 else {
            throw APIError.invalidCredentials
        }
        let auth = try JSONDecoder().decode(AuthResponse.self, from: data)
        KeychainHelper.saveToken(auth.access_token)
        isAuthenticated = true
    }

    func logout() {
        KeychainHelper.deleteToken()
        isAuthenticated = false
    }

    struct CreateSessionResponse: Decodable {
        let id: Int
    }

    func createSession(startedAt: Date, endedAt: Date?, clientID: UUID) async throws -> Int {
        let url = URL(string: "\(apiBaseURL)/api/sleep/sessions")!
        var req = try authenticatedRequest(url: url, method: "POST")
        // Omit the key when there is no end time: the backend's field is optional
        // (`ended_at: datetime | None = None`), and smuggling `Optional<Any>` into
        // a JSON dictionary either coerces or fails at serialisation.
        // `client_id` is the local session UUID: the backend upserts on it, so a
        // retried upload updates the same night instead of creating a second one.
        var body: [String: Any] = [
            "started_at": iso8601(startedAt),
            "client_id": clientID.uuidString,
        ]
        if let endedAt {
            body["ended_at"] = iso8601(endedAt)
        }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await perform(req)
        // 201 = created, 200 = this night already existed and was updated in place.
        guard let httpResp = response as? HTTPURLResponse, (200...201).contains(httpResp.statusCode) else {
            throw APIError.requestFailed
        }
        let result = try JSONDecoder().decode(CreateSessionResponse.self, from: data)
        return result.id
    }

    func uploadEvent(
        sessionID: Int,
        occurredAt: Date,
        eventType: String,
        durationSeconds: Int,
        audioFileURL: URL,
        clientID: UUID
    ) async throws -> Int {
        let url = URL(string: "\(apiBaseURL)/api/sleep/sessions/\(sessionID)/events")!
        var req = try authenticatedRequest(url: url, method: "POST")
        let boundary = UUID().uuidString
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }
        appendField("client_id", clientID.uuidString)
        appendField("occurred_at", iso8601(occurredAt))
        appendField("event_type", eventType)
        appendField("duration_seconds", String(durationSeconds))
        let audioData = try Data(contentsOf: audioFileURL)
        let filename = audioFileURL.lastPathComponent
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"audio\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: audio/m4a\r\n\r\n".data(using: .utf8)!)
        body.append(audioData)
        body.append("\r\n".data(using: .utf8)!)
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body
        let (data, response) = try await perform(req)
        try Self.rethrowIfRateLimited(data: data, response: response)
        // 200 = the clip was already stored under this client id.
        guard let httpResp = response as? HTTPURLResponse, (200...201).contains(httpResp.statusCode) else {
            throw APIError.requestFailed
        }
        struct EventResponse: Decodable { let id: Int }
        let result = try JSONDecoder().decode(EventResponse.self, from: data)
        return result.id
    }

    func triggerAnalysis(sessionID: Int) async throws {
        let url = URL(string: "\(apiBaseURL)/api/sleep/sessions/\(sessionID)/analyze")!
        let req = try authenticatedRequest(url: url, method: "POST")
        let (data, response) = try await perform(req)
        try Self.rethrowIfRateLimited(data: data, response: response)
    }

    /// 429 is not a generic failure: the backend sends `Retry-After`, and the
    /// caller can decide to wait or to stop sending. Everything else is.
    static func rethrowIfRateLimited(data: Data, response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, http.statusCode == 429 else { return }
        throw APIError.rateLimited(retryAfter: retryAfter(from: http, body: data))
    }

    static func retryAfter(from response: HTTPURLResponse, body: Data) -> Int? {
        if let raw = response.value(forHTTPHeaderField: "Retry-After"), let seconds = Int(raw) {
            return seconds
        }
        return nil
    }

    /// Fetches one clip with the bearer token.
    ///
    /// Clips are downloaded, never streamed: `AVPlayer` cannot attach an
    /// Authorization header, so a stream would need the token in the URL (logged
    /// by every proxy on the way) or a private API. Download-then-play also makes
    /// a second tap instant and survives a network drop mid-night.
    func downloadClip(sessionID: Int, eventID: Int) async throws -> Data {
        let url = URL(string: "\(apiBaseURL)/api/sleep/sessions/\(sessionID)/events/\(eventID)/audio")!
        let req = try authenticatedRequest(url: url, method: "GET")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await perform(req)
        } catch {
            throw APIError.server(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.requestFailed }
        if http.statusCode == 410 {
            throw APIError.server("This clip is no longer stored on the backend.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.server(Self.errorMessage(from: data, status: http.statusCode))
        }
        return data
    }

    func uploadMotionData(sessionID: Int, samples: [MotionSampleData]) async throws {
        let url = URL(string: "\(apiBaseURL)/api/sleep/sessions/\(sessionID)/motion")!
        var req = try authenticatedRequest(url: url, method: "POST")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = [
            "samples": samples.map { s in
                [
                    "timestamp": iso8601(s.timestamp),
                    "acc_x": s.accX,
                    "acc_y": s.accY,
                    "acc_z": s.accZ,
                ]
            }
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (_, _) = try await perform(req)
    }

    private func authenticatedRequest(url: URL, method: String) throws -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        guard let token = KeychainHelper.loadToken() else {
            throw APIError.notAuthenticated
        }
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return req
    }

    /// Builds an authenticated request for the AI/settings endpoints, which live
    /// in `APIClient+AI.swift`.
    func aiRequest(path: String, method: String) throws -> URLRequest {
        guard let url = URL(string: "\(apiBaseURL)\(path)") else {
            throw APIError.requestFailed
        }
        return try authenticatedRequest(url: url, method: method)
    }

    private func iso8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    func updateAPIURL(_ url: String) {
        apiBaseURL = url
        KeychainHelper.saveAPIURL(url)
    }
}

enum APIError: Error, LocalizedError {
    case invalidCredentials
    case notAuthenticated
    case requestFailed
    case decodingError
    /// Message from the backend's `{"detail": ...}` body, safe to show.
    case server(String)
    /// 429: the backend is throttling this caller. `retryAfter` is in seconds.
    case rateLimited(retryAfter: Int?)

    var errorDescription: String? {
        switch self {
        case .invalidCredentials: return "Invalid username or password"
        case .notAuthenticated: return "Not signed in"
        case .requestFailed: return "The server rejected the request"
        case .decodingError: return "Unexpected response from the server"
        case .server(let message): return message
        case .rateLimited(let retryAfter):
            guard let retryAfter, retryAfter > 0 else {
                return "The server is throttling requests."
            }
            return "The server is throttling requests — try again in \(retryAfter) s."
        }
    }
}
