import Foundation
import SwiftUI
import UIKit

/// Where the page's last card and the pill bar actually are, in one log line.
///
/// `BarClearance` pins the *arithmetic* — 78 at rest, 86 at AX — but no unit test can
/// prove SwiftUI applied the inset. The only evidence for that is a global-frame
/// capture, and until now it lived in one agent's scratch build: a number nobody could
/// re-measure. This writes the pair to `Documents/page-end.log`, so the claim "the last
/// card clears the bar" can be asserted instead of remembered.
///
/// Inert unless `-ui.scrollBottom YES` is passed, exactly like `InsightsLayoutProbe`.
/// Pair it with `.defaultScrollAnchor(.bottom)` (see `InsightsView`), which renders the
/// true end of the page on first layout — `ScrollViewReader.scrollTo` does not move a
/// tall lazily-built stack, which is how an earlier probe silently measured the top.
///
/// `cardWidth` is the measured width of the page's content, and it is the field that
/// makes a run identifiable: `windowWidth` is the *device*, so a `-ui.width 320` run and
/// a full-width run both logged `windowWidth=375` — the log could not show which layout
/// the clearance belonged to. The pinned width narrows the layout, not the window, so
/// only the content's own width can tell the cases apart.
///
///     scripts/verify-page-end.py --app <signed build> --sim <udid>
enum PageEndProbe {
    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: "ui.scrollBottom")
    }

    private static var lastCardMaxY: CGFloat = -1
    private static var lastCardWidth: CGFloat = -1
    private static var barMinY: CGFloat = -1
    private static var barHeight: CGFloat = -1

    static func lastCard(maxY: CGFloat, width: CGFloat) {
        guard isEnabled else { return }
        lastCardMaxY = maxY
        lastCardWidth = width
        record()
    }

    static func bar(minY: CGFloat, height: CGFloat) {
        guard isEnabled else { return }
        barMinY = minY
        barHeight = height
        record()
    }

    /// Written once both frames exist. `clearance` is negative when the card is under the
    /// bar, which is the failure this exists to catch.
    private static func record() {
        guard isEnabled, lastCardMaxY > 0, barMinY > 0 else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.first?.windows.first
        let textSize = window?.traitCollection.preferredContentSizeCategory.rawValue ?? "?"
        let width = window?.bounds.width ?? 0
        let line = String(
            format: "%@ lastCardMaxY=%.1f barMinY=%.1f barHeight=%.1f clearance=%.1f windowWidth=%.0f cardWidth=%.0f textSize=%@\n",
            ISO8601DateFormatter().string(from: Date()),
            lastCardMaxY, barMinY, barHeight, barMinY - lastCardMaxY, width, lastCardWidth, textSize as NSString
        )
        guard let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = base.appendingPathComponent("page-end.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}

/// `.defaultScrollAnchor(.bottom)` behind the same flag, so a headless screenshot lands on
/// the real end of the page without scrolling.
struct PageEndAnchor: ViewModifier {
    func body(content: Content) -> some View {
        if PageEndProbe.isEnabled {
            content.defaultScrollAnchor(.bottom)
        } else {
            content
        }
    }
}
