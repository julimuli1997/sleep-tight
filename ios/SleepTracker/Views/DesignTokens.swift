import SwiftUI
import UIKit

/// The app's formal type scale.
///
/// This is the contract from `DESIGN_LANGUAGE.md` §3. Cases are named by job, not by
/// size. Each case carries the SF Pro size, weight, and tracking, and scales through
/// `UIFontMetrics` for a named Dynamic Type style. Use `font` for the scaled face and
/// `tracking` beside it:
///
/// ```swift
/// Text("Tonight")
///     .font(TypeScale.display.font)
///     .tracking(TypeScale.display.tracking)
/// ```
///
/// Nothing in this file paints colour. Surfaces and ink stay in `Theme` and
/// `ColorTokens`.
enum TypeScale: CaseIterable {
    /// The screen's one large statement. Tracks the `.largeTitle` Dynamic Type size.
    case display
    /// A hero number or a data title. Tracks the `.title1` Dynamic Type size.
    case dataTitle
    /// A card or section heading. Tracks the `.headline` Dynamic Type size.
    case section
    /// Reading text and labels. Tracks the `.body` Dynamic Type size.
    case body
    /// Metadata, timestamps, and secondary status. Tracks the `.caption1` Dynamic Type size.
    case caption

    /// The SF Pro size at the default Dynamic Type setting.
    var baseSize: CGFloat {
        switch self {
        case .display: return 34
        case .dataTitle: return 28
        case .section: return 17
        case .body: return 17
        case .caption: return 12
        }
    }

    /// The SF Pro line height at the default Dynamic Type setting.
    var lineHeight: CGFloat {
        switch self {
        case .display: return 41
        case .dataTitle: return 34
        case .section: return 22
        case .body: return 22
        case .caption: return 16
        }
    }

    /// The SF Pro weight. `section` is the only semibold face in the subset.
    var weight: Font.Weight {
        switch self {
        case .display, .dataTitle, .body, .caption: return .regular
        case .section: return .semibold
        }
    }

    /// The SF Pro tracking in points. Apply it with `.tracking(_:)`; `Font` cannot carry it.
    var tracking: CGFloat {
        switch self {
        case .display: return 0.4
        case .dataTitle: return 0.38
        case .section, .body: return -0.43
        case .caption: return 0
        }
    }

    /// The Dynamic Type style this case tracks.
    var textStyle: UIFont.TextStyle {
        switch self {
        case .display: return .largeTitle
        case .dataTitle: return .title1
        case .section: return .headline
        case .body: return .body
        case .caption: return .caption1
        }
    }

    /// The rounded system face at the current Dynamic Type size.
    var font: Font { font(tabularDigits: false) }

    /// The rounded system face, optionally with tabular figures.
    ///
    /// Use `tabularDigits: true` for every timer, duration, percentage, and score that
    /// changes in place. The size scales through `UIFontMetrics`; the design axis stays
    /// rounded, as the app has always used it.
    func font(tabularDigits: Bool) -> Font {
        let scaledSize = UIFontMetrics(forTextStyle: textStyle).scaledValue(for: baseSize)
        let face = Font.system(size: scaledSize, weight: weight, design: .rounded)
        return tabularDigits ? face.monospacedDigit() : face
    }
}

/// The 4 pt grid. Every padding, gap, and inset resolves to one of these six values.
enum Space {
    /// 4 pt — icon-to-label gap, tight stack.
    static let xs: CGFloat = 4
    /// 8 pt — inside a chip, between related rows.
    static let s: CGFloat = 8
    /// 12 pt — card inner gap, grid gutter.
    static let m: CGFloat = 12
    /// 16 pt — screen edge, section gap.
    static let l: CGFloat = 16
    /// 24 pt — card padding, major block gap.
    static let xl: CGFloat = 24
    /// 32 pt — empty-state breathing room, hero separation.
    static let xxl: CGFloat = 32
}

/// The five shipped corner radii. Values mirror `Theme`; `Theme` remains the paint API.
enum Radius {
    /// 7 pt — the armed badge only.
    static let badge: CGFloat = 7
    /// 12 pt — tiles, chips, small controls (`Theme.tileRadius`).
    static let small: CGFloat = 12
    /// 18 pt — rows, secondary buttons, sheet sections (`Theme.innerRadius`).
    static let medium: CGFloat = 18
    /// 19 pt — the active tab slot only.
    static let large: CGFloat = 19
    /// 24 pt — cards and the surfaces built from `card()` (`Theme.radius`).
    static let card: CGFloat = 24
}

/// Three object-separation levels. No colours: `Theme.shadow(_:)` stays the paint source.
enum Elevation: CaseIterable {
    /// A row, field, or inline block. No shadow.
    case flat
    /// A card: a distinct object on the background.
    case card
    /// The tab bar, now-playing bar, and modal chrome.
    case floating

    /// The shadow's blur radius, in points.
    var blur: CGFloat {
        switch self {
        case .flat: return 0
        case .card: return 20
        case .floating: return 24
        }
    }

    /// The light-mode blur. Only the floating bar steps down; the other levels match `blur`.
    var lightBlur: CGFloat {
        switch self {
        case .floating: return 18
        case .flat, .card: return blur
        }
    }

    /// The shadow's vertical offset, in points.
    var y: CGFloat {
        switch self {
        case .flat: return 0
        case .card: return 10
        case .floating: return 12
        }
    }

    /// The surface role this level names. Resolve the actual paint through `Theme`.
    var surfaceRole: SurfaceRole {
        switch self {
        case .flat: return .background
        case .card: return .card
        case .floating: return .floatingChrome
        }
    }

    enum SurfaceRole {
        case background
        case card
        case floatingChrome
    }
}
