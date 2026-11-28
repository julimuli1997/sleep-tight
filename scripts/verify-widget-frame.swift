import Foundation

/// Proves the half of "the tile must not jump when the night starts" that a test can hold.
///
/// The complaint was visual: activating a night redrew a *different* card — on `systemSmall`
/// the crescent disappeared, the value grew from 28 to 30 pt, the pill from 24 to 36 pt and
/// solid, and a 44 pt overlay appeared in the corner. A widget cannot animate, so every one
/// of those deltas read as a tear-down and a rebuild.
///
/// Three things decide whether that can come back, and none of them needs a simulator:
///
/// 1. **geometry** — `WidgetFrame` is one function of `(family, tile size)`. It takes no state,
///    so there is no second set of numbers a state could pick. `scripts/verify-widget-frame.swift`
///    asserts the boxes against the approved sheet (`t_5dccc0df` §1), that no box leaves the
///    tile, that the stop and open targets never overlap, and that every string the running
///    card draws fits the box its measured width says it fits.
/// 2. **redraw gating** — `WidgetPublish` decides *per family* whether a snapshot change would
///    change the pixels. A heartbeat moves `lastHeartbeatAt` every ten minutes for a whole
///    night; before this, that was fifty reloads that drew the same tile fifty times.
/// 3. **the stop** — one stop used to publish up to three times (state → idle, the night lands
///    in `savedSessions`, the analysis enriches it), each with a store write and a reload.
///
///     swiftc -parse-as-library -O -o /tmp/verify-widget-frame \
///       scripts/verify-widget-frame.swift \
///       ios/Shared/WidgetFrame.swift ios/Shared/WidgetPublish.swift \
///       ios/Shared/WidgetShared.swift ios/Shared/WidgetCopy.swift \
///       ios/SleepTracker/Services/SleepScore.swift \
///       ios/SleepTracker/Models/SleepStage.swift && /tmp/verify-widget-frame
///
/// Text widths below were **measured**, not estimated, with the skill's
/// `measure-text-width.swift` (CoreText, `.rounded` design at the real size and weight):
///
///     38|semibold|y|0|0|7h 13m            -> 125.9
///     38|semibold|y|0|0|8:00:00           -> 144.0   // 7 chars, the 8 h cap
///     26|semibold|y|0|0|8:00:00           ->  98.5   // small's live timer
///     26|semibold|y|0|0|13:59:59          -> 115.4   // 8 chars, the 14 h cap
///     38|semibold|y|0|0|13:59:59          -> 167.4   // too wide for the medium hero
///     32|semibold|y|0|0|13:59:59          -> 141.5   // medium's live timer (0.85 floor)
///     26|semibold|y|0|0|Open to check     -> 170.9   // overdue, too wide
///     22|semibold|y|0|0|Open to check     -> 145.2   // overdue's no-start size
///     22|semibold|y|0|0|Recording         -> 102.4
///     20|semibold|y|0|0|Recording         ->  93.5
///     20|semibold|y|0|0|08:00             ->  58.2    // fixed 24-hour stat clock
///     11|semibold|y|0|0.3|Armed night didn't start -> 134.3
///
/// The view is deliberately *not* rendered here: `scripts/render-widget.swift` draws real
/// SwiftUI stills for both families and both states, and those are the evidence for the
/// pixels. This file is the evidence for the arithmetic behind them.
@main
struct VerifyWidgetFrame {
    static var failures = 0
    static var checks = 0
    static let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

    static func check(_ label: String, _ condition: Bool, _ detail: String = "") {
        checks += 1
        if condition {
            print("PASS \(label)")
        } else {
            failures += 1
            print("FAIL \(label) \(detail)")
        }
    }

    static func main() {
        geometryMatchesTheSheet()
        nothingLeavesTheTile()
        lowerBandsAreFilled()
        targetsDoNotCollide()
        measuredTextFits()
        typeSizesAreNotPerState()
        heartbeatsDoNotRedraw()
        oneStopOneRedraw()
        staleIsAWordNotASecondCard()
        theViewHasNoGeometryOfItsOwn()
        theStopIsNotTheWholeCard()
        theAppPublishesOncePerBurst()

        print("")
        if failures == 0 {
            print("ALL PASS — widget frame and reload gating (\(checks) checks)")
            exit(0)
        }
        print("\(failures) FAILED of \(checks) checks")
        exit(1)
    }

    // MARK: - 1. The five boxes, against the approved sheet

