import SwiftUI

/// Field-by-field control over what the backend is allowed to put in a model
/// request. The switch is enforced server-side — turning something off means the
/// field is never serialised, not merely hidden in this UI.
struct PrivacyView: View {
    @EnvironmentObject var apiClient: APIClient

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
                Text("Included in the request")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Transcripts — words recognised in clips. Off, the model only learns that an event happened.")
                    Text("Event list — one line per event: type, time, length.")
                    Text("Acoustic metrics — loudness, spectral centroid and band balance per event.")
                    Text("Movement data — sample count and movement index from the accelerometer.")
                    Text("Session times — when you slept, including night length.")
                }
            }

            Section {
                Toggle("Relative times only", isOn: $policy.redactTimes)
                    .disabled(!(policy.sessionTimes || policy.eventDetails))
            } footer: {
                Text("Times become offsets like +2h13m from the start of the night instead of clock times, so the model can still reason about ordering without knowing when you sleep.")
            }

            if policy.sendsNothing {
                Section {
                    Label(
                        "Every category is off. Asking the model will be refused rather than sending an empty request.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.callout)
                    .foregroundStyle(.orange)
                }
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
                        .foregroundStyle(.green)
                case .failed(let message):
                    Label(message, systemImage: "xmark.circle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            } footer: {
                Text("History → a session → \u{201C}What was sent\u{201D} shows the exact JSON that left the machine.")
            }
        }
        .navigationTitle("What gets sent")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
        .onChange(of: policy) { _, newValue in
            // assigning the stored policy on open must not write it back
            guard isLoaded else { return }
            onChange(newValue)
            Task { await save(newValue) }
        }
    }

    private func refresh() async {
        if let settings = try? await apiClient.loadSettings() {
            policy = settings.privacy
        }
        isLoaded = true
    }

    private func save(_ value: PrivacyPolicy) async {
        saveState = .saving
        do {
            _ = try await apiClient.savePrivacy(value)
            saveState = .saved
        } catch {
            saveState = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }
}

/// Shows the exact payload the backend would send (or did send) to the model.
struct PayloadView: View {
    let payload: JSONValue
    var caption: String = "This is the exact JSON the backend puts on the wire. Fields that are absent were turned off."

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
                    .background(Color(.secondarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .padding()
        }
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
