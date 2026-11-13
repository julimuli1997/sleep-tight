import Foundation

/// The event economy decides whether a loud sample becomes an event.
///
/// The gate answers "loud enough"; this answers "worth an event". The two were confused
/// once — a night produced 248 events because every breathing phase passed the gate — so
/// the rules below are the difference between "a restless night" and "248 findings", and
/// they are checked without a simulator.
///
///     swiftc -parse-as-library -O -o /tmp/verify-economy \
///       scripts/verify-event-economy.swift \
///       ios/SleepTracker/Services/EventEconomy.swift && /tmp/verify-economy
@main
struct VerifyEventEconomy {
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
        let economy = EventEconomy.default
        let anchor = Date(timeIntervalSince1970: 1_000_000)

        // Nothing recorded yet: the first loud sample opens an event.
        check("the first event may start",
              economy.verdict(now: anchor, lastEventEnd: nil, eventCount: 0) == .start)

        // Exactly the minimum gap later, a new event is allowed; a second earlier is not.
        check("a new event starts after the minimum gap",
              economy.verdict(now: anchor.addingTimeInterval(economy.minimumGap),
                              lastEventEnd: anchor, eventCount: 1) == .start)
        if case .blockedByGap(let remaining) = economy.verdict(
            now: anchor.addingTimeInterval(30), lastEventEnd: anchor, eventCount: 1
        ) {
            check("a burst 30 s after the last event is blocked", remaining == 90, "remaining \(remaining)")
        } else {
            check("a burst 30 s after the last event is blocked", false, "verdict was not blockedByGap")
        }

        // The cap is a hard ceiling and wins over the gap.
        check("the cap blocks even when the gap is long over",
              economy.verdict(now: anchor.addingTimeInterval(99_999),
                              lastEventEnd: anchor, eventCount: economy.maximumEvents) == .blockedByCap)
        check("one below the cap is still allowed",
              economy.verdict(now: anchor.addingTimeInterval(99_999),
                              lastEventEnd: anchor, eventCount: economy.maximumEvents - 1) == .start)

        // Duration: a real snore lasts 1-3 s and metering samples every 0.5 s, so a 2 s
        // event survives and a half-second rustle does not.
        check("a 2 s event is kept", economy.keepsEvent(duration: 2))
        check("a 3 s event is kept", economy.keepsEvent(duration: 3))
        check("a 1.5 s burst is dropped", !economy.keepsEvent(duration: 1.5))

        // The defaults are the documented ones; a silent change here changes every night.
        check("default cap is 60 events", economy.maximumEvents == 60, "cap \(economy.maximumEvents)")
        check("default gap is 120 s", economy.minimumGap == 120, "gap \(economy.minimumGap)")
        check("default silence gap is 25 s", economy.silenceGap == 25, "silence \(economy.silenceGap)")

        print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
        if failures > 0 { exit(1) }
    }
}
