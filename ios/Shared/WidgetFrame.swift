import CoreGraphics

/// The slots both Home Screen faces draw into: small's five, medium's eight.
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
    /// Medium's text column and the gutter the new emblem leaves for it.
    static let mediumTextColumn: CGFloat = 108
    static let mediumGutter: CGFloat = 20
    static let mediumStatWidth: CGFloat = 72
    static let mediumActionWidth: CGFloat = 124
    /// The tap target of every control that is not the whole card.
    static let target: CGFloat = 44

    static let moonSmall = CGSize(width: 36, height: 34)
    static let mediumEmblem = CGSize(width: 72, height: 72)
    static let mediumRingDiameter: CGFloat = 66
    /// The ring's stroke is geometry: the view may widen it for Increase Contrast but it
    /// may not pick a second base width.
    static let mediumRingWidth: CGFloat = 5
    static let mediumRingWidthIncreased: CGFloat = 7
    /// The crescent inside the medium ring; 30 pt so the 66 pt ring keeps its air.
    static let moonEmblem = CGSize(width: 30, height: 30)
    static let pillHeightSmall: CGFloat = 24
    static let pillHeightMedium: CGFloat = 30
    static let pillStartWidthSmall: CGFloat = 115
    static let pillStartWidthMedium: CGFloat = 124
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

    /// Fixed type sizes. They are part of the frame, not of a state. Small's value reads at
    /// one size from idle through recording; medium's live timer has its own 32 pt size so
    /// the 14-hour form fits the hero, and a start still cannot pick a size per snapshot.
    struct TypeScale: Equatable {
        let status: CGFloat
        let value: CGFloat
        /// A running night's live timer. Medium uses 32 pt because a 14-hour night draws
        /// eight characters (`13:59:59`), not the seven of the 8-hour cap; the readout
        /// scales to the 0.85 floor rather than clipping. Small keeps 26.
        let timer: CGFloat
        /// Recovery sentences ("Turn it on") sit in the value slot, smaller.
        let sentence: CGFloat
        /// A running night that cannot be timed (`startedAt` is missing): the word
        /// `Recording` in the value slot. Between `sentence` and `value` — see §2 of the
        /// sheet, which gives 20 pt small / 22 pt medium for exactly this case.
        let noStart: CGFloat
        /// The medium meta line and the caption under the stat.
        let meta: CGFloat
        let pill: CGFloat
        /// The medium trailing stat: score (26), a compact duration (20), its label (11).
        let stat: CGFloat
        let statCompact: CGFloat
        let statLabel: CGFloat
        let caption: CGFloat
    }

    /// Which pill a state draws. The two widths are geometry; the paint belongs to the theme.
    enum PillRole {
        case start
        case stop
    }

    struct Layout: Equatable {
        let size: CGSize
        /// Small's crescent. On medium this is the emblem box, kept for the shared slot.
        let moon: Box
        /// Small's status row. On medium this is the header box.
        let status: Box
        let value: Box
        let action: Box
        let pillStart: Box
        let pillStop: Box
        let caption: Box
        let open: Box
        /// Medium's additional slots. On small they alias existing boxes and are unused.
        let header: Box
        let emblem: Box
        let meta: Box
        /// The trailing rail's top block (score / verdict).
        let stat: Box
        /// The trailing rail's lower block (duration only). On small this aliases `stat`
        /// and is unused.
        let statLower: Box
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
            header: status,
            emblem: moon,
            meta: Box(x: inset, y: action.y + 29, width: live, height: 12),
            stat: Box(x: size.width - target, y: 1, width: target, height: target),
            statLower: Box(x: size.width - target, y: 1, width: target, height: target),
            type: TypeScale(status: 11, value: 26, timer: 26, sentence: 20, noStart: 20, meta: 11,
                            pill: 12, stat: 26, statCompact: 20, statLabel: 11, caption: 11)
        )
    }

    /// 338 × 158. A ringed emblem at the leading edge, a hero column beside it, and a
    /// trailing stat rail. Every trailing x comes from the actual tile width, so 329 and
    /// 345 keep the same gutters: `stat.x = width − 16 − 72`, `open.x = width − 60`.
    ///
    /// The 124 pt action row ends at x 232; the open target starts at 269 on a 329 pt tile,
    /// so the two controls keep 37 pt of clear air at the narrowest class. No separator is
    /// drawn anywhere: the gutters are the structure.
    private static func medium(size: CGSize) -> Layout {
        let statX = size.width - inset - mediumStatWidth
        let header = Box(x: inset, y: inset, width: statX - 20, height: 14)
        let emblem = Box(x: inset, y: inset + 18, width: mediumEmblem.width, height: mediumEmblem.height)
        let value = Box(x: mediumTextColumn, y: 32, width: statX - 112, height: 50)
        let meta = Box(x: mediumTextColumn, y: 84, width: statX - 112, height: 13)
        let stat = Box(x: statX, y: inset, width: mediumStatWidth, height: 62)
        let statLower = Box(x: statX, y: 84, width: mediumStatWidth, height: 50)
        let action = Box(x: mediumTextColumn, y: 98, width: mediumActionWidth, height: target)
        let pillY = action.y + 7
        return Layout(
            size: size,
            moon: emblem,
            status: header,
            value: value,
            action: action,
            pillStart: Box(x: action.x, y: pillY,
                           width: pillStartWidthMedium, height: pillHeightMedium),
            pillStop: Box(x: action.x, y: pillY,
                          width: pillStopWidth, height: pillHeightMedium),
            // Lower-left: the disabled-start reason, two 11 pt lines deep. The old caption
            // sat under the stat; that band is now the lower stat block.
            caption: Box(x: inset, y: 106, width: 72, height: 36),
            open: Box(x: size.width - 60, y: 98, width: target, height: target),
            header: header,
            emblem: emblem,
            meta: meta,
            stat: stat,
            statLower: statLower,
            type: TypeScale(status: 11, value: 38, timer: 32, sentence: 26, noStart: 22, meta: 11,
                            pill: 13, stat: 26, statCompact: 20, statLabel: 11, caption: 11)
        )
    }
}
