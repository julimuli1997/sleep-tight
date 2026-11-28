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
                .font(.system(size: WidgetTheme.accessoryGlyphSize))
                .foregroundStyle(.primary)
                .frame(width: WidgetTheme.accessoryGlyphSize, height: WidgetTheme.accessoryGlyphSize)
                .unredacted()
                .accessibilityHidden(true)
            circularValue
                .frame(height: WidgetTheme.accessoryCircularValueHeight)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var circularValue: some View {
        switch copy.state {
        case .recording(let start?):
            line(Text(start, style: .timer), size: WidgetTheme.accessoryTimerSize)
        case .recording(nil):
            // A start in the future is not an elapsed time, but the glyph is listening.
            line(Text(WidgetCopy.recordingWord), size: WidgetTheme.accessoryTimerSize).unredacted()
        case .staleRecording:
            // Same running face as Home: a stale night still counts from its start, and
            // without one it says "Recording" rather than a blank dash.
            if let start = copy.runningStart {
                line(Text(start, style: .timer), size: WidgetTheme.accessoryTimerSize)
            } else {
                line(Text(WidgetCopy.recordingWord), size: WidgetTheme.accessoryTimerSize).unredacted()
            }
        case .armed(let start), .waiting(let start):
            line(Text(start, style: .time), size: WidgetTheme.accessoryArmedTimeSize).unredacted()
        case .idle where copy.circularIdleValue != WidgetCopy.dash:
            let size = copy.score != nil && !dynamicType.isAccessibilitySize ? circularSize : WidgetTheme.accessoryTimerSize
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
                    Circle().fill(.primary).frame(width: WidgetTheme.accessoryRecordingDot, height: WidgetTheme.accessoryRecordingDot).accessibilityHidden(true)
                    header(Text(WidgetCopy.liveStatus))
                }
                if let start {
                    value(Text(start, style: .timer))
                    detail(Text("Sleep session · tap to stop"))
                } else {
                    value(Text(WidgetCopy.recordingWord))
                    detail(Text("Tap to stop")).unredacted()
                }
            case .armed(let start):
                header(Text("\(WidgetCopy.armedForPrefix) \(start, style: .time)"))
                value(Text("in \(start, style: .relative)")).unredacted()
                detail(Text(WidgetCopy.openApp)).unredacted()
            case .waiting(let start):
                header(Text("\(WidgetCopy.armedForPrefix) \(start, style: .time)"))
                line(Text(WidgetCopy.waitingToStart), size: rectHeaderSize).unredacted()
                detail(Text(WidgetCopy.openApp)).unredacted()
            case .overdue:
                message(WidgetCopy.overdueMessage, hint: WidgetCopy.tapToOpen, size: rectHeaderSize)
            case .bridgeUnavailable, .microphoneOff, .startFailed, .staleRecording:
                if let recovery = copy.recoveryCopy {
                    message(recovery.title, hint: WidgetCopy.openApp, size: rectHeaderSize)
                }
            case .idle:
                switch copy.age {
                case .none: message(WidgetCopy.noNightYet, hint: WidgetCopy.openApp, size: 17)
                case .expired: message(WidgetCopy.noRecentNights, hint: WidgetCopy.openApp, size: 16)
                default:
                    header(Text(copy.idleStatus(compact: false)))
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