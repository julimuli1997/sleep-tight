import Foundation
import SwiftUI
import OSLog

/// The bridge's runtime half, in one log file.
///
/// `scripts/verify-widget-bridge.swift` proves the *shapes* — the wire format, the
/// refusals, the mirrored palette. It cannot prove the thing that actually breaks: whether
/// a keychain item written by the app is readable in the widget's process, which depends
/// on an entitlement surviving signing and cannot be observed from a unit test. So this
/// probe exercises the real `WidgetStore` against the real `SleepSessionManager` and writes
/// what happened to `Documents/widget-probe.log`:
///
/// ```
/// -widget.probe YES       channel, snapshot round-trip, exactly-once command drain
/// -widget.probe start     the same, then request(.start) and report the resulting state
/// -widget.probe stop      the same, then request(.stop) and report the resulting state
/// ```
///
/// Inert without the argument, exactly like `-alarm.probe` and `-ui.scrollBottom`. It
/// performs the command **through the same path a widget button press takes** —
/// `WidgetStore.request` + `drainCommands()` — so a green run means the button semantics
/// work, not that a shortcut around them does.
///
/// Read the log back with:
///
///     xcrun simctl get_app_container booted com.julimuli1997.SleepTracker data
///     cat <container>/Documents/widget-probe.log
///
/// `docs/widget.md` §6 records what the last run printed.
@MainActor
enum WidgetProbe {
    private static let logName = "widget-probe.log"

    static func runIfRequested(manager: SleepSessionManager) async {
        let mode = UserDefaults.standard.string(forKey: "widget.probe")?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let mode, !mode.isEmpty, mode != "no" else { return }
        guard mode == "yes" || mode == "true" || mode == "start" || mode == "stop" else {
            record("widget probe: unknown mode \"\(mode)\" — expected YES, start or stop")
            return
        }

        record("=== widget probe \(mode) ===")
        record("channel: \(WidgetStore.activeChannel.rawValue)")
        record("app group container: \(WidgetBridge.container?.path ?? "nil (entitlement not granted)")")
        record("state at launch: \(describe(manager))")

        roundTrip()
        exactlyOnce()

        switch mode {
        case "start":
            await press(.start, manager: manager)
            record("after start: \(describe(manager))")
        case "stop":
            // `stop` only means something while a night runs, and a relaunch always
            // starts idle — so start one through the same press path first. Two presses,
            // one log: the second one is the a.m. gesture.
            await press(.start, manager: manager)
            record("after the start press: \(describe(manager))")
            guard manager.isRecording else {
                record("start did not take — stop not attempted")
                break
            }
            await press(.stop, manager: manager)
            record("after the stop press: \(describe(manager))")
        default:
            break
        }

        // Put the store back the way the app sees it: the round-trip above wrote a
        // synthetic night, and a probe that leaves "recording since 2027" behind is a
        // tile that lies until the next state change. Re-deriving from the manager is
        // stronger than restoring a copy that was read before the night list loaded.
        WidgetSync.shared.republish()
        record("snapshot after the republish: \(describe(WidgetStore.load()))")
        record("final state: \(describe(manager))")
    }

    // MARK: - Steps

    /// App → widget direction: the bytes the extension will decode, written and read back
    /// through the channel, not through a local copy.
    private static func roundTrip() {
        let probe = WidgetSnapshot(
            phase: .recording,
            startedAt: Date(timeIntervalSince1970: 1_800_000_000),
            lastNightSeconds: 25_980,
            lastNightEndedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let saved = WidgetStore.save(probe)
        let back = WidgetStore.load()
        record("snapshot write: \(saved ? "ok" : "FAILED")")
        record("snapshot read back: \(describe(back))")
        record("snapshot identical: \(back == probe ? "yes" : "NO")")
    }

    /// Widget → app direction, without touching the session state: a press must be
    /// performed exactly once, even if the app is relaunched before it drains.
    private static func exactlyOnce() {
        WidgetStore.request(.start)
        let pending = WidgetStore.hasPendingCommand()
        let first = WidgetStore.takePendingCommand()
        let second = WidgetStore.takePendingCommand()
        record("command pending after request: \(pending ? "yes" : "NO")")
        record("first take: \(first?.rawValue ?? "nil")")
        record("second take: \(second?.rawValue ?? "nil (correct: exactly once)")")
        record("pending after take: \(WidgetStore.hasPendingCommand() ? "STILL SET" : "cleared")")
    }

    /// One press, exactly as the widget performs it: write the command, then let the
    /// app's Darwin observer / activation drain do the rest. The probe never calls
    /// `startSession` itself — that would prove the probe can record, not the button.
    private static func press(_ command: WidgetCommand, manager: SleepSessionManager) async {
        record("pressing \(command.rawValue) the way a widget press does")
        WidgetStore.request(command)
        WidgetSync.shared.drainCommands()
        // `startSession()` is async and the drain fires it off; give the audio session a
        // moment to open before reporting, otherwise the log says "idle" about a night
        // that is in fact starting.
        try? await Task.sleep(nanoseconds: 2_000_000_000)
    }

    // MARK: - Reporting

    private static func describe(_ manager: SleepSessionManager) -> String {
        let phase: String
        switch manager.state {
        case .idle: phase = "idle"
        case .armed(let plan): phase = "armed until \(ISO8601DateFormatter().string(from: plan.start))"
        case .recording: phase = "recording"
        }
        let started = manager.currentSession.map { ISO8601DateFormatter().string(from: $0.startedAt) } ?? "—"
        return "\(phase), isRecording=\(manager.isRecording), startedAt=\(started), nights=\(manager.savedSessions.count)"
    }

    private static func describe(_ snapshot: WidgetSnapshot?) -> String {
        guard let snapshot else { return "nil (no snapshot)" }
        let started = snapshot.startedAt.map { ISO8601DateFormatter().string(from: $0) } ?? "—"
        let length = snapshot.lastNightSeconds.map { "\($0)s (\(WidgetSnapshot.durationLabel(seconds: $0)))" } ?? "—"
        return "phase=\(snapshot.phase.rawValue), startedAt=\(started), lastNight=\(length)"
    }

    private static var documentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Append-only, timestamped: a second run cannot erase the evidence of the first, and
    /// the file lives in Documents because `devicectl --console` never shows `Logger`.
    private static func record(_ line: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        Logger(subsystem: "com.julimuli1997.SleepTracker", category: "widget-probe")
            .notice("widget-probe: \(line, privacy: .public)")

        let url = documentsDirectory.appendingPathComponent(logName)
        guard let data = "\(stamp) \(line)\n".data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }
}
