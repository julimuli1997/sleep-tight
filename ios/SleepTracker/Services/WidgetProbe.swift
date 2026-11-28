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
/// -widget.probe start     the same, then call the ordinary in-app recorder
/// -widget.probe stop      the same, then test a stale and a matching stop command
/// -widget.probe bounded   run the bounded intent in the host (grant mic permission first)
/// ```
///
/// Inert without the argument, exactly like `-alarm.probe` and `-ui.scrollBottom`.
/// It exercises the capture paths and the stop mailbox locally, not
/// WidgetKit's delivery or whether iOS opens the app when a widget is tapped.
///
/// Read the log back with:
///
///     xcrun simctl get_app_container booted com.julimuli1997.SleepTracker data
///     cat <container>/Documents/widget-probe.log
///
/// `docs/widget.md` §6 records what the last run printed.
@MainActor
enum WidgetProbe {
    #if DEBUG
    private static let logName = "widget-probe.log"
    #endif

    static func runIfRequested(manager: SleepSessionManager) async {
        let mode = UserDefaults.standard.string(forKey: "widget.probe")?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let mode, !mode.isEmpty, mode != "no" else { return }
        guard ["yes", "true", "start", "stop", "bounded"].contains(mode) else {
            record("widget probe: unknown mode \"\(mode)\" — expected YES, start, stop or bounded")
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
            await manager.startSession()
            record("after start: \(describe(manager))")
        case "stop":
            await manager.startSession()
            record("after the start press: \(describe(manager))")
            guard manager.isRecording, let sessionID = manager.currentSession?.id else {
                record("start did not take — stop not attempted")
                break
            }
            // A direct call to the in-app recorder doesn't wait for the Combine
            // publication hop. Test the bridge after committing the real state.
            WidgetSync.shared.publish()
            let liveSnapshot = WidgetStore.load()
            record("active snapshot matches recorder: \(liveSnapshot?.phase == .recording && liveSnapshot?.sessionID == sessionID && liveSnapshot?.startedAt != nil ? "yes" : "NO")")
            await manager.startSession()
            record("repeat start preserved session: \(manager.currentSession?.id == sessionID ? "yes" : "NO")")
            WidgetStore.request(.stopSession(UUID()))
            WidgetSync.shared.drainCommands()
            record("after stale stop: \(describe(manager))")
            WidgetStore.request(.stopSession(sessionID))
            // Let Darwin deliver the matching stop; do not drain it explicitly.
            try? await Task.sleep(for: .seconds(2))
            record("after the stop press: \(describe(manager))")
        case "bounded":
            if #available(iOS 18, *) {
                do { _ = try await StartWidgetRecordingIntent(armedDeadline: manager.armedPlan?.start).perform() }
                catch { record("bounded start failed: \(error.localizedDescription)") }
                record("after bounded start: \(describe(manager)), deadline: \(String(describing: manager.recordingDeadline))")
                if let id = manager.currentSession?.id, manager.recordingDeadline != nil {
                    let live = WidgetStore.load()
                    record("bounded snapshot matches recorder: \(live?.sessionID == id && live?.recordingDeadline != nil ? "yes" : "NO")")
                    _ = try? await StopRecordingIntent(sessionID: id).perform()
                    record("after bounded stop: \(describe(manager))")
                }
            }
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
        record("first take is legacy start: \(first == .start ? "yes" : "NO")")
        record("second take is nil: \(second == nil ? "yes" : "NO")")
        record("pending after take: \(WidgetStore.hasPendingCommand() ? "STILL SET" : "cleared")")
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

    #if DEBUG
    private static var documentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    }

    /// Append-only, timestamped: a second run cannot erase the evidence of the first, and
    /// the file lives in Documents because `devicectl --console` never shows `Logger`.
    /// Diagnostic writes are debug-only: the probe must not add a log file to a release
    /// install.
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
    #else
    private static func record(_ line: String) {}
    #endif
}
