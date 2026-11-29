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
        case missingModel
        case badURL(String)
        case http(status: Int, detail: String)
        /// The request never reached a provider: no network, DNS, TLS, timeout.
        case transport(String)
        case emptyReply
        /// The provider stopped because it ran out of output budget. A reasoning
        /// model spends tokens before it writes a single word of the answer, so
        /// "empty content" here means "thought, then hit the ceiling", not "refused".
        case truncated
        case malformedReply(String)
        /// A request carrying the night's data would have crossed a network in the clear.
        /// Refused before the body is assembled, so nothing is sent at all.
        case cleartextSessionData(String)
        /// The endpoint refused a request that arrived without a credential, and the
        /// credential was withheld because the address is unencrypted.
        case keyRequiredOnCleartext(String)
        /// The reply crossed `maximumReplyBytes` and the transfer was cut. Nothing was
        /// parsed and nothing was stored.
        case responseTooLarge(limitBytes: Int)
        /// The provider asked for a wait this run cannot afford. Not retried.
        case rateLimited(retryAfter: TimeInterval?)
        /// This run has made every request it is allowed to make.
        case attemptsExhausted(limit: Int)
        case deadlineExceeded(seconds: Int)
        case cancelled

        var errorDescription: String? {
            switch self {
            case .missingKey:
                return "No API key is stored for this provider."
            case .missingModel:
                return "No model is set for this provider. Open Settings → AI Model and pick one."
            case .badURL(let url):
                return "The provider URL is not valid: \(url)"
            case let .http(status, detail):
                // `detail` is the provider's own body. It can echo the request back —
                // a key, a transcript — so it is never rendered: it goes to the log,
                // and the screen gets fixed copy for the status.
                providerLog.error("provider body for \(status, privacy: .public) (not shown): \(detail, privacy: .private)")
                return Self.copy(forHTTPStatus: status)
            case .transport(let detail):
                return "The provider could not be reached: \(detail)"
            case .emptyReply:
                return "The provider returned an empty answer."
            case .truncated:
                return "The model ran out of output tokens before it answered. This happens with reasoning models — try a model that answers directly."
            case .malformedReply(let detail):
                return "The provider's answer could not be read: \(detail)"
            case .cleartextSessionData(let host):
                return "This night's data can't be sent to \(host): the address is unencrypted, so anyone on this network could read it. Use https://, or run the server on this iPhone."
            case .keyRequiredOnCleartext(let host):
                return "\(host) wants an API key, and the address is unencrypted — so the key was not sent. Use https://, or run the server on this iPhone."
            case .responseTooLarge(let limitBytes):
                let megabytes = Double(limitBytes) / 1_048_576
                let size = megabytes == megabytes.rounded() ? "\(Int(megabytes)) MB" : String(format: "%.1f MB", megabytes)
                return "The provider's reply was larger than the \(size) size limit and was discarded. Nothing was read from it."
            case .rateLimited(let wait):
                let asked = wait.map { " It asked to wait \(Int($0.rounded())) s." } ?? ""
                return "The provider is rate limiting this app.\(asked) Nothing was retried — try again later."
            case .attemptsExhausted(let limit):
                return "This analysis already made its \(limit) requests and did not get a usable answer."
            case .deadlineExceeded(let seconds):
                return "The analysis took longer than \(seconds) s and was stopped."
            case .cancelled:
                return "The analysis was cancelled."
            }
        }

        /// Fixed copy for an HTTP status. The provider's response body never reaches the
        /// screen: it is untrusted text that can carry the request back out.
        static func copy(forHTTPStatus status: Int) -> String {
            switch status {
            case 400:
                return "The provider rejected the request (400). Check the model name."
            case 401, 403:
                return "The provider rejected the key (\(status)). Check it in Settings → AI Model."
            case 404:
                return "The provider did not find that model or address (404). Check both in Settings → AI Model."
            case 408:
                return "The provider timed out (408). Try again."
            case 413:
                return "The request was too large for this provider (413)."
            case 422:
                return "The provider could not read the request (422). Check the model name."
            case 429:
                return "The provider is rate limiting this app (429). Nothing was retried — try again later."
            case 500...599:
                return "The provider failed on its side (\(status)). Try again later."
            default:
                return "The provider answered \(status). Nothing was changed."
            }
        }
    }

    /// The largest reply this app will hold in memory.
    ///
    /// A provider answer is a few kB. The limit exists so a broken or hostile endpoint
    /// cannot make the app allocate without bound, and it is enforced **while receiving**:
    /// the transfer is cancelled as soon as the count crosses it, so the peak is the limit
    /// plus one chunk rather than the whole body.
    static let maximumReplyBytes = 2 * 1024 * 1024

    /// Ephemeral: no cookie jar, no cached responses. A reply is worth exactly one
    /// request.
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 120
        configuration.timeoutIntervalForResource = 180
        return URLSession(configuration: configuration)
    }()

    /// Output budget for an analysis, in tokens.
    ///
    /// Measured, not guessed: `deepseek-v4.1-flash` spent 1200 completion tokens on
    /// reasoning for a 730-byte payload and returned `finish_reason: length` with empty
    /// content; with 2048 it answered (965 tokens, ~2.3 kB of thinking). The first
    /// attempt gets 4096 and a truncation retries at `maximumTokenBudget`, so a
    /// reasoning model is not a hard failure while a non-reasoning one costs nothing.
    static let analysisTokenBudget = 4_096
    static let maximumTokenBudget = 8_192

    /// True for providers that speak the OpenAI wire format. Mirrors the backend's
    /// mapping: only Anthropic differs.
    private func isAnthropic(_ provider: String) -> Bool {
        provider.lowercased() == "anthropic"
    }

    /// OpenCode Go is OpenAI-compatible but needs two extra request headers. The host,
    /// not the provider id, decides: a user who pastes the URL under "Other" still gets
    /// them, and a custom endpoint keeps its request untouched.
    private static func isOpenCodeGo(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "opencode.ai" || host.hasSuffix(".opencode.ai")
    }

    /// Stable for this install, used when the caller has no conversation of its own —
    /// the connection test, for instance. Never a secret and never user content.
    private static var installedSessionID: String {
        let defaults = UserDefaults.standard
        if let stored = defaults.string(forKey: "provider.sessionID"), !stored.isEmpty {
            return stored
        }
        let generated = UUID().uuidString.lowercased()
        defaults.set(generated, forKey: "provider.sessionID")
        return generated
    }

    private static var userAgent: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        return "SleepTracker/\(version)"
    }

    /// Counts bytes as they arrive and cuts the transfer when they cross the limit.
    ///
    /// `session.data(for:)` buffers the whole body before anybody can look at it, so the
    /// only way to make the limit real is to watch the chunks and cancel the task.
    private final class ReplySizeLimiter: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        let limit: Int
        private(set) var exceeded = false
        private var received = 0

        init(limit: Int) {
            self.limit = limit
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            received += data.count
            guard received > limit, !exceeded else { return }
            exceeded = true
            dataTask.cancel()
        }
    }

    /// One request, at most, per unit of the budget — and a retry only where the provider
    /// said how long to wait.
    ///
    /// Retry policy, after the measurements: a 429 is retried **once**, and only when its
    /// `Retry-After` still fits inside the run's deadline, because the header is a minimum
    /// wait and not a suggestion. A 5xx is never retried — after a server error the app
    /// cannot know whether the provider already counted (and billed) the request, so
    /// spending a second one is a guess with the user's money. Everything else is terminal.
    private func send(_ request: URLRequest, budget: RequestBudget) async throws -> (Data, HTTPURLResponse) {
        while true {
            switch budget.takeRequest() {
            case .allowed:
                break
            case .noRequestsLeft:
                throw ProviderError.attemptsExhausted(limit: budget.maximumRequests)
            case .deadlinePassed:
                throw ProviderError.deadlineExceeded(seconds: Int(budget.seconds.rounded()))
            }
            if Task.isCancelled { throw ProviderError.cancelled }

            let limiter = ReplySizeLimiter(limit: Self.maximumReplyBytes)
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: request, delegate: limiter)
            } catch {
                // Deliberately no URL or header in the message: the Authorization header
                // must never reach a log, and a thrown error ends up in UI text.
                if limiter.exceeded { throw ProviderError.responseTooLarge(limitBytes: Self.maximumReplyBytes) }
                if Task.isCancelled { throw ProviderError.cancelled }
                providerLog.error("provider request failed: \(error.localizedDescription, privacy: .public)")
                throw ProviderError.transport(error.localizedDescription)
            }
            if limiter.exceeded || data.count > Self.maximumReplyBytes {
                throw ProviderError.responseTooLarge(limitBytes: Self.maximumReplyBytes)
            }
            guard let http = response as? HTTPURLResponse else { throw ProviderError.emptyReply }
            if (200..<300).contains(http.statusCode) { return (data, http) }

            let detail = String(data: data.prefix(300), encoding: .utf8) ?? ""
            if http.statusCode == 429 {
                let wait = RetryAfter.parse(http.value(forHTTPHeaderField: "Retry-After"))
                guard let wait, budget.canWait(wait) else {
                    providerLog.notice("rate limited, not retrying (wait \(wait.map { Int($0) } ?? -1, privacy: .public) s)")
                    throw ProviderError.rateLimited(retryAfter: wait)
                }
                providerLog.notice("rate limited — waiting \(Int(wait.rounded()), privacy: .public) s as asked")
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                continue
            }
            providerLog.error("provider answered \(http.statusCode, privacy: .public)")
            throw ProviderError.http(status: http.statusCode, detail: detail)
        }
    }

    /// One completion. `jsonMode` asks for a JSON object; the analysis needs it, the
    /// connection test does not.
    ///
    /// - Parameter carriesSessionData: `true` only for the analysis, whose body quotes the
    ///   night. That body may not leave the device in the clear — see
    ///   `TransportPolicy` — while the connection test, which carries nothing about a
    ///   session, may still validate a LAN box over `http://`.
    func complete(
        system: String,
        user: String,
        config: LLMConfig,
        key: String?,
        sessionID: String? = nil,
        jsonMode: Bool,
        maxTokens: Int = 1200,
        temperature: Double = 0,
        carriesSessionData: Bool = false,
        budget: RequestBudget
    ) async throws -> Reply {
        let base = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmedSlash
        guard let url = URL(string: isAnthropic(config.provider) ? "\(base)/messages" : "\(base)/chat/completions") else {
            throw ProviderError.badURL(config.baseURL)
        }
        // Policy first: before the body exists and before a header is set. A refusal that
        // happens after either is a refusal that already leaked something into a buffer.
        guard !carriesSessionData || TransportPolicy.mayTransmitSessionData(to: url) else {
            throw ProviderError.cleartextSessionData(TransportPolicy.hostDescription(url))
        }
        let mayUseKey = TransportPolicy.mayAttachCredentials(to: url)
        guard let model = config.model.nilIfBlank else {
            throw ProviderError.missingModel
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        // OpenCode Go routes text requests by session and asks clients to identify
        // themselves. Without the session header it answers 400 MissingSessionID.
        if Self.isOpenCodeGo(url) {
            request.setValue(sessionID ?? Self.installedSessionID, forHTTPHeaderField: "x-opencode-session")
            request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        }

        var body: [String: Any]
        if isAnthropic(config.provider) {
            guard let key = key?.nilIfBlank else { throw ProviderError.missingKey }
            // Withheld, not refused: the request still goes, so a keyless local box keeps
            // working and an endpoint that *needs* the key answers 401 — which the caller
            // turns into the sentence that explains why.
            if mayUseKey { request.setValue(key, forHTTPHeaderField: "x-api-key") }
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            body = [
                "model": model,
                "max_tokens": maxTokens,
                "temperature": temperature,
                "system": system,
                "messages": [["role": "user", "content": user]]
            ]
        } else {
            if let key = key?.nilIfBlank, mayUseKey {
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
        let (data, _) = try await send(request, budget: budget)
        let elapsed = Int(Date().timeIntervalSince(started) * 1000)

        let text = try extractText(from: data, provider: config.provider)
        providerLog.notice("provider replied in \(elapsed, privacy: .public) ms, \(text.count, privacy: .public) chars")
        return Reply(text: text, latencyMs: elapsed)
    }

    /// Connection test for the settings screen: cheapest possible round trip.
    ///
    /// Not 16 tokens: a reasoning model thinks first and would spend the whole budget
    /// before writing "ok", which reads as "empty answer" and blames the wrong thing.
    func test(config: LLMConfig, key: String?) async throws -> Reply {
        do {
            return try await complete(
                system: "You are a connectivity check.",
                user: "Reply with the single word: ok",
                config: config,
                key: key,
                jsonMode: false,
                maxTokens: 256,
                // One request, half a minute: a reachability check is not worth a retry,
                // and the settings screen must not spin for a minute to say "no".
                budget: RequestBudget(maximumRequests: 1, seconds: 30)
            )
        } catch let ProviderError.http(status, detail) where status == 401 || status == 403 {
            // The endpoint wanted a credential and the transport policy withheld it. Saying
            // "401" would blame the key the user just typed; the address is the problem.
            let base = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmedSlash
            guard let url = URL(string: base), !TransportPolicy.mayAttachCredentials(to: url) else {
                throw ProviderError.http(status: status, detail: detail)
            }
            throw ProviderError.keyRequiredOnCleartext(TransportPolicy.hostDescription(url))
        }
    }

    // MARK: - Wire formats

    private struct OpenAIReply: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String? }
            let message: Message
            let finishReason: String?

            enum CodingKeys: String, CodingKey {
                case message
                case finishReason = "finish_reason"
            }
        }
        let choices: [Choice]
    }

    private struct AnthropicReply: Decodable {
        struct Block: Decodable { let type: String; let text: String? }
        let content: [Block]
        let stopReason: String?

        enum CodingKeys: String, CodingKey {
            case content
            case stopReason = "stop_reason"
        }
    }

    private func extractText(from data: Data, provider: String) throws -> String {
        if isAnthropic(provider) {
            guard let decoded = try? JSONDecoder().decode(AnthropicReply.self, from: data),
                  let text = decoded.content.first(where: { $0.type == "text" })?.text
            else {
                throw ProviderError.malformedReply("no text block")
            }
            if decoded.stopReason == "max_tokens" {
                throw ProviderError.truncated
            }
            return try nonEmpty(text)
        }
        guard let choice = (try? JSONDecoder().decode(OpenAIReply.self, from: data))?.choices.first
        else { throw ProviderError.malformedReply("no choices[0]") }
        if let content = choice.message.content, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return try nonEmpty(content)
        }
        if choice.finishReason == "length" { throw ProviderError.truncated }
        throw ProviderError.emptyReply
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
