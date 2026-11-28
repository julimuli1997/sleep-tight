import Foundation

/// Proves the app↔widget contract, which is the only part of this feature that can be
/// wrong without anybody seeing it.
///
/// The widget cannot open a microphone, so "start / stop from the Home Screen" is not one
/// feature but a bridge: a shared file of types (`ios/Shared/`), one snapshot the app
/// writes, one command the widget writes, and a palette the extension mirrors. Every one
/// of those fails silently — a renamed key or a fourth phase does not crash, it draws a
/// tile that is simply wrong, or a button that does nothing. So the shapes are asserted
/// here, in a file that runs in a second without a simulator:
///
///     swiftc -parse-as-library -O -o /tmp/verify-widget \
///       scripts/verify-widget-bridge.swift \
///       ios/Shared/WidgetShared.swift ios/Shared/WidgetCopy.swift \
///       ios/SleepTracker/Models/SleepSession.swift \
///       ios/SleepTracker/Models/SleepStage.swift ios/SleepTracker/Services/SleepScore.swift \
///       ios/SleepTracker/Services/AudioFeatures.swift && /tmp/verify-widget
///
/// The runtime half (does the keychain item actually reach the extension on a device)
/// cannot be asserted from a unit test; it is `-widget.probe YES` in
/// `Services/WidgetProbe.swift` and `docs/widget.md` §6 records what it printed.
///
/// Expected strings are written out by hand rather than computed by re-calling the code
/// under test — a harness that recomputes the thing it checks only proves the code equals
/// itself.
@main
struct VerifyWidgetBridge {
    static var failures = 0
    static let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

    static func check(_ label: String, _ condition: Bool, _ detail: String = "") {
        checks += 1
        if condition {
            print("PASS \(label)")
        } else {
            failures += 1
            print("FAIL \(label) \(detail)")
        }
    }

    static func main() {
        durationLabels()
        wireFormat()
        decodeRefusals()
        bridgeIdentifiers()
        entitlementsAgree()
        v1TargetWiring()
        v1SnapshotAndCopy()
        liveSessionAndActions()
        headlessIntentRouting()
        boundedWidgetSession()
        widgetStartAvailability()
        paletteIsMirrored()
        oneWriterInTheApp()
        noMicrophoneInTheExtension()

        print("")
        if failures == 0 {
            print("ALL PASS — widget bridge (\(checks) checks)")
            exit(0)
        }
        print("\(failures) FAILED of \(checks) checks")
        exit(1)
    }

    static var checks = 0

    // MARK: - 1. The two duration labels are one wording

    /// The widget shows the length of the last night under the moon. `History` shows the
    /// same number for the same night, so a second formatter is a second answer: the
    /// widget must produce, character for character, what `SleepSession.durationLabel`
    /// produces. Anchors are the boundaries a hand-written formatter gets wrong —
    /// 59 s ("0 min" reads like a bug), exactly one hour ("1h 0m", not "60 min") and
    /// one second past it.
    static func durationLabels() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let anchors: [(seconds: Int, expected: String)] = [
            (0, "<1 min"),
            (59, "<1 min"),
            (60, "1 min"),
            (90, "1 min"),
            (3_599, "59 min"),
            (3_600, "1h 0m"),
            (3_661, "1h 1m"),
            (7 * 3_600 + 13 * 60, "7h 13m"),
            (8 * 3_600, "8h 0m"),
            (9 * 3_600 + 59 * 60, "9h 59m"),
        ]

        for anchor in anchors {
            let widget = WidgetSnapshot.durationLabel(seconds: anchor.seconds)
            let session = SleepSession(
                startedAt: base,
                endedAt: base.addingTimeInterval(TimeInterval(anchor.seconds))
            ).durationLabel
            check("duration \(anchor.seconds)s → \"\(anchor.expected)\" (widget)",
                  widget == anchor.expected, "got \"\(widget)\"")
            let caption = WidgetCopy(.init(lastNightSeconds: anchor.seconds, lastNightEndedAt: base), at: base)
            check("accessory uses the shared duration for \(anchor.seconds)s", caption.circularIdleValue == widget)
            check("duration \(anchor.seconds)s → \"\(anchor.expected)\" (Session, same wording)",
                  session == widget, "Session says \"\(session)\"")
        }

