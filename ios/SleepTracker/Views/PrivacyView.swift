import SwiftUI

/// Field-by-field control over what may go into a model request. The switch is
/// enforced in `PayloadBuilder`: turning something off means the field is never
/// serialised, not merely hidden in this UI.
struct PrivacyView: View {
    @State private var policy: PrivacyPolicy
    @State private var saveState: SaveState = .idle
    @State private var isLoaded = false
    private let onChange: (PrivacyPolicy) -> Void

    private enum SaveState: Equatable {
        case idle, saving, saved, failed(String)
    }

    init(policy: PrivacyPolicy, onChange: @escaping (PrivacyPolicy) -> Void) {
        _policy = State(initialValue: policy)
        self.onChange = onChange
    }

    var body: some View {
        Form {
            Section {
                Toggle("Transcripts", isOn: $policy.transcripts)
                Toggle("Event list", isOn: $policy.eventDetails)
                Toggle("Acoustic metrics", isOn: $policy.acousticMetrics)
                Toggle("Movement data", isOn: $policy.motion)
                Toggle("Session times", isOn: $policy.sessionTimes)
            } header: {
                SectionLabel(text: "Included in the request")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Transcripts — words recognised in clips. Off, the model only learns that an event happened.")
                    Text("Event list — one line per event: type, time, length.")
                    Text("Acoustic metrics — loudness, spectral centroid and band balance per event.")
                    Text("Movement data — sample count and movement index from the accelerometer.")
                    Text("Session times — when you slept, including night length.")
                }
            }
            .formSurface()

            Section {
                Toggle("Relative times only", isOn: $policy.redactTimes)
                    .disabled(!(policy.sessionTimes || policy.eventDetails))
            } footer: {
                Text("Times become offsets like +2h13m from the start of the night instead of clock times, so the model can still reason about ordering without knowing when you sleep.")
            }
            .formSurface()

            if policy.sendsNothing {
                Section {
                    Label(
                        "Every category is off. Asking the model will be refused rather than sending an empty request.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.callout)
                    .foregroundStyle(Theme.goldInk)
                }
                .formSurface()
            }

            Section {
                switch saveState {
                case .idle:
                    Text("Changes save automatically.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                case .saving:
                    Label("Saving…", systemImage: "arrow.triangle.2.circlepath")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                case .saved:
                    Label("Saved", systemImage: "checkmark.circle")
                        .font(.footnote)
                        .foregroundStyle(Theme.mint)
                case .failed(let message):
                    Label(message, systemImage: "xmark.circle")
                        .font(.footnote)
                        .foregroundStyle(Theme.coral)
                }
            } footer: {
                Text("History → a session → \u{201C}What was sent\u{201D} shows the exact JSON that left the machine.")
            }
            .formSurface()
        }
        .scrollContentBackground(.hidden)
        .background(AppBackground())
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
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(caption)
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Text(prettyJSON)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    // A payload that changes in place fades; the block keeps its slot and
                    // its leading alignment, so no line travels.
                    .contentTransition(.opacity)
                    .animation(Motion.animation(.swap, reduceMotion: reduceMotion), value: prettyJSON)
                    // The brand's field fill, not `secondarySystemBackground`: this view
                    // is pushed from a sheet that now sits on the gradient, and an opaque
                    // system grey was the last block of another palette on it.
                    .background(Theme.fieldFill(scheme))
                    .clipShape(RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
            }
            .padding()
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
