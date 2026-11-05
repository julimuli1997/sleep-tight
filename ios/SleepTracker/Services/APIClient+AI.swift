import Foundation

/// Model configuration, data-sharing policy and agent runs.
///
/// The API key is write-only: it goes up on save and the backend only ever
/// returns whether one exists plus its last four characters.
extension APIClient {

    /// Settings payload as returned by `GET /api/settings`.
    private struct SettingsEnvelope: Decodable {
        let llm: LLMConfig
        let privacy: PrivacyPolicy
        let providers: [ProviderPreset]
        let saved: [String: SavedProviderConfig]
    }

    private struct PreviewEnvelope: Decodable {
        let policy: PrivacyPolicy
        let payload: JSONValue
    }

    func loadSettings() async throws -> AppSettings {
        let request = try aiRequest(path: "/api/settings", method: "GET")
        let envelope: SettingsEnvelope = try await send(request)
        return AppSettings(
            llm: envelope.llm,
            privacy: envelope.privacy,
            providers: envelope.providers,
            saved: envelope.saved
        )
    }

    /// - Parameter apiKey: `nil` keeps the stored key, `""` deletes it, any other
    ///   value replaces it.
    func saveLLM(
        provider: String,
        model: String,
        baseURL: String,
        apiKey: String?
    ) async throws -> LLMConfig {
        var request = try aiRequest(path: "/api/settings/llm", method: "PUT")
        var body: [String: Any] = [
            "provider": provider,
            "model": model,
            "base_url": baseURL,
        ]
        if let apiKey { body["api_key"] = apiKey }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await send(request)
    }

    func savePrivacy(_ policy: PrivacyPolicy) async throws -> PrivacyPolicy {
        var request = try aiRequest(path: "/api/settings/privacy", method: "PUT")
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(policy)
        return try await send(request)
    }

    func testLLM() async throws -> LLMTestResult {
        let request = try aiRequest(path: "/api/settings/llm/test", method: "POST")
        return try await send(request)
    }

    /// Exactly the JSON the backend would put on the wire for this session.
    func previewAgentPayload(sessionID: Int) async throws -> JSONValue {
        let request = try aiRequest(
            path: "/api/sleep/sessions/\(sessionID)/agent/preview", method: "POST"
        )
        let envelope: PreviewEnvelope = try await send(request)
        return envelope.payload
    }

    func runAgent(sessionID: Int) async throws -> AgentRun {
        let request = try aiRequest(path: "/api/sleep/sessions/\(sessionID)/agent", method: "POST")
        return try await send(request)
    }

    func latestAgentRun(sessionID: Int) async throws -> AgentRun? {
        let request = try aiRequest(path: "/api/sleep/sessions/\(sessionID)/agent", method: "GET")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.requestFailed }
        if http.statusCode == 404 { return nil }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.server(Self.errorMessage(from: data, status: http.statusCode))
        }
        return try JSONDecoder().decode(AgentRun.self, from: data)
    }

    // MARK: - Helpers

    private func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.requestFailed }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.server(Self.errorMessage(from: data, status: http.statusCode))
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.decodingError
        }
    }

    static func errorMessage(from data: Data, status: Int) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let detail = object["detail"] as? String { return detail }
            // FastAPI validation errors arrive as a list of objects
            if let details = object["detail"] as? [[String: Any]],
               let first = details.first?["msg"] as? String {
                return first
            }
        }
        return "Server error \(status)"
    }
}
