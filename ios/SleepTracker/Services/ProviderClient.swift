import Foundation
import OSLog

private let providerLog = Logger(subsystem: "com.julimuli1997.SleepTracker", category: "provider")

/// The app's only outbound network call: the model provider.
///
/// Ported from the backend's `llm.py` so both wire formats behave the same —
/// `openai` (POST {base}/chat/completions, Bearer) covers OpenAI, Ollama,
/// OpenRouter, Groq and ollama.com; `anthropic` uses POST {base}/messages with
/// `x-api-key`. Everything else in the app is offline.
final class ProviderClient {
    static let shared = ProviderClient()

    struct Reply {
        let text: String
        let latencyMs: Int
    }

    enum ProviderError: LocalizedError {
        case missingKey
        case badURL(String)
        case http(status: Int, detail: String)
        case emptyReply
        case malformedReply(String)

        var errorDescription: String? {
            switch self {
            case .missingKey:
                return "No API key is stored for this provider."
            case .badURL(let url):
                return "The provider URL is not valid: \(url)"
            case let .http(status, detail):
                return "The provider answered \(status). \(detail)"
            case .emptyReply:
                return "The provider returned an empty answer."
            case .malformedReply(let detail):
                return "The provider's answer could not be read: \(detail)"
            }
        }
    }

    /// Ephemeral: no cookie jar, no cached responses. A reply is worth exactly one
    /// request.
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 120
        configuration.timeoutIntervalForResource = 180
        return URLSession(configuration: configuration)
    }()

    /// True for providers that speak the OpenAI wire format. Mirrors the backend's
    /// mapping: only Anthropic differs.
    private func isAnthropic(_ provider: String) -> Bool {
        provider.lowercased() == "anthropic"
    }

    /// One completion. `jsonMode` asks for a JSON object; the analysis needs it, the
    /// connection test does not.
    func complete(
        system: String,
        user: String,
        config: LLMConfig,
        key: String?,
        jsonMode: Bool,
        maxTokens: Int = 1200,
        temperature: Double = 0
    ) async throws -> Reply {
        let base = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmedSlash
        guard let url = URL(string: isAnthropic(config.provider) ? "\(base)/messages" : "\(base)/chat/completions") else {
            throw ProviderError.badURL(config.baseURL)
        }
        guard let model = config.model.nilIfBlank else {
            throw ProviderError.badURL("model is empty")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var body: [String: Any]
        if isAnthropic(config.provider) {
            guard let key = key?.nilIfBlank else { throw ProviderError.missingKey }
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            body = [
                "model": model,
                "max_tokens": maxTokens,
                "temperature": temperature,
                "system": system,
                "messages": [["role": "user", "content": user]]
            ]
        } else {
            if let key = key?.nilIfBlank {
                request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            }
            body = [
                "model": model,
                "max_tokens": maxTokens,
                "temperature": temperature,
                "messages": [
                    ["role": "system", "content": system],
                    ["role": "user", "content": user]
                ]
            ]
            if jsonMode { body["response_format"] = ["type": "json_object"] }
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let started = Date()
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            // Deliberately no URL or header in the message: the Authorization header
            // must never reach a log, and a thrown error ends up in UI text.
            providerLog.error("provider request failed: \(error.localizedDescription, privacy: .public)")
            throw ProviderError.http(status: -1, detail: error.localizedDescription)
        }
        let elapsed = Int(Date().timeIntervalSince(started) * 1000)

        guard let http = response as? HTTPURLResponse else { throw ProviderError.emptyReply }
        guard (200..<300).contains(http.statusCode) else {
            let detail = String(data: data.prefix(300), encoding: .utf8) ?? ""
            providerLog.error("provider answered \(http.statusCode, privacy: .public)")
            throw ProviderError.http(status: http.statusCode, detail: detail)
        }

        let text = try extractText(from: data, provider: config.provider)
        providerLog.notice("provider replied in \(elapsed, privacy: .public) ms, \(text.count, privacy: .public) chars")
        return Reply(text: text, latencyMs: elapsed)
    }

    /// Connection test for the settings screen: cheapest possible round trip.
    func test(config: LLMConfig, key: String?) async throws -> Reply {
        try await complete(
            system: "You are a connectivity check.",
            user: "Reply with the single word: ok",
            config: config,
            key: key,
            jsonMode: false,
            maxTokens: 16
        )
    }

    // MARK: - Wire formats

    private struct OpenAIReply: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String? }
            let message: Message
        }
        let choices: [Choice]
    }

    private struct AnthropicReply: Decodable {
        struct Block: Decodable { let type: String; let text: String? }
        let content: [Block]
    }

    private func extractText(from data: Data, provider: String) throws -> String {
        if isAnthropic(provider) {
            guard let decoded = try? JSONDecoder().decode(AnthropicReply.self, from: data),
                  let text = decoded.content.first(where: { $0.type == "text" })?.text
            else { throw ProviderError.malformedReply("no text block") }
            return try nonEmpty(text)
        }
        guard let decoded = try? JSONDecoder().decode(OpenAIReply.self, from: data),
              let content = decoded.choices.first?.message.content
        else { throw ProviderError.malformedReply("no choices[0].message.content") }
        return try nonEmpty(content)
    }

    private func nonEmpty(_ text: String) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ProviderError.emptyReply }
        return trimmed
    }
}

private extension String {
    var trimmedSlash: String {
        hasSuffix("/") ? String(dropLast()) : self
    }

    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
