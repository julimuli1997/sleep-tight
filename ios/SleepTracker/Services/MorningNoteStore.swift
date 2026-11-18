import Foundation

extension Notification.Name {
    static let insightsMorningNoteChanged = Notification.Name("insightsMorningNoteChanged")
}

/// The one-tap morning note — "felt rested" / "woke often".
///
/// It is stored locally next to the sessions and never sent anywhere. Its only
/// influence on the chart is humility: `restless` lowers a night's confidence, a
/// positive note never raises it. A self-report is not evidence about REM, so it must
/// not be allowed to make the estimate look better than the sensor made it.
enum MorningNoteStore {
    private static let key = "insights.morningNotes.v1"

    static func note(for sessionID: UUID) -> NightSelfReport? {
        guard let raw = all()[sessionID.uuidString] else { return nil }
        return NightSelfReport(rawValue: raw)
    }

    /// Passing `nil` clears the note (the user changed their mind).
    static func set(_ note: NightSelfReport?, for sessionID: UUID) {
        var notes = all()
        guard notes[sessionID.uuidString] != note?.rawValue else { return }
        notes[sessionID.uuidString] = note?.rawValue
        UserDefaults.standard.set(notes, forKey: key)
        NotificationCenter.default.post(name: .insightsMorningNoteChanged, object: sessionID)
    }

    static func delete(for sessionID: UUID) {
        set(nil, for: sessionID)
    }

    private static func all() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
    }
}
