import SwiftUI

/// Provider + model + API key. The key is write-only: it goes up on save and the
/// backend only reports back whether one exists and its last four characters.
struct AISettingsView: View {
    @EnvironmentObject var apiClient: APIClient

    @State private var providers: [ProviderPreset] = []
    @State private var saved: [String: SavedProviderConfig] = [:]
    @State private var provider = "openai"
    @State private var model = ""
    @State private var baseURL = ""
    @State private var apiKey = ""
    @State private var hasStoredKey = false
    @State private var keyHint: String?
    @State private var removeKey = false
    @State private var privacy = PrivacyPolicy.default

    @State private var isLoading = true
    @State private var isSaving = false
    @State private var isTesting = false
    @State private var testSummary: String?
    @State private var errorMessage: String?

    private var preset: ProviderPreset? {
        providers.first { $0.id == provider }
    }

    var body: some View {
        Form {
            Section {
                Picker("Provider", selection: $provider) {
                    ForEach(providers) { preset in
                        Text(preset.label).tag(preset.id)
                    }
                }
                .onChange(of: provider) { _, newValue in applyPreset(newValue) }

                TextField("Model", text: $model)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)

                if preset?.id == "custom" || preset?.id == "ollama" {
                    TextField("Base URL", text: $baseURL)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
            } header: {
                Text("Model")
            } footer: {
                Text("Any OpenAI-compatible endpoint works — OpenAI, OpenRouter, Groq, Together, vLLM, LM Studio or Ollama. Anthropic uses its own API shape.")
            }

            Section {
                if hasStoredKey {
                    LabeledContent("Stored for \(preset?.label ?? provider)", value: keyHint ?? "••••")
                    SecureField("Replace with a new key", text: $apiKey)
                    Toggle("Remove stored key", isOn: $removeKey)
                } else {
                    SecureField("API key", text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            } header: {
                Text("API key")
            } footer: {
                Text("Passed to \(apiClient.apiBaseURL), encrypted at rest there, and used only when you ask the model about a session. It is never sent back to this app.")
            }

            Section {
                Button {
                    Task { await save() }
                } label: {
                    HStack {
                        Text(isSaving ? "Saving…" : "Save")
                        if isSaving { Spacer(); ProgressView() }
                    }
                }
                .disabled(isSaving || model.trimmingCharacters(in: .whitespaces).isEmpty)

                Button {
                    Task { await testConnection() }
                } label: {
                    HStack {
                        Text(isTesting ? "Testing…" : "Test connection")
                        if isTesting { Spacer(); ProgressView() }
                    }
                }
                .disabled(isTesting || isSaving || (preset?.needsKey == true && !hasStoredKey && apiKey.isEmpty))
            }

            if let testSummary {
                Section("Last test") {
                    Text(testSummary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .font(.callout)
                        .foregroundStyle(.red)
                }
            }

            Section {
                NavigationLink {
                    PrivacyView(policy: privacy) { updated in
                        privacy = updated
                    }
                } label: {
                    LabeledContent("What gets sent", value: privacy.sendsNothing ? "Nothing" : "Custom")
                }
            } footer: {
                Text("Choose field by field what leaves this Mac when a session is analysed.")
            }
        }
        .navigationTitle("AI Model")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .overlay {
            if isLoading {
                ProgressView()
            }
        }
    }

    // MARK: - Actions

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let settings = try await apiClient.loadSettings()
            providers = settings.providers
            saved = settings.saved
            provider = settings.llm.provider
            model = settings.llm.model
            baseURL = settings.llm.baseURL
            hasStoredKey = settings.llm.hasKey
            keyHint = settings.llm.keyHint
            privacy = settings.privacy
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Switching providers restores whatever that provider already has stored,
    /// so hopping between them never means re-typing a key.
    private func applyPreset(_ id: String) {
        guard let preset = providers.first(where: { $0.id == id }) else { return }
        if let stored = saved[id] {
            model = stored.model.isEmpty ? preset.model : stored.model
            baseURL = stored.baseURL.isEmpty ? preset.baseURL : stored.baseURL
            hasStoredKey = stored.hasKey
            keyHint = stored.keyHint
        } else {
            model = preset.model
            baseURL = preset.baseURL
            hasStoredKey = false
            keyHint = nil
        }
        apiKey = ""
        removeKey = false
        testSummary = nil
        errorMessage = nil
    }

    private func save() async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }

        let key: String?
        if removeKey, hasStoredKey {
            key = ""
        } else if apiKey.isEmpty {
            key = nil
        } else {
            key = apiKey
        }

        do {
            let updated = try await apiClient.saveLLM(
                provider: provider, model: model, baseURL: baseURL, apiKey: key
            )
            hasStoredKey = updated.hasKey
            keyHint = updated.keyHint
            saved[updated.provider] = SavedProviderConfig(
                model: updated.model,
                baseURL: updated.baseURL,
                hasKey: updated.hasKey,
                keyHint: updated.keyHint
            )
            apiKey = ""
            removeKey = false
            testSummary = "Saved. Provider \(updated.provider), model \(updated.model)."
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func testConnection() async {
        isTesting = true
        errorMessage = nil
        testSummary = nil
        defer { isTesting = false }
        do {
            let result = try await apiClient.testLLM()
            testSummary = "\(result.ok ? "Reached" : "No reply from") \(result.provider) · "
                + "\(result.model) · \(result.latencyMS) ms · \"\(result.reply)\""
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
