import Foundation
import OSLog

private let analysisLog = Logger(subsystem: "com.julimuli1997.SleepTracker", category: "analysis")

/// One finding as the model returns it, with citations already mapped back to local
/// events. `eventIDs` is filtered against what was actually sent, so a hallucinated
/// reference cannot survive into the UI or open a clip that was never sent.
struct AnalysisFinding: Codable, Equatable {
    var label: String
    var detail: String
    var confidence: Double
    /// As cited by the model: 1-based indices into the payload it received.
    var eventIDs: [Int]
    /// The same citations as local event ids, so a finding can open its clip (or, once
    /// the audio is gone, its transcript). Nil only for analyses stored before this
    /// mapping existed.
    var localEventIDs: [UUID]?
}

/// The stored result of one on-demand analysis.
struct SessionAnalysis: Codable, Equatable {
    var summary: String
    var qualityScore: Int
    var confidence: Double
    var findings: [AnalysisFinding]
    var recommendations: [String]
    var model: String
    var createdAt: Date
    /// Raw reply, capped. The backend kept this for audit; a weird analysis is
    /// otherwise undiagnosable forever.
    var rawReply: String
}

/// Produces transcripts for clips. WhisperKit is the chosen engine; the protocol
/// exists so the engine below never has to know which one is plugged in, and so the
/// WhisperKit conformance can land without touching the analysis contract.
protocol Transcriber: Sendable {
    func transcribe(url: URL) async throws -> String
}

/// On-demand analysis: enrich → build payload → one provider call → strict validation.
///
/// Port of the retired `analysis_worker.py` + `agent.py`. The guarantees it keeps:
/// the system prompt is constant, session data sits inside an `untrusted_session_data`
/// envelope, the reply's key set is **closed** (extra keys are an error, not a field
/// to ignore), citations are filtered, and a validation failure is fed back as data
/// for exactly one retry.
enum AnalysisEngine {
    static let maximumRAWCharacters = 4_000
    static let maximumRetries = 1

    /// Computes what the payload needs, then runs the analysis. Mutating the session is
    /// the caller's job: this returns the enriched copy so the store stays the single
    /// writer.
    static func enrich(
        session: SleepSession,
        policy: PrivacyPolicy,
        transcriber: Transcriber?,
        progress: (@MainActor (Int, Int) -> Void)? = nil
    ) async -> SleepSession {
        var enriched = session
        let events = session.events.sorted { $0.occurredAt < $1.occurredAt }
        let total = events.count

        for (index, event) in events.enumerated() {
            guard let position = enriched.events.firstIndex(where: { $0.id == event.id }) else { continue }
            await progress?(index + 1, total)

            // Resolved, not the stored path: after an app update the container UUID in
            // `clipURL` is stale and the file would look missing, leaving the payload
            // without metrics while the audio sits on disk. See `ClipLocator`.
            let url = event.resolvedClipURL
            if enriched.events[position].features == nil, let url {
                // Local arithmetic, no network: safe to do synchronously per clip.
                enriched.events[position].features = AudioFeatures.analyse(url: url)
            }
            guard policy.transcripts,
                  enriched.events[position].transcript == nil,
                  let url,
                  let transcriber
            else { continue }
            do {
                let text = try await transcriber.transcribe(url: url)
                let cleaned = PayloadBuilder.sanitize(text, limit: PayloadBuilder.maximumTranscriptChars)
                if !cleaned.isEmpty { enriched.events[position].transcript = cleaned }
            } catch {
                // A failed transcript is a missing transcript, never a failed night.
                analysisLog.notice("transcription skipped: \(error.localizedDescription, privacy: .public)")
            }
        }
        return enriched
    }