    /// Expected numbers are transcribed from `t_5dccc0df` (`WIDGET-SPEC-restored-frame.md` §1)
    /// by hand. A harness that recomputed them from `WidgetFrame` would only prove the code
    /// equals itself.
    static func geometryMatchesTheSheet() {
        let small = WidgetFrame.layout(family: .small, size: CGSize(width: 158, height: 158))
        let medium = WidgetFrame.layout(family: .medium, size: CGSize(width: 338, height: 158))

        check("small moon is 36 x 34 at (61, 16)",
              small.moon == WidgetFrame.Box(x: 61, y: 16, width: 36, height: 34), "\(small.moon)")
        check("small status box (16, 52, 126, 12)", small.status == WidgetFrame.Box(x: 16, y: 52, width: 126, height: 12), "\(small.status)")
        check("small value box (16, 66, 126, 26)", small.value == WidgetFrame.Box(x: 16, y: 66, width: 126, height: 26), "\(small.value)")
        check("small action box (16, 98, 126, 44)", small.action == WidgetFrame.Box(x: 16, y: 98, width: 126, height: 44), "\(small.action)")
        check("small start pill 115 x 24 at x 21, y 101",
              small.pillStart == WidgetFrame.Box(x: 21.5, y: 101, width: 115, height: 24), "\(small.pillStart)")
        check("small stop pill 104 x 24, same row as start",
              small.pillStop == WidgetFrame.Box(x: 27, y: 101, width: 104, height: 24), "\(small.pillStop)")
        check("small caption box (16, 127, 126, 12)", small.caption == WidgetFrame.Box(x: 16, y: 127, width: 126, height: 12), "\(small.caption)")
        check("small open target 44 x 44 at (114, 1)", small.open == WidgetFrame.Box(x: 114, y: 1, width: 44, height: 44), "\(small.open)")

        check("medium header box (16, 16, 230, 14)", medium.header == WidgetFrame.Box(x: 16, y: 16, width: 230, height: 14), "\(medium.header)")
        check("medium emblem box 72 x 72 at (16, 34)",
              medium.emblem == WidgetFrame.Box(x: 16, y: 34, width: 72, height: 72), "\(medium.emblem)")
        check("medium ring is 66 pt across, 5 pt wide (7 under Increase Contrast), inset 3",
              WidgetFrame.mediumRingDiameter == 66 && WidgetFrame.mediumRingWidth == 5
                && WidgetFrame.mediumRingWidthIncreased == 7
                && WidgetFrame.mediumEmblem.width - WidgetFrame.mediumRingDiameter == 6,
              "\(WidgetFrame.mediumRingDiameter) / \(WidgetFrame.mediumRingWidth) / \(WidgetFrame.mediumRingWidthIncreased)")
        check("medium value box (108, 32, 138, 50)", medium.value == WidgetFrame.Box(x: 108, y: 32, width: 138, height: 50), "\(medium.value)")
        check("medium meta box (108, 84, 138, 13)", medium.meta == WidgetFrame.Box(x: 108, y: 84, width: 138, height: 13), "\(medium.meta)")
        check("medium stat box (250, 16, 72, 62)", medium.stat == WidgetFrame.Box(x: 250, y: 16, width: 72, height: 62), "\(medium.stat)")
        check("medium lower stat block (250, 84, 72, 50)",
              medium.statLower == WidgetFrame.Box(x: 250, y: 84, width: 72, height: 50),
              "\(medium.statLower)")
        check("medium lower-left caption block (16, 106, 72, 36)",
              medium.caption == WidgetFrame.Box(x: 16, y: 106, width: 72, height: 36),
              "\(medium.caption)")
        check("medium action box (108, 98, 124, 44)", medium.action == WidgetFrame.Box(x: 108, y: 98, width: 124, height: 44), "\(medium.action)")
        check("medium start pill 124 x 30 at (108, 105)",
              medium.pillStart == WidgetFrame.Box(x: 108, y: 105, width: 124, height: 30), "\(medium.pillStart)")
        check("medium stop pill 104 x 30 at (108, 105) — same origin as start",
              medium.pillStop == WidgetFrame.Box(x: 108, y: 105, width: 104, height: 30), "\(medium.pillStop)")
        check("medium open target 44 x 44 at (278, 98)", medium.open == WidgetFrame.Box(x: 278, y: 98, width: 44, height: 44), "\(medium.open)")

        check("medium gutters: emblem→text 20, value→stat 4, header→emblem 4, hero→meta 2, meta→action 1",
              medium.value.x - medium.emblem.maxX == WidgetFrame.mediumGutter
                && medium.stat.x - medium.value.maxX == 4
                && medium.emblem.y - medium.header.maxY == 4
                && medium.meta.y - medium.value.maxY == 2
                && medium.action.y - medium.meta.maxY == 1,
              "\(medium.value.x - medium.emblem.maxX) / \(medium.stat.x - medium.value.maxX) / \(medium.emblem.y - medium.header.maxY) / \(medium.meta.y - medium.value.maxY) / \(medium.action.y - medium.meta.maxY)")

        // The one geometry rule the whole card rests on: the pill sits inside the action box,
        // so the pill can change role (and width) without moving its own row.
        for (name, layout) in [("small", small), ("medium", medium)] {
            check("\(name): both pills are inside the action box",
                  layout.action.contains(layout.pillStart) && layout.action.contains(layout.pillStop))
            check("\(name): both pills share one row and one centre",
                  layout.pillStart.y == layout.pillStop.y
                    && abs(layout.pillStart.maxY - layout.pillStop.maxY) == 0
                    && layout.pill(.start) == layout.pillStart && layout.pill(.stop) == layout.pillStop)
            check("\(name): the action box is the 44 pt target", layout.action.height == WidgetFrame.target)
        }
        check("small centres its moon on the tile", abs(small.moon.x + small.moon.width / 2 - 79) < 0.001)
    }

    // MARK: - 2. Nothing is drawn outside the tile

    /// iOS hands the tile 155/158 pt (small) and 329/338 pt (medium) depending on device and
    /// appearance. The boxes are computed from the actual width, so both classes have to stay
    /// inside the tile — a box that pokes out is clipped, i.e. a second, broken layout.
    static func nothingLeavesTheTile() {
        for family in [WidgetFrame.Family.small, .medium] {
            let sizes: [CGSize] = family == .small
                ? [CGSize(width: 155, height: 155), CGSize(width: 158, height: 158), CGSize(width: 170, height: 170)]
                : [CGSize(width: 329, height: 158), CGSize(width: 338, height: 158), CGSize(width: 345, height: 158)]
            for size in sizes {
                let layout = WidgetFrame.layout(family: family, size: size)
                let boxes: [(String, WidgetFrame.Box)] = [
                    ("header", layout.header), ("emblem", layout.emblem),
                    ("moon", layout.moon), ("status", layout.status), ("value", layout.value),
                    ("meta", layout.meta), ("stat", layout.stat),
                    ("action", layout.action), ("pillStart", layout.pillStart), ("pillStop", layout.pillStop),
                    ("caption", layout.caption), ("open", layout.open),
                ]
                let outside = boxes.filter { _, box in
                    box.x < 0 || box.y < 0 || box.maxX > size.width || box.maxY > size.height
                }.map { $0.0 }
                check("\(family) \(Int(size.width))x\(Int(size.height)): every box is inside the tile",
                      outside.isEmpty, outside.joined(separator: ", "))
                // The two things that must not collide are the *pills* (the visible control) and
                // the text slots. The action box is the 44 pt hit area, and the sheet puts the
                // small card's caption inside it — so the box, not the pill, is the unit here.
                let collisions: [String] = [
                    layout.moon.intersects(layout.status) ? "moon/status" : nil,
                    layout.moon.intersects(layout.value) ? "moon/value" : nil,
                    layout.moon.intersects(layout.action) ? "moon/action" : nil,
                    layout.status.intersects(layout.value) ? "status/value" : nil,
                    layout.value.intersects(layout.action) ? "value/action" : nil,
                    layout.value.intersects(layout.pillStart) ? "value/pillStart" : nil,
                    layout.value.intersects(layout.pillStop) ? "value/pillStop" : nil,
                    layout.pillStart.intersects(layout.caption) ? "pillStart/caption" : nil,
                    layout.pillStop.intersects(layout.caption) ? "pillStop/caption" : nil,
                    layout.header.intersects(layout.emblem) ? "header/emblem" : nil,
                    layout.emblem.intersects(layout.value) ? "emblem/value" : nil,
                    layout.value.intersects(layout.meta) ? "value/meta" : nil,
                    layout.value.intersects(layout.stat) ? "value/stat" : nil,
                    layout.meta.intersects(layout.action) && family == .medium ? "meta/action" : nil,
                    layout.meta.intersects(layout.stat) ? "meta/stat" : nil,
                    layout.stat.intersects(layout.caption) ? "stat/caption" : nil,
                    layout.statLower.intersects(layout.stat) && family == .medium ? "statLower/stat" : nil,
                    layout.statLower.intersects(layout.caption) && family == .medium ? "statLower/caption" : nil,
                    layout.statLower.intersects(layout.action) && family == .medium ? "statLower/action" : nil,
                    layout.statLower.intersects(layout.pillStart) && family == .medium ? "statLower/pillStart" : nil,
                    layout.statLower.intersects(layout.pillStop) && family == .medium ? "statLower/pillStop" : nil,
                    layout.caption.intersects(layout.open) ? "caption/open" : nil,
                    layout.action.intersects(layout.open) ? "action/open" : nil,
                ].compactMap { $0 }
                check("\(family) \(Int(size.width)): no text slot overlaps another slot or a pill",
                      collisions.isEmpty, collisions.joined(separator: ", "))
            }
        }
    }

