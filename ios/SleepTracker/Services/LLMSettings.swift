import Foundation

/// A provider the app can talk to, and the defaults its picker shows.
///
/// This used to come from the backend (`GET /api/settings`); it is a constant now,
/// because a client that cannot reach a server is in no position to ask one which
/// providers exist. The list matches the retired `llm.py` exactly.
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

    /// Only Anthropic has its own wire format; everything else is OpenAI-compatible.
    var usesAnthropicWireFormat: Bool { kind == "anthropic" }
}

extension ProviderPreset {
    static let catalog: [ProviderPreset] = [
        ProviderPreset(
            id: "openai", label: "OpenAI", kind: "openai",
            baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini", needsKey: true
        ),
        ProviderPreset(
            id: "anthropic", label: "Anthropic", kind: "anthropic",
            baseURL: "https://api.anthropic.com/v1", model: "claude-3-5-haiku-latest", needsKey: true
        ),
        ProviderPreset(
            id: "opencode-go", label: "OpenCode Go", kind: "openai",
            baseURL: "https://opencode.ai/inference/go/openai/v1",
            model: "deepseek-v4.1-flash", needsKey: true
        ),
        ProviderPreset(
            id: "ollama", label: "Ollama (local)", kind: "openai",
            baseURL: "http://localhost:11434/v1", model: "llama3.1", needsKey: false
        ),
    ]

    /// The preset for an id, and OpenAI for an id no longer shipped.
    ///
    /// The retired `custom` preset is never returned: a stored `custom` configuration is
    /// legacy, resolved by its address (or shown as "Saved setup"), not resurrected here.
    static func preset(_ id: String) -> ProviderPreset {
        catalog.first { $0.id == id } ?? catalog[0]
    }

    /// The shipped preset a retired `custom` setup points at, matched by the stored base
    /// URL's host.
    ///
    /// Resolution only. The caller keeps the stored address and writes nothing until the
    /// user saves; an unrecognised host returns `nil`, so the stored setup stays exactly
    /// as it was and is shown as a legacy entry instead of being repointed.
    static func matchingLegacyHost(_ baseURL: String) -> ProviderPreset? {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let host = URL(string: trimmed)?.host?.lowercased() else { return nil }
        switch host {
        case "api.openai.com", "openai.com": return preset("openai")
        case "api.anthropic.com", "anthropic.com": return preset("anthropic")
        case "opencode.ai": return preset("opencode-go")
        case "localhost", "127.0.0.1": return preset("ollama")
        default: return nil
        }
    }
}

/// The model configuration stored on this device. The key itself is never part of
/// this value: `hasKey` and `keyHint` are derived from the Keychain on read, and a
/// save writes `hasKey: false, keyHint: nil` so a stored copy can never claim a key
/// the Keychain does not hold.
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

/// Which fields are allowed into a model request. The builder in `PayloadBuilder`
/// is a whitelist: a switch that is off means the field is never serialised, not
/// merely hidden in this UI.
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

    /// What an unattended run may send, whatever the manual toggles say: motion,
    /// sound-level aggregates and session times. Transcripts and per-event detail off.
    static let aggregatesOnly = PrivacyPolicy(
        transcripts: false,
        eventDetails: false,
        acousticMetrics: false,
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
/// re-entering a model name or a base URL.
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

/// Loosely typed JSON, so the audit view can render the payload that was sent
/// without a schema per field.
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

    /// Decoded from raw UTF-8 JSON text, for the payload snapshot a stored analysis
    /// carries. Nil when the text is not JSON at all.
    static func decode(jsonText: String) -> JSONValue? {
        guard let data = jsonText.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: data)
    }

    /// Wraps a `[String: Any]` produced by `JSONSerialization`-based builders.
    static func decode(object: [String: Any]) -> JSONValue? {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: data)
    }
}
