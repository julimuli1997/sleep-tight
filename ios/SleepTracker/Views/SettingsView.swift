import SwiftUI

/// Local settings only. The backend's URL field and the account section are gone
/// with the backend: the app has no server to point at and no account to hold.
struct SettingsView: View {
    @EnvironmentObject var sessionManager: SleepSessionManager

    /// The whole settings surface of the feature: one switch.
    private var armingToggle: Binding<Bool> {
        Binding(
            get: { sessionManager.armingEnabled },
            set: { on in
                var updated = sessionManager.policy
                updated.mode = on ? .scheduled : .manual
                sessionManager.applyPolicy(updated)
            }
        )
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()

                Form {
                    Section {
                        identity
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 10, trailing: 20))
                    }

                    Section {
                        Toggle("Scheduled nights", isOn: armingToggle)
                    } header: {
                        Text("Recording")
                    } footer: {
                        Text(sessionManager.armingEnabled
                             ? "Pick the window with the star on the Sleep tab. Off: tapping the moon records immediately."
                             : "Off: tapping the moon starts recording immediately, exactly as before.")
                    }

                    Section {
                        NavigationLink {
                            AISettingsView()
                        } label: {
                            LabeledContent("AI Model", value: providerSummary)
                        }
                    } header: {
                        Text("Analysis")
                    } footer: {
                        Text("A night is analysed on request from the Sleep tab. Only a text payload leaves this iPhone — never the audio.")
                    }

                    Section("About") {
                        LabeledContent("Audio detection", value: "Event-based")
                        LabeledContent("Sample rate", value: "16 kHz mono")
                        LabeledContent("Clip duration", value: "30s per event")
                        LabeledContent("Where it stays", value: "This iPhone")
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .tint(Theme.indigo)
        }
    }

    /// "Not configured" is worth saying out loud: without a key every analysis fails
    /// with the same message, and the reason belongs one tap away from where it is set.
    private var providerSummary: String {
        let config = LocalSettings.config()
        guard config.hasKey else { return "Not configured" }
        return "\(config.provider) · \(config.model)"
    }

    private var identity: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(Theme.accent)
                    .frame(width: 52, height: 52)
                    .shadow(color: Theme.indigo.opacity(0.30), radius: 12, y: 5)
                Image(systemName: "moon.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(Theme.cream)
                    .offset(x: -1)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("Sleep Tight")
                    .font(.system(.headline, design: .rounded))
                Text("On-device sleep analysis")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Text(AppVersion.display)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
    }
}