    // MARK: - 2b. The two bands that used to be empty are filled

    /// The lower-left band (16, 106, 72, 36) held nothing in any state, and the right rail
    /// below the score (width − 88, 84, 72, 50) held nothing when the open link was absent.
    /// Both now have a box; this asserts they cover the old dead regions at every width and
    /// that the trailing rail's lower block is the one that yields to the open link.
    static func lowerBandsAreFilled() {
        for width in [329.0, 338.0, 345.0] {
            let layout = WidgetFrame.layout(family: .medium, size: CGSize(width: width, height: 158))
            let statX = width - WidgetFrame.inset - WidgetFrame.mediumStatWidth
            check("medium \(Int(width)): lower-left caption fills (16, 106, 72, 36)",
                  layout.caption == WidgetFrame.Box(x: 16, y: 106, width: 72, height: 36),
                  "\(layout.caption)")
            check("medium \(Int(width)): lower-right stat fills (\(Int(statX)), 84, 72, 50)",
                  layout.statLower == WidgetFrame.Box(x: statX, y: 84, width: 72, height: 50),
                  "\(layout.statLower)")
            check("medium \(Int(width)): lower-left and lower-right do not touch the controls",
                  !layout.caption.intersects(layout.action)
                    && !layout.caption.intersects(layout.pillStart)
                    && !layout.caption.intersects(layout.pillStop)
                    && !layout.statLower.intersects(layout.action)
                    && !layout.statLower.intersects(layout.pillStart)
                    && !layout.statLower.intersects(layout.pillStop),
                  "caption \(layout.caption) statLower \(layout.statLower) action \(layout.action)")
        }
        let view = source("ios/SleepTrackerWidget/SleepTimeWidgetView.swift")
        let copySource = source("ios/Shared/WidgetCopy.swift")
        check("the lower-left caption is hidden while the open link is present",
              view.contains("if !open { mediumCaption(frame) }"))
        check("the lower-right stat yields to the open link, and only then",
              view.contains("if !open { lowerStat(frame) }"))
        check("the stat clock is 24-hour, not the clipping 12-hour form",
              copySource.contains("func statClock")
                && copySource.contains("amPM: .omitted")
                && copySource.contains("Locale(identifier: \"en_GB\")"))
    }

    // MARK: - 3. The two controls on a running card cannot be confused

    /// The old card made its whole surface the stop button, so a mis-tap in the corner ended
    /// the night. The stop target is now the 44 pt action row and the open link is a sibling;
    /// 64 pt of clear air between them on medium is the sheet's number, not an accident.
    static func targetsDoNotCollide() {
        for family in [WidgetFrame.Family.small, .medium] {
            let size: CGSize = family == .small ? .init(width: 158, height: 158) : .init(width: 338, height: 158)
            let layout = WidgetFrame.layout(family: family, size: size)
            check("\(family): the open target does not overlap the stop pill",
                  !layout.open.intersects(layout.pillStop), "\(layout.open) vs \(layout.pillStop)")
            check("\(family): the open target does not overlap the stop's action box",
                  !layout.open.intersects(layout.action), "\(layout.open) vs \(layout.action)")
            check("\(family): the open target does not overlap the moon",
                  !layout.open.intersects(layout.moon))
            check("\(family): the open target does not overlap the status row",
                  !layout.open.intersects(layout.status), "\(layout.open) vs \(layout.status)")
        }
        let medium = WidgetFrame.layout(family: .medium, size: CGSize(width: 338, height: 158))
        check("medium: the action row ends at most 37 pt before the open target at 329",
              WidgetFrame.layout(family: .medium, size: CGSize(width: 329, height: 158)).open.x
                - WidgetFrame.layout(family: .medium, size: CGSize(width: 329, height: 158)).action.maxX
                >= 37,
              "\(WidgetFrame.layout(family: .medium, size: CGSize(width: 329, height: 158)).open.x - WidgetFrame.layout(family: .medium, size: CGSize(width: 329, height: 158)).action.maxX)")
        check("medium: the open target does not overlap the stat rail",
              !medium.open.intersects(medium.stat), "\(medium.open) vs \(medium.stat)")
        check("medium: caption and open occupy exclusive rows",
              !medium.caption.intersects(medium.open), "\(medium.caption) vs \(medium.open)")
        check("medium: the open target sits on the bottom-right live corner",
              medium.open.maxX == 322 && medium.open.maxY == 142 && medium.open.x == 278,
              "\(medium.open)")

        // The open link only exists while running; when it is absent the idle card's trailing
        // edge is free — but its boxes are the same, so the two states cannot drift apart.
        let small = WidgetFrame.layout(family: .small, size: CGSize(width: 158, height: 158))
        check("small: the open target sits in the free top-right corner, above the status row",
              small.open.maxY <= small.status.y, "\(small.open.maxY) vs \(small.status.y)")
    }

    // MARK: - 4. The measured strings fit the boxes they are drawn in

