import Foundation
import OSLog
import UserNotifications

private let log = Logger(subsystem: "com.julimuli1997.SleepTracker", category: "arming")

/// The safety net for an armed night: if capture never started, say so.
///
/// A silent miss is the worst outcome of this feature — the user goes to sleep
/// believing the phone is listening. The notification fires only once, after the
/// deadline, and is cancelled the moment capture actually begins.
@MainActor
final class ArmSafetyNet {
    static let shared = ArmSafetyNet()

    private static let identifier = "arming.safetyNet"
    private let center = UNUserNotificationCenter.current()

    /// Asked on the first arm, never at launch: a permission prompt in context is
    /// one people understand, a prompt during onboarding is one they deny.
    func requestAuthorizationIfNeeded() async {
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .notDetermined else { return }
        do {
            _ = try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            log.error("notification authorization failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func schedule(deadline: Date, fireAt: Date, startLabel: String) {
        let content = UNMutableNotificationContent()
        content.title = "Sleep Tight didn't start recording"
        content.body = "The \(startLabel) night is armed but capture never began. Open the app to start it manually."
        content.sound = .default
        // Time-sensitive breaks through Focus: a missed night is exactly the kind
        // of message that should.
        content.interruptionLevel = .timeSensitive

        let interval = max(fireAt.timeIntervalSinceNow, 1)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        let request = UNNotificationRequest(identifier: Self.identifier, content: content, trigger: trigger)

        center.add(request) { error in
            if let error {
                log.error("scheduling the safety net failed: \(error.localizedDescription, privacy: .public)")
            } else {
                log.notice("safety net set for \(fireAt, privacy: .public)")
            }
        }
    }

    /// Called as soon as capture starts — a night that started needs no warning.
    func cancel() {
        center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
        center.removeDeliveredNotifications(withIdentifiers: [Self.identifier])
    }
}
