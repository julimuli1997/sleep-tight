import SwiftUI
import WidgetKit

struct SleepTimeWidgetView: View {
    @Environment(\.widgetFamily) private var family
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
        WidgetAction(copy: copy, home: true) {
            Group {
                switch copy.state {
                case .recording(let start): active(start)
                default:
                    if let recovery = copy.recoveryCopy { recoveryView(title: recovery.title, detail: recovery.detail) }
                    else { idle }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // A sibling above the primary control; never nest a Link inside a Button.
        .overlay(alignment: isMedium ? .bottomTrailing : .topTrailing) {
            if copy.opensSession { openLink }
        }
        .dynamicTypeSize(...(.accessibility1))
    }

    private var idle: some View {
        Group {
            if isMedium {
                HStack(spacing: 20) {
                    moon(width: 74, height: 72)
                    VStack(alignment: .leading, spacing: 2) {
                        meta(idleHeader)
                        idleValue(size: 38)
                        if copy.isArmed { meta(Text("Tap to start now")) }
                        else {
                            idleAction
                            if copy.age.isFresh { meta(Text("Opens Sleep Tight and starts listening")) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: 3) {
                    moon(width: 46, height: 44)
                    idleValue(size: 28)
                    if !copy.isArmed {
                        idleAction
                        if copy.age.isFresh { meta(Text("Opens Sleep Tight")) }
                    }
                }
            }
        }
    }

    private var idleHeader: Text {
        switch copy.state {
        case .armed(let start): Text("Armed for \(start, style: .time)")
        case .waiting: Text("Waiting to start")
        default: Text(copy.age.dateWord ?? "No night yet")
        }
    }

    @ViewBuilder
    private func idleValue(size: CGFloat) -> some View {
        if let duration = isMedium ? copy.duration : copy.wordlessDuration {
            readout(Text(duration), size: size).privacySensitive()
        } else if case .armed(let start) = copy.state, !isMedium {
            readout(Text("Starts \(start, style: .time)"), size: 18)
        } else if copy.state == .idle && !isMedium && copy.age == .none {
            readout(Text("No night yet"), size: 20)
        } else {
            readout(Text(WidgetCopy.dash), size: size)
        }
    }

    private var idleAction: some View {
        pill(WidgetCopy.openAndStart, symbol: "mic.fill", role: .start)
    }

    private func active(_ start: Date?) -> some View {
        Group {
            if isMedium {
                HStack(spacing: 16) {
                    moon(width: 60, height: 58)
                    VStack(alignment: .leading, spacing: 3) {
                        stateRow
                        activeTime(start)
                        if !dynamicType.isAccessibilitySize { activeDetail(start) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    stopPill.frame(maxHeight: .infinity, alignment: .top)
                }
            } else {
                VStack(spacing: 4) {
                    stateRow.frame(maxWidth: .infinity, alignment: .leading)
                    activeTime(start)
                    activeDetail(start)
                    stopPill.padding(.top, 5)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var stateRow: some View {
        HStack(spacing: 4) {
            // The live dot is a 6 pt P3 indicator on the night; under Differentiate Without
            // Colour it gains a ring, because here the hue is the *first* encoding.
            Circle().fill(WidgetTheme.coral).frame(width: 6, height: 6)
                .overlay {
                    if differentiate {
                        Circle().strokeBorder(WidgetTheme.cream, lineWidth: 1).padding(-1)
                    }
                }
                .accessibilityHidden(true)
            Text("Session active")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .tracking(0.3)
                .foregroundStyle(WidgetTheme.cream.opacity(0.92))
                .lineLimit(1)
        }
        .frame(height: 15)
    }

    private func activeTime(_ start: Date?) -> some View {
        readout(start.map { Text($0, style: .timer) } ?? Text("Recording"),
                size: start == nil ? (isMedium ? 22 : 20) : (isMedium ? 32 : 30))
            .frame(height: isMedium ? 38 : 35)
    }

    private func activeDetail(_ start: Date?) -> some View {
        meta(start.map { isMedium ? Text("Sleep session · since \($0, style: .time)") : Text("since \($0, style: .time)") }
             ?? Text("Open to check"))
    }

    private var stopPill: some View { pill("Stop", symbol: "stop.fill", role: .stop) }

    private var openLink: some View {
        // Chrome, not a control: `.open` returns no fill and an ink composited over the
        // widget's own lightest stop, so 7.65:1 is a constant rather than a sample. Under
        // a tinted Home Screen it becomes the system ink instead.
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
            .frame(width: 44, height: 44, alignment: isMedium ? .center : .top)
            .padding(.top, isMedium ? 0 : 16)
            .frame(width: 44, height: 44, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, isMedium ? 16 : 0)
        .padding(.bottom, isMedium ? 16 : 0)
        .accessibilityLabel("Open the current session in Sleep Tight.")
    }

    private func recoveryView(title: String, detail: String) -> some View {
        VStack(spacing: 4) {
            moon(width: isMedium ? 60 : 46, height: isMedium ? 57 : 44).opacity(0.55)
            readout(Text(title), size: isMedium ? 22 : 16)
            meta(Text(detail))
            pill(copy.opensWithoutStarting ? "Open app" : WidgetCopy.openAndStart,
                 symbol: copy.opensWithoutStarting ? "arrow.up.forward.app" : "mic.fill",
                 role: copy.opensWithoutStarting ? .open : .start)
        }
    }

    @ViewBuilder
    private func moon(width: CGFloat, height: CGFloat) -> some View {
        // A tinted Home Screen renders the moon through the system accent instead of a
        // custom gradient; without this the crescent collapses into the tinted plate. The
        // modifier is `Image`-only and returns `some View`, so it has to sit between
        // `resizable()` and the rest of the chain.
        let base = Image(systemName: "moon.fill").resizable()
        if #available(iOS 18.0, *) {
            decorated(base.widgetAccentedRenderingMode(.accented), width: width, height: height)
        } else {
            decorated(base, width: width, height: height)
        }
    }

    private func decorated<Base: View>(_ base: Base, width: CGFloat, height: CGFloat) -> some View {
        let fill = copy.isRecording ? AnyShapeStyle(WidgetTheme.listeningGradient)
            : copy.isArmed ? AnyShapeStyle(WidgetTheme.gold) : AnyShapeStyle(WidgetTheme.moonGradient)
        let halo = copy.isRecording ? WidgetTheme.coral : copy.isArmed ? WidgetTheme.gold : WidgetTheme.violet
        return base
            .scaledToFit()
            .foregroundStyle(fill)
            .frame(width: width, height: height)
            .shadow(color: halo.opacity(0.45), radius: height * 0.18, y: 4)
            .unredacted()
            .accessibilityHidden(true)
    }

    private func readout(_ text: Text, size: CGFloat) -> some View {
        text.font(.system(size: size, weight: .semibold, design: .rounded))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
            .foregroundStyle(WidgetTheme.cream)
    }

    private func meta(_ text: Text) -> some View {
        text.font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(WidgetTheme.cream.opacity(0.72))
            .lineLimit(1).minimumScaleFactor(0.85)
    }

    /// A pill, by role. The geometry is this view's (the widget's frames are its own
    /// contract); the colours are not — the resolver returns fill, ink and border together,
    /// so a label can never be painted in its own fill (spec §5.1, D1).
    private func pill(_ title: String, symbol: String, role: PillRole) -> some View {
        let paint = PillResolver.paint(role, pillEnvironment)
        let isStop = role == .stop
        return Label(title, systemImage: symbol)
            .font(.system(size: isMedium || isStop ? 13 : 12, weight: .semibold, design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 8)
            .frame(width: isStop ? (isMedium ? 70 : 104) : (isMedium ? 132 : 115),
                   height: isStop ? (isMedium ? 44 : 36) : (isMedium ? 28 : 24))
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
}