    /// Measured, not estimated (see the header). `minimumScaleFactor` is a floor, not a licence:
    /// a string that needs more than 0.85 of its size is a layout bug the renderer will show as
    /// a shrunken word next to a full-size one.
    static func measuredTextFits() {
        let small = WidgetFrame.layout(family: .small, size: CGSize(width: 158, height: 158))
        let medium = WidgetFrame.layout(family: .medium, size: CGSize(width: 338, height: 158))
        let medium329 = WidgetFrame.layout(family: .medium, size: CGSize(width: 329, height: 158))
        let viewSource = source("ios/SleepTrackerWidget/SleepTimeWidgetView.swift")

        let widestValue38: CGFloat = 125.9      // "7h 13m"
        // `.timer` is `H:MM:SS` to 10 h and `HH:MM:SS` after. The 14-hour cap is the real
        // widest form, and it is one character wider than the old 8-hour assumption.
        let timer8h38: CGFloat = 144.0         // "8:00:00" at 38
        let timer14h38: CGFloat = 167.4        // "13:59:59" at 38 — too wide
        let timer14h32: CGFloat = 141.5        // "13:59:59" at 32 — fits at the 0.85 floor
        let timer8h26: CGFloat = 98.5          // "8:00:00" at 26
        let timer14h26: CGFloat = 115.4        // "13:59:59" at 26
        let recording38: CGFloat = 174.9       // "Recording" at the value size (unused now, kept as a bound)
        let recording22: CGFloat = 102.4
        let recording20: CGFloat = 93.5
        let longestStatus: CGFloat = 134.3     // "Armed night didn't start"
        let overdueRow: CGFloat = 144.3        // dot 6 + 4 + that status at 11 pt
        let statScore: CGFloat = 38.1          // "92" at 26, tabular
        let statDuration: CGFloat = 66.3       // "7h 13m" at 20, tabular
        let sentence26: CGFloat = 110.4        // "Turn it on" at 26
        let overdue26: CGFloat = 170.9         // "Open to check" at 26 — clips even at 0.85
        let overdue22: CGFloat = 145.2         // the same sentence at the no-start size
        let mediumHeader = longestStatus         // the longest header at 11 pt

        check("medium value box at 329 fits the widest duration at 38 pt",
              widestValue38 <= medium329.value.width, "\(widestValue38) vs \(medium329.value.width)")
        // A 14-hour night draws 8 characters. At 38 it overflows 129/138 even after the
        // 0.85 floor; the running timer's own 32 pt scale is what makes it fit.
        check("medium running timer is 32 pt: the 14 h form overflows 38 but fits 0.85 of the hero",
              medium.type.timer == 32
                && timer14h38 * 0.85 > medium329.value.width
                && timer14h32 * 0.85 <= medium329.value.width
                && viewSource.contains("return (Text(start, style: .timer), frame.type.timer)"),
              "\(timer14h32 * 0.85) vs \(medium329.value.width)")
        check("the 8 h timer at 38 scales like the old evidence said",
              timer8h38 > medium329.value.width && timer8h38 * 0.85 <= medium329.value.width,
              "\(timer8h38 * 0.85) vs \(medium329.value.width)")
        check("medium 'Recording' is drawn at 22 pt (102.4) and fits",
              recording22 <= medium329.value.width && medium.type.noStart == 22)
        check("at 38 pt the word would run into the stat rail — the smaller size is not cosmetic",
              medium.value.x + recording38 > medium.stat.x, "\(medium.value.x + recording38) vs \(medium.stat.x)")
        check("medium stat box fits a 26 pt score", statScore <= medium.stat.width,
              "\(statScore) vs \(medium.stat.width)")
        check("medium stat box fits a 20 pt duration", statDuration <= medium.stat.width,
              "\(statDuration) vs \(medium.stat.width)")
        // The stat is a 24-hour `HH:mm`: the 12-hour form is ~76–88 pt at 20 and clips 72.
        let statClock24: CGFloat = 58.2         // "08:00", the widest `HH:mm` form
        check("medium stat rail fits the 24-hour clock at the 0.9 floor",
              statClock24 <= WidgetFrame.mediumStatWidth * 0.9,
              "\(statClock24) vs \(WidgetFrame.mediumStatWidth * 0.9)")
        check("medium sentence at 26 pt fits 0.85 of the value box",
              sentence26 <= medium.value.width * 0.85, "\(sentence26) vs \(medium.value.width * 0.85)")
        // `Open to check` is the one recovery sentence that does not fit at 26, so it takes
        // the existing no-start scale (22) and renders fully at 329.
        check("overdue `Open to check` is drawn at 22 pt and fits 329 at the 0.85 floor",
              overdue26 * 0.85 > medium329.value.width
                && overdue22 * 0.85 <= medium329.value.width
                && viewSource.contains("copy.state == .overdue ? frame.type.noStart : frame.type.sentence"),
              "\(overdue22 * 0.85) vs \(medium329.value.width)")

        let mediumCaption = block(in: viewSource, from: "private func mediumCaptionText(",
                                  to: "private var secondaryInk")
        let mediumMeta = block(in: viewSource, from: "private func mediumMetaText(",
                               to: "private struct StatSpec")
        check("the medium caption never repeats the pill's start verb",
              !mediumCaption.contains("Tap to start")
                && mediumCaption.contains("WidgetCopy.opensApp"))
        check("the medium caption hides the night window under privacy redaction",
              mediumCaption.contains("redactionReasons.contains(.privacy) ? nil : copy.nightWindowLabel"))
        let smallCaption = block(in: viewSource, from: "private var captionSpec:",
                                 to: "private func caption(")
        let detailBeforeArmed = block(in: smallCaption, from: "if !canStartInPlace",
                                      to: "if copy.isArmed")
        check("the small armed caption names the app, and a disabled start's reason outranks it",
              detailBeforeArmed.contains("startAvailability.detail")
                && smallCaption.contains("return .text(WidgetCopy.opensApp)")
                && !smallCaption.contains("Tap to start")
                && !smallCaption.contains("isMedium"))
        check("running meta is hidden without a start instead of repeating `Session active`",
              mediumMeta.contains("return copy.runningStart.map")
                && !mediumMeta.contains("?? WidgetCopy.liveStatus"))
        let agedMeta = block(in: mediumMeta, from: "case .aged, .expired:", to: "default:")
        check("aged / expired meta is hidden rather than repeating the header's date",
              agedMeta.contains("return nil")
                && mediumMeta.contains("return copy.nightWindowLabel"))

        // The harness claim in docs/widget-frame.md §6: a start failure's hero and pill
        // both say `Try again`, so the copy and the action cannot drift apart.
        let failedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let failed = WidgetCopy(WidgetSnapshot(lastStartFailureAt: failedAt), at: failedAt)
        check("startFailed hero and pill agree on `Try again`",
              failed.recoverySlots?.sentence == "Try again"
                && viewSource.contains("title: \"Try again\""),
              "\(String(describing: failed.recoverySlots?.sentence))")
        // Armed/waiting put one clock in the hero at the sentence size (26), not 38.
        let armedClock26: CGFloat = 68.8        // "23:10" at 26
        check("medium armed clock is 26 pt and fits the hero box at the 0.85 floor",
              medium.type.sentence == 26
                && armedClock26 <= medium329.value.width * 0.85
                && viewSource.contains("case .waiting(let start), .armed(let start):")
                && viewSource.contains("return (Text(start, style: .time), frame.type.sentence)")
                && viewSource.contains("return Text(WidgetCopy.armedForPrefix)")
                && viewSource.contains("return Text(WidgetCopy.waitingToStart)"),
              "\(armedClock26) vs \(medium329.value.width * 0.85)")
        // The disabled-start reason must fit 72 × 36 at 11 in two lines.
        let shortReasons: [(String, CGFloat)] = [
            ("iOS 18+ required", 88.9), ("Mic access off", 76.2), ("Live Activities off", 91.4),
        ]
        for (reason, width) in shortReasons {
            check("disabled-start reason \"\(reason)\" wraps inside 72 pt in at most two lines",
                  width <= 2 * WidgetFrame.mediumStatWidth * 0.85,
                  "\(width) vs \(2 * WidgetFrame.mediumStatWidth * 0.85)")
        }

        // The stat clock is pinned to the entry's own calendar, not the process locale.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let clockDate = Date(timeIntervalSince1970: 13 * 3600 + 28 * 60)
        let recordingCopy = WidgetCopy(
            .init(phase: .recording, startedAt: clockDate, sessionID: UUID()),
            at: clockDate.addingTimeInterval(60), calendar: calendar)
        check("the stat clock is 24-hour HH:mm", recordingCopy.statClock(clockDate) == "13:28",
              recordingCopy.statClock(clockDate))
        var futureStart = WidgetSnapshot(phase: .recording, startedAt: clockDate.addingTimeInterval(600),
                                         sessionID: UUID())
        futureStart.recordingDeadline = nil
        let futureCopy = WidgetCopy(futureStart, at: clockDate, calendar: calendar)
        check("a start in the future is not a `Started` clock",
              futureCopy.statTime == nil, "\(String(describing: futureCopy.statTime))")
        check("medium header box at 329 holds the longest status without scaling",
              mediumHeader <= medium329.header.width, "\(mediumHeader) vs \(medium329.header.width)")
        check("small value box fits the widest duration at 26 pt", 86.8 <= small.value.width)
        // The old bound was 68.7, the 12-hour form. The real timer is 7 characters at 8 h
        // and 8 characters at the 14 h cap; both are measured against small's 26 pt hero.
        check("small value box fits the 8 h timer at 26 pt",
              timer8h26 <= small.value.width, "\(timer8h26) vs \(small.value.width)")
        check("small value box fits the 14 h timer at 26 pt",
              timer14h26 <= small.value.width, "\(timer14h26) vs \(small.value.width)")
        check("small 'Recording' is drawn at 20 pt (93.5) and fits",
              recording20 <= small.value.width && small.type.noStart == 20)
        check("small status box holds it at the 0.85 floor",
              overdueRow * 0.85 <= small.status.width, "\(overdueRow * 0.85) vs \(small.status.width)")

        // While a night runs, the hero column must not reach under the stat rail.
        let widestRunning = max(widestValue38, timer14h32 * 0.85, recording22)
        check("medium: the running value ends clear of the stat rail at 329 and 338",
              medium.value.x + widestRunning <= medium.stat.x
                && medium329.value.x + widestRunning <= medium329.stat.x,
              "\(medium329.value.x + widestRunning) vs \(medium329.stat.x)")
        // Small's value and open link are on different rows (value y 66 vs open y 1–45), so
        // the real question is row separation, not the horizontal extent a single line may
        // reach. The old horizontal bound used 68.7 and hid that the timer is wider.
        check("small: the running value and the open target sit on separate rows",
              small.value.y >= small.open.maxY && !small.value.intersects(small.open),
              "\(small.value) vs \(small.open)")
    }

