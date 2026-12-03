import Foundation

/// Backend analysis. The server owns the provider key; this client only sends the
/// already-built payload and the bearer token. No provider key, token or payload is
/// ever logged.
struct ServerAnalysisResult: Decodable, Equatable {
    struct Finding: Decodable, Equatable {
        let label: String
        let detail: String
        let confidence: Double
        let eventIDs: [Int]
        let localEventIDs: [UUID]?
    }

    let summary: String
    let qualityScore: Int
    let confidence: Double
    let findings: [Finding]
    let recommendations: [String]
    let model: String
    let createdAt: Date
    let rawReply: String

    /// Maps the server's 1-based payload indexes back to this phone's event ids,
    /// exactly like the local engine does after parsing a provider reply.
    func sessionAnalysis(eventIDMap: [Int: UUID]) -> SessionAnalysis {
        SessionAnalysis(
            summary: summary,
            qualityScore: qualityScore,
            confidence: confidence,
            findings: findings.map { finding in
                AnalysisFinding(
                    label: finding.label,
                    detail: finding.detail,
                    confidence: finding.confidence,
                    eventIDs: finding.eventIDs,
                    localEventIDs: finding.eventIDs.compactMap { eventIDMap[$0] }
                )
            },
            recommendations: recommendations,
            model: model,
            createdAt: createdAt,
            rawReply: rawReply
        )
    }
}

struct AnalysisAPI {
    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 90
            configuration.timeoutIntervalForResource = 90
            self.session = URLSession(configuration: configuration)
        }
    }

    private struct Envelope: Decodable {
        struct Payload: Decodable {
            let result: ServerAnalysisResult
        }
        let analysis: Payload
    }

    private struct ErrorEnvelope: Decodable {
        struct Body: Decodable {
            let code: String
            let message: String
        }
        let error: Body
    }

    func analyze(
        sessionID: UUID,
        payload: [String: Any],
        auth: AuthStore
    ) async throws -> ServerAnalysisResult {
        guard let stored = KeychainHelper.loadAuthSession() else {
            throw AuthAPIError(status: 401, code: "unauthorized", message: "Sign in again to analyze on the server.")
        }
        do {
            return try await request(
                sessionID: sessionID,
                payload: payload,
                accessToken: stored.accessToken
            )
        } catch let error as AuthAPIError where error.status == 401 {
            await auth.refreshIfNeeded()
            guard let refreshed = KeychainHelper.loadAuthSession() else { throw error }
            return try await request(
                sessionID: sessionID,
                payload: payload,
                accessToken: refreshed.accessToken
            )
        }
    }

    private func request(
        sessionID: UUID,
        payload: [String: Any],
        accessToken: String
    ) async throws -> ServerAnalysisResult {
        guard JSONSerialization.isValidJSONObject(payload) else {
            throw AuthAPIError(status: 0, code: "payload_encoding", message: "The analysis payload could not be encoded.")
        }
        guard let body = try? JSONSerialization.data(withJSONObject: ["payload": payload]) else {
            throw AuthAPIError(status: 0, code: "payload_encoding", message: "The analysis payload could not be encoded.")
        }

        var request = URLRequest(url: ServerConfig.authURL("sessions/\(sessionID.uuidString)/analyze"))
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = body

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw AuthAPIError(
                status: 0,
                code: "network",
                message: error.code == .timedOut
                    ? "The server took too long to analyze this night."
                    : "Cannot reach the server. Check the server address and your connection."
            )
        }

        guard let http = response as? HTTPURLResponse else {
            throw AuthAPIError(status: 0, code: "network", message: "The server did not answer.")
        }
        guard (200..<300).contains(http.statusCode) else {
            if let envelope = try? Self.decoder.decode(ErrorEnvelope.self, from: data) {
                throw AuthAPIError(
                    status: http.statusCode,
                    code: envelope.error.code,
                    message: envelope.error.message
                )
            }
            throw AuthAPIError(
                status: http.statusCode,
                code: "analysis_failed",
                message: "The server could not analyze this night."
            )
        }

        do {
            return try Self.decodeResult(from: data)
        } catch {
            throw AuthAPIError(
                status: 0,
                code: "invalid_response",
                message: "The server sent an unreadable analysis."
            )
        }
    }

    static func decodeResult(from data: Data) throws -> ServerAnalysisResult {
        try decoder.decode(Envelope.self, from: data).analysis.result
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            guard let date = date(from: string) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Invalid ISO-8601 date"
                )
            }
            return date
        }
        return decoder
    }

    /// The server returns `.toISOString()` (fractional). Older records may not.
    static func date(from string: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: string) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: string)
    }
}
