import AlarmKit
import OSLog
import SwiftUI

private let alarmLog = Logger(subsystem: "com.julimuli1997.SleepTracker", category: "alarm")

/// Writes the probe's findings to Documents/alarm-probe.log.
///
/// `os_log` cannot be read back through `devicectl --console`, and "did the system
/// accept the alarm?" is the one question the SDK docs do not answer for a free
/// Apple ID profile. A file can be copied off the device; the log cannot.
enum AlarmProbeLog {
    private static let fileName = "alarm-probe.log"

    static var fileURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent(fileName)
    }

    static func write(_ message: String) {
        guard let url = fileURL else { return }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        let line = "\(formatter.string(from: Date())) \(message)\n"
        let data = Data(line.utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }
}

/// Metadata carried by the alarm. AlarmKit needs `Codable & Hashable & Sendable`;
/// the session id is enough to tell "our alarm" from anything else on the device.
@available(iOS 26.0, *)
struct SleepAlarmMetadata: AlarmMetadata {
    var sessionID: UUID
}

/// The in-app wake-up alarm, on top of AlarmKit.
///
/// Why AlarmKit and not a notification: a local notification is a banner the user
/// can miss while asleep, and it cannot stop a recording. An AlarmKit alarm is a
/// system alarm — it rings through silent mode and Focus, and its dismissal is
/// observable, which is what turns "I got up" into an early stop.
///
/// The window's hard stop stays the guarantee: if the alarm never rings, or the
/// phone refuses to schedule it, the night still ends at `bis`.
@MainActor
final class AlarmController {
    static let shared = AlarmController()

    /// Called when the system reports our alarm is gone while it should still be
    /// pending — i.e. the user dismissed it. The manager turns that into an early
    /// stop.
    var onDismiss: (@MainActor () -> Void)?

    private var alarmID: UUID?
    private var watchTask: Task<Void, Never>?
    private var didObserveAlarm = false
    private(set) var lastError: String?