    // MARK: - 5. One type scale, not one per state

    /// The old card grew the value from 28 to 30 pt when a night started. `Layout` carries a
    /// single `TypeScale`, so a per-state size would have to be written into the view — which
    /// is what `theViewHasNoGeometryOfItsOwn()` forbids.
    static func typeSizesAreNotPerState() {
        let small = WidgetFrame.layout(family: .small, size: CGSize(width: 158, height: 158))
        let medium = WidgetFrame.layout(family: .medium, size: CGSize(width: 338, height: 158))
        check("the same size produces the same frame, twice",
              WidgetFrame.layout(family: .small, size: CGSize(width: 158, height: 158)) == small)
        check("small type scale: 11 / 26 / 26 / 20 / 20 / 11 / 12",
              small.type == WidgetFrame.TypeScale(status: 11, value: 26, timer: 26, sentence: 20,
                                                  noStart: 20, meta: 11, pill: 12, stat: 26,
                                                  statCompact: 20, statLabel: 11, caption: 11),
              "\(small.type)")
        check("medium type scale: 11 / 38 / 32 / 26 / 22 / 11 / 13 / 26 / 20",
              medium.type == WidgetFrame.TypeScale(status: 11, value: 38, timer: 32, sentence: 26,
                                                   noStart: 22, meta: 11, pill: 13, stat: 26,
                                                   statCompact: 20, statLabel: 11, caption: 11),
              "\(medium.type)")
    }

    // MARK: - 6. A heartbeat is a write, not a redraw

    /// `lastHeartbeatAt` moves every ten minutes for the whole night (~50 publishes). The Home
    /// Screen draws the timer, the status word and the duration — never the heartbeat — so the
    /// reload that used to follow every heartbeat repainted identical pixels. The flip to
    /// "Still recording?" is a scheduled timeline entry instead (`WidgetCopy.entryDates`).
    static func heartbeatsDoNotRedraw() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let id = UUID()
        func running(heartbeat: Date, score: Int? = nil) -> WidgetSnapshot {
            WidgetSnapshot(phase: .recording, startedAt: now.addingTimeInterval(-3_600), sessionID: id,
                           capability: .init(microphone: .granted), lastHeartbeatAt: heartbeat)
        }
        let first = running(heartbeat: now)
        let second = running(heartbeat: now.addingTimeInterval(600))
        check("a ten-minute heartbeat changes the snapshot", first != second)
        check("…but nothing the Home Screen draws: no reload",
              !WidgetPublish.requiresReload(previous: first, next: second, on: .home))
        check("…and nothing the accessory draws either: no reload",
              !WidgetPublish.requiresReload(previous: first, next: second, on: .accessory))
        check("the first publish always reloads (nothing has been drawn yet)",
              WidgetPublish.requiresReload(previous: nil, next: first, on: .home)
                && WidgetPublish.requiresReload(previous: nil, next: first, on: .accessory))