        // A night that is still running has no length; `durationMinutes` returns 0 for it,
        // which is exactly why the widget must not compute the label from a live session.
        let running = SleepSession(startedAt: base)
        check("a running night has no duration label source (endedAt is nil)",
              running.endedAt == nil && running.durationLabel == "<1 min")
    }

    // MARK: - 2. What actually travels between the two processes

    /// The snapshot is written by the app and read by the extension, in different
    /// processes and possibly after a reboot. The *literal* wire format is the contract:
    /// dates as ISO-8601 strings (both sides install `.iso8601`), and keys spelled the way
    /// they are spelled. A change here is invisible at compile time.
    static func wireFormat() {
        let started = ISO8601DateFormatter().date(from: "2026-11-18T22:41:07Z")!
        let snapshot = WidgetSnapshot(
            phase: .recording,
            startedAt: started,
            lastNightSeconds: 25_980,
            lastNightEndedAt: started
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot),
              let json = String(data: data, encoding: .utf8) else {
            check("snapshot encodes", false)
            return
        }
        check("snapshot encodes", true)

        let expectedDate = "\"startedAt\":\"2026-11-18T22:41:07Z\""
        check("dates travel as ISO-8601 strings, exactly (\(expectedDate))",
              json.contains(expectedDate), json)
        for key in ["\"phase\":\"recording\"", "\"lastNightSeconds\":25980", "\"lastNightEndedAt\""] {
            check("snapshot key \(key) is on the wire", json.contains(key), json)
        }
        // `armedStartsAt` is nil here: an encoded null is fine, an encoded *absent* key is
        // also fine for an optional, but the key must never carry a zero date.
        check("an absent armedStartsAt is null, not a date",
              json.contains("\"armedStartsAt\":null") || !json.contains("armedStartsAt"), json)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let back = try? decoder.decode(WidgetSnapshot.self, from: data)
        check("snapshot round-trips unchanged", back == snapshot, String(describing: back))

        // The command is smaller and even more load-bearing: one raw string decides
        // between starting a night and stopping one.
        let startData = try? JSONEncoder().encode(WidgetCommand.start)
        let stopData = try? JSONEncoder().encode(WidgetCommand.stop)
        check("command start is the string \"start\"",
              startData.flatMap { String(data: $0, encoding: .utf8) } == "\"start\"",
              String(describing: startData.flatMap { String(data: $0, encoding: .utf8) }))
        check("command stop is the string \"stop\"",
              stopData.flatMap { String(data: $0, encoding: .utf8) } == "\"stop\"",
              String(describing: stopData.flatMap { String(data: $0, encoding: .utf8) }))
        let id = UUID()
        let payload = Data(#"{"action":"stop","sessionID":"\#(id.uuidString)"}"#.utf8)
        let commandDecoder = JSONDecoder()
        let scoped = try? commandDecoder.decode(WidgetCommand.self, from: payload)
        check("the stop command carries the exact session ID over the bridge", scoped != nil
              && scoped.flatMap { try? JSONEncoder().encode($0) }.flatMap {
                  (try? JSONSerialization.jsonObject(with: $0)) as? [String: String]
              } == ["action": "stop", "sessionID": id.uuidString])
        check("bare v1 start still decodes", startData.flatMap { try? commandDecoder.decode(WidgetCommand.self, from: $0) } != nil)
        check("bare v1 stop still decodes", stopData.flatMap { try? commandDecoder.decode(WidgetCommand.self, from: $0) } != nil)
    }

    // MARK: - 3. Shapes that must be refused, not guessed

    /// The extension decodes whatever an older or newer build left behind. Three cases
    /// matter: no item at all (idle tile, no crash), a phase this build does not know
    /// (refuse — do not silently render "idle", which would make a running night
    /// unstoppable from the Home Screen), and a recording with no start time (accept; the
    /// view then falls back to the last night's length instead of a timer from 1970).
    static func decodeRefusals() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        check("an empty object is not a snapshot",
              (try? decoder.decode(WidgetSnapshot.self, from: Data("{}".utf8))) == nil)
        check("a fourth phase is refused, not coerced",
              (try? decoder.decode(WidgetSnapshot.self, from: Data(#"{"phase":"paused"}"#.utf8))) == nil)
        check("an unknown phase name is refused",
              (try? decoder.decode(WidgetSnapshot.self, from: Data(#"{"phase":"Recording"}"#.utf8))) == nil)

        let bare = try? decoder.decode(WidgetSnapshot.self, from: Data(#"{"phase":"recording"}"#.utf8))
        check("a recording with no start time still decodes",
              bare?.phase == .recording && bare?.startedAt == nil, String(describing: bare))
        check("a snapshot without a night has no label to draw",
              bare?.lastNightSeconds == nil)

        let idle = WidgetSnapshot()
        check("the default snapshot is idle and empty",
              idle.phase == .idle && idle.startedAt == nil && idle.armedStartsAt == nil
                && idle.lastNightSeconds == nil && idle.lastNightEndedAt == nil)
    }

    // MARK: - 4. Identifiers that a rename would break silently

    /// `widgetKind` is how `WidgetCenter.reloadTimelines(ofKind:)` finds the widget: if
    /// the extension's `StaticConfiguration(kind:)` and this constant ever disagree the
    /// tile simply stops updating — no error, no log. Same for the keychain service and
    /// the two account names: a rename orphans every item already written.
    static func bridgeIdentifiers() {
        check("widget kind is the extension's kind", WidgetBridge.widgetKind == "SleepTimeWidget",
              WidgetBridge.widgetKind)
        check("app group id is the app's", WidgetBridge.appGroup == "group.com.julimuli1997.SleepTracker",
              WidgetBridge.appGroup)
        check("keychain channel is namespaced under the app",
              WidgetBridge.keychainService == "com.julimuli1997.SleepTracker.widget"
                && WidgetBridge.keychainGroup == "MGUHXFAC67.com.julimuli1997.SleepTracker.shared",
              "\(WidgetBridge.keychainService) / \(WidgetBridge.keychainGroup)")
        check("snapshot and command are different items",
              WidgetBridge.snapshotAccount != WidgetBridge.commandAccount,
              "\(WidgetBridge.snapshotAccount) / \(WidgetBridge.commandAccount)")

        // The extension's `kind` is written twice (bundle + widget) and the app's is a
        // third copy of the same string; this is the only place they are compared.
        let widgetSource = source("ios/SleepTrackerWidget/SleepTimeWidget.swift")
        check("the extension builds its StaticConfiguration from the shared kind",
              widgetSource.contains("StaticConfiguration(kind: Self.kind")
                && widgetSource.contains("static let kind = WidgetBridge.widgetKind"))
    }

    // MARK: - 5. The group string exists three times, and must stay one value

    /// The group is in the app's entitlements, the extension's entitlements and the Swift
    /// constant. Three copies, one meaning — a mismatch signs fine and the widget reads a
    /// different (empty) keychain space, which presents as "the widget never updates".
    static func entitlementsAgree() {
        let appPlist = source("ios/SleepTight.entitlements")
        let widgetPlist = source("ios/SleepTrackerWidget/SleepTrackerWidget.entitlements")
        check("the app's entitlements carry the shared keychain group",
              appPlist.contains(WidgetBridge.keychainGroup), appPlist)
        check("the extension's entitlements carry the same group",
              widgetPlist.contains(WidgetBridge.keychainGroup), widgetPlist)
        check("the extension declares no App Group it was not granted",
              !widgetPlist.contains("<key>com.apple.security.application-groups</key>"))
        check("the app declares no App Group it was not granted",
              !appPlist.contains("<key>com.apple.security.application-groups</key>"))
    }

    static func v1TargetWiring() {
        let project = source("ios/project.yml")
        let extensionTarget = project.components(separatedBy: "  SleepTrackerWidget:\n").last ?? ""
        let accessory = source("ios/SleepTrackerWidget/SleepAccessoryWidget.swift")
        let bundle = source("ios/SleepTrackerWidget/SleepTimeWidget.swift")
        check("accessory kind is registered in the shipped bundle",
              accessory.contains("StaticConfiguration(kind: WidgetBridge.accessoryWidgetKind")
                  && bundle.contains("SleepAccessoryWidget()"))
        check("extension compiles the app's score band and its model", extensionTarget.contains("- path: SleepTracker/Services/SleepScore.swift")
              && extensionTarget.contains("- path: SleepTracker/Models/SleepStage.swift"))
        check("the generator treats entitlements as input, not generated output",
              project.contains("CODE_SIGN_ENTITLEMENTS: SleepTight.entitlements")
                  && extensionTarget.contains("CODE_SIGN_ENTITLEMENTS: SleepTrackerWidget/SleepTrackerWidget.entitlements"))
        let forbidden = ["SleepPhaseEstimator", "InsightsStore", "AVAudio", "CoreMotion"]
        let extensionSources = ["ios/SleepTrackerWidget", "ios/Shared"].flatMap(swiftFiles(under:))
        let found = extensionSources.filter { path in forbidden.contains { source(path).contains($0) } }
        check("no estimator, cache, microphone or motion in widget sources",
              found.isEmpty && !extensionTarget.contains("- path: SleepTracker\n")
                  && forbidden.allSatisfy { !extensionTarget.contains($0) }, found.joined(separator: ", "))
    }

    static func v1SnapshotAndCopy() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let seconds = 25_980
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let sample = WidgetSnapshot.sample(at: now, calendar: calendar)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let encoded = WidgetStore.encodeForStorage(sample)
        let json = encoded.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        check("optional score round-trips as an integer", json.contains("\"lastNightScore\":92")
              && encoded.flatMap { try? decoder.decode(WidgetSnapshot.self, from: $0) } == sample)
        let legacy = try? decoder.decode(WidgetSnapshot.self, from: Data(#"{"phase":"idle"}"#.utf8))
        check("round-one snapshot decodes with a nil score", legacy == WidgetSnapshot())
        for (input, output) in [(101, 100), (-1, 0)] {
            let data = WidgetStore.encodeForStorage(.init(lastNightScore: input))
            let decoded = data.flatMap { try? decoder.decode(WidgetSnapshot.self, from: $0) }
            check("store clamps score \(input) to \(output)", decoded?.lastNightScore == output)
        }
        for (days, word) in [(0, "This morning"), (1, "Last night"), (2, "2 days ago"),
                             (3, "3 days ago"), (6, "6 days ago"), (7, "No recent nights"), (8, "No recent nights")] {
            let ended = calendar.date(byAdding: .day, value: -days, to: now)
            let copy = WidgetCopy(.init(lastNightSeconds: seconds, lastNightEndedAt: ended, lastNightScore: 92),
                                  at: now, calendar: calendar)
            check("calendar age \(days) uses \(word)", copy.age.dateWord == word)
            check("wordless policy at age \(days)", copy.circularIdleValue == (days < 2 ? "92" : "—")
                  && copy.wordlessDuration == (days < 2 ? "7h 13m" : nil))
            check("dated policy at age \(days)", copy.duration == (days < 7 ? "7h 13m" : nil)
                  && copy.scoreLine == (days < 7 ? "Score 92 · Excellent" : nil))
        }
        let fresh = WidgetCopy(sample, at: now, calendar: calendar)
        check("small home accessibility speaks duration and action, never the score it does not draw",
              fresh.accessibilityLabel(home: true, redacted: false) ==
              "Sleep Tight. Last night, 7 hours 13 minutes. Open Sleep Tight.")
        var speechCalendar = calendar
        speechCalendar.locale = Locale(identifier: "en_GB")
        let mediumFresh = WidgetCopy(sample, at: now, calendar: speechCalendar)
        check("medium home accessibility speaks the score and the night window",
              mediumFresh.accessibilityLabel(home: true, medium: true, redacted: false) ==
              "Sleep Tight. Last night, 7 hours 13 minutes. Score 92, Excellent. "
                + "Night window 16:46 to 23:59. Open Sleep Tight.")
        check("medium redaction hides the score and the window",
              mediumFresh.accessibilityLabel(home: true, medium: true, redacted: true) ==
              "Sleep Tight. Last night. Open Sleep Tight.")
        check("medium derivations: score band and derived window",
              mediumFresh.scoreBand == .excellent
                && mediumFresh.nightWindow?.end == sample.lastNightEndedAt
                && mediumFresh.nightWindow.map {
                    Int($0.end.timeIntervalSince($0.start)) == seconds
                } == true)
        let scoreOnly = WidgetCopy(.init(lastNightEndedAt: now, lastNightScore: 92),
                                   at: now, calendar: calendar)
        check("a score-only snapshot keeps the verdict and refuses the missing duration/window",
              scoreOnly.scoreBand == .excellent && scoreOnly.duration == nil
                && scoreOnly.nightWindow == nil)
        // The helper is only half the path: the Home Screen view and the shared action
        // wrapper must actually select the home variant, and the widget default must stay
        // compact for the accessory.
        let homeCard = source("ios/SleepTrackerWidget/SleepTimeWidgetView.swift")
        let action = source("ios/SleepTrackerWidget/WidgetAction.swift")
        check("the Home Screen view passes home: true and its family to the fallback action",
              homeCard.contains("WidgetAction(copy: copy, home: true, medium: isMedium)"))
        check("the Home Screen Stop control speaks the home label",
              homeCard.contains("copy.accessibilityLabel(home: true"))
        check("WidgetAction defaults to the accessory label and forwards the home flag",
              action.contains("var home = false")
                && action.contains("accessibilityLabel(home: home"))
        check("the stale Stop control speaks Stop recording, not Open Sleep Tight",
              homeCard.contains("copy.staleStopAccessibilityLabel")
                && WidgetCopy(.init(phase: .recording, startedAt: now.addingTimeInterval(-60), sessionID: UUID()),
                              at: now, calendar: calendar).staleStopAccessibilityLabel
                    == "Sleep Tight. The recording may have ended. Stop recording.")
        var clockCalendar = Calendar(identifier: .gregorian)
        clockCalendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        clockCalendar.locale = Locale(identifier: "en_GB")
        let clockNow = Date(timeIntervalSince1970: 1_800_000_000)
        let clockCopy = WidgetCopy(.init(phase: .recording, startedAt: clockNow.addingTimeInterval(-60),
                                         sessionID: UUID()),
                                   at: clockNow, calendar: clockCalendar)
        check("the spoken clock is fixed by the copy's locale and timezone",
              clockCopy.accessibilityLabel(home: false, redacted: false) ==
              "Sleep Tight. Recording since 7:59. Stop recording.")
        check("empty tile doesn't promise that opening the app starts a recording",
              WidgetCopy(.init(), at: now).accessibilityLabel(home: true, redacted: false) ==
              "Sleep Tight. No night recorded yet. Open Sleep Tight.")
        check("privacy redaction never removes the live session or stop action",
              WidgetCopy(.init(phase: .recording, startedAt: now, sessionID: UUID()), at: now, calendar: calendar)
                  .accessibilityLabel(home: true, redacted: true).contains("Recording since"))
        check("redacted accessibility reveals no duration, score or verdict",
              fresh.accessibilityLabel(home: false, circular: true, redacted: true) == "Sleep Tight. Last night.")
        let noScore = WidgetCopy(.init(lastNightSeconds: seconds, lastNightEndedAt: now), at: now, calendar: calendar)
        check("missing score keeps duration and doesn't turn into zero",
              noScore.circularIdleValue == "7h 13m" && noScore.scoreLine == "No score yet")
        check("shared score verdict edges", [85, 84, 70, 69, 55, 54].map { SleepScore.band(for: $0).verdictWord }
              == ["Excellent", "Good", "Good", "Fair", "Fair", "Low"])
        check("0…100 exposes exactly the four app verdicts", Set((0...100).map { SleepScore.band(for: $0).verdictWord })
              == ["Excellent", "Good", "Fair", "Low"])
        check("two stable widget kinds share the reload list",
              WidgetBridge.kinds == ["SleepTimeWidget", "SleepAccessoryWidget"])
        let start = now.addingTimeInterval(60)
        let armed = WidgetSnapshot(phase: .armed, armedStartsAt: start)
        let deadline = start.addingTimeInterval(7200)
        check("armed timeline advances just after start and grace", WidgetBridge.armedGrace == 7200
              && WidgetCopy.entryDates(for: armed, now: now) == [now, start.addingTimeInterval(1), deadline.addingTimeInterval(1)])
        check("past timeline entries are not queued", WidgetCopy.entryDates(for: armed, now: deadline.addingTimeInterval(2))
              == [deadline.addingTimeInterval(2)])
        check("armed remains active at grace boundary then expires",
              WidgetCopy(armed, at: deadline).state == .waiting(start)
                  && WidgetCopy(armed, at: deadline.addingTimeInterval(1)).state == .overdue)
        let idleDates = WidgetCopy.entryDates(for: .init(), now: now, calendar: calendar)
        check("idle has one midnight transition and reloads after six hours",
              idleDates.count == 2 && idleDates.first == now
              && idleDates.last == calendar.dateInterval(of: .day, for: now)?.end.addingTimeInterval(1)
              && WidgetCopy.nextRefresh(for: .init(), now: now) == now.addingTimeInterval(21_600))
    }

    static func liveSessionAndActions() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let start = now.addingTimeInterval(-20_000)
        let id = UUID()
        var live = WidgetSnapshot(phase: .recording, startedAt: start, sessionID: id,
                                  capability: .init(microphone: .denied), lastHeartbeatAt: now)
        let encoder = WidgetStore.encodeForStorage(live)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let copy = WidgetCopy(live, at: now)
        check("active overrides mic-off and publishes the timer and stop target together",
              encoder.flatMap { try? decoder.decode(WidgetSnapshot.self, from: $0) } == live
                  && copy.state == .recording(start) && copy.sessionID == id && copy.opensSession)
        check("only the matching scoped stop can affect the current recording",
              WidgetCommand.stopSession(id).matchesRecording(id)
                  && !WidgetCommand.stopSession(UUID()).matchesRecording(id)
                  && !WidgetCommand.stopSession(id).matchesRecording(nil)
                  && !WidgetCommand.stop.matchesRecording(id) && !WidgetCommand.start.matchesRecording(id))
        check("the live timer schedules the stale flip and a 15-minute safety refresh",
              WidgetCopy.entryDates(for: live, now: now)
                == [now, now.addingTimeInterval(WidgetCopy.heartbeatLifetime + 1)]
                  && WidgetCopy.nextRefresh(for: live, now: now) == now.addingTimeInterval(900))
        check("stale heartbeat shows a recovery link rather than an active timer",
              WidgetCopy(live, at: now.addingTimeInterval(1801)).state == .staleRecording)
        live.lastHeartbeatAt = nil
        check("heartbeat absence falls back to 14 hours from capture start",
              WidgetCopy(live, at: start.addingTimeInterval(50_400)).isRecording
                  && WidgetCopy(live, at: start.addingTimeInterval(50_401)).state == .staleRecording)
        live.startedAt = now.addingTimeInterval(60)
        check("a future start time is not displayed as an elapsed timer", WidgetCopy(live, at: now).state == .recording(nil))
        check("a legacy recording without a stop target offers recovery, not a dead stop",
              WidgetCopy(.init(phase: .recording, startedAt: start), at: now).state == .staleRecording)
        check("a dead channel does not masquerade as an empty or live widget",
              WidgetCopy(live, at: now, channelAvailable: false).state == .bridgeUnavailable)
        let failure = WidgetSnapshot(lastStartFailureAt: now)
        check("start failure is a recovery state that expires after 10 minutes",
              WidgetCopy(failure, at: now.addingTimeInterval(599)).state == .startFailed
                  && WidgetCopy(failure, at: now.addingTimeInterval(600)).state == .idle
                  && WidgetCopy.entryDates(for: failure, now: now).contains(now.addingTimeInterval(600)))
        let blocked = WidgetSnapshot(capability: .init(microphone: .denied), lastStartFailureAt: now)
        check("mic denial outranks failure and opens Settings guidance without starting",
              WidgetCopy(blocked, at: now).state == .microphoneOff)
        let partial = try? decoder.decode(WidgetSnapshot.self, from: Data(#"{"phase":"idle","capability":{"startMode":"background"}}"#.utf8))
        check("partial capability decodes with conservative defaults",
              partial?.capability?.microphone == .undetermined && partial?.capability?.liveActivities == false)
        check("the app declares the scheme used by the recording link",
              source("ios/SleepTracker/Info.plist").contains("<string>sleeptight</string>")
                  && WidgetBridge.recordingURL.absoluteString == "sleeptight://recording")
    }

    static func headlessIntentRouting() {
        let intents = source("ios/Shared/WidgetIntents.swift")
        let newStart = block(in: intents, from: "struct StartWidgetRecordingIntent", to: "struct StopRecordingIntent")
        check("bounded start is an iOS 18 app-process audio/live-activity intent, never foreground",
              newStart.contains("AudioRecordingIntent, LiveActivityIntent")
                  && newStart.contains("openAppWhenRun: Bool = false")
                  && newStart.contains("IntentModes { .background }")
                  && newStart.contains("#if SLEEP_TRACKER_APP"))
        check("Home Screen binds the bounded start and has no foreground start button",
              source("ios/SleepTrackerWidget/SleepTimeWidgetView.swift").contains("Button(intent: StartWidgetRecordingIntent")
                  && !swiftFiles(under: "ios/SleepTrackerWidget").contains {
                      source($0).contains("Button(intent: StartRecordingIntent")
                  })

        // The regression this card exists for. A source scan is the only test that can
        // catch a re-introduced `openAppWhenRun = true`: the widget half never runs in a
        // simulator, and a foreground demand is invisible until a real tap on a real
        // Home Screen. Anything that would bring the app to the front fails here.
        let startPath = swiftFiles(under: "ios/Shared")
            + swiftFiles(under: "ios/SleepTrackerWidget")
            + ["ios/SleepTracker/Services/WidgetSync.swift", "ios/SleepTracker/SleepTrackerApp.swift"]
        let foregroundDemands = startPath.filter { path in
            let text = source(path)
            return text.contains("openAppWhenRun: Bool = true")
                || text.contains("IntentModes { .foreground }")
                || text.contains("UIApplication.shared")
        }
        check("nothing on the widget start path can ask for the app to come to the front",
              foregroundDemands.isEmpty, foregroundDemands.joined(separator: ", "))
        check("no app-scene gate is left on the start path",
              !source("ios/SleepTracker/Services/WidgetSync.swift").contains("isOpeningAndStarting")
                  && !source("ios/SleepTracker/Views/ContentView.swift").contains("isOpeningAndStarting")
                  && !source("ios/SleepTracker/SleepTrackerApp.swift").contains("isOpeningAndStarting"))
        check("the retired foreground start can only reload the tile",
              block(in: intents, from: "struct StartRecordingIntent", to: "struct StopRecordingIntent")
                  .contains("WidgetCenter.shared.reloadTimelines(ofKind: WidgetBridge.widgetKind)")
                  && !intents.contains("openAndStart"))
    }

    static func boundedWidgetSession() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let wire = #"{"phase":"recording","startedAt":"2027-01-15T08:00:00Z","sessionID":"A37ACF57-978E-42F4-91E6-08F0FD1EFC65","recordingDeadline":"2027-01-15T16:00:00Z"}"#
        guard let live = try? decoder.decode(WidgetSnapshot.self, from: Data(wire.utf8)), let now = live.startedAt else {
            check("bounded snapshot decodes", false)
            return
        }
        let end = now.addingTimeInterval(28_800)
        check("the production cap is eight hours", WidgetBridge.maximumRecordingSeconds == 28_800)
        check("a bounded session is active right up to (but not at) its 8-hour deadline",
              WidgetCopy(live, at: end.addingTimeInterval(-1)).isRecording
                  && !WidgetCopy(live, at: end).isRecording)
        check("the widget has an expiration entry without a recorder-process reload",
              WidgetCopy.entryDates(for: live, now: now) == [now, end])
    }

    static func widgetStartAvailability() {
        let now = Date()
        let authorized = WidgetSnapshot(capability: .init(microphone: .granted, startMode: .background, liveActivities: true))
        var denied = authorized
        denied.capability?.microphone = .denied
        var activityOff = authorized
        activityOff.capability?.liveActivities = false
        check("an authorized iOS 18 widget can start, but the same snapshot on iOS 17 cannot",
              WidgetCopy(authorized, at: now).startAvailability(supportsBackground: true) == .available
                  && WidgetCopy(authorized, at: now).startAvailability(supportsBackground: false) == .requiresNewerOS)
        check("denied or undetermined microphone never offers a widget start",
              WidgetCopy(denied, at: now).startAvailability(supportsBackground: true) == .microphoneRequired
                  && WidgetCopy(.init(), at: now).startAvailability(supportsBackground: true) == .microphoneRequired)
        check("disabled Live Activities never offer a widget start",
              WidgetCopy(activityOff, at: now).startAvailability(supportsBackground: true) == .liveActivityRequired)
    }

    // MARK: - 6. The palette is mirrored, and the mirror cannot drift

    /// `WidgetTheme` copies `Theme`'s numbers because `Theme.swift` reads `SleepPhase`,
    /// `Season` and `Starfield`, none of which belong in an extension. Copying is the
    /// decision; *drifting* is the failure. So: every RGB triple the widget draws must
    /// exist in `Theme.swift`, and the three brand fills must be equal by value.
    static func paletteIsMirrored() {
        let theme = source("ios/SleepTracker/Views/Theme.swift")
        let widget = source("ios/SleepTrackerWidget/WidgetTheme.swift")

        check("both palette files were found", !theme.isEmpty && !widget.isEmpty)

        let themeTriples = triples(in: theme)
        let widgetTriples = triples(in: widget)
        check("the widget's palette is parsed (\(widgetTriples.count) triple(s))",
              widgetTriples.count >= 8, "\(widgetTriples.count)")

        let invented = widgetTriples.subtracting(themeTriples).sorted()
        check("the widget invents no colour of its own", invented.isEmpty,
              "not in Theme.swift: \(invented.joined(separator: " "))")

        for token in ["violet", "cream", "gold"] {
            // The trailing space is load-bearing: `static let gold` also matches
            // `goldInk`, and goldInk is a different (deeper) colour.
            let themeValue = firstTriple(in: theme, lineContaining: "static let \(token) ")
            let widgetValue = firstTriple(in: widget, lineContaining: "static let \(token) ")
            check("Theme.\(token) is mirrored by value",
                  themeValue != nil && themeValue == widgetValue,
                  "Theme \(themeValue ?? "nil") vs widget \(widgetValue ?? "nil")")
        }

        // The crescent is the widget's whole front. If the app's moon changes and the tile
        // keeps the old one, the two moons sit on the same phone and disagree.
        let themeMoon = block(in: theme, from: "static func moon(", to: "static var listening")
        let widgetMoon = block(in: widget, from: "static var moonGradient", to: "static var listeningGradient")
        let darkStop = "1.000, 0.996, 0.976"
        check("the widget's moon uses the dark-mode first stop (\(darkStop))",
              triples(in: widgetMoon).contains(darkStop), widgetMoon)
        check("the app's moon has that same stop", triples(in: themeMoon).contains(darkStop))
        check("the widget's moon ends in the shared cream→gold stops, by reference",
              widgetMoon.contains(", cream, gold]"), widgetMoon)
    }

    // MARK: - 7. One writer, and the recording path does not learn a new concept

    /// The deletion story in `docs/widget.md` §8 is a claim about the diff: removing the
    /// feature is deleting `ios/SleepTrackerWidget/`, `ios/Shared/` and one app file. That
    /// stays true only while no other app file mentions the widget — especially not
    /// `SleepSessionManager`, whose state machine is the thing the app actually records
    /// with.
    static func oneWriterInTheApp() {
        let allowed: Set<String> = [
            "ios/SleepTracker/Services/WidgetSync.swift",
            "ios/SleepTracker/Services/WidgetProbe.swift",
            "ios/SleepTracker/SleepTrackerApp.swift",
        ]
        let mentions = swiftFiles(under: "ios")
            .filter { !$0.hasPrefix("ios/Shared/") && !$0.hasPrefix("ios/SleepTrackerWidget/") }
            .filter { path in
                let text = source(path)
                return ["WidgetSync", "WidgetStore", "WidgetBridge", "WidgetCenter", "WidgetSnapshot"]
                    .contains { text.contains($0) }
            }
        check("only the app root, sync and diagnostic probe know about the widget",
              Set(mentions) == allowed,
              "mentions: \(mentions.sorted().joined(separator: ", "))")
        check("the recording path does not mention the widget",
              !source("ios/SleepTracker/Services/SleepSessionManager.swift").contains("Widget"))
    }

    /// The extension is a guest: no microphone, no session manager, no audio types. This
    /// The intent must dispatch to the app process, not pull audio APIs into the extension —
    /// a future edit that pulls `AudioSessionController` into the extension compiles and
    /// then never records anything.
    static func noMicrophoneInTheExtension() {
        let forbidden = ["AVAudio", "AudioEventDetector", "SleepSessionManager", "AudioClipStore"]
        var found: [String] = []
        for path in swiftFiles(under: "ios/SleepTrackerWidget") {
            let text = source(path)
            for token in forbidden where text.contains(token) {
                found.append("\(path): \(token)")
            }
        }
        check("the extension compiles no audio code", found.isEmpty, found.joined(separator: ", "))
    }

    // MARK: - Plumbing

    static func source(_ path: String) -> String {
        (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? ""
    }

    static func swiftFiles(under directory: String) -> [String] {
        let base = root.appendingPathComponent(directory)
        guard let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return []
        }
        var paths: [String] = []
        for case let url as URL in walker where url.pathExtension == "swift" {
            paths.append(url.path.replacingOccurrences(of: root.path + "/", with: ""))
        }
        return paths.sorted()
    }

    /// Every `r, g, b` triple in a source file, normalised to three decimals so
    /// `1.0` and `1.000` are the same colour. Both spellings in these two files are
    /// accepted: the `Color(red:green:blue:)` call and the bare `(r, g, b)` tuple that
    /// `adaptive(light:dark:)` takes.
    static func triples(in text: String) -> Set<String> {
        let component = "([01](?:\\.\\d+)?)"
        let pattern = component + "[ \\t]*,[ \\t]*(?:green:[ \\t]*)?" + component
            + "[ \\t]*,[ \\t]*(?:blue:[ \\t]*)?" + component
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        var found = Set<String>()
        for match in regex.matches(in: text, range: range) {
            var parts: [Double] = []
            for index in 1...3 {
                guard let sub = Range(match.range(at: index), in: text),
                      let value = Double(text[sub]) else { break }
                parts.append(value)
            }
            guard parts.count == 3 else { continue }
            found.insert(parts.map { String(format: "%.3f", $0) }.joined(separator: ", "))
        }
        return found
    }

    static func firstTriple(in text: String, lineContaining needle: String) -> String? {
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) where line.contains(needle) {
            if let triple = triples(in: String(line)).sorted().first { return triple }
        }
        return nil
    }

    /// The lines between two markers, so a colour can be attributed to the gradient it
    /// belongs to instead of to the file.
    static func block(in text: String, from start: String, to end: String) -> String {
        guard let startRange = text.range(of: start),
              let endRange = text.range(of: end, range: startRange.upperBound..<text.endIndex) else {
            return ""
        }
        return String(text[startRange.lowerBound..<endRange.lowerBound])
    }
}
