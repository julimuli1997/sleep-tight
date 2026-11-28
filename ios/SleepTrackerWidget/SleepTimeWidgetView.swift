import SwiftUI
import WidgetKit

/// One tile, one frame, five slots.
///
/// `idle` and `recording` used to be two independent compositions: starting a night removed the
/// crescent on `systemSmall`, changed the value from 28 to 30 pt, grew the pill from 24 to 36 pt,
/// turned it solid coral and added a 44 pt overlay in the corner. Six things moved at once, and
/// because a widget cannot animate, the tile visibly tore itself down and rebuilt on every start.
///
/// Both faces now draw into `WidgetFrame`'s boxes. A state change swaps content inside a box:
///
/// | Slot | idle | recording |
/// |---|---|---|
/// | ① moon | cream→gold gradient | coral "listening" gradient |
/// | ② status | date word | coral dot + `Session active` |
/// | ③ value | last night's duration | the live timer (medium 32 pt: a 14 h night is 8 chars) |
/// | ④ action | `Open & start` / `Start now` | `Stop` |
/// | ⑤ open | — | 44 pt link |
///
/// Nothing else may differ — see `docs/widget-frame.md` and `scripts/verify-widget-frame.swift`.
struct SleepTimeWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.redactionReasons) private var redactionReasons
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    let entry: SleepTimeEntry
    var familyOverride: WidgetFamily? = nil

    private var isMedium: Bool { (familyOverride ?? family) == .systemMedium }
    private var copy: WidgetCopy { WidgetCopy(entry.snapshot, at: entry.date, channelAvailable: entry.channelAvailable) }

    /// The resolver's inputs. `widgetRenderingMode` is the only place a tinted/clear Home
    /// Screen reaches this view, and it is the reason both halves of a pill come from one
    /// call: in `.accented` the system flattens every custom colour, so the role returns no
    /// custom fill at all (spec §4.5).
    ///
    /// `Differentiate Without Colour` is deliberately *not* an input: it changes decoration
    /// (a ring on the live dot), never a colour, so it belongs in the view where it is drawn.
    private var pillEnvironment: PillEnvironment {
        let rendering: PillRendering
        switch renderingMode {
        case .accented: rendering = .accented
        case .vibrant: rendering = .vibrant
        default: rendering = .full
        }
        return .widget(rendering, contrast: contrast)
    }

    var body: some View {
        GeometryReader { proxy in
            card(WidgetFrame.layout(family: isMedium ? .medium : .small, size: proxy.size))
        }
        .dynamicTypeSize(...(.accessibility1))
    }

    /// What this phone and this snapshot allow. The tile must not offer a start that would
    /// have to be faked with a foreground scene (iOS 17, no microphone grant, no Live
    /// Activities).
    private var startAvailability: WidgetCopy.StartAvailability {
        #if os(iOS)
        if #available(iOS 18, *) { return copy.startAvailability(supportsBackground: true) }
        return copy.startAvailability(supportsBackground: false)
        #elseif WIDGET_RENDER
        // The stills are rendered on macOS, which has no `os(iOS)` path. Simulate the
        // modern phone so an idle still shows the in-place start rather than an artefact
        // of the render host.
        return copy.startAvailability(supportsBackground: true)
        #else
        return copy.startAvailability(supportsBackground: false)
        #endif
    }

    private var canStartInPlace: Bool { startAvailability == .available }

    /// The card's one spoken description. At accessibility sizes the meta and caption are
    /// hidden, so the night window and the disabled-start reason ride here instead of
    /// becoming unavailable.
    private var cardAccessibilityLabel: String {
        var label = copy.accessibilityLabel(home: true, medium: isMedium,
                                            redacted: !redactionReasons.isEmpty)
        if let detail = startAvailability.detail { label += " \(detail)." }
        return label
    }

    @ViewBuilder
    private func card(_ frame: WidgetFrame.Layout) -> some View {
        if copy.rendersRecordingFrame {
            runningSlots(frame)
        } else if canStartInPlace {
            // Everything outside the pill opens the app; the pill itself starts the night in
            // place, with no scene and no cold launch (`StartWidgetRecordingIntent`).
            startingSlots(frame)
                .widgetURL(WidgetBridge.sleepURL)
                .accessibilityLabel(cardAccessibilityLabel)
        } else {
            // No in-place start on this phone: the pill says so and the whole card opens the
            // app, which is the one place a night can be started here.
            WidgetAction(copy: copy, home: true, medium: isMedium) { startingSlots(frame) }
                .accessibilityLabel(cardAccessibilityLabel)
        }
    }

    // MARK: - Faces

    /// The same boxes in every state — this is the whole point of the file. Small keeps
    /// its five-slot stack; medium draws the redesigned header/emblem/value/meta/stat rail.
    @ViewBuilder
    private func slots(_ frame: WidgetFrame.Layout, open: Bool) -> some View {
        if isMedium {
            mediumSlots(frame, open: open)
        } else {
            smallSlots(frame, open: open)
        }
    }

    private func smallSlots(_ frame: WidgetFrame.Layout, open: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            moon(frame)
            status(frame)
            value(frame)
            action(frame)
            caption(frame)
            if open { openLink(frame) }
        }
        .frame(width: frame.size.width, height: frame.size.height, alignment: .topLeading)
    }

    private func mediumSlots(_ frame: WidgetFrame.Layout, open: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            // The loose text slots are one spoken element. Their individual strings are
            // pixels, not separate VoiceOver stops; the card label already carries the
            // date, duration, score, window and disabled-start reason.
            Group {
                header(frame)
                emblem(frame)
                mediumValue(frame)
                mediumMeta(frame)
                stat(frame)
                if !open { lowerStat(frame) }
                if !open { mediumCaption(frame) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(cardAccessibilityLabel)
            .accessibilityAddTraits(open ? [] : .isLink)
            action(frame)
            if open { openLink(frame) }
        }
        .frame(width: frame.size.width, height: frame.size.height, alignment: .topLeading)
    }

    private func startingSlots(_ frame: WidgetFrame.Layout) -> some View {
        slots(frame, open: false)
    }

    private func runningSlots(_ frame: WidgetFrame.Layout) -> some View {
        slots(frame, open: copy.opensSession)
    }

    // MARK: - ① Moon

    /// The crescent keeps its box, anchor and halo radius in every state; only its gradient
    /// changes. Recovery is the one face that dims it — a dead end, not a night.
    private func moon(_ frame: WidgetFrame.Layout) -> some View {
        let box = frame.moon
        let recovery = copy.recoverySlots != nil && !copy.nightIsRunning
        let fill: AnyShapeStyle = copy.nightIsRunning ? AnyShapeStyle(WidgetTheme.listeningGradient)
            : copy.isArmed ? AnyShapeStyle(WidgetTheme.gold) : AnyShapeStyle(WidgetTheme.moonGradient)
        let halo = copy.nightIsRunning ? WidgetTheme.coral : copy.isArmed ? WidgetTheme.gold : WidgetTheme.violet
        // A tinted Home Screen renders the moon through the system accent instead of a
        // custom gradient; without this the crescent collapses into the tinted plate.
        let icon = Image(systemName: "moon.fill").resizable()
        let base: AnyView
        if #available(iOS 18.0, *) {
            base = AnyView(icon.widgetAccentedRenderingMode(.accented))
        } else {
            base = AnyView(icon)
        }
        return base
            .scaledToFit()
            .foregroundStyle(fill)
            .frame(width: box.width, height: box.height)
            .shadow(color: halo.opacity(recovery ? 0 : WidgetTheme.moonHaloOpacity),
                    radius: box.height * WidgetTheme.moonHaloRadiusRatio,
                    y: WidgetTheme.moonHaloOffsetY)
            .opacity(recovery ? 0.55 : 1)
            .unredacted()
            .accessibilityHidden(true)
            .offset(x: box.x, y: box.y)
    }

    // MARK: - ② Status

    private func status(_ frame: WidgetFrame.Layout) -> some View {
        HStack(spacing: 4) {
            // The dot says "live". A stale recording is a question, not a statement.
            if copy.nightIsRunning && !copy.isStaleRecording {
                Circle()
                    .fill(WidgetTheme.coral)
                    .frame(width: WidgetTheme.liveDot, height: WidgetTheme.liveDot)
                    .overlay {
                        if differentiate {
                            Circle().strokeBorder(WidgetTheme.cream, lineWidth: 1).padding(-1)
                        }
                    }
                    .accessibilityHidden(true)
            }
            heading()
                .font(.system(size: frame.type.status, weight: .semibold, design: .rounded))
                .tracking(0.3)
                .foregroundStyle(WidgetTheme.cream.opacity(0.92))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(width: frame.status.width, height: frame.status.height, alignment: .leading)
        .offset(x: frame.status.x, y: frame.status.y)
    }

    private func heading() -> Text {
        switch copy.state {
        case .armed:
            // The clock is the hero on medium; the header only names the state, so the
            // tile never draws the same time twice.
            return Text(WidgetCopy.armedForPrefix)
        case .waiting:
            return Text(WidgetCopy.waitingToStart)
        case .recording, .staleRecording:
            return Text(copy.recordingStatus)
        default:
            break
        }
        if let recovery = copy.recoverySlots { return Text(recovery.cause) }
        return Text(copy.idleStatus(compact: !isMedium))
    }

    // MARK: - Medium header

    private func header(_ frame: WidgetFrame.Layout) -> some View {
        HStack(spacing: 4) {
            if copy.nightIsRunning && !copy.isStaleRecording {
                liveDot
            }
            heading()
                .font(.system(size: frame.type.status, weight: .semibold, design: .rounded))
                .tracking(0.3)
                .foregroundStyle(WidgetTheme.cream.opacity(WidgetTheme.primaryInkOpacity))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(width: frame.header.width, height: frame.header.height, alignment: .leading)
        .offset(x: frame.header.x, y: frame.header.y)
    }

    private var liveDot: some View {
        Circle()
            .fill(WidgetTheme.coral)
            .frame(width: WidgetTheme.liveDot, height: WidgetTheme.liveDot)
            .overlay {
                if differentiate || contrast == .increased {
                    Circle()
                        .strokeBorder(WidgetTheme.cream,
                                      lineWidth: contrast == .increased
                                        ? WidgetTheme.liveDotRingWidthIncreased
                                        : WidgetTheme.liveDotRingWidth)
                        .padding(-1)
                }
            }
            .accessibilityHidden(true)
    }

    // MARK: - Medium emblem

    private func emblem(_ frame: WidgetFrame.Layout) -> some View {
        let box = frame.emblem
        let recovery = copy.recoverySlots != nil && !copy.nightIsRunning
        let accented = renderingMode == .accented
        let increased = contrast == .increased
        let ringWidth = increased
            ? WidgetFrame.mediumRingWidthIncreased : WidgetFrame.mediumRingWidth
        // Only a score or a live ring needs a track. An empty 66 pt circle on a scoreless
        // night reads as 0 %, so it is not drawn at all.
        let needsTrack = copy.nightIsRunning || copy.isArmed
            || (copy.recoverySlots == nil && copy.score != nil
                && !redactionReasons.contains(.privacy))
        let track = accented
            ? Color.primary.opacity(increased
                ? WidgetTheme.scoreTrackOpacityIncreased : WidgetTheme.scoreTrackOpacity)
            : WidgetTheme.scoreTrackColor(increased: increased)
        let moonFill: AnyShapeStyle = copy.nightIsRunning ? AnyShapeStyle(WidgetTheme.listeningGradient)
            : copy.isArmed ? AnyShapeStyle(WidgetTheme.gold) : AnyShapeStyle(WidgetTheme.moonGradient)
        let halo = copy.nightIsRunning ? WidgetTheme.coral : copy.isArmed ? WidgetTheme.gold : WidgetTheme.violet

        return ZStack {
            // The glow is a score cue, so it is omitted in the tinted rendering and under
            // Increase Contrast, where decoration must not compete with the ring.
            if !accented, !increased, !copy.nightIsRunning,
               copy.recoverySlots == nil, !redactionReasons.contains(.privacy),
               let band = copy.scoreBand {
                Circle()
                    .fill(RadialGradient(
                        colors: [WidgetTheme.scoreBand(band).opacity(WidgetTheme.scoreGlowOpacity), .clear],
                        center: .center, startRadius: 0, endRadius: WidgetTheme.scoreGlowSize / 2))
                    .frame(width: WidgetTheme.scoreGlowSize, height: WidgetTheme.scoreGlowSize)
            }
            if needsTrack {
                Circle()
                    .stroke(track, lineWidth: ringWidth)
                    .frame(width: WidgetFrame.mediumRingDiameter, height: WidgetFrame.mediumRingDiameter)
            }
            ringArc(accented: accented, ringWidth: ringWidth)
            emblemMoon(fill: moonFill, halo: halo, recovery: recovery,
                       glowing: !accented && !increased)
        }
        .frame(width: box.width, height: box.height)
        .unredacted()
        .accessibilityHidden(true)
        .offset(x: box.x, y: box.y)
    }

    @ViewBuilder
    private func ringArc(accented: Bool, ringWidth: CGFloat) -> some View {
        if copy.nightIsRunning {
            Circle()
                .trim(from: 0, to: 1)
                .stroke(accented ? Color.primary : WidgetTheme.coral,
                        style: StrokeStyle(lineWidth: ringWidth, lineCap: copy.isStaleRecording ? .butt : .round,
                                           dash: copy.isStaleRecording ? [3, 3] : []))
                .frame(width: WidgetFrame.mediumRingDiameter, height: WidgetFrame.mediumRingDiameter)
        } else if copy.isArmed {
            Circle()
                .trim(from: 0, to: 1)
                .stroke(accented ? Color.primary : WidgetTheme.gold,
                        style: StrokeStyle(lineWidth: ringWidth, lineCap: .round))
                .frame(width: WidgetFrame.mediumRingDiameter, height: WidgetFrame.mediumRingDiameter)
        } else if copy.recoverySlots == nil, !redactionReasons.contains(.privacy),
                  let score = copy.score, let band = copy.scoreBand {
            Circle()
                .trim(from: 0, to: Double(score) / 100)
                .stroke(accented ? Color.primary : WidgetTheme.scoreBand(band),
                        style: StrokeStyle(lineWidth: ringWidth, lineCap: .round))
                .frame(width: WidgetFrame.mediumRingDiameter, height: WidgetFrame.mediumRingDiameter)
                .rotationEffect(.degrees(-90))
        }
    }

    private func emblemMoon(fill: AnyShapeStyle, halo: Color, recovery: Bool, glowing: Bool) -> some View {
        let icon = Image(systemName: "moon.fill").resizable()
        let base: AnyView
        if #available(iOS 18.0, *) {
            base = AnyView(icon.widgetAccentedRenderingMode(.accented))
        } else {
            base = AnyView(icon)
        }
        return base
            .scaledToFit()
            .foregroundStyle(fill)
            .frame(width: WidgetFrame.moonEmblem.width, height: WidgetFrame.moonEmblem.height)
            .shadow(color: halo.opacity(!glowing || recovery ? 0 : WidgetTheme.moonHaloOpacity),
                    radius: WidgetFrame.moonEmblem.height * WidgetTheme.moonHaloRadiusRatio,
                    y: WidgetTheme.moonHaloOffsetY)
            .opacity(recovery ? 0.55 : 1)
    }

    // MARK: - ③ Value

    /// Small keeps one type size from idle through recording. Medium's live timer is 32 pt
    /// instead of the idle duration's 38 because a 14-hour night draws eight characters; the
    /// box, anchor and weight do not move, only the measured size.
    private func value(_ frame: WidgetFrame.Layout) -> some View {
        readout(valueText(), size: valueSize(frame))
            // The timer is live data, not private data. Idle, armed and waiting all put
            // last night's duration in this slot, so all three are private.
            .privacySensitive(copy.state == .idle || copy.isArmed)
            .frame(width: frame.value.width, height: frame.value.height, alignment: .leading)
            .offset(x: frame.value.x, y: frame.value.y)
    }

    private func valueText() -> Text {
        if copy.nightIsRunning {
            guard let start = copy.runningStart else { return Text(WidgetCopy.recordingWord) }
            return Text(start, style: .timer)
        }
        if let recovery = copy.recoverySlots { return Text(recovery.sentence) }
        if copy.isArmed { return Text(copy.duration ?? WidgetCopy.dash) }
        return Text((isMedium ? copy.duration : copy.wordlessDuration) ?? WidgetCopy.dash)
    }

    private func valueSize(_ frame: WidgetFrame.Layout) -> CGFloat {
        if copy.nightIsRunning { return copy.runningStart == nil ? frame.type.noStart : frame.type.timer }
        return copy.recoverySlots == nil ? frame.type.value : frame.type.sentence
    }

    // MARK: - Medium value and rails

    private func mediumValue(_ frame: WidgetFrame.Layout) -> some View {
        let spec = mediumValueSpec(frame)
        return readout(spec.text, size: spec.size, minScale: 0.85)
            .privacySensitive(copy.state == .idle)
            .frame(width: frame.value.width, height: frame.value.height, alignment: .leading)
            .offset(x: frame.value.x, y: frame.value.y)
    }

    private func mediumValueSpec(_ frame: WidgetFrame.Layout) -> (text: Text, size: CGFloat) {
        if copy.nightIsRunning {
            guard let start = copy.runningStart else {
                return (Text(WidgetCopy.recordingWord), frame.type.noStart)
            }
            // A 14-hour night draws eight characters; 32 pt (with the readout's 0.85
            // floor) is the size that keeps `13:59:59` inside the 329 pt hero.
            return (Text(start, style: .timer), frame.type.timer)
        }
        if let recovery = copy.recoverySlots {
            // `Open to check` measures 145.2 at 22 and 170.9 at 26: it takes the no-start
            // size so the overdue hero renders fully at 329 rather than clipping.
            let size = copy.state == .overdue ? frame.type.noStart : frame.type.sentence
            return (Text(recovery.sentence), size)
        }
        switch copy.state {
        case .waiting(let start), .armed(let start):
            // One clock, at the sentence size: the header names the state only.
            return (Text(start, style: .time), frame.type.sentence)
        default:
            break
        }
        return (Text(copy.duration ?? WidgetCopy.dash), frame.type.value)
    }

    @ViewBuilder
    private func mediumMeta(_ frame: WidgetFrame.Layout) -> some View {
        if !dynamicType.isAccessibilitySize, let text = mediumMetaText() {
            Text(text)
                .font(.system(size: frame.type.meta, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(WidgetTheme.cream.opacity(secondaryInk))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .privacySensitive()
                .frame(width: frame.meta.width, height: frame.meta.height, alignment: .leading)
                .offset(x: frame.meta.x, y: frame.meta.y)
        }
    }

    /// `nil` hides the line rather than repeating the header. A score-only snapshot has a
    /// date word above it and a verdict beside it, so "No night yet" would contradict both.
    private func mediumMetaText() -> String? {
        if copy.nightIsRunning {
            // Without a usable start the header already says the state; `Session active`
            // here would be the same sentence twice.
            return copy.runningStart.map { "since \(copy.timeLabel($0))" }
        }
        if copy.isArmed { return copy.armedCountdown }
        if let recovery = copy.recoveryCopy { return recovery.detail }
        guard !(copy.score != nil && copy.seconds == nil) else { return nil }
        guard copy.age != .none else { return nil }
        // The header already carries this age, and the window lookup below would never
        // reach these cases: `.aged` has a window and `.expired` has no night at all.
        switch copy.age {
        case .aged, .expired:
            return nil
        default:
            break
        }
        return copy.nightWindowLabel
    }

    private struct StatSpec {
        let value: String
        let label: String
        let size: CGFloat
        let labelColor: Color?
    }

    private func stat(_ frame: WidgetFrame.Layout) -> some View {
        statBlock(statSpec(frame), box: frame.stat, frame: frame)
    }

    /// The lower half of the trailing rail. It carries the night's length, so the rail
    /// below the score is never an empty band while the open link is absent.
    private func lowerStat(_ frame: WidgetFrame.Layout) -> some View {
        statBlock(lowerStatSpec(frame), box: frame.statLower, frame: frame)
    }

    private func statBlock(_ spec: StatSpec, box: WidgetFrame.Box,
                           frame: WidgetFrame.Layout) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(spec.value)
                .font(.system(size: spec.size, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(WidgetTheme.cream)
                .lineLimit(1)
                .minimumScaleFactor(0.9)
            Text(spec.label)
                .font(.system(size: frame.type.statLabel, weight: .medium, design: .rounded))
                .foregroundStyle(spec.labelColor ?? WidgetTheme.cream.opacity(secondaryInk))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(width: box.width, height: box.height, alignment: .topTrailing)
        .privacySensitive()
        .offset(x: box.x, y: box.y)
    }

    /// The top rail is the state's primary number: the score when there is one, and the
    /// 24-hour start/deadline clock while a night runs. The duration lives below it.
    private func statSpec(_ frame: WidgetFrame.Layout) -> StatSpec {
        if copy.nightIsRunning {
            if let time = copy.statTime {
                return StatSpec(value: copy.statClock(time.value), label: time.label,
                                size: frame.type.statCompact, labelColor: nil)
            }
            return StatSpec(value: WidgetCopy.dash, label: "Started",
                            size: frame.type.statCompact, labelColor: nil)
        }
        if let score = copy.score, let band = copy.scoreBand {
            return StatSpec(value: String(score), label: band.verdictWord,
                            size: frame.type.stat, labelColor: WidgetTheme.scoreBand(band))
        }
        return StatSpec(value: WidgetCopy.dash, label: "No score",
                        size: frame.type.stat, labelColor: nil)
    }

    /// Drawn only while the night is not running (the open link owns this band then), so
    /// it always carries the last night's duration — never a second start clock.
    private func lowerStatSpec(_ frame: WidgetFrame.Layout) -> StatSpec {
        StatSpec(value: copy.duration ?? WidgetCopy.dash, label: "Last night",
                 size: frame.type.statCompact, labelColor: nil)
    }

    @ViewBuilder
    private func mediumCaption(_ frame: WidgetFrame.Layout) -> some View {
        if !dynamicType.isAccessibilitySize, let text = mediumCaptionText() {
            Text(text)
                .font(.system(size: frame.type.caption, weight: .medium, design: .rounded))
                .foregroundStyle(WidgetTheme.cream.opacity(secondaryInk))
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .multilineTextAlignment(.leading)
                .frame(width: frame.caption.width, height: frame.caption.height,
                       alignment: .topLeading)
                .offset(x: frame.caption.x, y: frame.caption.y)
        }
    }

    /// The lower-left slot's copy. It is the disabled-start reason first, never a repeat
    /// of the action's own words: recovery states already explain themselves in the meta
    /// line, so they show the night window instead (when there is one).
    private func mediumCaptionText() -> String? {
        if copy.recoverySlots != nil {
            // The night window is private data. Suppress it rather than depend on the
            // caption growing a `.privacySensitive()` the other captions do not need.
            return redactionReasons.contains(.privacy) ? nil : copy.nightWindowLabel
        }
        if !canStartInPlace { return startAvailability.shortDetail }
        // Never repeat the pill's verb (`Start` / `Start now`): name where the rest of the
        // tile leads instead.
        return WidgetCopy.opensApp
    }

    private var secondaryInk: Double {
        contrast == .increased ? WidgetTheme.secondaryInkOpacityIncreased : WidgetTheme.secondaryInkOpacity
    }

    // MARK: - ④ Action

    private struct ActionSpec {
        let role: WidgetFrame.PillRole
        /// The pill's colour role, from the theme. Geometry is this view's; the paint is not.
        let paint: PillRole
        let title: String
        let symbol: String
    }

    private var actionSpec: ActionSpec {
        if copy.nightIsRunning {
            return copy.sessionID == nil
                // A legacy snapshot without an id cannot scope a stop; the link is the way out.
                ? ActionSpec(role: .stop, paint: .open, title: WidgetCopy.openApp, symbol: "arrow.up.forward.app")
                : ActionSpec(role: .stop, paint: .stop, title: "Stop", symbol: "stop.fill")
        }
        if copy.recoverySlots != nil {
            // Recovery only ever opens the app: it never promises a start that the Home
            // Screen cannot honour. The failure's hero says `Try again`, so the pill says
            // the same thing — one destination, one instruction.
            if copy.state == .startFailed {
                return ActionSpec(role: .stop, paint: .open, title: "Try again",
                                  symbol: "arrow.clockwise")
            }
            return ActionSpec(role: .stop, paint: .open, title: WidgetCopy.openApp, symbol: "arrow.up.forward.app")
        }
        guard canStartInPlace else {
            return ActionSpec(role: .start, paint: .open, title: WidgetCopy.openApp, symbol: "arrow.up.forward.app")
        }
        return copy.isArmed
            ? ActionSpec(role: .start, paint: .start, title: "Start now", symbol: "mic.fill")
            : ActionSpec(role: .start, paint: .start, title: "Start", symbol: "mic.fill")
    }

    /// The pill is drawn inside its 44 pt action box; only the running card owns the button,
    /// because only it has something to stop. On the starting card this is an affordance inside
    /// `WidgetAction`, whose whole surface is the control.
    @ViewBuilder
    private func action(_ frame: WidgetFrame.Layout) -> some View {
        let spec = actionSpec
        let box = frame.pill(spec.role)
        let label = pill(frame, spec: spec)
            .offset(x: box.x - frame.action.x, y: box.y - frame.action.y)
            .frame(width: frame.action.width, height: frame.action.height, alignment: .topLeading)
            .contentShape(Rectangle())
        if copy.nightIsRunning {
            // A legacy snapshot without an id cannot scope a stop. The open link is then
            // the only control: drawing an `Open app` pill beside it would be a second
            // way to the same place.
            if copy.sessionID != nil {
                Button(intent: StopRecordingIntent(sessionID: copy.sessionID)) { label }
                    .buttonStyle(.plain)
                    .offset(x: frame.action.x, y: frame.action.y)
                    .accessibilityLabel(copy.isStaleRecording
                        ? copy.staleStopAccessibilityLabel
                        : copy.accessibilityLabel(home: true, medium: isMedium,
                                                  redacted: !redactionReasons.isEmpty))
            }
        } else if canStartInPlace {
            // The only control that starts a night, and it never asks for the foreground.
            // The availability guard is what makes the iOS 18-only intent compile; its
            // `else` was dead because `canStartInPlace` is false below iOS 18.
            #if os(iOS)
            if #available(iOS 18, *) {
                Button(intent: StartWidgetRecordingIntent(armedDeadline: copy.armedDeadline)) { label }
                    .buttonStyle(.plain)
                    .offset(x: frame.action.x, y: frame.action.y)
                    .accessibilityLabel(copy.isArmed
                        ? "Start recording now without opening Sleep Tight, up to 8 hours"
                        : "Start recording without opening Sleep Tight, up to 8 hours")
            }
            #elseif WIDGET_RENDER
            // The intent is iOS-only; the stills still need the pill it would draw.
            pill(frame, spec: spec)
                .offset(x: box.x, y: box.y)
            #endif
        } else {
            pill(frame, spec: spec)
                .offset(x: box.x, y: box.y)
        }
    }

    private func pill(_ frame: WidgetFrame.Layout, spec: ActionSpec) -> some View {
        let box = frame.pill(spec.role)
        // The frame owns how big the pill is; the resolver owns what it is painted with, so
        // the label and its fill are always one measured pair (spec §5.1, D1).
        let paint = PillResolver.paint(spec.paint, pillEnvironment)
        return Label(spec.title, systemImage: spec.symbol)
            .font(.system(size: frame.type.pill, weight: .semibold, design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 8)
            .frame(width: box.width, height: box.height)
            .foregroundStyle(paint.ink)
            .background {
                if paint.fillRGB != nil { Capsule().fill(paint.fill) }
            }
            .overlay {
                if let border = paint.border {
                    Capsule().strokeBorder(border, lineWidth: paint.borderWidth)
                }
            }
    }

    // MARK: - ④b Caption

    private enum CaptionSpec {
        case text(String)
        case since(Date)
    }

    private var captionSpec: CaptionSpec {
        if let start = copy.runningStart { return .since(start) }
        if copy.nightIsRunning { return .text("Open to check") }
        if copy.recoverySlots != nil { return .text("in Sleep Tight") }
        // Why the pill only says "Open app": the reason belongs beside it, not in a tap.
        if !canStartInPlace, let detail = startAvailability.detail { return .text(detail) }
        // The armed pill starts in place; the rest of the tile still opens the app.
        if copy.isArmed { return .text(WidgetCopy.opensApp) }
        return .text("Opens Sleep Tight")
    }

    private func caption(_ frame: WidgetFrame.Layout) -> some View {
        let text: Text
        switch captionSpec {
        case .text(let value): text = Text(value)
        case .since(let start): text = Text("since \(start, style: .time)")
        }
        return text
            .font(.system(size: frame.type.caption, weight: .medium, design: .rounded))
            .foregroundStyle(WidgetTheme.cream.opacity(0.72))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .frame(width: frame.caption.width, height: frame.caption.height,
                   alignment: .center)
            .offset(x: frame.caption.x, y: frame.caption.y)
    }

    // MARK: - ⑤ Open

    /// A sibling of the stop control, never nested inside it. Only the running card has one.
    private func openLink(_ frame: WidgetFrame.Layout) -> some View {
        // Chrome, not a control: `.open` returns no fill and an ink composited over the
        // widget's own lightest stop, so 7.65:1 is a constant rather than a sample.
        let paint = PillResolver.paint(.open, pillEnvironment)
        return Link(destination: WidgetBridge.recordingURL) {
            HStack(spacing: 1) {
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: 13))
                if isMedium {
                    Text("Open")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .lineLimit(1)
            .foregroundStyle(paint.ink)
            // Trailing, not centred: the glyph + `Open` baseline sits on the shared
            // width − 16 edge so the label does not drift inside its 44 pt box.
            .frame(width: frame.open.width, height: frame.open.height,
                   alignment: isMedium ? .trailing : .center)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: frame.open.x, y: frame.open.y)
        .accessibilityLabel("Open the current session in Sleep Tight.")
    }

    // MARK: - Type

    private func readout(_ text: Text, size: CGFloat, minScale: CGFloat = 0.65) -> some View {
        text.font(.system(size: size, weight: .semibold, design: .rounded))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(minScale)
            .foregroundStyle(WidgetTheme.cream)
    }
}
