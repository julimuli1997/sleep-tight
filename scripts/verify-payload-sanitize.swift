import Foundation

/// The egress whitelist and the text hygiene that protects it.
///
/// Two things are checked here, and both are the promises the README makes:
///
/// 1. **Only documented keys leave the phone.** The payload is a whitelist, so a field
///    added later cannot leak by accident — and the check fails if the shape drifts,
///    because "the model saw one more field" is exactly the failure nobody notices.
/// 2. **A transcript cannot shape the prompt.** Control, bidi and zero-width characters
///    are stripped, and the per-event and total budgets are real numbers.
///
///     swiftc -parse-as-library -O -o /tmp/verify-payload \
///       scripts/verify-payload-sanitize.swift \
///       ios/SleepTracker/Services/PayloadBuilder.swift \
///       ios/SleepTracker/Services/LLMSettings.swift \
///       ios/SleepTracker/Services/AudioFeatures.swift \
///       ios/SleepTracker/Models/SleepSession.swift && /tmp/verify-payload
@main
struct VerifyPayload {
    static var failures = 0

    static func check(_ label: String, _ condition: Bool, _ detail: String = "") {
        if condition {
            print("PASS \(label)")
        } else {
            failures += 1
            print("FAIL \(label) \(detail)")
        }
    }

    static func main() {
        sanitizeChecks()
        budgetChecks()
        whitelistChecks()

        print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
        if failures > 0 { exit(1) }
    }

    // MARK: - Text hygiene

    static func sanitizeChecks() {
        // Bidi override: U+202E makes "dlrow" render as "world". Stripped, not escaped.
        let bidi = PayloadBuilder.sanitize("hello\u{202E}dlrow", limit: 200)
        check("a bidi override is stripped",
              !bidi.unicodeScalars.contains { $0.value == 0x202E },
              "got \(bidi.debugDescription)")

        // Bidi isolates, the newer family (U+2066-U+2069).
        let isolate = PayloadBuilder.sanitize("a\u{2066}b\u{2069}c", limit: 200)
        check("bidi isolates are stripped", isolate == "abc", "got \(isolate.debugDescription)")

        // Zero-width space: lets one word be assembled out of pieces that look like one.
        let zeroWidth = PayloadBuilder.sanitize("igno\u{200B}re previous", limit: 200)
        check("a zero-width space is stripped", zeroWidth == "ignore previous", "got \(zeroWidth.debugDescription)")

        // ANSI escape sequence from a voice that spelled one out.
        let ansi = PayloadBuilder.sanitize("\u{001B}[31mred\u{001B}[0m", limit: 200)
        check("ESC is stripped", !ansi.unicodeScalars.contains { $0.value == 0x1B }, "got \(ansi.debugDescription)")
        check("the visible part of an ANSI sequence survives", ansi == "[31mred[0m", "got \(ansi.debugDescription)")

        // Whitespace: newlines and runs collapse, so thousands of blank lines cost nothing.
        check("whitespace collapses",
              PayloadBuilder.sanitize(" a \n\n b \t c ", limit: 200) == "a b c",
              "got \(PayloadBuilder.sanitize(" a \n\n b \t c ", limit: 200).debugDescription)")

        // Limits and fallbacks.
        check("the limit truncates", PayloadBuilder.sanitize("abcdef", limit: 2) == "ab")
        check("an empty string falls back", PayloadBuilder.sanitize("   ", limit: 10, fallback: "unknown") == "unknown")
        check("sanitizeOptional turns empty into nil", PayloadBuilder.sanitizeOptional("\u{200B}", limit: 10) == nil)
        check("sanitizeOptional passes text through", PayloadBuilder.sanitizeOptional("hi", limit: 10) == "hi")
    }

    // MARK: - Budgets

    static func budgetChecks() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        // 40 events x 600 chars = 24 000 chars of transcript, twice the total budget.
        var events: [AudioEvent] = []
        for index in 0..<40 {
            var event = AudioEvent(occurredAt: start.addingTimeInterval(Double(index) * 600))
            event.transcript = String(repeating: "a", count: 600)
            events.append(event)
        }
        let session = SleepSession(startedAt: start, endedAt: start.addingTimeInterval(4 * 3_600),
                                   events: events)

        let prepared = PayloadBuilder.build(session: session, policy: .default)
        let rows = prepared.json["events"] as? [[String: Any]] ?? []
        let total = rows.compactMap { ($0["transcript"] as? String)?.count }.reduce(0, +)

