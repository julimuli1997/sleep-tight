import CoreGraphics

/// The five slots both Home Screen faces draw into.
///
/// **One frame, two faces.** `idle`, `armed`, `recording` and the recovery states place the
/// *same* boxes at the same coordinates; a night starting swaps content inside boxes and
/// never moves geometry. This is the whole stability rule: a widget entry cannot animate, so
/// anything that changes size, position or inset between two entries reads as the tile being
/// torn down and rebuilt — which is exactly what the installed tile did on every start.
///
/// Framework-free on purpose (CoreGraphics only). The numbers have to be assertable without a
/// simulator (`scripts/verify-widget-frame.swift`), and the view must not be able to invent a
/// second set of them.
///
/// Numbers: the approved sheet in `t_5dccc0df` (`WIDGET-SPEC-restored-frame` §1), restated in
/// `docs/widget-frame.md`. Small is 158 × 158, medium 338 × 158; the boxes are computed from
/// the *actual* tile width so the 155 and 329 pt classes stay centred.
enum WidgetFrame {
    enum Family {
        case small
        case medium
    }

    /// The standard content margin. Nothing is ever drawn outside it horizontally.
    static let inset: CGFloat = 16
    /// Live height of both Home Screen families (158 − 2 × 16).
    static let contentHeight: CGFloat = 126
    /// Medium's text column starts where the installed idle tile's did.
    static let mediumColumn: CGFloat = 110
    /// The tap target of every control that is not the whole card.
    static let target: CGFloat = 44

    static let moonSmall = CGSize(width: 36, height: 34)
    static let moonMedium = CGSize(width: 74, height: 72)
    static let pillHeightSmall: CGFloat = 24
    static let pillHeightMedium: CGFloat = 28
    static let pillStartWidthSmall: CGFloat = 115
    static let pillStartWidthMedium: CGFloat = 132
    static let pillStopWidth: CGFloat = 104

    struct Box: Equatable {
        var x: CGFloat
        var y: CGFloat
        var width: CGFloat
        var height: CGFloat

        var maxX: CGFloat { x + width }
        var maxY: CGFloat { y + height }

        func contains(_ other: Box) -> Bool {
            other.x >= x && other.y >= y && other.maxX <= maxX && other.maxY <= maxY
        }

        func intersects(_ other: Box) -> Bool {
            x < other.maxX && other.x < maxX && y < other.maxY && other.y < maxY
        }
    }

    /// Fixed type sizes. They are part of the frame, not of a state: the value reads at one
    /// size from idle through recording, so a start cannot re-proportion the tile.
    struct TypeScale: Equatable {
        let status: CGFloat
        let value: CGFloat
        /// Recovery sentences ("Turn it on") sit in the value slot, smaller.
        let sentence: CGFloat
        /// A running night that cannot be timed (`startedAt` is missing): the word
        /// `Recording` in the value slot. Between `sentence` and `value` — see §2 of the
        /// sheet, which gives 20 pt small / 22 pt medium for exactly this case.
        let noStart: CGFloat
        let caption: CGFloat
        let pill: CGFloat
    }

    /// Which pill a state draws. The two widths are geometry; the paint belongs to the theme.
    enum PillRole {
        case start
        case stop
    }

    struct Layout: Equatable {
        let size: CGSize
        let moon: Box
        let status: Box
        let value: Box
        let action: Box
        let pillStart: Box
        let pillStop: Box
        let caption: Box
        let open: Box
        let type: TypeScale

        var tile: Box { Box(x: 0, y: 0, width: size.width, height: size.height) }
        /// The value slot, centred; `Layout.scale` is the only thing that changes with it.
        func pill(_ role: PillRole) -> Box {
            switch role {
            case .start: pillStart
            case .stop: pillStop
            }
        }
    }

    static func layout(family: Family, size: CGSize) -> Layout {
        switch family {
        case .small: small(size: size)
        case .medium: medium(size: size)
        }
    }

    /// 158 × 158. One centred stack: 34 + 2 + 12 + 2 + 26 + 6 + 44 = 126 pt live height.
    private static func small(size: CGSize) -> Layout {
        let live = size.width - 2 * inset
        let moon = Box(x: (size.width - moonSmall.width) / 2, y: inset,
                       width: moonSmall.width, height: moonSmall.height)
        let status = Box(x: inset, y: 52, width: live, height: 12)
        let value = Box(x: inset, y: 66, width: live, height: 26)
        let action = Box(x: inset, y: 98, width: live, height: target)
        let pillY = action.y + 3
        return Layout(
            size: size,
            moon: moon,
            status: status,
            value: value,
            action: action,
            pillStart: Box(x: inset + (live - pillStartWidthSmall) / 2, y: pillY,
                           width: pillStartWidthSmall, height: pillHeightSmall),
            pillStop: Box(x: inset + (live - pillStopWidth) / 2, y: pillY,
                          width: pillStopWidth, height: pillHeightSmall),
            caption: Box(x: inset, y: action.y + 29, width: live, height: 12),
            open: Box(x: size.width - target, y: 1, width: target, height: target),
            type: TypeScale(status: 11, value: 26, sentence: 20, noStart: 20, caption: 11, pill: 12)
        )
    }

    /// 338 × 158. The installed idle geometry (moon at the leading edge, text column at
    /// x 110) with the action under the number instead of in a second right rail.
    ///
    /// The status row is 44 pt narrower than the value row on purpose: the open target sits
    /// at x 278…322 and the longest status (`Armed night didn't start`, 134.3 pt measured)
    /// must not run under it. The value row keeps the full 212 pt because its widest string
    /// (`7h 13m`, 125.9 pt measured) ends at x 236 — well clear of the target.
    private static func medium(size: CGSize) -> Layout {
        let live = size.width - mediumColumn - inset
        let moon = Box(x: inset, y: 42, width: moonMedium.width, height: moonMedium.height)
        let status = Box(x: mediumColumn, y: 32, width: live - target, height: 13)
        let value = Box(x: mediumColumn, y: 47, width: live, height: 45)
        let action = Box(x: mediumColumn, y: 96, width: pillStartWidthMedium, height: target)
        let pillY = action.y + 4
        return Layout(
            size: size,
            moon: moon,
            status: status,
            value: value,
            action: action,
            pillStart: Box(x: mediumColumn, y: pillY,
                           width: pillStartWidthMedium, height: pillHeightMedium),
            pillStop: Box(x: mediumColumn, y: pillY,
                          width: pillStopWidth, height: pillHeightMedium),
            caption: Box(x: action.maxX + 8, y: 112,
                         width: size.width - inset - (action.maxX + 8), height: 12),
            open: Box(x: size.width - inset - target, y: 16, width: target, height: target),
            type: TypeScale(status: 11, value: 38, sentence: 26, noStart: 22, caption: 12, pill: 13)
        )
    }
}