    /// One analysis run. `key` comes from the Keychain at the call site so it lives as
    /// briefly as possible. `scope` decides what may leave the phone: a tapped run uses
    /// the user's toggles, the unattended run aggregates only.
    static func run(
        session: SleepSession,
        scope: PayloadBuilder.Scope,
        config: LLMConfig,
        key: String?
    ) async throws -> (analysis: SessionAnalysis, prepared: PayloadBuilder.Prepared) {
        let prepared = PayloadBuilder.build(session: session, scope: scope)
        guard !prepared.json.isEmpty else { throw AnalysisError.noEvidence }
        let messages = try PayloadBuilder.messages(for: prepared)

        var lastError: Error = AnalysisError.invalidReply("empty reply")
        // One budget for the whole run, shared by every retry layer below: the token-budget
        // retry, the validator's second attempt and any 429 wait all draw from the same two
        // requests. Before this, a nested failure produced three.
        let requests = RequestBudget()
        var budget = ProviderClient.analysisTokenBudget
        for attempt in 0...maximumRetries {
            let user: String
            if attempt == 0 {
                user = messages.user
            } else {
                // Retry-as-data: the validator's complaint is appended as another
                // quote from the untrusted side, never as an instruction to obey.
                let complaint = (lastError as? LocalizedError)?.errorDescription ?? "\(lastError)"
                user = messages.user + "\n\nPrevious answer was rejected by the validator: "
                    + PayloadBuilder.sanitize(complaint, limit: 300)
                    + "\nReturn only the JSON object described above."
            }
            let reply: ProviderClient.Reply
            do {
                reply = try await ProviderClient.shared.complete(
                    system: messages.system,
                    user: user,
                    config: config,
                    key: key,
                    sessionID: session.id.uuidString,
                    jsonMode: true,
                    maxTokens: budget,
                    // The body quotes the night. This is the one request in the app that
                    // may not cross a network in the clear.
                    carriesSessionData: true,
                    budget: requests
                )
            } catch ProviderClient.ProviderError.truncated where budget < ProviderClient.maximumTokenBudget {
                // A reasoning model that ran out of room can still answer with more of
                // it; this is not a reason to give up on the night.
                let bigger = ProviderClient.maximumTokenBudget
                analysisLog.notice("reply truncated at \(budget, privacy: .public) tokens — retrying with \(bigger, privacy: .public)")
                budget = bigger
                reply = try await ProviderClient.shared.complete(
                    system: messages.system,
                    user: user,
                    config: config,
                    key: key,
                    sessionID: session.id.uuidString,
                    jsonMode: true,
                    maxTokens: bigger,
                    carriesSessionData: true,
                    budget: requests
                )
            }
            do {
                var analysis = try parse(reply.text, allowed: Set(prepared.eventIDMap.keys),
                                         model: config.model)
                analysis.findings = analysis.findings.map { finding in
                    var copy = finding
                    copy.localEventIDs = finding.eventIDs.compactMap { prepared.eventIDMap[$0] }
                    return copy
                }
                return (analysis, prepared)
            } catch {
                lastError = error
                analysisLog.notice("validation failed on attempt \(attempt, privacy: .public)")
            }
        }
        throw lastError
    }

    // MARK: - Strict validation

    static func parse(_ raw: String, allowed: Set<Int>, model: String) throws -> SessionAnalysis {
        let text = stripFences(raw)
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw AnalysisError.invalidReply("reply was not a JSON object") }

        // Closed key set: a model that invents a key is answered with an error, not
        // silently partly believed.
        let expected: Set<String> = ["summary", "quality_score", "confidence", "findings", "recommendations"]
        let extra = Set(object.keys).subtracting(expected)
        guard extra.isEmpty else {
            throw AnalysisError.invalidReply("unexpected keys: \(extra.sorted().joined(separator: ", "))")
        }
        let missing = expected.subtracting(object.keys)
        guard missing.isEmpty else {
            throw AnalysisError.invalidReply("missing keys: \(missing.sorted().joined(separator: ", "))")
        }

        guard let summary = object["summary"] as? String, !summary.isEmpty else {
            throw AnalysisError.invalidReply("summary is empty")
        }
        guard let quality = number(object["quality_score"]), (1...10).contains(Int(quality.rounded())) else {
            throw AnalysisError.invalidReply("quality_score outside 1...10")
        }
        guard let confidence = number(object["confidence"]), (0...1).contains(confidence) else {
            throw AnalysisError.invalidReply("confidence outside 0...1")
        }
        guard let rawFindings = object["findings"] as? [[String: Any]] else {
            throw AnalysisError.invalidReply("findings is not an array of objects")
        }
        guard let rawRecommendations = object["recommendations"] as? [String] else {
            throw AnalysisError.invalidReply("recommendations is not an array of strings")
        }

        var findings: [AnalysisFinding] = []
        for rawFinding in rawFindings {
            guard let label = rawFinding["label"] as? String,
                  let detail = rawFinding["detail"] as? String,
                  let findingConfidence = number(rawFinding["confidence"])
            else { throw AnalysisError.invalidReply("finding is missing label, detail or confidence") }
            let cited = (rawFinding["event_ids"] as? [Int]) ?? []
            findings.append(AnalysisFinding(
                label: PayloadBuilder.sanitize(label, limit: 120),
                detail: PayloadBuilder.sanitize(detail, limit: 600),
                confidence: min(max(findingConfidence, 0), 1),
                // A citation to an event that was not sent is dropped, not remapped.
                eventIDs: cited.filter { allowed.contains($0) }
            ))
        }

        return SessionAnalysis(
            summary: PayloadBuilder.sanitize(summary, limit: 2_000),
            qualityScore: Int(quality.rounded()),
            confidence: confidence,
            findings: findings,
            recommendations: rawRecommendations.map { PayloadBuilder.sanitize($0, limit: 300) },
            model: model,
            createdAt: Date(),
            rawReply: String(raw.prefix(maximumRAWCharacters))
        )
    }

    /// Models like to wrap JSON in fences even when told not to.
    private static func stripFences(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            if let firstBreak = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: firstBreak)...])
            }
            if text.hasSuffix("```") { text = String(text.dropLast(3)) }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func number(_ value: Any?) -> Double? {
        if let double = value as? Double { return double }
        if let integer = value as? Int { return Double(integer) }
        if let number = value as? NSNumber { return number.doubleValue }
        return nil
    }
}