    static var isSupported: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }

    // MARK: - Authorization

    /// Asks once and remembers. A denied alarm is not a failed night: the hard stop
    /// still closes the window, so this returns false and the caller continues.
    func requestAuthorizationIfNeeded() async -> Bool {
        guard #available(iOS 26.0, *) else { return false }
        let manager = AlarmManager.shared
        switch manager.authorizationState {
        case .authorized:
            return true
        case .denied:
            lastError = "Alarm authorization denied"
            alarmLog.error("alarm authorization denied")
            return false
        case .notDetermined:
            do {
                let state = try await manager.requestAuthorization()
                let granted = state == .authorized
                if !granted { lastError = "Alarm authorization came back as \(state)" }
                alarmLog.notice("alarm authorization answered granted=\(granted, privacy: .public)")
                return granted
            } catch {
                lastError = error.localizedDescription
                alarmLog.error("alarm authorization failed: \(error.localizedDescription, privacy: .public)")
                return false
            }
        @unknown default:
            return false
        }
    }

    // MARK: - Schedule / cancel

    /// Registers the wake-up alarm. Returns false when the alarm could not be
    /// scheduled; the night continues either way.
    @discardableResult
    func schedule(at date: Date, sessionID: UUID) async -> Bool {
        guard #available(iOS 26.0, *) else {
            lastError = "AlarmKit needs iOS 26 or newer"
            return false
        }
        guard await requestAuthorizationIfNeeded() else {
            ArmingTrace.write("alarm not scheduled: authorization refused (\(lastError ?? "unknown"))")
            return false
        }

        let id = UUID()
        let attributes = AlarmAttributes<SleepAlarmMetadata>(
            presentation: AlarmPresentation(
                alert: AlarmPresentation.Alert(
                    // The system prints the app name above the title, so repeating it
                    // here reads as "Sleep Tight / Sleep Tight".
                    title: "Time to get up",
                    stopButton: AlarmButton(
                        text: "Stop recording",
                        textColor: Theme.onGold,
                        systemImageName: "stop.fill"
                    )
                )
            ),
            metadata: SleepAlarmMetadata(sessionID: sessionID),
            tintColor: Theme.goldInk
        )
        let configuration = AlarmManager.AlarmConfiguration<SleepAlarmMetadata>.alarm(
            schedule: .fixed(date),
            attributes: attributes
        )
        do {
            _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
            alarmID = id
            didObserveAlarm = false
            lastError = nil
            alarmLog.notice("alarm scheduled for \(date, privacy: .public)")
            ArmingTrace.write("alarm scheduled at \(date) id=\(id.uuidString.prefix(8))")
            startWatching()
            return true
        } catch {
            lastError = error.localizedDescription
            alarmLog.error("alarm scheduling failed: \(error.localizedDescription, privacy: .public)")
            ArmingTrace.write("alarm scheduling FAILED: \(error.localizedDescription)")
            return false
        }
    }

    /// Removes the pending alarm. Called on every stop path — a manual stop at
    /// 06:10 must not leave an alarm that rings into an empty morning.
    func cancel() {
        watchTask?.cancel()
        watchTask = nil
        guard let alarmID else { return }
        self.alarmID = nil
        guard #available(iOS 26.0, *) else { return }
        do {
            try AlarmManager.shared.cancel(id: alarmID)
            alarmLog.notice("alarm cancelled")
        } catch {
            alarmLog.error("alarm cancel failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Probe (diagnostics, never part of the product path)

    /// `-alarm.cancel YES`: removes every pending alarm of this app on launch.
    ///
    /// The alarm lives in the system, not in this process — `cancel()` needs the id
    /// that only the scheduling run had. So a stray alarm (a test, or a force-quit
    /// while armed, or a reboot) would otherwise ring into a night nobody records and
    /// could not be taken back from outside the app.
    func cancelAllIfRequested() {
        guard UserDefaults.standard.bool(forKey: "alarm.cancel") else { return }
        guard #available(iOS 26.0, *) else { return }
        Task { [weak self] in
            do {
                let alarms = try AlarmManager.shared.alarms
                for alarm in alarms {
                    try AlarmManager.shared.cancel(id: alarm.id)
                }
                self?.alarmID = nil
                AlarmProbeLog.write("cancelled \(alarms.count) alarm(s)")
            } catch {
                AlarmProbeLog.write("cancel all failed: \(error.localizedDescription)")
            }
        }
    }

    /// `-alarm.probe YES`: schedules a real alarm a few seconds out and records what
    /// the system did. Answers the one question no document answers for a free Apple
    /// ID profile: is AlarmKit usable here at all?
    func runProbeIfRequested() {
        guard UserDefaults.standard.bool(forKey: "alarm.probe") else { return }
        Task { [weak self] in
            let note = AlarmProbeLog.write
            note("=== probe start supported=\(Self.isSupported)")
            guard #available(iOS 26.0, *) else {
                note("AlarmKit needs iOS 26 — device is older")
                return
            }
            note("authorizationState=\(String(describing: AlarmManager.shared.authorizationState))")
            let granted = await self?.requestAuthorizationIfNeeded() ?? false
            note("granted=\(granted) error=\(self?.lastError ?? "none")")
            guard granted else { note("=== probe end (no authorization)"); return }

            let when = Date().addingTimeInterval(30)
            let scheduled = await self?.schedule(at: when, sessionID: UUID()) ?? false
            note("scheduled=\(scheduled) at=\(when) error=\(self?.lastError ?? "none")")
            do {
                let alarms = try AlarmManager.shared.alarms
                note("alarms now: " + alarms.map { "\($0.id.uuidString.prefix(8)):\($0.state)" }.joined(separator: ", "))
            } catch {
                note("listing failed: \(error.localizedDescription)")
            }
            self?.onDismiss = {
                note("DISMISS observed by the update stream")
            }
            try? await Task.sleep(for: .seconds(45))
            do {
                let alarms = try AlarmManager.shared.alarms
                note("after 45 s: " + alarms.map { "\($0.id.uuidString.prefix(8)):\($0.state)" }.joined(separator: ", "))
            } catch {
                note("after 45 s listing failed: \(error.localizedDescription)")
            }
            note("=== probe end")
        }
    }

    // MARK: - Dismissal

    /// Watches the system's alarm list. Our alarm disappearing after it was seen in
    /// the list means it was dismissed (or fired and was stopped) — the night ends
    /// early, which is the whole point of owning the alarm.
    private func startWatching() {
        watchTask?.cancel()
        guard #available(iOS 26.0, *) else { return }
        watchTask = Task { [weak self] in
            for await alarms in AlarmManager.shared.alarmUpdates {
                guard let self, let alarmID = self.alarmID else { return }
                let mine = alarms.first { $0.id == alarmID }
                if let mine {
                    self.didObserveAlarm = true
                    alarmLog.notice("alarm state \(String(describing: mine.state), privacy: .public)")
                    ArmingTrace.write("alarm state \(mine.state)")
                    continue
                }
                // Absent before we ever saw it is just the first snapshot; absent
                // after we saw it means it was dismissed.
                if self.didObserveAlarm {
                    alarmLog.notice("alarm dismissed — ending the night")
                    ArmingTrace.write("alarm dismissed -> early stop")
                    self.alarmID = nil
                    self.onDismiss?()
                    return
                }
            }
        }
    }
}
