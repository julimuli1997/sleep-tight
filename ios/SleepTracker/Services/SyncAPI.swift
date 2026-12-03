import CryptoKit
import Foundation

// MARK: - Wire bodies

struct SyncEventBody: Encodable {
    let id: UUID
    let occurredAt: Date
    let durationSeconds: Int
    let eventType: String
    let transcript: String?
    let features: AudioFeatures?
}

struct SyncMotionBody: Encodable {
    let id: UUID
    let timestamp: Date
    let accX: Double
    let accY: Double
    let accZ: Double
}

struct SyncSessionBody: Encodable {
    let id: UUID
    let startedAt: Date
    let endedAt: Date
    let status: String
    let title: String?
    let localHash: String
    let motionSamples: [SyncMotionBody]
    let events: [SyncEventBody]
}

// MARK: - Server shapes

struct ServerSessionEvent: Decodable, Equatable {
    let id: UUID
    let occurredAt: Date
    let durationSeconds: Double
    let eventType: String
    let transcript: String?
    let features: AudioFeatures?
}

struct ServerMotionSample: Decodable, Equatable {
    let id: UUID
    let timestamp: Date
    let accX: Double
    let accY: Double
    let accZ: Double
}

struct ServerSession: Decodable, Equatable {
    let id: UUID
    let startedAt: Date
    let endedAt: Date
    let status: String
    let title: String?
    let localHash: String?
    let serverHash: String?
    let createdAt: Date
    let updatedAt: Date
    let motionSamples: [ServerMotionSample]
    let events: [ServerSessionEvent]

    func asSleepSession() -> SleepSession {
        let events = events.map { event in
            AudioEvent(
                id: event.id,
                occurredAt: event.occurredAt,
                durationSeconds: Int(event.durationSeconds.rounded()),
                eventType: event.eventType,
                clipURL: nil,
                remoteID: nil,
                transcript: event.transcript,
                features: event.features
            )
        }
        let motion = motionSamples.map { sample in
            MotionSampleData(
                id: sample.id,
                timestamp: sample.timestamp,
                accX: sample.accX,
                accY: sample.accY,
                accZ: sample.accZ
            )
        }
        return SleepSession(
            id: id,
            startedAt: startedAt,
            endedAt: endedAt,
            status: status,
            events: events,
            motionSamples: motion
        )
    }
}

struct ServerSessionSummary: Decodable, Equatable {
    let id: UUID
    let startedAt: Date
    let endedAt: Date
    let status: String
    let title: String?
    let localHash: String?
    let serverHash: String?
    let updatedAt: Date
    let eventCount: Int
}

struct ServerSessionList: Decodable, Equatable {
    let sessions: [ServerSessionSummary]
    let total: Int
    let limit: Int
    let offset: Int
}

/// `upload`, `update` and `get` all answer `{ "session": ... }`. The list
/// endpoint does not use this wrapper.
private struct SessionEnvelope: Decodable {
    let session: ServerSession
}

struct ServerConflict: Decodable, Equatable {
    let serverUpdatedAt: Date
    let serverHash: String?
    let server: ServerSessionSummary?
}

/// A 409 from a session write. General failures stay `AuthAPIError`.
struct SyncConflictError: Error, LocalizedError, Equatable {
    let status: Int
    let code: String
    let message: String
    let conflict: ServerConflict?

    var errorDescription: String? { message }

    var authError: AuthAPIError {
        AuthAPIError(status: status, code: code, message: message)
    }
}

// MARK: - API

final class SyncAPI {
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

    func upload(session local: SleepSession, accessToken: String) async throws -> ServerSession {
        guard let body = Self.body(for: local) else {
            throw AuthAPIError(status: 0, code: "incomplete_session", message: "Only completed nights can sync.")
        }
        let envelope: SessionEnvelope = try await send(
            "sessions",
            method: "POST",
            body: body,
            accessToken: accessToken
        )
        return envelope.session
    }

    func update(
        session local: SleepSession,
        baseUpdatedAt: Date,
        accessToken: String
    ) async throws -> ServerSession {
        guard let body = Self.body(for: local) else {
            throw AuthAPIError(status: 0, code: "incomplete_session", message: "Only completed nights can sync.")
        }
        let payload = UpdateEnvelope(session: body, baseUpdatedAt: baseUpdatedAt)
        let envelope: SessionEnvelope = try await send(
            "sessions/\(local.id.uuidString)",
            method: "PUT",
            body: payload,
            accessToken: accessToken
        )
        return envelope.session
    }

