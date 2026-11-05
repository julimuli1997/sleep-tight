import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var apiClient: APIClient
    @State private var apiURL = ""
    @State private var showSavedAlert = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Backend") {
                    TextField("API URL", text: $apiURL).autocorrectionDisabled().textInputAutocapitalization(.never).onAppear { apiURL = apiClient.apiBaseURL }
                    Button("Save URL") { apiClient.updateAPIURL(apiURL); showSavedAlert = true }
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
                } header: { Text("Intelligence") } footer: {
                    Text("Bring your own model. The request goes from your backend to your provider — nothing else is involved.")
                }
                Section("About") {
                    LabeledContent("Version", value: "0.1.0")
                    LabeledContent("Audio detection", value: "Event-based")
                    LabeledContent("Sample rate", value: "16 kHz mono")
                    LabeledContent("Clip duration", value: "30s per event")
                }
            }
            .navigationTitle("Settings")
            .alert("Saved", isPresented: $showSavedAlert) { Button("OK", role: .cancel) {} } message: { Text("Backend URL updated") }
        }
    }
}