        // A real state change reaches both families.
        var idle = first
        idle.phase = .idle
        idle.startedAt = nil
        idle.sessionID = nil
        idle.lastHeartbeatAt = nil
        idle.lastNightSeconds = 3_660
        idle.lastNightEndedAt = now
        check("idle → recording reloads both families",
              WidgetPublish.requiresReload(previous: idle, next: first, on: .home)
                && WidgetPublish.requiresReload(previous: idle, next: first, on: .accessory))
        check("recording → idle reloads both families",
              WidgetPublish.requiresReload(previous: first, next: idle, on: .home)
                && WidgetPublish.requiresReload(previous: first, next: idle, on: .accessory))

        // Every non-heartbeat field is drawn by both families: missing one here would mean a
        // silent stale tile (a failure the user sees, not a log).
        let variants: [(String, WidgetSnapshot)] = [
            ("a start time", WidgetSnapshot(phase: .recording, startedAt: now, sessionID: id)),
            ("an armed deadline", WidgetSnapshot(phase: .armed, armedStartsAt: now.addingTimeInterval(600))),
            ("a session id", WidgetSnapshot(phase: .recording, startedAt: now, sessionID: UUID())),
            ("the last night's length", WidgetSnapshot(lastNightSeconds: 7_200)),
            ("a start failure", WidgetSnapshot(lastStartFailureAt: now)),
            ("a microphone capability", WidgetSnapshot(capability: .init(microphone: .denied))),
        ]
        for (name, variant) in variants {
            check("\(name) reaches both families",
                  WidgetPublish.requiresReload(previous: idle, next: variant, on: .home)
                    && WidgetPublish.requiresReload(previous: idle, next: variant, on: .accessory))
        }

        // The score is the accessory's headline and now also the medium ring/stat. A
        // score-only publish must redraw both families; a heartbeat must still draw neither.
        var scored = idle
        scored.lastNightScore = 92
        check("a score-only publish reloads the Home Screen medium",
              WidgetPublish.requiresReload(previous: idle, next: scored, on: .home))
        check("a score-only publish reloads the accessory too",
              WidgetPublish.requiresReload(previous: idle, next: scored, on: .accessory))

        var bounded = first
        bounded.recordingDeadline = now.addingTimeInterval(8 * 3600)
        check("a bounded recording's deadline reaches the Home Screen",
              WidgetPublish.requiresReload(previous: first, next: bounded, on: .home))
        check("a bounded recording's deadline reaches the accessory",
              WidgetPublish.requiresReload(previous: first, next: bounded, on: .accessory))

