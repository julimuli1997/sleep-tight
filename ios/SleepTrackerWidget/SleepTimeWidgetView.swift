import SwiftUI
import WidgetKit

/// The moon, and under it the length of the night. Nothing else.
///
/// Three states, the app's three states: idle (tap to start), armed (a night is booked),
/// recording (a live timer and a tap that stops). The whole tile is the button — a
/// widget is 155 pt wide and a "small control next to a decoration" would be a second
/// target for the same tap.
///
/// **The state is carried twice**: by the moon's fill (`MoonState`, the app's own language
/// — cream while idle, gold for an armed night, coral-warm while listening) and by the
/// number's shape (`7h 13m` for a finished night, `3:41:22` for a live one, `No night yet`).
/// Colour alone would fail a reader who cannot separate cream from gold on a night sky; the
/// timer alone would be ambiguous at a glance.
struct SleepTimeWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SleepTimeEntry
    /// Renderer only (`scripts/render-widget.swift`): `\.widgetFamily` is read-only, so a
    /// still of the medium layout is impossible without a way in. The widget itself never
    /// passes it — there the family comes from the system.
    var familyOverride: WidgetFamily? = nil

    private var snapshot: WidgetSnapshot { entry.snapshot }
    private var isRecording: Bool { snapshot.phase == .recording }
    private var resolvedFamily: WidgetFamily { familyOverride ?? family }

    private var moonState: MoonState {
        switch snapshot.phase {
        case .recording: return .recording
        case .armed: return .armed
        case .idle: return .idle
        }
    }

    var body: some View {
        Group {
            switch resolvedFamily {
            case .systemMedium: medium
            default: small
            }
        }
        .widgetAction(isRecording: isRecording, phase: snapshot.phase)
    }

    // MARK: - Small

    /// The brief, in one column: the moon, the length under it.
    ///
    /// 155 × 155 pt leaves no room for a caption, so this size states the mode with the
    /// moon's fill and the number's shape and nothing else. Words live in the medium size
    /// and in the app, one tap away.
    private var small: some View {
        VStack(spacing: 8) {
            MoonMark(state: moonState, size: 68)
            readout(alignment: .center, size: 30)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Medium

    /// Same two elements, wider: the moon stays the front, and the numbers sit beside it as
    /// one left-aligned block.
    ///
    /// Deliberate deviation from "under it": a vertical stack in 338 × 155 leaves a dead
    /// band between the number and the caption — that is what the first render showed — so
    /// medium trades "under" for "next to" and buys the caption line that says what a tap
    /// will do.
    private var medium: some View {
        HStack(spacing: 20) {
            MoonMark(state: moonState, size: 78)
            VStack(alignment: .leading, spacing: 2) {
                readout(alignment: .leading, size: 38)
                caption
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Pieces

    /// The one number. Its meaning is fixed per state and never overloaded: a live timer
    /// while a night runs, last night's length otherwise, and — only when there is no night
    /// to show a length for — the time an armed night opens.
    ///
    /// `Text(_, style: .timer)` is why this does not need a timeline reload every second:
    /// the system redraws the text, the widget process stays asleep.
    @ViewBuilder
    private func readout(alignment: HorizontalAlignment, size: CGFloat) -> some View {
        Group {
            if isRecording, let start = snapshot.startedAt {
                Text(start, style: .timer)
                    .font(.system(size: size, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(WidgetTheme.cream)
            } else if let seconds = snapshot.lastNightSeconds {
                Text(WidgetSnapshot.durationLabel(seconds: seconds))
                    .font(.system(size: size, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(WidgetTheme.cream)
            } else if let armed = snapshot.armedStartsAt {
                // "Starts 00:30" — the one state-specific fact, shown only in the slot no
                // length could fill. A night that is booked but has never recorded yet must
                // not read "No night yet": that is the answer an idle tile gives.
                Text("Starts \(armed, style: .time)")
                    .font(.system(size: size * 0.66, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(WidgetTheme.gold)
            } else {
                Text("No night yet")
                    .font(.system(size: size * 0.62, weight: .medium, design: .rounded))
                    .foregroundStyle(WidgetTheme.cream.opacity(0.75))
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .multilineTextAlignment(alignment == .leading ? .leading : .center)
        .frame(maxWidth: .infinity, alignment: alignment == .leading ? .leading : .center)
    }

    /// Says what the tile is doing and what a tap will do — the app's own wording
    /// ("Listening", "Start now"), shortened to a caption that fits one line.
    private var caption: some View {
        Text(captionText)
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .tracking(0.2)
            .foregroundStyle(captionColor)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }

    private var captionText: String {
        switch snapshot.phase {
        case .recording: return "Listening · tap to stop"
        case .armed: return "Armed · tap to start now"
        case .idle: return snapshot.lastNightSeconds == nil ? "Tap the moon to start" : "Last night · tap to start"
        }
    }

    private var captionColor: Color {
        switch snapshot.phase {
        case .recording: return WidgetTheme.coral
        case .armed: return WidgetTheme.gold
        case .idle: return WidgetTheme.cream.opacity(0.72)
        }
    }
}

// MARK: - Moon

/// The crescent's three fills, mirroring `Theme.moon(_:)`, `Theme.goldGradient` and
/// `Theme.listening` — the same three the app's `MoonButton` uses for idle, armed and
/// listening. A state rather than an `isRecording: Bool` because two states collapsed into
/// one is exactly how the small tile lost the armed night: it rendered identically to idle.
enum MoonState {
    case idle
    case armed
    case recording

    var gradient: LinearGradient {
        switch self {
        case .idle: return WidgetTheme.moonGradient
        case .armed: return WidgetTheme.goldGradient
        case .recording: return WidgetTheme.listeningGradient
        }
    }

    var halo: Color {
        switch self {
        case .idle: return WidgetTheme.violet
        case .armed: return WidgetTheme.gold
        case .recording: return WidgetTheme.coral
        }
    }
}

/// `MoonButton`, still: same crescent, same fills, warmed while listening. No breathe and
/// no level response — a widget that animates is a battery question, and the app is one tap
/// away for the living version.
struct MoonMark: View {
    let state: MoonState
    var size: CGFloat = 68

    var body: some View {
        Image(systemName: "moon.fill")
            .font(.system(size: size))
            .foregroundStyle(AnyShapeStyle(state.gradient))
            .shadow(color: state.halo.opacity(0.45), radius: size * 0.18, y: 4)
            .offset(x: -1, y: -1)
            .accessibilityHidden(true)
    }
}

// MARK: - The button

private extension View {
    /// One tap target, two intents. While a night runs the press stops it; otherwise it
    /// starts one (opening the app, which is the only process allowed a microphone).
    @ViewBuilder
    func widgetAction(isRecording: Bool, phase: WidgetSnapshot.Phase) -> some View {
        if isRecording {
            Button(intent: StopRecordingIntent()) { self }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop recording")
        } else {
            Button(intent: StartRecordingIntent()) { self }
                .buttonStyle(.plain)
                .accessibilityLabel(phase == .armed ? "Start recording now" : "Start recording")
        }
    }
}