    /// The list endpoint is direct (`{sessions,total,limit,offset}`); only the
    /// single-session endpoints wrap their result in `{ "session": ... }`.
    func list(
        since: Date?,
        offset: Int = 0,
        limit: Int = 100,
        accessToken: String
    ) async throws -> ServerSessionList {
        var query: [URLQueryItem] = [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset)),
        ]
        if let since { query.append(URLQueryItem(name: "since", value: Self.isoString(since))) }
        return try await send(
            "sessions",
            method: "GET",
            query: query,
            accessToken: accessToken
        )
    }

    func get(id: UUID, accessToken: String) async throws -> ServerSession {
        let envelope: SessionEnvelope = try await send(
            "sessions/\(id.uuidString)",
            method: "GET",
            accessToken: accessToken
        )
        return envelope.session
    }

    func delete(id: UUID, accessToken: String) async throws {
        let request = try makeRequest(
            "sessions/\(id.uuidString)",
            method: "DELETE",
            accessToken: accessToken
        )
        _ = try await perform(request)
    }

    // MARK: Canonical payload

    /// SHA-256 over the sorted JSON of the completed night. Sorted keys and the
    /// occurredAt/id event order make the value stable across launches.
    static func localHash(for session: SleepSession) -> String? {
        guard let canonical = canonicalBody(for: session) else { return nil }
        guard let data = try? canonicalEncoder.encode(canonical) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func body(for session: SleepSession) -> SyncSessionBody? {
        guard let canonical = canonicalBody(for: session),
              let hash = localHash(for: session)
        else { return nil }
        return SyncSessionBody(
            id: canonical.id,
            startedAt: canonical.startedAt,
            endedAt: canonical.endedAt,
            status: canonical.status,
            title: canonical.title,
            localHash: hash,
            motionSamples: canonical.motionSamples,
            events: canonical.events
        )
    }

    private static func canonicalBody(for session: SleepSession) -> SyncSessionBody? {
        guard let endedAt = session.endedAt else { return nil }
        let events = session.events
            .sorted {
                $0.occurredAt == $1.occurredAt
                    ? $0.id.uuidString < $1.id.uuidString
                    : $0.occurredAt < $1.occurredAt
            }
            .map {
                SyncEventBody(
                    id: $0.id,
                    occurredAt: $0.occurredAt,
                    durationSeconds: $0.durationSeconds,
                    eventType: $0.eventType,
                    transcript: $0.transcript,
                    features: $0.features
                )
            }
        let motion = session.motionSamples.map {
            SyncMotionBody(
                id: $0.id,
                timestamp: $0.timestamp,
                accX: $0.accX,
                accY: $0.accY,
                accZ: $0.accZ
            )
        }
        return SyncSessionBody(
            id: session.id,
            startedAt: session.startedAt,
            endedAt: endedAt,
            status: session.status,
            title: nil,
            localHash: "",
            motionSamples: motion,
            events: events
        )
    }

    // MARK: HTTP

    private struct UpdateEnvelope: Encodable {
        let id: UUID
        let startedAt: Date
        let endedAt: Date
        let status: String
        let title: String?
        let localHash: String
        let motionSamples: [SyncMotionBody]
        let events: [SyncEventBody]
        let baseUpdatedAt: Date

        init(session: SyncSessionBody, baseUpdatedAt: Date) {
            id = session.id
            startedAt = session.startedAt
            endedAt = session.endedAt
            status = session.status
            title = session.title
            localHash = session.localHash
            motionSamples = session.motionSamples
            events = session.events
            self.baseUpdatedAt = baseUpdatedAt
        }
    }

    private struct ErrorEnvelope: Decodable {
        struct Body: Decodable {
            let code: String
            let message: String
            let details: ServerConflict?
        }
        let error: Body
    }

    private func makeRequest(
        _ path: String,
        method: String,
        query: [URLQueryItem] = [],
        body: (any Encodable)? = nil,
        accessToken: String? = nil
    ) throws -> URLRequest {
        var url = ServerConfig.authURL(path)
        if !query.isEmpty, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.queryItems = query
            url = components.url ?? url
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let accessToken {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try Self.canonicalEncoder.encode(AnyEncodable(body))
        }
        return request
    }

    private func send<T: Decodable>(
        _ path: String,
        method: String,
        query: [URLQueryItem] = [],
        body: (any Encodable)? = nil,
        accessToken: String
    ) async throws -> T {
        let request = try makeRequest(
            path,
            method: method,
            query: query,
            body: body,
            accessToken: accessToken
        )
        let data = try await perform(request)
        do {
            return try Self.decoder.decode(T.self, from: data)
        } catch {
            throw AuthAPIError(
                status: 0,
                code: "invalid_response",
                message: "The server sent an unreadable session response."
            )
        }
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw AuthAPIError(
                status: 0,
                code: "network",
                message: error.code == .timedOut
                    ? "The server took too long to answer. Try again."
                    : "Cannot reach the server. Check the server address and your connection."
            )
        }

        guard let http = response as? HTTPURLResponse else {
            throw AuthAPIError(status: 0, code: "network", message: "The server did not answer.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let envelope = try? Self.decoder.decode(ErrorEnvelope.self, from: data)
            if http.statusCode == 409, let details = envelope?.error.details {
                throw SyncConflictError(
                    status: http.statusCode,
                    code: envelope?.error.code ?? "session_conflict",
                    message: envelope?.error.message ?? "The server has a newer session.",
                    conflict: details
                )
            }
            throw AuthAPIError(
                status: http.statusCode,
                code: envelope?.error.code ?? "http_error",
                message: envelope?.error.message ?? "The server rejected the request (\(http.statusCode))."
            )
        }
        return data
    }

    // MARK: Coding

    private static var canonicalEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(isoString(date))
        }
        return encoder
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

    static func isoString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    static func date(from string: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: string) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: string)
    }
}

private struct AnyEncodable: Encodable {
    private let encodeValue: (Encoder) throws -> Void

    init(_ wrapped: any Encodable) {
        encodeValue = wrapped.encode
    }

    func encode(to encoder: Encoder) throws {
        try encodeValue(encoder)
    }
}
