import SwiftUI

/// Field-by-field control over what may go into a model request. The switch is
/// enforced in `PayloadBuilder`: turning something off means the field is never
/// serialised, not merely hidden in this UI.
struct PrivacyView: View {
    @State private var policy: PrivacyPolicy
    @State private var saveState: SaveState = .idle
    @State private var isLoaded = false
    @Environment(\.colorScheme) private var scheme
    private let onChange: (PrivacyPolicy) -> Void

    private enum SaveState: Equatable {
        case idle, saving, saved, failed(String)
    }

    init(policy: PrivacyPolicy, onChange: @escaping (PrivacyPolicy) -> Void) {
        _policy = State(initialValue: policy)
        self.onChange = onChange
    }

    var body: some View {
        ZStack {
            AppBackground()

            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel(text: "Included in the request")
                        VStack(alignment: .leading, spacing: Space.m) {
                            Toggle("Transcripts", isOn: $policy.transcripts)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                                .accessibilityHint("Words recognised in clips. Off, the model only learns that an event happened.")
                            Toggle("Event list", isOn: $policy.eventDetails)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                                .accessibilityHint("One line per event: type, time, length.")
                            Toggle("Acoustic metrics", isOn: $policy.acousticMetrics)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                                .accessibilityHint("Loudness, spectral centroid and band balance per event.")
                            Toggle("Movement data", isOn: $policy.motion)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                                .accessibilityHint("Sample count and movement index from the accelerometer.")
                            Toggle("Session times", isOn: $policy.sessionTimes)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                                .accessibilityHint("When you slept, including night length.")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card(padding: Space.xl)

                        // The legend is prose, not a row: it belongs under the card.
                        VStack(alignment: .leading, spacing: Space.xs) {
                            caption("Transcripts — words recognised in clips. Off, the model only learns that an event happened.")
                            caption("Event list — one line per event: type, time, length.")
                            caption("Acoustic metrics — loudness, spectral centroid and band balance per event.")
                            caption("Movement data — sample count and movement index from the accelerometer.")
                            caption("Session times — when you slept, including night length.")
                        }
                    }

                    VStack(alignment: .leading, spacing: Space.s) {
                        Toggle("Relative times only", isOn: $policy.redactTimes)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                            .disabled(!(policy.sessionTimes || policy.eventDetails))
                            .card(padding: Space.xl)
                        caption("Times become offsets like +2h13m from the start of the night instead of clock times, so the model can still reason about ordering without knowing when you sleep.")
                    }

                    if policy.sendsNothing {
                        Label(
                            "Every category is off. Asking the model will be refused rather than sending an empty request.",
                            systemImage: "exclamationmark.triangle"
                        )
                        .font(TypeScale.body.font)
                        .foregroundStyle(Theme.ink(.coralText, scheme))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card(padding: Space.xl)
                    }

                    VStack(alignment: .leading, spacing: Space.s) {
                        Group {
                            switch saveState {
                            case .idle:
                                Text("Changes save automatically.")
                                    .font(TypeScale.caption.font)
                                    .foregroundStyle(.secondary)
                            case .saving:
                                Label("Saving…", systemImage: "arrow.triangle.2.circlepath")
                                    .font(TypeScale.caption.font)
                                    .foregroundStyle(.secondary)
                            case .saved:
                                Label("Saved", systemImage: "checkmark.circle")
                                    .font(TypeScale.caption.font)
                                    .foregroundStyle(.secondary)
                            case .failed(let message):
                                Label(message, systemImage: "xmark.circle")
                                    .font(TypeScale.caption.font)
                                    .foregroundStyle(Theme.ink(.coralText, scheme))
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card(padding: Space.xl)
                        caption("History → a session → \u{201C}What was sent\u{201D} shows the exact JSON that left the machine.")
                    }
                }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.l)
                .padding(.bottom, Space.xl)
            }
        }
        .navigationTitle("What gets sent")
        .navigationBarTitleDisplayMode(.inline)
        .task { refresh() }
        .onChange(of: policy) { _, newValue in
            // assigning the stored policy on open must not write it back
            guard isLoaded else { return }
            onChange(newValue)
            save(newValue)
        }
    }

    /// A card's footer prose: a caption under the card, never inside it.
    private func caption(_ text: String) -> some View {
        Text(text)
            .font(TypeScale.caption.font)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func refresh() {
        policy = LocalSettings.policy()
        isLoaded = true
    }

    /// Saves to `UserDefaults` — there is no server to accept it any more, so the
    /// only failure left is "could not encode", which `LocalSettings.save` swallows.
    /// `SaveState` stays because it is the one place the screen can say "yes, that
    /// took" instead of leaving the user guessing.
    private func save(_ value: PrivacyPolicy) {
        saveState = .saving
        LocalSettings.save(value)
        saveState = .saved
    }
}

/// Shows the exact payload the backend would send (or did send) to the model.
struct PayloadView: View {
    let payload: JSONValue
    var caption: String = "This is the exact JSON the backend puts on the wire. Fields that are absent were turned off."
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let text = prettyJSON
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                Text(caption)
                    .font(TypeScale.caption.font)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(text)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.m)
                    // A payload that changes in place fades; the block keeps its slot and
                    // its leading alignment, so no line travels.
                    .contentTransition(.opacity)
                    .animation(Motion.animation(.swap, reduceMotion: reduceMotion), value: text)
                    // The brand's field fill, not `secondarySystemBackground`: this view
                    // is pushed from a sheet that now sits on the gradient, and an opaque
                    // system grey was the last block of another palette on it.
                    .background(Theme.fieldFill(scheme))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
            }
            .padding(Space.l)
        }
        .background(AppBackground())
        .navigationTitle("Payload")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var prettyJSON: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(payload),
              let text = String(data: data, encoding: .utf8) else {
            return payload.prettyPrinted
        }
        return text
    }
}
