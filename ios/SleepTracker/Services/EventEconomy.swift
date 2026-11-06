import Foundation

/// Keeps one night from turning into hundreds of events.
///
/// The gate decides *whether* a sound is loud enough. This decides whether that
/// sound is worth an event, which is a different question: a night with 248
/// events is not 248 findings, it is one restless night — and it costs 248
/// uploads, 248 clips and a backend that starts answering 429.
///
/// Deliberately framework-free so it can be compiled and tested without a
/// simulator (see the harness in the skill): the arithmetic is the whole point.
struct EventEconomy {
    /// A new event may not start until this long after the previous one ended.
    /// Without it, a burst of breathing separated by a few quiet seconds becomes
    /// a stream of events that says nothing.
    var minimumGap: TimeInterval = 120
    /// Hard ceiling per night. Recording and level metering continue after it is
    /// reached, so the night is still captured — it just stops producing events.
    /// 60 clips are ~5 MB and stay far below the backend's own cap (200).
    var maximumEvents: Int = 60
    /// Silence that closes an event. Longer values merge snoring into episodes
    /// instead of counting every breath.
    var silenceGap: TimeInterval = 25
    /// A real snore lasts 1–3 s and the metering samples every 0.5 s, so a "3 s"
    /// burst can measure 2.5 s. Anything above ~2 s silences real snores — the
    /// count is reduced by the gap and the cap, not by discarding sounds.
    var minimumDuration: TimeInterval = 2

    static let `default` = EventEconomy()

    enum Verdict: Equatable {
        case start
        /// Too soon after the last event; `remaining` seconds have to pass.
        case blockedByGap(remaining: TimeInterval)
        case blockedByCap
    }

    /// Whether a loud sample may open a new event.
    func verdict(now: Date, lastEventEnd: Date?, eventCount: Int) -> Verdict {
        if eventCount >= maximumEvents {
            return .blockedByCap
        }
        guard let lastEventEnd else {
            return .start
        }
        let elapsed = now.timeIntervalSince(lastEventEnd)
        guard elapsed < minimumGap else {
            return .start
        }
        return .blockedByGap(remaining: minimumGap - elapsed)
    }

    /// Whether a closed event is worth keeping.
    func keepsEvent(duration: TimeInterval) -> Bool {
        duration >= minimumDuration
    }
}