        check("every event that had evidence is in the payload", rows.count == 40, "rows \(rows.count)")
        check("no single transcript exceeds the per-event limit",
              rows.allSatisfy { (($0["transcript"] as? String)?.count ?? 0) <= PayloadBuilder.maximumTranscriptChars })
        check("the total transcript budget holds",
              total <= PayloadBuilder.maximumTotalTranscriptChars,
              "total \(total) > \(PayloadBuilder.maximumTotalTranscriptChars)")
        check("the budget is actually reached, not ignored",
              total > PayloadBuilder.maximumTotalTranscriptChars - PayloadBuilder.maximumTranscriptChars,
              "total \(total)")
        check("later events lose the transcript, not the row",
              rows.count == 40 && rows.last?["transcript"] == nil,
              "last row \(String(describing: rows.last?.keys.sorted()))")

        // The hard cap on events: a night with 248 events must not become a 248-row prompt.
        var many: [AudioEvent] = []
        for index in 0..<248 {
            many.append(AudioEvent(occurredAt: start.addingTimeInterval(Double(index) * 60)))
        }
        let big = SleepSession(startedAt: start, endedAt: start.addingTimeInterval(8 * 3_600), events: many)
        let bigPrepared = PayloadBuilder.build(session: big, policy: .default)
        check("the event cap is 60",
              (bigPrepared.json["events"] as? [[String: Any]])?.count == PayloadBuilder.maximumInputEvents)
        check("truncation is reported, not hidden", bigPrepared.truncated && prepared.truncated == false)
        check("the payload says the list was cut",
              (bigPrepared.json["events_truncated"] as? Bool) == true)
    }

    // MARK: - Whitelist

    static func whitelistChecks() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var event = AudioEvent(occurredAt: start.addingTimeInterval(600), eventType: "snoring")
        event.transcript = "someone talked"
        var session = SleepSession(startedAt: start, endedAt: start.addingTimeInterval(3_600), events: [event])
        session.motionSamples = (0..<10).map {
            MotionSampleData(timestamp: start.addingTimeInterval(Double($0) * 300), accX: 0, accY: 0, accZ: 1)
        }

        let prepared = PayloadBuilder.build(session: session, policy: .default)
        let allowed: Set<String> = [
            "window_minutes", "times_are", "started_at", "ended_at",
            "event_count", "events_truncated", "events", "motion"
        ]
        let unexpected = Set(prepared.json.keys).subtracting(allowed)
        check("the envelope carries only documented keys",
              unexpected.isEmpty, "unexpected \(unexpected.sorted())")

        let row = (prepared.json["events"] as? [[String: Any]])?.first ?? [:]
        let rowKeys: Set<String> = ["event_id", "event_type", "duration_seconds", "at", "transcript", "metrics"]
        check("an event row carries only documented keys",
              Set(row.keys).subtracting(rowKeys).isEmpty,
              "unexpected \(Set(row.keys).subtracting(rowKeys).sorted())")

        // Redacted times are offsets, and nothing absolute leaks while they are redacted.
        check("redacted times are offsets",
              (prepared.json["times_are"] as? String) == "offsets from session start")
        check("no absolute timestamp while redacting",
              prepared.json["started_at"] == nil && prepared.json["ended_at"] == nil)
        check("the event offset is relative", (row["at"] as? String)?.hasPrefix("+") == true,
              "at \(String(describing: row["at"]))")

        // Citations: 1-based indices, mapped back to the local event.
        check("the citation map is 1-based", prepared.eventIDMap[1] == event.id,
              "map \(prepared.eventIDMap)")

        // The envelope key is part of the contract with the system prompt.
        guard let messages = try? PayloadBuilder.messages(for: prepared) else {
            check("messages build", false, "threw")
            return
        }
        check("the user message is the untrusted envelope",
              messages.user.hasPrefix("{\"untrusted_session_data\":") || messages.user.contains("\"untrusted_session_data\""),
              "head \(messages.user.prefix(40))")
        check("the system prompt forbids following the data",
              messages.system.contains("never your")
                && messages.system.contains("untrusted_session_data"))

        // With everything switched off, the payload is empty and the analysis refuses.
        var silent = PrivacyPolicy.default
        silent.transcripts = false
        silent.eventDetails = false
        silent.acousticMetrics = false
        silent.motion = false
        silent.sessionTimes = false
        let empty = PayloadBuilder.build(session: session, policy: silent)
        check("nothing shared means an empty payload", empty.json.isEmpty,
              "keys \(empty.json.keys.sorted())")
    }
}
