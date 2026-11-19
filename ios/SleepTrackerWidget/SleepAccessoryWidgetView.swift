import SwiftUI
import WidgetKit

struct SleepAccessoryWidgetView: View {
    enum Layout { case circular, rectangular }

    @Environment(\.widgetFamily) private var family
    @Environment(\.dynamicTypeSize) private var dynamicType
    @ScaledMetric(relativeTo: .title3) private var circularSize = 20.0
    @ScaledMetric(relativeTo: .title3) private var rectValueSize = 19.0
    @ScaledMetric(relativeTo: .caption) private var rectHeaderSize = 12.0
    @ScaledMetric(relativeTo: .caption2) private var rectDetailSize = 11.0
    @ScaledMetric(relativeTo: .caption) private var gap = 2.0
    let entry: SleepTimeEntry
    var layoutOverride: Layout? = nil  // Previews and headless renderer.

    private var copy: WidgetCopy { WidgetCopy(entry.snapshot, at: entry.date, channelAvailable: entry.channelAvailable) }
    private var isCircular: Bool {
        if let layoutOverride { return layoutOverride == .circular }
        #if os(iOS)
        return family == .accessoryCircular
        #else
        return false  // Accessory families are unavailable on the macOS renderer host.
        #endif
    }

    var body: some View {
        WidgetAction(copy: copy, circular: isCircular) {
            if isCircular { circular } else { rectangular }
        }
        .dynamicTypeSize(...(.accessibility3))
    }

    private var glyph: Image {
        if copy.isRecording { return Image(systemName: "waveform") }
        if copy.isArmed { return Image(systemName: "moon.stars.fill") }
        if copy.state == .overdue || copy.age != .none { return Image(systemName: "moon.fill") }
        return Image(systemName: "moon")
    }

    private var circular: some View {
        VStack(spacing: gap) {
            glyph
                .font(.system(size: 22))
                .foregroundStyle(.primary)
                .frame(width: 22, height: 22)
                .unredacted()
                .accessibilityHidden(true)
            circularValue
                .frame(height: 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var circularValue: some View {
        switch copy.state {
        case .recording(let start?):
            line(Text(start, style: .timer), size: 13)
        case .armed(let start), .waiting(let start):
            line(Text(start, style: .time), size: 14).unredacted()
        case .idle where copy.circularIdleValue != WidgetCopy.dash:
            let size = copy.score != nil && !dynamicType.isAccessibilitySize ? circularSize : 13
            line(Text(copy.circularIdleValue), size: size).privacySensitive()
        default:
            line(Text(WidgetCopy.dash), size: circularSize).unredacted()
        }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: gap) {
            switch copy.state {
            case .recording(let start):
                HStack(spacing: 4) {
                    Circle().fill(.primary).frame(width: 5, height: 5).accessibilityHidden(true)
                    header(Text("Session active"))
                }
                if let start {
                    value(Text(start, style: .timer))
                    detail(Text("Sleep session · tap to stop"))
                } else {
                    value(Text("Recording"))
                    detail(Text("Tap to stop")).unredacted()
                }
            case .armed(let start):
                header(Text("Armed for \(start, style: .time)"))
                value(Text("in \(start, style: .relative)")).unredacted()
                detail(Text("Tap to start now")).unredacted()
            case .waiting(let start):
                header(Text("Armed for \(start, style: .time)"))
                line(Text("Waiting to start"), size: rectHeaderSize).unredacted()
                detail(Text("Tap to start now")).unredacted()
            case .overdue:
                message(WidgetCopy.overdueMessage, hint: "Tap to open", size: rectHeaderSize)
            case .bridgeUnavailable, .microphoneOff, .startFailed, .staleRecording:
                if let recovery = copy.recoveryCopy {
                    message(recovery.title, hint: copy.opensWithoutStarting ? "Open app" : WidgetCopy.openAndStart,
                            size: rectHeaderSize)
                }
            case .idle:
                switch copy.age {
                case .none: message("No night yet", hint: WidgetCopy.openAndStart, size: 17)
                case .expired: message("No recent nights", hint: WidgetCopy.openAndStart, size: 16)
                default:
                    header(Text(copy.age.dateWord ?? "Last night"))
                    value(Text(copy.duration ?? WidgetCopy.dash)).privacySensitive()
                    if let scoreLine = copy.scoreLine { detail(Text(scoreLine)).privacySensitive() }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func message(_ text: String, hint: String, size: CGFloat) -> some View {
        Group {
            line(Text(text), size: size)
            detail(Text(hint))
        }
        .unredacted()
    }

    private func header(_ text: Text) -> some View {
        line(text, size: rectHeaderSize, secondary: true).unredacted()
    }

    private func value(_ text: Text) -> some View {
        line(text, size: rectValueSize)
            .frame(height: rectValueSize * 1.1)
            .layoutPriority(1)
    }

    @ViewBuilder
    private func detail(_ text: Text) -> some View {
        if !dynamicType.isAccessibilitySize {
            line(text, size: rectDetailSize, secondary: true)
        }
    }

    private func line(_ text: Text, size: CGFloat, secondary: Bool = false) -> some View {
        text
            .font(.system(size: size, weight: secondary ? .medium : .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(secondary ? .secondary : .primary)
            .lineLimit(1)
            .minimumScaleFactor(0.9)
    }
}