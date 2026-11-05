import Foundation

/// A provider the backend knows how to talk to.
struct ProviderPreset: Codable, Identifiable, Hashable {
    let id: String
    let label: String
    let kind: String
    let baseURL: String
    let model: String
    let needsKey: Bool

    enum CodingKeys: String, CodingKey {
        case id, label, kind, model
        case baseURL = "base_url"
        case needsKey = "needs_key"
    }
}

/// The model config as the backend reports it. The key itself never comes back
/// over the wire — only whether one is stored and its last four characters.
struct LLMConfig: Codable, Equatable {
    var provider: String
    var model: String
    var baseURL: String
    var hasKey: Bool
    var keyHint: String?

    enum CodingKeys: String, CodingKey {
        case provider, model
        case baseURL = "base_url"
        case hasKey = "has_key"
        case keyHint = "key_hint"
    }
}

/// Which fields the backend is allowed to include in a model request.
struct PrivacyPolicy: Codable, Equatable {
    var transcripts: Bool
    var eventDetails: Bool
    var acousticMetrics: Bool
    var motion: Bool
    var sessionTimes: Bool
    var redactTimes: Bool

    enum CodingKeys: String, CodingKey {
        case transcripts, motion
        case eventDetails = "event_details"
        case acousticMetrics = "acoustic_metrics"
        case sessionTimes = "session_times"
        case redactTimes = "redact_times"
    }

    static let `default` = PrivacyPolicy(
        transcripts: true,
        eventDetails: true,
        acousticMetrics: true,
        motion: true,
        sessionTimes: true,
        redactTimes: true
    )

    /// Nothing that carries meaning is being shared.
    var sendsNothing: Bool {
        !(transcripts || eventDetails || acousticMetrics || motion || sessionTimes)
    }
}

/// What is already stored for one provider, so switching back does not mean
/// re-entering a key or a model name.
struct SavedProviderConfig: Codable, Equatable {
    var model: String
    var baseURL: String
    var hasKey: Bool
    var keyHint: String?

    enum CodingKeys: String, CodingKey {
        case model
        case baseURL = "base_url"
        case hasKey = "has_key"
        case keyHint = "key_hint"
    }
}

struct AppSettings: Codable {
    var llm: LLMConfig
    var privacy: PrivacyPolicy
    var providers: [ProviderPreset]
    /// Keyed by provider id; absent means nothing stored for that provider yet.
    var saved: [String: SavedProviderConfig]
}

struct LLMTestResult: Codable {
    let ok: Bool
    let provider: String
    let model: String
    let latencyMS: Int
    let reply: String

    enum CodingKeys: String, CodingKey {
        case ok, provider, model, reply
        case latencyMS = "latency_ms"
    }
}

/// One validated finding. `eventIds` reference events the model was shown, so a
/// finding can point back at the clip it is about.
struct AgentFinding: Codable, Identifiable, Equatable {
    let label: String
    let detail: String
    let confidence: Double
    let eventIds: [Int]?

    var id: String { "\(label)|\(eventIds ?? [])|\(detail.prefix(24))" }

    enum CodingKeys: String, CodingKey {
        case label, detail, confidence
        case eventIds = "event_ids"
    }
}

/// The analysis contract the backend enforces (`AnalysisResult`, extra keys
/// rejected). Optional here because a failed run carries no result.
struct AgentResult: Codable, Equatable {
    let summary: String?
    let qualityScore: Int?
    let confidence: Double?
    let findings: [AgentFinding]?
    let recommendations: [String]?

    enum CodingKeys: String, CodingKey {
        case summary, confidence, findings, recommendations
        case qualityScore = "quality_score"
    }
}

struct AgentRun: Codable, Identifiable {
    let id: Int
    let provider: String?
    let model: String?
    let status: String?
    let latencyMS: Int?
    let promptTokens: Int?
    let completionTokens: Int?
    let result: AgentResult?
    let raw: String?
    let payload: JSONValue?
    let error: String?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, provider, model, status, result, raw, payload, error
        case latencyMS = "latency_ms"
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case createdAt = "created_at"
    }
}

/// Loosely typed JSON so the audit view can render whatever the backend stored.
enum JSONValue: Codable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "unsupported JSON")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    var prettyPrinted: String {
        switch self {
        case .string(let value): return value
        case .number(let value):
            return value == value.rounded() ? String(Int(value)) : String(format: "%.3f", value)
        case .bool(let value): return value ? "true" : "false"
        case .null: return "null"
        case .array(let items): return "[" + items.map(\.prettyPrinted).joined(separator: ", ") + "]"
        case .object(let fields):
            return fields.keys.sorted().map { "\($0): \(fields[$0]!.prettyPrinted)" }
                .joined(separator: "\n")
        }
    }
}
