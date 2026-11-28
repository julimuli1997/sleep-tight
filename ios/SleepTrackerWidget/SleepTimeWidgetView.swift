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
/// | ③ value | last night's duration | the live timer, same type size |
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
        #endif
        return copy.startAvailability(supportsBackground: false)
    }

    private var canStartInPlace: Bool { startAvailability == .available }

    @ViewBuilder
    private func card(_ frame: WidgetFrame.Layout) -> some View {
        if copy.rendersRecordingFrame {
            runningSlots(frame)
        } else if canStartInPlace {
            // Everything outside the pill opens the app; the pill itself starts the night in
            // place, with no scene and no cold launch (`StartWidgetRecordingIntent`).
            startingSlots(frame)
                .widgetURL(WidgetBridge.sleepURL)
        } else {
            // No in-place start on this phone: the pill says so and the whole card opens the
            // app, which is the one place a night can be started here.
            WidgetAction(copy: copy, home: true) { startingSlots(frame) }
        }
    }

    // MARK: - Faces

    /// The same five boxes in both faces — this is the whole point of the file.
    private func slots(_ frame: WidgetFrame.Layout, open: Bool) -> some View {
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
        case .armed(let start), .waiting(let start):
            return Text(isMedium
                ? "\(WidgetCopy.armedForPrefix) \(start, style: .time)"
                : "\(WidgetCopy.armedCompactPrefix) · \(start, style: .time)")
        case .recording, .staleRecording:
            return Text(copy.recordingStatus)
        default:
            break
        }
        if let recovery = copy.recoverySlots { return Text(recovery.cause) }
        return Text(copy.idleStatus(compact: !isMedium))
    }

    // MARK: - ③ Value

    /// The slot never changes type size between idle and recording: `7h 13m` and the live timer
    /// are the same readout at the same weight, which is what keeps the tile's middle still when
    /// the night starts.
    private func value(_ frame: WidgetFrame.Layout) -> some View {
        readout(valueText(), size: valueSize(frame))
            .privacySensitive()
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
        if copy.nightIsRunning { return copy.runningStart == nil ? frame.type.noStart : frame.type.value }
        return copy.recoverySlots == nil ? frame.type.value : frame.type.sentence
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
            // Screen cannot honour.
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
            if copy.sessionID != nil {
                Button(intent: StopRecordingIntent(sessionID: copy.sessionID)) { label }
                    .buttonStyle(.plain)
                    .offset(x: frame.action.x, y: frame.action.y)
                    .accessibilityLabel(copy.isStaleRecording
                        ? copy.staleStopAccessibilityLabel
                        : copy.accessibilityLabel(home: true, redacted: !redactionReasons.isEmpty))
            } else {
                Link(destination: WidgetBridge.recordingURL) { label }
                    .buttonStyle(.plain)
                    .offset(x: frame.action.x, y: frame.action.y)
                    .accessibilityLabel("Open Sleep Tight to check the current session.")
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
        if copy.nightIsRunning { return .text(isMedium ? WidgetCopy.tapToOpen : "Open to check") }
        if copy.recoverySlots != nil { return .text(isMedium ? WidgetCopy.tapToOpen : "in Sleep Tight") }
        if copy.isArmed { return .text(isMedium ? "Tap to start" : "Tap to start now") }
        // Why the pill only says "Open app": the reason belongs beside it, not in a tap.
        if !canStartInPlace, let detail = startAvailability.detail { return .text(detail) }
        return .text(isMedium ? "Opens app" : "Opens Sleep Tight")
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
                   alignment: isMedium ? .trailing : .center)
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
                    .font(.system(size: isMedium ? 11 : 13))
                if isMedium && !dynamicType.isAccessibilitySize {
                    Text("Open").font(.system(size: 11, weight: .medium, design: .rounded))
                }
            }
            .foregroundStyle(paint.ink)
            .frame(width: frame.open.width, height: frame.open.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: frame.open.x, y: frame.open.y)
        .accessibilityLabel("Open the current session in Sleep Tight.")
    }

    // MARK: - Type

    private func readout(_ text: Text, size: CGFloat) -> some View {
        text.font(.system(size: size, weight: .semibold, design: .rounded))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
            .foregroundStyle(WidgetTheme.cream)
    }
}
