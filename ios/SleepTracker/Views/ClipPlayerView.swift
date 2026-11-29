import SwiftUI

/// Inline player for one clip, with the sleep timer attached to it.
///
/// Deliberately not a separate screen: replay happens while reading the night's
/// findings, so the clip has to be playable from the session detail view.
struct ClipPlayerView: View {
    @ObservedObject var player: ClipPlayer
    @ObservedObject var timer: SleepTimerController
    @Environment(\.colorScheme) private var scheme

    let title: String
    let subtitle: String

    @State private var isScrubbing = false
    @State private var scrubPosition: Double = 0
    /// The countdown ring and its label grow together: the label's point size is
    /// derived from `ringDiameter`, so a larger ring always carries larger digits.
    /// The ring itself is clamped so the header still fits the sheet width.
    @ScaledMetric(relativeTo: .caption) private var ringBaseDiameter: CGFloat = 52

    private var ringDiameter: CGFloat { min(max(ringBaseDiameter, 52), 72) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            scrubber
            transport
        }
        .padding(.vertical, 4)
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if timer.isRunning {
                countdownRing
            }
        }
    }

    private var countdownRing: some View {
        ZStack {
            Circle().stroke(Theme.ink(.indigo, scheme).opacity(0.15), lineWidth: 4)
            Circle()
                .trim(from: 0, to: timer.progress)
                .stroke(Theme.ink(.indigo, scheme), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(timer.format(timer.remaining))
                // Capped at 15 pt so "120:00" still fits one line inside the 72 pt ring.
                .font(.system(size: min(ringDiameter * 0.21, 15), weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(timer.isFading ? Theme.ink(.coralText, scheme) : .primary)
        }
        .frame(width: ringDiameter, height: ringDiameter)
        .accessibilityLabel("Sleep timer, \(timer.format(timer.remaining)) remaining")
    }

    // MARK: - Scrubber

    private var scrubber: some View {
        VStack(spacing: 2) {
            Slider(
                value: Binding(
                    get: { isScrubbing ? scrubPosition : player.position },
                    set: { scrubPosition = $0 }
                ),
                in: 0...max(player.duration, 0.1),
                onEditingChanged: { editing in
                    if editing {
                        isScrubbing = true
                        scrubPosition = player.position
                    } else {
                        player.seek(to: scrubPosition)
                        isScrubbing = false
                    }
                }
            )
            .disabled(player.duration == 0)

            HStack {
                Text(player.format(isScrubbing ? scrubPosition : player.position))
                Spacer()
                Text(player.duration > 0 ? player.format(player.duration) : "—")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    // MARK: - Transport

    private var transport: some View {
        HStack(spacing: 18) {
            Button {
                player.skip(by: -10)
            } label: {
                Image(systemName: "gobackward.10")
            }
            .disabled(player.duration == 0)

            Button {
                Task { await player.toggle() }
            } label: {
                Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(Theme.ink(.indigo, scheme))
            }
            .disabled(player.duration == 0)

            Button {
                player.skip(by: 10)
            } label: {
                Image(systemName: "goforward.10")
            }
            .disabled(player.duration == 0)

            Spacer()

            speedMenu
            timerMenu
        }
        .buttonStyle(.plain)
    }

    private var speedMenu: some View {
        Menu {
            ForEach([0.5, 1.0, 1.5, 2.0], id: \.self) { rate in
                Button {
                    player.speed = Float(rate)
                } label: {
                    if player.speed == Float(rate) {
                        Label(rateLabel(rate), systemImage: "checkmark")
                    } else {
                        Text(rateLabel(rate))
                    }
                }
            }
        } label: {
            Label(rateLabel(Double(player.speed)), systemImage: "speedometer")
                .font(.caption.weight(.medium))
        }
    }

    private var timerMenu: some View {
        Menu {
            ForEach(SleepTimerController.presets, id: \.self) { minutes in
                Button("\(minutes) min") { timer.start(minutes: minutes) }
            }
            if timer.isRunning {
                Divider()
                Button("Stop timer", role: .destructive) { timer.cancel() }
            }
        } label: {
            Label(timer.isRunning ? timer.format(timer.remaining) : "Timer", systemImage: "moon.zzz")
                .font(.caption.weight(.medium))
        }
    }

    private func rateLabel(_ rate: Double) -> String {
        rate == 1.0 ? "1×" : "\(rate.formatted(.number.precision(.fractionLength(0...1))))×"
    }
}
