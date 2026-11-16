import Foundation

/// One analysis run, two requests, ninety seconds — and `Retry-After` as a floor.
///
/// These are the rules a real build broke: a nested failure made **three** paid requests, a
/// 429 with `Retry-After: 3` was retried after **1.0 s**, and one with `Retry-After: 3600`
/// was retried anyway. The network harness
/// (`scripts/verify-provider-resilience.py`) proves what leaves the phone; this one proves
/// the arithmetic underneath, including the date form of `Retry-After` and the case where a
/// wait does not fit in what is left of the deadline.
///
///     swiftc -parse-as-library -O -o /tmp/verify-request-budget \
///       scripts/verify-request-budget.swift \
///       ios/SleepTracker/Services/RequestBudget.swift && /tmp/verify-request-budget
@main
struct VerifyRequestBudget {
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
        // A clock the test moves by hand.
        final class Clock {
            var now: Date
            init(_ now: Date) { self.now = now }
        }
        let start = Date(timeIntervalSince1970: 1_760_000_000)
        let clock = Clock(start)
        func budget(_ requests: Int = 2, _ seconds: TimeInterval = 90) -> RequestBudget {
            RequestBudget(maximumRequests: requests, seconds: seconds, now: { clock.now })
        }

        // Two requests, then stop — the number the gate asserts.
        let two = budget()
        check("first request allowed", two.takeRequest() == .allowed)
        check("one request left", two.requestsRemaining == 1, "\(two.requestsRemaining)")
        check("second request allowed", two.takeRequest() == .allowed)
        check("third request refused", two.takeRequest() == .noRequestsLeft)
        check("still two used", two.requestsUsed == 2, "\(two.requestsUsed)")

        // The deadline wins over the request count, and does not need any request to expire.
        let short = budget(2, 90)
        clock.now = start.addingTimeInterval(91)
        check("past the deadline: refused", short.takeRequest() == .deadlinePassed)
        check("deadline leaves no time to wait", !short.canWait(1))
        clock.now = start

        // A `Retry-After` is a minimum wait: it fits or the run stops.
        let fitting = budget(2, 90)
        check("3 s fits in 90 s", fitting.canWait(3))
        check("89 s fits in 90 s", fitting.canWait(89))
        check("90 s does not fit", !fitting.canWait(90))
        check("an hour never fits", !fitting.canWait(3600))
        let spent = budget(1, 90)
        _ = spent.takeRequest()
        check("no requests left means no wait", !spent.canWait(0.5))

        // …and it is measured against what is *left*, not against the original deadline.
        let later = budget(2, 90)
        clock.now = start.addingTimeInterval(88)
        check("3 s no longer fits with 2 s left", !later.canWait(3))
        check("1 s still fits with 2 s left", later.canWait(1))
        clock.now = start

        // delay-seconds, including the fractional form some proxies send.
        check("Retry-After: 3", RetryAfter.parse("3") == 3)
        check("Retry-After: 0", RetryAfter.parse("0") == 0)
        check("Retry-After: 1.5", RetryAfter.parse("1.5") == 1.5)
        check("Retry-After with spaces", RetryAfter.parse("  7 ") == 7)
        check("Retry-After: garbage is not a wait", RetryAfter.parse("soon") == nil)
        check("missing Retry-After is not a wait", RetryAfter.parse(nil) == nil)
        check("empty Retry-After is not a wait", RetryAfter.parse("") == nil)

        // HTTP-date, the form nobody remembers. 120 s after the injected now.
        let later60 = start.addingTimeInterval(120)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        let header = formatter.string(from: later60)
        let parsedDate = RetryAfter.parse(header, now: start)
        let dateValue = parsedDate ?? -1
        let dateIsRight = dateValue > 119 && dateValue < 121
        let shown = String(format: "%.0f", dateValue)
        check("HTTP-date form parses to the remaining seconds", dateIsRight, "\(header) → \(shown)")

        // A date in the past means "now", never a negative sleep.
        let past = formatter.string(from: start.addingTimeInterval(-500))
        check("a past HTTP-date is zero, not negative", RetryAfter.parse(past, now: start) == 0)

        if failures == 0 {
            print("ALL PASS")
        } else {
            print("\(failures) FAILURE(S)")
            exit(1)
        }
    }
}