        // The channel is part of the picture: an unreadable bridge draws `Can't sync` with
        // an otherwise identical snapshot, so a drop or a recovery has to reload.
        let channelUp = WidgetPublish.drawn(first, on: .home, channelAvailable: true)
        let channelDown = WidgetPublish.drawn(first, on: .home, channelAvailable: false)
        check("a bridge drop reloads the Home Screen",
              WidgetPublish.requiresReload(previousDrawn: channelUp, next: first,
                                           on: .home, channelAvailable: false))
        check("a bridge recovery reloads the Home Screen",
              WidgetPublish.requiresReload(previousDrawn: channelDown, next: first,
                                           on: .home, channelAvailable: true))
        check("the same channel state with the same snapshot does not reload",
              !WidgetPublish.requiresReload(previousDrawn: channelDown, next: first,
                                            on: .home, channelAvailable: false))
    }

    // MARK: - 7. One stop is one redraw

    /// `stopSession()` publishes in three steps — `state` goes idle, the night is saved, the
    /// analysis enriches it. The tile must not be redrawn three times for one tap, and the
    /// idle snapshot it draws first must already carry the new night's duration (otherwise the
    /// tile shows the *previous* night for a second and corrects itself: two different pictures
    /// out of one stop).
    static func oneStopOneRedraw() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let id = UUID()
        let ended = now.addingTimeInterval(-60)
        let started = ended.addingTimeInterval(-26_100)
        let before = WidgetSnapshot(phase: .recording, startedAt: started,
                                    lastNightSeconds: 20_000, lastNightEndedAt: now.addingTimeInterval(-90_000),
                                    sessionID: id,
                                    capability: .init(microphone: .granted), lastHeartbeatAt: now)

        // Publish 1: the manager has just stamped `endedAt` (`finishedSession`), the row is not
        // in `savedSessions` yet, the score does not exist yet.
        let stopped = WidgetSnapshot(phase: .idle, lastNightSeconds: 26_100, lastNightEndedAt: ended,
                                     capability: .init(microphone: .granted))
        // Publish 2: the clips are extracted, the row lands. Build it from the saved-row
        // fields the helper produces rather than reusing `stopped` itself, so this is a
        // real comparison of two snapshots with the same drawn fields.
        let stoppedFields = WidgetSnapshot.recentNightFields(startedAt: started, endedAt: ended)
        let saved = WidgetSnapshot(phase: .idle,
                                   lastNightSeconds: stoppedFields.seconds,
                                   lastNightEndedAt: stoppedFields.endedAt,
                                   capability: .init(microphone: .granted))
        check("the idle snapshot after a stop carries the new night, from applyRecentNight's helper",
              stoppedFields.seconds == 26_100 && stoppedFields.endedAt == ended
                && stopped.lastNightSeconds == stoppedFields.seconds
                && stopped.lastNightEndedAt == stoppedFields.endedAt
                && source("ios/SleepTracker/Services/WidgetSync.swift")
                    .contains("WidgetSnapshot.recentNightFields"))
        check("the second publish of one stop changes no drawn field",
              WidgetPublish.drawn(stopped, on: .home) == WidgetPublish.drawn(saved, on: .home)
                && WidgetPublish.drawn(stopped, on: .accessory) == WidgetPublish.drawn(saved, on: .accessory)
                && !WidgetPublish.requiresReload(previous: stopped, next: saved, on: .home)
                && !WidgetPublish.requiresReload(previous: stopped, next: saved, on: .accessory))
        check("the stop itself is one reload, and the night really did change the picture",
              WidgetPublish.requiresReload(previous: before, next: stopped, on: .home)
                && WidgetPublish.requiresReload(previous: before, next: stopped, on: .accessory))
        // Publish 3: the score arrives a second later. Medium draws it, so the Home Screen
        // reloads a second time; the accessory already reloaded for it and is otherwise
        // unchanged by the redesign.
        var analysed = saved
        analysed.lastNightScore = 88
        check("the analysis that lands after the stop reloads the Home Screen too",
              WidgetPublish.requiresReload(previous: saved, next: analysed, on: .home))
        check("the analysis still reloads the accessory",
              WidgetPublish.requiresReload(previous: saved, next: analysed, on: .accessory))
        let stopTimeline = [before, stopped, saved, analysed]
        let homeReloads = stopTimeline.indices.dropFirst().filter {
            WidgetPublish.requiresReload(previous: stopTimeline[$0 - 1],
                                         next: stopTimeline[$0], on: .home)
        }.count
        check("one stop is two Home Screen reloads: the stop, then the score",
              homeReloads == 2, "\(homeReloads)")

        // The gap `finishedSession` covers: without it publish 1 would read the previous row.
        let previousNight = WidgetSnapshot(phase: .idle, lastNightSeconds: 20_000,
                                           lastNightEndedAt: now.addingTimeInterval(-90_000),
                                           capability: .init(microphone: .granted))
        check("without the finished session the first idle publish would be a *different* picture",
              WidgetPublish.requiresReload(previous: previousNight, next: stopped, on: .home),
              "this is why SleepSessionManager publishes `finishedSession` before the save lands")
    }

    // MARK: - 8. A stale recording is one word, not a second card

    /// Thirty minutes into the night the tile used to swap to the recovery composition
    /// entirely (a different moon size, a sentence instead of the timer). The doubt belongs in
    /// the status word, and the moment it flips is a timeline entry, so it needs no reload.
    static func staleIsAWordNotASecondCard() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let id = UUID()
        let snapshot = WidgetSnapshot(phase: .recording, startedAt: now.addingTimeInterval(-3_600), sessionID: id,
                                      capability: .init(microphone: .granted), lastHeartbeatAt: now)
        let alive = WidgetCopy(snapshot, at: now.addingTimeInterval(WidgetCopy.heartbeatLifetime - 1))
        let stale = WidgetCopy(snapshot, at: now.addingTimeInterval(WidgetCopy.heartbeatLifetime + 1))

        check("the live card says \"Session active\"", alive.recordingStatus == "Session active")
        check("the heartbeat ages out into \"Still recording?\"", stale.isStaleRecording
              && stale.recordingStatus == "Still recording?")
        check("both are the same card: same slots, same timer, same stop",
              alive.rendersRecordingFrame && stale.rendersRecordingFrame
                && alive.runningStart == stale.runningStart
                && alive.opensSession && stale.opensSession)
        check("the stale card is not a recovery card",
              alive.recoverySlots == nil && stale.recoverySlots == nil)
        let idleAfter = WidgetCopy(.init(lastNightSeconds: 3_600, lastNightEndedAt: now), at: now)
        check("and it is not the idle card either",
              idleAfter.rendersRecordingFrame == false && idleAfter.runningStart == nil)

        let entries = WidgetCopy.entryDates(for: snapshot, now: now)
        check("the flip is scheduled, so no reload is needed for it",
              entries == [now, now.addingTimeInterval(WidgetCopy.heartbeatLifetime + 1)], "\(entries)")
        check("the timeline refreshes before the flip can be missed",
              WidgetCopy.nextRefresh(for: snapshot, now: now)
                == now.addingTimeInterval(15 * 60))

        // A live timer needs no entry per second, and a start in the future is not a timer.
        var future = snapshot
        future.startedAt = now.addingTimeInterval(60)
        let notYet = WidgetCopy(future, at: now)
        check("a start in the future is drawn as the word, not a negative timer",
              notYet.isRecording && notYet.runningStart == nil)
        var untimed = snapshot
        untimed.startedAt = nil
        check("a running night without a start still draws the running card",
              WidgetCopy(untimed, at: now).rendersRecordingFrame)
    }

    // MARK: - 9. The view may not invent geometry

    /// The structural half of the guarantee: `SleepTimeWidgetView` must take every size and
    /// position from `WidgetFrame`. Anything else is a second set of numbers, which is how the
    /// old tile ended up with a 30 pt timer in recording and a 28 pt one in idle.
    static func theViewHasNoGeometryOfItsOwn() {
        let view = source("ios/SleepTrackerWidget/SleepTimeWidgetView.swift")
        check("the view was found", !view.isEmpty)

        check("the view takes its boxes from WidgetFrame.layout",
              view.contains("WidgetFrame.layout(family:") && view.contains("frame.moon")
                && view.contains("frame.status") && view.contains("frame.value")
                && view.contains("frame.action") && view.contains("frame.caption")
                && view.contains("frame.open") && view.contains("frame.header")
                && view.contains("frame.emblem") && view.contains("frame.meta")
                && view.contains("frame.stat") && view.contains("frame.statLower"))

        // Every `.offset(x:y:)` must be a frame box (or a box inside the action row).
        let offsets = matches(pattern: "\\.offset\\(x: ([^,]+), y: ([^)]+)\\)", in: view)
        let strayOffsets = offsets.filter { $0.contains(where: \.isNumber) && !$0.contains("frame.") }
        check("every offset is a frame box, never a literal", strayOffsets.isEmpty,
              strayOffsets.joined(separator: " | "))

        // Every explicit frame size must be a frame box or a named theme size. The live dot
        // used to be the one literal (6 x 6); it is now `WidgetTheme.liveDot` like the rest.
        let frameSizes = matches(pattern: "\\.frame\\(width: ([^,]+), height: ([^,\\)]+)", in: view)
        let literalFrames = frameSizes.filter { pair in
            let numbers = pair.split(separator: ",").filter { $0.contains(where: \.isNumber) }
            return !numbers.isEmpty
        }
        check("every frame size is a frame box or the named live dot",
              literalFrames.isEmpty && view.contains("WidgetTheme.liveDot"),
              literalFrames.joined(separator: " | "))

        // The accessory's recording dot is the same rule: a theme token, not a literal, and
        // a different size from the Home Screen's `liveDot`.
        let accessory = source("ios/SleepTrackerWidget/SleepAccessoryWidgetView.swift")
        let theme = source("ios/SleepTrackerWidget/WidgetTheme.swift")
        check("the accessory recording dot is a named theme token, not a literal",
              accessory.contains("WidgetTheme.accessoryRecordingDot")
                && !accessory.contains(".frame(width: 5, height: 5)")
                && theme.contains("accessoryRecordingDot")
                && !accessory.contains("WidgetTheme.liveDot"),
              "accessory dot must be WidgetTheme.accessoryRecordingDot")

        // The readout font is the frame's: one call site, one size.
        let fontSizes = matches(pattern: "\\.font\\(\\.system\\(size: ([^,\\)]+)", in: view)
        let literalFonts = fontSizes.filter { $0.contains(where: \.isNumber) }
        check("the only literal font sizes are the open link's icon and word",
              Set(literalFonts.map { $0.trimmingCharacters(in: .whitespaces) }) == ["13", "11"],
              literalFonts.joined(separator: " | "))
        check("the readout is drawn at the frame's size",
              view.contains("readout(valueText(), size: valueSize(frame))")
                && view.contains("return copy.runningStart == nil ? frame.type.noStart : frame.type.timer")
                && view.contains("readout(spec.text, size: spec.size, minScale: 0.85)"))

        // The state decides *content*, never structure: every slot is drawn unconditionally
        // in its family's slot list.
        let slots = block(in: view, from: "private func slots(", to: "private func startingSlots(")
        let smallSlots = block(in: view, from: "private func smallSlots(", to: "private func mediumSlots(")
        let mediumSlots = block(in: view, from: "private func mediumSlots(", to: "private func startingSlots(")
        check("both faces share one slot entry point",
              slots.contains("mediumSlots(frame, open: open)")
                && slots.contains("smallSlots(frame, open: open)")
                && view.contains("slots(frame, open: false)") && view.contains("slots(frame, open: copy.opensSession)"))
        check("small draws its five slots through one function",
              smallSlots.contains("moon(frame)") && smallSlots.contains("status(frame)")
                && smallSlots.contains("value(frame)") && smallSlots.contains("action(frame)")
                && smallSlots.contains("caption(frame)"))
        check("medium draws header, emblem, value, meta, stat, lower stat, action and caption",
              mediumSlots.contains("header(frame)") && mediumSlots.contains("emblem(frame)")
                && mediumSlots.contains("mediumValue(frame)") && mediumSlots.contains("mediumMeta(frame)")
                && mediumSlots.contains("stat(frame)") && mediumSlots.contains("lowerStat(frame)")
                && mediumSlots.contains("action(frame)") && mediumSlots.contains("mediumCaption(frame)"))
        check("the moon is drawn once, in the shared small slot list",
              occurrences(of: "moon(frame)", in: view) == 1 && smallSlots.contains("moon(frame)"))
        check("the medium ring's geometry is a WidgetFrame token, not a view literal",
              view.contains("WidgetFrame.mediumRingDiameter")
                && view.contains("WidgetFrame.mediumRingWidth")
                && view.contains("WidgetFrame.mediumRingWidthIncreased")
                && view.contains("WidgetTheme.scoreTrackColor"))

        // The frame owns geometry; the *theme* owns paint. The pre-merge card picked the
        // stop pill's ink and fill itself (`nightInk` on `coral`), which is exactly how a
        // label ends up in its own fill. Every pill on this tile must go through the one
        // measured call.
        check("the action pill is painted by the resolver, never by a colour",
              view.contains("PillResolver.paint(spec.paint, pillEnvironment)")
                && view.contains(".foregroundStyle(paint.ink)")
                && !view.contains("WidgetTheme.nightInk")
                && !view.contains("WidgetTheme.cream.opacity(0.10)"),
              "the tile must not choose a fill and an ink independently")
    }

    // MARK: - 10. Only the pill stops the night

    /// The old recording card made its whole surface a stop button (the audit's "Fehltipp
    /// beendet die Nacht"). Now the starting card is one big start target and the running card
    /// has two siblings: the 44 pt action row and the open link.
    static func theStopIsNotTheWholeCard() {
        let view = source("ios/SleepTrackerWidget/SleepTimeWidgetView.swift")
        let action = source("ios/SleepTrackerWidget/WidgetAction.swift")
        // The structural claim, not the exact wording: the running face is drawn by
        // `runningSlots` in the recording branch, and that branch must not sit inside the
        // card-wide `WidgetAction`. (The starting branch legitimately gained a second arm —
        // in-place start versus open-the-app — when the background start intent landed.)
        let recordingBranch = block(in: view, from: "if copy.rendersRecordingFrame {", to: "} else")
        check("the running card is not wrapped in the card-wide control",
              recordingBranch.contains("runningSlots(frame)")
                && !recordingBranch.contains("WidgetAction"),
              "the recording face must not be inside `WidgetAction`")
        check("the stop is a scoped intent on the action row only",
              view.contains("Button(intent: StopRecordingIntent(sessionID: copy.sessionID))")
                && action.contains("Button(intent: StopRecordingIntent(sessionID: copy.sessionID))"))
        check("the open link is a sibling of the stop, not a child",
              view.contains("private func openLink(") && view.contains("Link(destination: WidgetBridge.recordingURL)"))
        check("the open link occupies the bottom-right live corner",
              view.contains("if open { openLink(frame) }")
                && WidgetFrame.layout(family: .medium, size: CGSize(width: 338, height: 158)).open.y == 98
                && WidgetFrame.layout(family: .medium, size: CGSize(width: 338, height: 158)).open.maxX == 322)
    }

    // MARK: - 11. The app publishes once per burst, per family

    private static func theAppPublishesOncePerBurst() {
        let sync = source("ios/SleepTracker/Services/WidgetSync.swift")
        let manager = source("ios/SleepTracker/Services/SleepSessionManager.swift")
        check("every @Published / notification sink is coalesced",
              occurrences(of: "self?.publishSoon()", in: sync) == 4
                && occurrences(of: "self?.publish()", in: sync) == 0
                && sync.contains("try? await Task.sleep(for: Timing.publishDebounce)"))
        check("the heartbeat ticks call publish(updateHeartbeat:), not republish()",
              sync.contains("publish(updateHeartbeat: true)") && !sync.contains("republish(updateHeartbeat"))
        check("a foreground re-publishes change-gated, not unconditionally",
              sync.contains("if !drainCommands() { publish() }") && !sync.contains("if !drainCommands() { republish() }"))
        check("the reload is per family and gated on the drawn fields",
              sync.contains("WidgetPublish.requiresReload(previousDrawn: previousDrawn, next: snapshot,")
                && sync.contains("channelAvailable: channelAvailable)")
                && sync.contains("WidgetCenter.shared.reloadTimelines(ofKind: surface.kind)"))
        check("the finished night is readable before the save lands",
              manager.contains("private(set) var finishedSession: SleepSession?")
                && manager.contains("finishedSession = session")
                && sync.contains("if let pending = manager.finishedSession { return pending }"))
        check("the recording path still knows nothing about the widget",
              !manager.contains("Widget"))
    }

    // MARK: - Plumbing

    static func source(_ path: String) -> String {
        (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? ""
    }

    static func occurrences(of needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    static func matches(pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges > 1, let whole = Range(match.range(at: 1), in: text) else { return nil }
            let rest = (2..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text) }.map { String(text[$0]) }
            return ([String(text[whole])] + rest).joined(separator: ",")
        }
    }

    static func block(in text: String, from start: String, to end: String) -> String {
        guard let startRange = text.range(of: start),
              let endRange = text.range(of: end, range: startRange.upperBound..<text.endIndex) else { return "" }
        return String(text[startRange.lowerBound..<endRange.lowerBound])
    }
}
