import SwiftUI
import WidgetKit

struct SleepTimeWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.dynamicTypeSize) private var dynamicType
    let entry: SleepTimeEntry
    var familyOverride: WidgetFamily? = nil

    private var isMedium: Bool { (familyOverride ?? family) == .systemMedium }
    private var copy: WidgetCopy { WidgetCopy(entry.snapshot, at: entry.date, channelAvailable: entry.channelAvailable) }

    /// What this phone and this snapshot allow. The tile must not offer a start that
    /// would have to be faked with a foreground scene (iOS 17, no microphone grant, no
    /// Live Activities) or that the bridge could not deliver.
    private var startAvailability: WidgetCopy.StartAvailability {
        if #available(iOS 18, macOS 15, *) { copy.startAvailability(supportsBackground: true) }
        else { copy.startAvailability(supportsBackground: false) }
    }

    var body: some View {
        Group {
            switch copy.state {
            case .recording(let start):
                // A stop is urgent; the whole live face stays the target (unchanged v1 rule).
                WidgetAction(copy: copy) { tile { active(start) } }
            default:
                if let recovery = copy.recoveryCopy {
                    // Recovery only ever opens the app: it never promises a start that
                    // cannot be honoured from the Home Screen.
                    WidgetAction(copy: copy) { tile { recoveryView(title: recovery.title, detail: recovery.detail) } }
                } else if #available(iOS 18, macOS 15, *), startAvailability == .available {
                    tile { idle }
                        // Everything outside the start pill opens the app; the pill itself
                        // starts the night in place, with no scene and no cold launch.
                        .widgetURL(WidgetBridge.sleepURL)
                } else {
                    WidgetAction(copy: copy) {
                        tile { recoveryView(title: "Start in the app", detail: startAvailability.detail) }
                    }
                }
            }
        }
        // A sibling above the primary control; never nest a Link inside a Button.
        .overlay(alignment: isMedium ? .bottomTrailing : .topTrailing) {
            if copy.opensSession { openLink }
        }
        .dynamicTypeSize(...(.accessibility1))
    }

    private func tile<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @available(iOS 18, macOS 15, *)
    private var idle: some View {
        Group {
            if isMedium {
                HStack(spacing: 20) {
                    moon(width: 74, height: 72)
                    VStack(alignment: .leading, spacing: 2) {
                        meta(idleHeader)
                        idleValue(size: 38)
                        idleAction
                        meta(Text(startAvailability.detail))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: 3) {
                    moon(width: 46, height: 44)
                    idleValue(size: 28)
                    idleAction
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

    /// The only control that starts a night, and it never asks for the foreground.
    @available(iOS 18, macOS 15, *)
    @ViewBuilder
    private var idleAction: some View {
        #if os(iOS)
        Button(intent: StartWidgetRecordingIntent(armedDeadline: copy.armedDeadline)) {
            pill(copy.isArmed ? "Start now" : "Start", symbol: "mic.fill")
                .frame(minHeight: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(copy.isArmed
            ? "Start recording now without opening Sleep Tight, up to 8 hours"
            : "Start recording without opening Sleep Tight, up to 8 hours")
        #else
        // The macOS still renderer has no ActivityKit, so it draws the pill only.
        pill(copy.isArmed ? "Start now" : "Start", symbol: "mic.fill")
        #endif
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
            Circle().fill(WidgetTheme.coral).frame(width: 6, height: 6).accessibilityHidden(true)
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

    private var stopPill: some View { pill("Stop", symbol: "stop.fill", stop: true) }

    private var openLink: some View {
        Link(destination: WidgetBridge.recordingURL) {
            HStack(spacing: 1) {
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: isMedium ? 11 : 13))
                if isMedium && !dynamicType.isAccessibilitySize {
                    Text("Open").font(.system(size: 11, weight: .medium, design: .rounded))
                }
            }
            .foregroundStyle(WidgetTheme.cream.opacity(0.72))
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
            // The tile around this pill is the Link; the pill only says what a tap does.
            pill("Open app", symbol: "arrow.up.forward.app")
        }
    }

    private func moon(width: CGFloat, height: CGFloat) -> some View {
        let fill = copy.isRecording ? AnyShapeStyle(WidgetTheme.listeningGradient)
            : copy.isArmed ? AnyShapeStyle(WidgetTheme.gold) : AnyShapeStyle(WidgetTheme.moonGradient)
        let halo = copy.isRecording ? WidgetTheme.coral : copy.isArmed ? WidgetTheme.gold : WidgetTheme.violet
        return Image(systemName: "moon.fill")
            .resizable()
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

    private func pill(_ title: String, symbol: String, stop: Bool = false) -> some View {
        Label(title, systemImage: symbol)
            .font(.system(size: isMedium || stop ? 13 : 12, weight: .semibold, design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 8)
            .frame(width: stop ? (isMedium ? 70 : 104) : (isMedium ? 132 : 115),
                   height: stop ? (isMedium ? 44 : 36) : (isMedium ? 28 : 24))
            .foregroundStyle(stop ? WidgetTheme.nightInk : WidgetTheme.cream)
            .background(stop ? WidgetTheme.coral : WidgetTheme.cream.opacity(0.10), in: Capsule())
            .overlay { if !stop { Capsule().strokeBorder(WidgetTheme.cream.opacity(0.22)) } }
    }
}
