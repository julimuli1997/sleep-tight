import CoreGraphics

/// The room the pill bar needs at the bottom of a scrolling screen.
///
/// Lives outside `Theme.swift` on purpose: `Theme` builds SwiftUI views and touches UIKit,
/// so nothing that imports it can be compiled by the `swiftc` harnesses. This file is pure
/// arithmetic, which is what makes the number testable — and the number needs a test, because
/// this failure is silent: the last card sits behind the bar, it only shows at one text size,
/// and a literal has already been wrong twice. `64` was 14 pt short of a 54-pt bar (the
/// clipped line in the xS and AX5 captures), and the bar grows the moment its labels scale.
///
/// `scripts/verify-bar-clearance.swift` pins the arithmetic. The geometry itself is still a
/// capture — a global-frame probe in the simulator — because no unit test can prove SwiftUI
/// applied the inset.
enum BarClearance {
    /// Floor for a `PreferenceKey` that has not reported yet: the bar is never shorter than
    /// one 44 pt slot plus 5 pt of padding on each side, and an inset that starts at 0 and
    /// jumps to 78 is a visible hop on every launch.
    static let capsuleFloor: CGFloat = 54
    /// The bar's own `.padding(.bottom, 8)`.
    static let barPadding: CGFloat = 8
    /// The armed star: 22 pt tall, offset to y −6, so it adds 8 pt of clearance.
    static let armedBadge: CGFloat = 8
    /// Optical clearance, larger when the text is.
    static let clearanceDefault: CGFloat = 16
    static let clearanceAccessibility: CGFloat = 24

    static func inset(capsule: CGFloat, isArmed: Bool, isAccessibility: Bool) -> CGFloat {
        max(capsule, capsuleFloor)
            + barPadding
            + (isArmed ? armedBadge : 0)
            + (isAccessibility ? clearanceAccessibility : clearanceDefault)
    }
}
