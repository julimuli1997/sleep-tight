import SwiftUI

/// Applies the one stored appearance to the whole app.
///
/// The value is applied **twice**, and both halves are load-bearing:
///
/// - `.preferredColorScheme` feeds the SwiftUI environment, which is what
///   `@Environment(\.colorScheme)` reads — `AppBackground`, `Theme.surface`, the phase
///   palette, `PillResolver`.
/// - `UIWindow.overrideUserInterfaceStyle` feeds the UIKit trait collection, which is what
///   `Theme.adaptive`'s dynamic `UIColor` reads (the tint, the mic-denied coral, the
///   chart's lantern) **and** what the chrome the system draws itself reads: a sheet's
///   grabber and background, an `UIAlertController`.
///
/// Neither half alone is enough. With `.preferredColorScheme` only, the pills flip while
/// the tint keeps the phone's appearance, a presented sheet paints the phone's background,
/// and — the iOS 17 regression — returning to `System` does not clear the override at all,
/// so the app stays in the last forced appearance until relaunch. `.system` therefore sets
/// `nil` and `.unspecified` explicitly; "leave it alone" is the bug.
///
/// This is the only application point. No sheet, navigation destination or alert gets its
/// own `.preferredColorScheme`: a second point is exactly how the two drift apart.
struct AppearanceScope: ViewModifier {
    @AppStorage(AppAppearance.storageKey) private var raw = AppAppearance.system.rawValue

    private var appearance: AppAppearance { AppAppearance.resolving(raw) }

    func body(content: Content) -> some View {
        content
            .preferredColorScheme(appearance.colorScheme)
            .background(WindowStyleSync(style: appearance.interfaceStyle.uiStyle))
    }
}

extension AppAppearance {
    /// `nil` for `.system`: SwiftUI's way of saying "follow the phone".
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// The one binding the picker and the app root share, so an unreadable stored value
    /// can only ever resolve in one place. `@AppStorage` keeps the raw `String`: it is
    /// legible in a defaults dump, and `-app.appearance dark` works as a launch argument —
    /// which is how the forced state is captured without tapping.
    static func binding(from raw: Binding<String>) -> Binding<AppAppearance> {
        Binding(get: { resolving(raw.wrappedValue) },
                set: { raw.wrappedValue = $0.rawValue })
    }
}

extension AppInterfaceStyle {
    var uiStyle: UIUserInterfaceStyle {
        switch self {
        case .unspecified: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// A paint-free view whose only job is to carry the style onto the window(s): on first
/// attach — during the first layout pass, i.e. before the first frame is presented, so a
/// launch into a forced appearance does not flash the phone's — on every change, and on
/// any window that attaches later.
private struct WindowStyleSync: UIViewRepresentable {
    let style: UIUserInterfaceStyle

    func makeUIView(context: Context) -> WindowProbe { WindowProbe(style: style) }

    func updateUIView(_ view: WindowProbe, context: Context) {
        view.style = style
        view.apply()
    }

    final class WindowProbe: UIView {
        var style: UIUserInterfaceStyle

        init(style: UIUserInterfaceStyle) {
            self.style = style
            super.init(frame: .zero)
            // Chrome, not content: no tap, no accessibility element, nothing painted.
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            isOpaque = false
            backgroundColor = .clear
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        /// Every window of every connected scene, so a second scene opened while a choice
        /// is forced opens in that choice.
        ///
        /// Only when the value differs: writing the same style again re-posts the trait
        /// change on every layout pass, which is a layout loop for no gain.
        func apply() {
            for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                for window in scene.windows where window.overrideUserInterfaceStyle != style {
                    window.overrideUserInterfaceStyle = style
                }
            }
        }
    }
}
