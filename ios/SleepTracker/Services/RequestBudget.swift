import Foundation

/// How many HTTP requests one analysis run may make, and by when it must be done.
///
/// Three retry layers used to exist independently — a transport retry on 5xx/429, a bigger
/// token budget on truncation, and the validator's second attempt — and each one could add
/// a request without any of the others knowing. Measured on a real build, a nested failure
/// produced **three** paid requests for one tap. This type is the single place that counts:
/// every request takes a token, every retry level shares the same budget, and when the
/// tokens are gone the run stops with an error the user can act on.
///
/// Foundation-only and clock-injectable on purpose: the arithmetic is testable without a
/// network, and the tests are in `scripts/verify-request-budget.swift`.
final class RequestBudget {
    enum Verdict: Equatable {
        case allowed
        /// Every request this run may make has been made.
        case noRequestsLeft
        /// The run's deadline passed; a further request would only make the user wait longer.
        case deadlinePassed
    }

    let maximumRequests: Int
    let seconds: TimeInterval
    private let startedAt: Date
    private let now: () -> Date
    private(set) var requestsUsed = 0

    init(
        maximumRequests: Int = 2,
        seconds: TimeInterval = 90,
        now: @escaping () -> Date = Date.init
    ) {
        self.maximumRequests = max(1, maximumRequests)
        self.seconds = seconds
        self.now = now
        self.startedAt = now()
    }

    var requestsRemaining: Int { max(0, maximumRequests - requestsUsed) }
    var remainingSeconds: TimeInterval { max(0, seconds - now().timeIntervalSince(startedAt)) }

    /// Counts one HTTP request, or explains why there will not be one.
    func takeRequest() -> Verdict {
        if remainingSeconds <= 0 { return .deadlinePassed }
        guard requestsRemaining > 0 else { return .noRequestsLeft }
        requestsUsed += 1
        return .allowed
    }

    /// A `Retry-After` is a **minimum** wait, so the question is not "can we cap it" but
    /// "does it still fit". A provider that asks for an hour is answered with an error and
    /// no further request, not with a retry after ten seconds.
    func canWait(_ seconds: TimeInterval) -> Bool {
        seconds < remainingSeconds && requestsRemaining > 0
    }
}

/// `Retry-After` in both forms the spec allows: delay-seconds and an HTTP-date.
///
/// Lives next to the budget rather than in `ProviderClient` so it can be tested without a
/// response object — the date form is the one nobody remembers to implement.
enum RetryAfter {
    static func parse(_ raw: String?, now: Date = Date()) -> TimeInterval? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        // delay-seconds: "120", and tolerant of a fractional value some proxies send.
        if let seconds = TimeInterval(raw) {
            return max(0, seconds)
        }
        // HTTP-date, the three formats RFC 9110 requires parsers to accept.
        for format in ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEEE, dd-MMM-yy HH:mm:ss zzz", "EEE MMM d HH:mm:ss yyyy"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "GMT")
            formatter.dateFormat = format
            if let date = formatter.date(from: raw) {
                return max(0, date.timeIntervalSince(now))
            }
        }
        return nil
    }
}
