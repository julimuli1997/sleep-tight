import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var apiClient: APIClient
    @State private var apiURL = ""
    @State private var showSavedAlert = false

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
