import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var apiClient: APIClient
    @EnvironmentObject var sessionManager: SleepSessionManager
    @State private var apiURL = ""
    @State private var showSavedAlert = false

    /// The whole settings surface of the feature: one switch and one time.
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

    private var startTime: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(
                    bySettingHour: sessionManager.policy.startHour,
                    minute: sessionManager.policy.startMinute,
                    second: 0,
                    of: Date()
                ) ?? Date()
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                var updated = sessionManager.policy
                updated.startHour = parts.hour ?? 1
                updated.startMinute = parts.minute ?? 0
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

                    Section("Backend") {
                        TextField("API URL", text: $apiURL)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                            .onAppear { apiURL = apiClient.apiBaseURL }
                        Button("Save URL") {
                            apiClient.updateAPIURL(apiURL)
                            showSavedAlert = true
                        }
                    }

                    Section {
                        Toggle("Start automatically", isOn: armingToggle)
                        if sessionManager.armingEnabled {
                            DatePicker("Start at", selection: startTime, displayedComponents: .hourAndMinute)
                        }
                    } header: {
                        Text("Recording")
                    } footer: {
                        Text(sessionManager.armingEnabled
                             ? "The night is armed when you tap the moon; recording begins at \(sessionManager.policy.startLabel)."
                             : "Off: tapping the moon starts recording immediately, exactly as before.")
                    }

                    Section("Account") {
                        LabeledContent("Status", value: apiClient.isAuthenticated ? "Authenticated" : "Not logged in")
                        if apiClient.isAuthenticated {
                            Button("Logout", role: .destructive) { apiClient.logout() }
                        }
                    }

                    Section {
                        NavigationLink { AISettingsView() } label: { Label("AI model & API key", systemImage: "sparkles") }
                        NavigationLink { PrivacyView(policy: .default) { _ in } } label: { Label("What gets sent", systemImage: "hand.raised") }
                    } header: {
                        Text("Intelligence")
                    } footer: {
                        Text("Bring your own model. The request goes from your backend to your provider — nothing else is involved.")
                    }

                    Section("About") {
                        LabeledContent("Audio detection", value: "Event-based")
                        LabeledContent("Sample rate", value: "16 kHz mono")
                        LabeledContent("Clip duration", value: "30s per event")
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .tint(Theme.indigo)
            .alert("Saved", isPresented: $showSavedAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Backend URL updated")
            }
        }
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
                Text("Self-hosted sleep analysis")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Text("0.1.0")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
    }
}
