import SwiftUI
import WidgetKit

struct SleepTimeWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @ScaledMetric(relativeTo: .title) private var smallSize = 30.0
    @ScaledMetric(relativeTo: .largeTitle) private var mediumSize = 38.0
    @ScaledMetric(relativeTo: .caption) private var captionSize = 12.0
    @ScaledMetric(relativeTo: .caption) private var smallGap = 8.0
    @ScaledMetric(relativeTo: .caption) private var mediumGap = 20.0
    @ScaledMetric(relativeTo: .caption) private var captionGap = 2.0
    let entry: SleepTimeEntry
    var familyOverride: WidgetFamily? = nil  // Headless SwiftUI renderer.

    private var isMedium: Bool { (familyOverride ?? family) == .systemMedium }
    private var copy: WidgetCopy { WidgetCopy(entry.snapshot, at: entry.date) }

    var body: some View {
        WidgetAction(copy: copy, home: true) {
            Group {
                if isMedium {
                    HStack(spacing: mediumGap) {
                        moon(width: 84, height: 82)
                        VStack(alignment: .leading, spacing: captionGap) {
                            readout(size: mediumSize, alignment: .leading)
                            caption
                        }
                    }
                } else {
                    VStack(spacing: smallGap) {
                        moon(width: 66, height: 64)
                        readout(size: smallSize, alignment: .center)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .dynamicTypeSize(...(.accessibility1))
    }

    private var fill: AnyShapeStyle {
        if copy.isRecording { return AnyShapeStyle(WidgetTheme.listeningGradient) }
        if copy.isArmed { return AnyShapeStyle(WidgetTheme.gold) }
        return AnyShapeStyle(WidgetTheme.moonGradient)
    }

    private var halo: Color {
        if copy.isRecording { return WidgetTheme.coral }
        if copy.isArmed { return WidgetTheme.gold }
        return WidgetTheme.violet
    }

    private func moon(width: CGFloat, height: CGFloat) -> some View {
        Image(systemName: "moon.fill")
            .resizable()
            .scaledToFit()
            .foregroundStyle(fill)
            .frame(width: width, height: height)
            .shadow(color: halo.opacity(0.45), radius: height * 0.18, y: 4)
            .unredacted()
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func readout(size: CGFloat, alignment: Alignment) -> some View {
        Group {
            if case .recording(let start?) = copy.state {
                Text(start, style: .timer)
                    .font(.system(size: size, weight: .semibold, design: .rounded))
            } else if let duration = isMedium ? copy.duration : copy.wordlessDuration {
                Text(duration)
                    .font(.system(size: size, weight: .semibold, design: .rounded))
            } else if case .armed(let start) = copy.state, copy.age == .none {
                Text("Starts \(start, style: .time)")
                    .font(.system(size: size * 0.66, weight: .medium, design: .rounded))
                    .foregroundStyle(WidgetTheme.gold)
                    .unredacted()
            } else if case .idle = copy.state, copy.age == .none {
                Text("No night yet")
                    .font(.system(size: size * 0.63, weight: .medium, design: .rounded))
                    .foregroundStyle(WidgetTheme.cream.opacity(0.75))
                    .unredacted()
            } else {
                Text(WidgetCopy.dash)
                    .font(.system(size: size, weight: .semibold, design: .rounded))
                    .unredacted()
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.9)
        .foregroundStyle(WidgetTheme.cream)
        .frame(height: size * 1.18)
        .frame(maxWidth: .infinity, alignment: alignment)
    }

    private var captionText: String {
        switch copy.state {
        case .recording: "Listening · tap to stop"
        case .armed: "Armed · tap to start now"
        case .waiting: "Waiting to start · tap to start now"
        case .overdue: WidgetCopy.overdueMessage
        case .idle:
            switch copy.age {
            case .none: "Tap the moon to start"
            case .expired: "No recent nights"
            default: "\(copy.age.dateWord ?? "Last night") · tap to start"
            }
        }
    }

    private var caption: some View {
        Text(captionText)
            .font(.system(size: captionSize, weight: .semibold, design: .rounded))
            .tracking(0.2)
            .foregroundStyle(copy.isRecording ? WidgetTheme.coral : copy.isArmed ? WidgetTheme.gold : WidgetTheme.cream.opacity(0.72))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .frame(height: captionSize * 1.18)
    }
}