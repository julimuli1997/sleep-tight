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
///       ios/Shared/WidgetShared.swift \
///       ios/SleepTracker/Models/SleepSession.swift \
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
        check("command set is exactly start/stop",
              Set(WidgetCommand.allCases.map(\.rawValue)) == ["start", "stop"],
              String(describing: WidgetCommand.allCases.map(\.rawValue)))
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
        check("the app knows about the widget in exactly two files",
              Set(mentions) == allowed,
              "mentions: \(mentions.sorted().joined(separator: ", "))")
        check("the recording path does not mention the widget",
              !source("ios/SleepTracker/Services/SleepSessionManager.swift").contains("Widget"))
    }

    /// The extension is a guest: no microphone, no session manager, no audio types. This
    /// is the structural reason "start" has to open the app, so it is worth an assertion —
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
