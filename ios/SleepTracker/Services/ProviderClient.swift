import Foundation
import OSLog
import os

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
        /// The provider answered with a redirect, and the session refused to follow it.
        /// Following it would re-send the request body and the credential to an origin
        /// `TransportPolicy` never judged and the user never configured.
        case redirected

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
            case .redirected:
                return "The provider redirected this request. Check the address in AI Settings."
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

    /// Why a model list could not be read, in the settings screen's own words.
    ///
    /// Deliberately separate from `ProviderError`: that type's copy is written for a
    /// paid analysis and names the model, the token budget and the retry policy. A model
    /// list is a free, single, non-retried request, and its failures are answered with
    /// these fixed sentences. The provider's body is never part of any of them.
    enum ModelListError: LocalizedError, Equatable {
        case network
        /// 401/403: the endpoint would not take the stored key.
        case keyRefused
        /// 404: nothing is served at `{base}/models`.
        case noModelList
        case rateLimited
        /// 5xx: the provider failed on its side.
        case server
        /// Any other status, or a reply shape this app does not read.
        case unexpected
        case invalidAddress
        /// A 3xx, or a redirect the session refused. Following it would re-send the
        /// credential to an origin the policy never judged.
        case redirected
        /// A second fetch started while one was running. Not an error the screen shows.
        case busy
        /// The stored key changed under the request, so the answer describes a
        /// configuration that no longer exists. Discarded rather than cached.
        case discarded

        var errorDescription: String? {
            switch self {
            case .network:
                return "Could not reach the provider. Check the address and the network."
            case .keyRefused:
                return "The provider refused the key."
            case .noModelList:
                return "This provider has no model list."
            case .rateLimited:
                return "The provider is rate limiting requests. Try again later."
            case .server:
                return "The provider failed while listing models. Try again later."
            case .unexpected:
                return "The provider answered unexpectedly when asked for models."
            case .invalidAddress:
                return "The provider address is not valid. Check it in AI Settings."
            case .redirected:
                return "The provider redirected this request. Check the address in AI Settings."
            case .busy, .discarded:
                return nil
            }
        }

        /// The provider's HTTP status, in this screen's words.
        static func copy(forHTTPStatus status: Int) -> ModelListError {
            switch status {
            case 401, 403:
                return .keyRefused
            case 404:
                return .noModelList
            case 429:
                return .rateLimited
            case 500...599:
                return .server
            default:
                return .unexpected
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

    /// A model list is one GET. Fifteen seconds is enough for an index and short enough
    /// that the settings screen is never left spinning; the budget below is the second
    /// bound, and no request is retried.
    private static let modelListTimeout: TimeInterval = 15
    private static let modelListBudgetSeconds: TimeInterval = 20
    /// A list changes when a provider ships a model, not between two taps. A day keeps
    /// the menu useful without asking every time the screen opens.
    private static let modelCacheLifetime: TimeInterval = 24 * 60 * 60

    private struct ModelListCacheEntry {
        let host: String
        let ids: [String]
        let fetchedAt: Date
    }

    /// Model ids per endpoint identity. Memory only: nothing here is written to disk, and
    /// the key itself never enters the dictionary — see `modelCacheKey`.
    ///
    /// `OSAllocatedUnfairLock` rather than `NSLock`: the cache is written from an async
    /// context, where `lock()`/`unlock()` are unavailable (an error, not a warning, in
    /// Swift 6). One state for the entries and the single-flight flag, so a cache write
    /// and a fetch claim cannot be read half-updated.
    private struct ModelCacheState {
        var entries: [String: ModelListCacheEntry] = [:]
        var isFetching = false
    }
    private let modelCacheState = OSAllocatedUnfairLock(initialState: ModelCacheState())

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

    /// The one place credential and identity headers are attached.
    ///
    /// Chat, the connection test and the model list all come through here, so a change to
    /// the auth shape cannot reach two of the three. The credential rule is
    /// `TransportPolicy`'s: an unencrypted non-loopback address gets the request without
    /// the key, never the key in the clear.
    private func applyAuthHeaders(
        to request: inout URLRequest,
        at url: URL,
        provider: String,
        key: String?,
        sessionID: String?
    ) {
        // OpenCode Go routes text requests by session and asks clients to identify
        // themselves. Without the session header it answers 400 MissingSessionID.
        if Self.isOpenCodeGo(url) {
            request.setValue(sessionID ?? Self.installedSessionID, forHTTPHeaderField: "x-opencode-session")
            request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        }
        let mayUseKey = TransportPolicy.mayAttachCredentials(to: url)
        if isAnthropic(provider) {
            // Withheld, not refused: the request still goes, so a keyless local box keeps
            // working and an endpoint that *needs* the key answers 401 — which the caller
            // turns into the sentence that explains why.
            if let key = key?.nilIfBlank, mayUseKey {
                request.setValue(key, forHTTPHeaderField: "x-api-key")
            }
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        } else if let key = key?.nilIfBlank, mayUseKey {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
    }

    /// Counts bytes as they arrive, cuts the transfer when they cross the limit, and
    /// refuses every redirect.
    ///
    /// `session.data(for:)` buffers the whole body before anybody can look at it, so the
    /// only way to make the limit real is to watch the chunks and cancel the task.
    ///
    /// Refusing the redirect is the second half: a 3xx would make `URLSession` re-send the
    /// same body — a night's data, possibly a transcript — and the same `Authorization` /
    /// `x-api-key` header to an origin `TransportPolicy` never judged and the user never
    /// configured. Returning `nil` stops the hop and hands the 3xx back as the task's
    /// response, which `send` turns into `ProviderError.redirected`. Refused for same-host
    /// redirects too: scheme, host and port equality is not something this code can prove
    /// from a `URLRequest`, and no preset or test depends on one.
    private final class ReplySizeLimiter: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        let limit: Int
        private(set) var exceeded = false
        private(set) var redirected = false
        private var received = 0

        init(limit: Int) {
            self.limit = limit
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            redirected = true
            completionHandler(nil)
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
    private func send(
        _ request: URLRequest,
        budget: RequestBudget,
        retries: Bool = true
    ) async throws -> (Data, HTTPURLResponse) {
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
                // A refused hop surfaces here on some sessions; the response check below
                // catches a 3xx handed back instead. Both end at the same fixed sentence.
                if limiter.redirected { throw ProviderError.redirected }
                if Task.isCancelled { throw ProviderError.cancelled }
                providerLog.error("provider request failed: \(error.localizedDescription, privacy: .public)")
                throw ProviderError.transport(error.localizedDescription)
            }
            if limiter.exceeded || data.count > Self.maximumReplyBytes {
                throw ProviderError.responseTooLarge(limitBytes: Self.maximumReplyBytes)
            }
            // Belt and braces: a session that handed the redirect back instead of throwing
            // still reports it, so a 3xx can never be read as an answer.
            if limiter.redirected { throw ProviderError.redirected }
            guard let http = response as? HTTPURLResponse else { throw ProviderError.emptyReply }
            // No `Location` is read, logged or rendered: the configured address stays the
            // only one this app knows, and the copy names it.
            if (300..<400).contains(http.statusCode) { throw ProviderError.redirected }
            if (200..<300).contains(http.statusCode) { return (data, http) }

            let detail = String(data: data.prefix(300), encoding: .utf8) ?? ""
            if http.statusCode == 429, retries {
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
        guard let model = config.model.nilIfBlank else {
            throw ProviderError.missingModel
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        // Anthropic has no keyless form, so chat refuses without one. The model list
        // does not: a local Anthropic-shaped box may serve `/models` without a key.
        if isAnthropic(config.provider) {
            guard key?.nilIfBlank != nil else { throw ProviderError.missingKey }
        }
        applyAuthHeaders(to: &request, at: url, provider: config.provider, key: key, sessionID: sessionID)

        var body: [String: Any]
        if isAnthropic(config.provider) {
            body = [
                "model": model,
                "max_tokens": maxTokens,
                "temperature": temperature,
                "system": system,
                "messages": [["role": "user", "content": user]]
            ]
        } else {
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

    // MARK: - Model discovery

    /// Reads `GET {base}/models` once, with the same credential headers and transport rule
    /// as chat.
    ///
    /// `baseURL` already ends in `/v1`, so nothing is appended but `/models`. The reply is
    /// read for `data[].id` only; every other field and any other shape is ignored. A
    /// body that is not that shape yields an empty list, not an error — the screen offers
    /// the field and says so.
    ///
    /// Nothing is retried: a model list is an index, not a paid answer, and a slow or
    /// refusing provider is worth one cheap attempt.
    private func fetchModelIDs(
        url: URL,
        provider: String,
        key: String?,
        sessionID: String?,
        cacheKey: String,
        host: String
    ) async throws -> [String] {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        // Scoped to this request; the shared session keeps its long analysis timeouts.
        request.timeoutInterval = Self.modelListTimeout
        applyAuthHeaders(to: &request, at: url, provider: provider, key: key, sessionID: sessionID)

        let data: Data
        do {
            data = try await send(
                request,
                budget: RequestBudget(maximumRequests: 1, seconds: Self.modelListBudgetSeconds),
                retries: false
            ).0
        } catch let ProviderError.http(status, _) {
            throw ModelListError.copy(forHTTPStatus: status)
        } catch ProviderError.transport(_) {
            throw ModelListError.network
        } catch ProviderError.rateLimited(_) {
            throw ModelListError.rateLimited
        } catch ProviderError.redirected {
            // Same refusal as chat: no hop, no second credential delivery.
            throw ModelListError.redirected
        } catch ProviderError.cancelled {
            throw ModelListError.discarded
        } catch {
            // Size limit, no requests left, deadline: all one sentence on this screen.
            throw ModelListError.unexpected
        }

        // The key may have been removed (or replaced) while the request was out. The
        // answer then describes an endpoint this device no longer has, so it is dropped
        // instead of being cached under an identity that no longer matches.
        guard Self.keyFingerprint(LocalSettings.apiKey()) == Self.keyFingerprint(key) else {
            throw ModelListError.discarded
        }

        let ids = Self.decodeModelIDs(data)
        providerLog.notice("provider listed \(ids.count, privacy: .public) models")
        modelCacheState.withLock { state in
            state.entries[cacheKey] = ModelListCacheEntry(host: host, ids: ids, fetchedAt: Date())
        }
        return ids
    }

    /// The cached ids for this endpoint and key, or `nil` when there are none or they are
    /// older than a day. Never a network call; safe to read while the screen lays out.
    func cachedModelIDs(config: LLMConfig, key: String?) -> [String]? {
        guard let url = Self.modelsURL(for: config) else { return nil }
        let cacheKey = Self.modelCacheKey(host: Self.hostIdentity(url), key: key)
        return modelCacheState.withLock { state in
            guard let entry = state.entries[cacheKey] else { return nil }
            guard Date().timeIntervalSince(entry.fetchedAt) < Self.modelCacheLifetime else {
                state.entries[cacheKey] = nil
                return nil
            }
            return entry.ids
        }
    }

    /// Fetches the list, or returns the cached one while it is fresh.
    ///
    /// One fetch at a time: a second tap while the first is running is answered with
    /// `.busy` and is not a second request.
    func modelIDs(config: LLMConfig, key: String?, sessionID: String? = nil) async throws -> [String] {
        guard let url = Self.modelsURL(for: config) else { throw ModelListError.invalidAddress }
        let host = Self.hostIdentity(url)
        let cacheKey = Self.modelCacheKey(host: host, key: key)
        if let cached = cachedModelIDs(config: config, key: key) { return cached }

        let claimed = modelCacheState.withLock { state -> Bool in
            guard !state.isFetching else { return false }
            state.isFetching = true
            return true
        }
        guard claimed else { throw ModelListError.busy }
        defer { modelCacheState.withLock { $0.isFetching = false } }

        return try await fetchModelIDs(
            url: url,
            provider: config.provider,
            key: key,
            sessionID: sessionID,
            cacheKey: cacheKey,
            host: host
        )
    }

    /// Drops every cached list for an endpoint. Called when the screen moves to another
    /// provider: the old host's list must not appear under the new one.
    func forgetCachedModelIDs(baseURL: String) {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmedSlash
        guard let url = URL(string: trimmed) else { return }
        let host = Self.hostIdentity(url)
        modelCacheState.withLock { state in
            state.entries = state.entries.filter { $0.value.host != host }
        }
    }

    private static func modelsURL(for config: LLMConfig) -> URL? {
        let base = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmedSlash
        guard !base.isEmpty else { return nil }
        return URL(string: "\(base)/models")
    }

    /// `host:port` (or just the host when the URL names no port). The model list belongs
    /// to the endpoint, and two services on one host differ by port.
    ///
    /// Internal on purpose: the speech endpoint's per-night consent uses the same
    /// identity, so "same host, other port" is not treated as the same destination.
    static func hostIdentity(_ url: URL) -> String {
        let host = url.host?.lowercased() ?? ""
        guard let port = url.port else { return host }
        return "\(host):\(port)"
    }

    /// Host + last four characters of the key + a one-way fingerprint, separated by a
    /// unit separator so no part can be mistaken for another.
    ///
    /// The key itself is never a component and the entry it addresses never holds it. The
    /// fingerprint exists so a replaced key cannot read the previous key's list: FNV-1a
    /// over the key, hex-encoded by `StableHash`. The hint makes the entry readable while
    /// debugging without carrying a secret.
    private static func modelCacheKey(host: String, key: String?) -> String {
        let hint = key.map { $0.count <= 4 ? "••••" : String($0.suffix(4)) } ?? ""
        let fingerprint = keyFingerprint(key)
        return [host, hint, fingerprint].joined(separator: "\u{1F}")
    }

    private static func keyFingerprint(_ key: String?) -> String {
        guard let key = key?.nilIfBlank else { return "" }
        return StableHash.fnv1a(key)
    }

    /// `{ "data": [{ "id": "..." }] }`, and the Anthropic-style list that has the same
    /// shape. Unknown fields are ignored, a malformed element is skipped, and a body that
    /// is not JSON at all is an empty list.
    private static func decodeModelIDs(_ data: Data) -> [String] {
        guard let raw = try? JSONSerialization.jsonObject(with: data),
              let object = raw as? [String: Any],
              let entries = object["data"] as? [[String: Any]]
        else { return [] }
        var ids: Set<String> = []
        for entry in entries {
            guard let id = (entry["id"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                !id.isEmpty
            else { continue }
            ids.insert(id)
        }
        return ids.sorted()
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
