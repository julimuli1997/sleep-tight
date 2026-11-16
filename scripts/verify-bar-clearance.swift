import CoreGraphics

/// The room the pill bar needs, pinned as arithmetic.
///
/// The failure this guards is silent and size-specific: the last card sits behind the bar,
/// at one text size, on one device. The literal `64` that used to live in `ContentView`
/// was 14 pt short of a 54-pt bar — which is exactly the clipped line that showed up in
/// the xS and AX5 captures — and any future change to the bar's slot height makes a
/// hard-coded number wrong again without a sound.
///
/// This does **not** prove SwiftUI applied the inset; only a geometry capture can. It
/// proves the number, so a capture that disagrees with it is a layout bug rather than an
/// arithmetic one.
///
///     swiftc -parse-as-library -O -o /tmp/verify-bar-clearance \
///       scripts/verify-bar-clearance.swift ios/SleepTracker/Views/Theme.swift && …
@main
struct VerifyBarClearance {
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
        // The two numbers every capture was taken against.
        let rest = BarClearance.inset(capsule: 54, isArmed: false, isAccessibility: false)
        check("rest, unarmed, default text = 78", rest == 78, "got \(rest)")

        let restAX = BarClearance.inset(capsule: 54, isArmed: false, isAccessibility: true)
        check("rest, unarmed, AX = 86", restAX == 86, "got \(restAX)")

        // The old literal, asserted as wrong — so nobody restores it.
        check("the old literal 64 is too small at rest", rest > 64, "\(rest)")

        // The star adds clearance above the capsule, so an armed night needs more room.
        let armed = BarClearance.inset(capsule: 54, isArmed: true, isAccessibility: false)
        check("armed adds 8 pt", armed == rest + 8, "got \(armed)")

        // A `PreferenceKey` reports 0 before the first layout. The floor is what keeps the
        // inset from animating up from nothing on every launch.
        let unmeasured = BarClearance.inset(capsule: 0, isArmed: false, isAccessibility: false)
        check("unmeasured capsule floors at the resting height", unmeasured == rest, "got \(unmeasured)")
        check("unmeasured is not zero", unmeasured > 0)

        // If the bar's labels ever scale (the 9.5 pt literals in `MoonPillBar`), the
        // measured capsule grows and the inset has to follow it — that is the case that
        // made a fixed 84 wrong while it was right.
        let taller = BarClearance.inset(capsule: 62, isArmed: false, isAccessibility: true)
        check("a taller bar grows the inset", taller == 62 + 8 + 24, "got \(taller)")
        check("a taller bar beats the old 68 + 16 fallback", taller > 84, "got \(taller)")

        // Monotonic in the thing it is derived from, so no input can shrink clearance.
        var previous: CGFloat = -1
        for capsule in stride(from: 0.0, through: 120.0, by: 7.0) {
            let value = BarClearance.inset(capsule: capsule, isArmed: false, isAccessibility: false)
            if value < previous {
                check("inset is monotonic in the capsule height", false, "\(capsule) → \(value)")
            }
            previous = value
        }
        check("inset is monotonic in the capsule height", true)

        // Accessibility text never gets less room than default text.
        for capsule in stride(from: 0.0, through: 120.0, by: 11.0) {
            let plain = BarClearance.inset(capsule: capsule, isArmed: false, isAccessibility: false)
            let ax = BarClearance.inset(capsule: capsule, isArmed: false, isAccessibility: true)
            if ax <= plain {
                check("AX clearance exceeds default clearance", false, "\(capsule): \(ax) vs \(plain)")
            }
        }
        check("AX clearance exceeds default clearance", true)

        if failures == 0 {
            print("ALL PASS")
        } else {
            print("\(failures) FAILURE(S)")
            exit(1)
        }
    }
}
