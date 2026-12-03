import SwiftUI

/// Provider + model + API key, stored on this device.
///
/// The key is write-only in the UI: it goes into the Keychain on save and the screen
/// only ever reports back whether one exists and its last four characters. Nothing
/// here talks to a server — the values go straight to `LocalSettings`, and the test
/// button is one request to the provider the user configured.
struct AISettingsView: View {
    @State private var providers: [ProviderPreset] = ProviderPreset.catalog
    @State private var saved: [String: SavedProviderConfig] = [:]
    @State private var provider = LocalSettings.config().provider
    @State private var model = LocalSettings.config().model
    @State private var baseURL = LocalSettings.config().baseURL
    @State private var apiKey = ""
    @State private var hasStoredKey = LocalSettings.config().hasKey
    @State private var keyHint: String?
    @State private var removeKey = false
    /// Manual speech endpoint. Its key is a different Keychain account from the chat
    /// provider key and is never seeded from it.
    @State private var speechBaseURL = LocalSettings.speechBaseURL()
    @State private var speechKey = ""
    @State private var hasStoredSpeechKey = LocalSettings.hasSpeechKey
    @State private var speechKeyHint = LocalSettings.speechKeyHint()
    /// Mirrors the provider key's "Remove stored key": without a way out, a stored
    /// speech key could only be replaced, never taken off the device.
    @State private var removeSpeechKey = false
    @State private var privacy = LocalSettings.policy()
    /// Opt-in, persisted outside the saved config so flipping it is immediate and never
    /// waits for "Save". Off until the user confirms the consent sheet.
    @State private var autoAnalyze = LocalSettings.autoAnalyze
    @State private var showsAutoConsent = false

    @State private var isLoading = true
    @State private var isSaving = false
    @State private var isTesting = false
    @State private var testSummary: String?
    @State private var errorMessage: String?
    /// Model ids discovered from the provider. Empty means "use the field": no list was
    /// fetched, or the provider returned none.
    @State private var modelOptions: [String] = []
    @State private var isFetchingModels = false
    /// One caption line under the model row. Fixed copy only — never a provider body.
    @State private var modelListNotice: String?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var auth: AuthStore

    private var preset: ProviderPreset? {
        providers.first { $0.id == provider }
    }

    /// What is actually in the Keychain, for the test button: the test uses what is
    /// saved, not what is currently typed into the field.
    private var storedKey: String? { LocalSettings.apiKey() }

    /// The switch writes only through the consent sheet. Turning it on opens the sheet
    /// and leaves both the control and the stored value off; only the sheet's confirm
    /// enables it. Turning it off is immediate.
    private var autoAnalyzeBinding: Binding<Bool> {
        Binding(
            get: { autoAnalyze },
            set: { isOn in
                if isOn, !autoAnalyze {
                    showsAutoConsent = true
                } else if !isOn {
                    autoAnalyze = false
                    LocalSettings.setAutoAnalyze(false)
                }
            }
        )
    }

    var body: some View {
        ZStack {
            AppBackground()

            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    Text(auth.isAuthenticated && !auth.isOffline
                         ? "Signed in: analysis runs on your server. The provider below is used only in local mode."
                         : "Local mode: analysis uses the provider and key below on this iPhone.")
                        .font(TypeScale.caption.font)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel(text: "Model")
                        VStack(alignment: .leading, spacing: Space.m) {
                            providerRow

                            modelRow
                            modelRefreshRow

                            if preset?.id == "ollama" {
                                // "Base URL" is jargon only one audience uses, so the field is
                                // named in plain words and shows the shape as its placeholder.
                                // The caption is not decoration: a `TextField`'s own label is
                                // only a placeholder here, so without it the row is an
                                // anonymous URL once something is typed.
                                VStack(alignment: .leading, spacing: Space.xs) {
                                    Text("Server address")
                                        .font(TypeScale.caption.font)
                                        .foregroundStyle(.secondary)
                                    field {
                                        TextField("https://api.openai.com/v1", text: $baseURL)
                                            .keyboardType(.URL)
                                            .autocorrectionDisabled()
                                            .textInputAutocapitalization(.never)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card(padding: Space.xl)
                        // Replaces the generic hint, because at an unencrypted address the
                        // generic one is the only thing on this screen that would still be
                        // cheerful.
                        caption(modelFooter)
                    }

                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel(text: "API key")
                        VStack(alignment: .leading, spacing: Space.m) {
                            if hasStoredKey {
                                storedKeyRow
                                field {
                                    SecureField("Replace with a new key", text: $apiKey)
                                }
                                Toggle("Remove stored key", isOn: $removeKey)
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            } else {
                                field {
                                    SecureField("API key", text: $apiKey)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card(padding: Space.xl)
                        // The key footer switches, it does not append: the old sentence
                        // promised the key is "sent only to \(hostLabel)", and under the
                        // transport policy it is not sent there at all.
                        caption(keyFooter)
                    }

                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel(text: "Speech to text")
                        VStack(alignment: .leading, spacing: Space.m) {
                            VStack(alignment: .leading, spacing: Space.xs) {
                                Text("Address")
                                    .font(TypeScale.caption.font)
                                    .foregroundStyle(.secondary)
                                field {
                                    TextField("https://api.deepseek.com", text: $speechBaseURL)
                                        .keyboardType(.URL)
                                        .autocorrectionDisabled()
                                        .textInputAutocapitalization(.never)
                                }
                            }
                            if hasStoredSpeechKey {
                                LabeledContent("Stored key", value: speechKeyHint ?? "••••")
                                    .frame(minHeight: 44)
                                field {
                                    SecureField("Replace with a new key", text: $speechKey)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                }
                                Toggle("Remove stored speech key", isOn: $removeSpeechKey)
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            } else {
                                field {
                                    SecureField("Speech API key", text: $speechKey)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card(padding: Space.xl)
                        // The one sentence that separates the two destinations, plus the
                        // price the estimate is derived from — labelled here, next to the
                        // field it belongs to, instead of buried in the player.
                        caption("Clips go to this address, and only when you tap Transcribe. Your model provider never receives audio. Cost estimates use this app's list price, \(SpeechTranscriptionService.priceLabel); your provider may bill differently.")
                    }

                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel(text: "Automatic analysis")
                        Toggle("Analyze each night automatically", isOn: autoAnalyzeBinding)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                            .card(padding: Space.xl)
                            .disabled(!hasStoredKey)
                        // The switch is only meaningful with a key, so it is not offered
                        // without one — and the caption says why, rather than leaving a
                        // dead control.
                        caption(hasStoredKey
                                ? "Each morning, after a night is saved, this iPhone sends your provider a motion summary, sound-level metrics and the session times — no transcript, no event list and no audio. It runs without a tap. Transcripts and event detail stay manual, and nothing is sent while this is off."
                                : "Add a key first.")
                    }

                    VStack(alignment: .leading, spacing: Space.s) {
                        VStack(spacing: Space.m) {
                            Button {
                                save()
                            } label: {
                                actionLabel(isSaving ? "Saving…" : "Save", busy: isSaving)
                            }
                            .buttonStyle(PrimaryButtonStyle())
                            .disabled(isSaving || model.trimmingCharacters(in: .whitespaces).isEmpty)

                            Button {
                                Task { await testConnection() }
                            } label: {
                                actionLabel(isTesting ? "Testing…" : "Test connection", busy: isTesting)
                            }
                            .buttonStyle(SoftButtonStyle())
                            .disabled(isTesting || isSaving || (preset?.needsKey == true && !hasStoredKey && apiKey.isEmpty))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card(padding: Space.xl)
                        // State-dependent, like the two captions above: at an unencrypted
                        // address the key is not sent, so "uses the stored key" is false
                        // there, and a 401 is the expected answer rather than a broken
                        // button.
                        caption(isCleartextNonLoopback
                                ? "Checks reachability only — no key, no night's data. A 401 here means the server wants a key this address can't carry."
                                : (hasStoredKey
                                   ? "Testing uses the saved settings and the stored key."
                                   : "Testing uses the saved settings. Save a key first if the provider needs one."))
                    }

                    if let testSummary {
                        VStack(alignment: .leading, spacing: Space.s) {
                            SectionLabel(text: "Last test")
                            Text(testSummary)
                                .font(TypeScale.caption.font)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .card(padding: Space.xl)
                        }
                    }

                    if let errorMessage {
                        // Beside the action it describes, not in a banner away from it.
                        Label(errorMessage, systemImage: "exclamationmark.circle")
                            .font(TypeScale.caption.font)
                            .foregroundStyle(Theme.ink(.coralText, scheme))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    VStack(alignment: .leading, spacing: Space.s) {
                        NavigationLink {
                            PrivacyView(policy: privacy) { updated in
                                privacy = updated
                            }
                        } label: {
                            sendsRow
                        }
                        .buttonStyle(.plain)
                        .card(padding: Space.xl)
                        caption("Choose field by field what leaves this iPhone when a session is analysed.")
                    }
                }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.l)
                .padding(.bottom, Space.xl)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle("AI Model")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Theme.indigo)
        .task { load() }
        .sheet(isPresented: $showsAutoConsent) {
            AutoAnalysisConsentSheet(
                onConfirm: confirmAutoAnalyze,
                onCancel: cancelAutoAnalyze
            )
        }
        .overlay {
            if isLoading {
                ProgressView()
            }
        }
    }

    // MARK: - Rows

    private var providerRow: some View {
        MenuPickerRow(
            "Provider",
            selection: $provider,
            accessibilityLabel: "Provider",
            accessibilityHint: "Chooses where analysis requests go."
        ) {
            if let legacyProviderLabel {
                // A setup stored before the shipped list changed. It stays selected so
                // the row can name it, but it is not offered again: choosing a known
                // provider, then Save, is the way out.
                Text(legacyProviderLabel)
                    .tag(provider)
                    .disabled(true)
            }
            ForEach(providers) { preset in
                Text(preset.label).tag(preset.id)
            }
        }
        // Plain label ink, not the screen's accent: a provider is a fact, not an action.
        .tint(.primary)
        .onChange(of: provider) { oldValue, newValue in
            applyPreset(newValue, from: oldValue, previousAddress: baseURL)
        }
    }

    /// A discovered list becomes a plain menu; without one the field stays, so a private
    /// id or a provider that serves no list is never locked out.
    @ViewBuilder
    private var modelRow: some View {
        if modelOptions.isEmpty {
            field {
                TextField("Model", text: $model)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
        } else {
            MenuPickerRow(
                "Model",
                selection: $model,
                accessibilityLabel: "Model",
                accessibilityHint: "Chooses one of the models this provider lists."
            ) {
                ForEach(modelMenuOptions, id: \.self) { id in
                    Text(id).tag(id)
                }
            }
            // A model is a value to read, like the provider row above.
            .tint(.primary)
        }
    }

    /// Sorted, with the current selection first when it is one of them. A model that is
    /// not in the list still appears (and stays selected) — a menu that cannot show the
    /// stored value would silently repaint a working configuration.
    private var modelMenuOptions: [String] {
        let current = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let sorted = modelOptions.sorted()
        guard !current.isEmpty else { return sorted }
        return [current] + sorted.filter { $0 != current }
    }

    /// The explicit refresh. 44 pt, one line while idle, spinner + words while running,
    /// and a caption when it failed.
    @ViewBuilder
    private var modelRefreshRow: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Button {
                guard mayDiscoverModels else {
                    modelListNotice = "Add a key first."
                    return
                }
                Task { await refreshModels(force: true) }
            } label: {
                HStack(spacing: Space.s) {
                    if isFetchingModels {
                        ProgressView()
                        Text("Loading models…")
                    } else {
                        Text("Refresh models")
                    }
                }
                .font(TypeScale.caption.font)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isFetchingModels)
            .accessibilityLabel(isFetchingModels ? "Loading models" : "Refresh models")
            .accessibilityHint("Asks the provider which models it serves.")

            if let modelListNotice {
                // Icon and words, so the failure is not carried by colour alone.
                Label(modelListNotice, systemImage: "exclamationmark.circle")
                    .font(TypeScale.caption.font)
                    .foregroundStyle(Theme.ink(.coralText, scheme))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// A stored configuration no shipped preset describes: the retired `custom` id (when
    /// its address matches no known host), or an id from a build that no longer exists.
    private var legacyProviderLabel: String? {
        preset == nil ? "Saved setup" : nil
    }

    @ViewBuilder
    private var storedKeyRow: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Stored key")
                    .fixedSize(horizontal: false, vertical: true)
                Text(keyHint ?? "••••")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            LabeledContent("Stored key", value: keyHint ?? "••••")
                .frame(minHeight: 44)
        }
    }

    @ViewBuilder
    private var sendsRow: some View {
        let value = privacy.sendsNothing ? "Nothing would be sent with these settings." : "Custom"
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("What gets sent")
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: Space.s) {
                        Text(value)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        chevronGlyph
                    }
                }
            } else {
                LabeledContent {
                    HStack(spacing: Space.s) {
                        Text(value)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: false, vertical: true)
                        chevronGlyph
                    }
                } label: {
                    Text("What gets sent")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var chevronGlyph: some View {
        Image(systemName: "chevron.right")
            .font(.system(.footnote, design: .rounded).weight(.semibold))
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }

    /// A button label: the busy indicator sits beside the words, or under them at
    /// accessibility sizes where a shared line would squeeze both.
    @ViewBuilder
    private func actionLabel(_ title: String, busy: Bool) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: Space.s) {
                Text(title)
                if busy { ProgressView() }
            }
        } else {
            HStack(spacing: Space.m) {
                Text(title)
                if busy {
                    Spacer(minLength: Space.s)
                    ProgressView()
                }
            }
        }
    }

    /// A text field on the card's own field fill.
    private func field<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.m)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
                    .fill(Theme.fieldFill(scheme))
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

    /// Host only: the footer says where the key goes without printing a full URL
    /// (and never the key) into something a screenshot could carry away.
    private var hostLabel: String {
        guard let host = URL(string: configuredBaseURL)?.host else { return provider }
        return host
    }

    /// The address the transport policy judges — the typed one if there is one, otherwise
    /// the preset's, judged by the same function `ProviderClient` uses. A footer that
    /// guessed would be a second opinion about what the request will do.
    ///
    /// A legacy setup has no preset, so an empty stored address stays empty instead of
    /// borrowing another provider's host.
    private var configuredBaseURL: String {
        baseURL.isEmpty ? (preset?.baseURL ?? "") : baseURL
    }

    private var configuredURL: URL? {
        URL(string: configuredBaseURL.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var isCleartextNonLoopback: Bool {
        guard let url = configuredURL else { return false }
        return !TransportPolicy.mayAttachCredentials(to: url)
    }

    /// Says what the policy actually does, which is stricter than "the key is withheld":
    /// the analysis is refused outright at this address, because its body quotes the
    /// night. Saying the data "goes out in the clear" would describe the behaviour this
    /// build no longer has.
    private var cleartextFooter: String {
        "Unencrypted address. Your key is never sent here, and a night can't be analysed over it — the session data would be readable by anyone on this network. https:// protects both; localhost needs neither."
    }

    /// The generic hint, plus the phrase guides still use — only where the address field
    /// is actually on screen.
    private var modelFooter: String {
        if isCleartextNonLoopback { return cleartextFooter }
        let generic = "Pick the provider that serves your model. OpenAI, OpenCode Go and Ollama share the OpenAI-compatible shape; Anthropic uses its own API shape."
        let showsAddress = preset?.id == "ollama"
        return showsAddress ? generic + " Also called a base URL." : generic
    }

    private var keyFooter: String {
        if isCleartextNonLoopback {
            return "Not sent to this address: it isn't encrypted."
        }
        return "Kept in this iPhone's Keychain and sent only to \(hostLabel), in the Authorization header of the one request that asks about a session."
    }

    // MARK: - Actions

    /// What is on screen right now, not what was last saved: an explicit refresh and a
    /// provider switch both judge the address the user is looking at.
    private var draftConfig: LLMConfig {
        LLMConfig(
            provider: provider,
            model: model,
            baseURL: baseURL,
            hasKey: hasStoredKey,
            keyHint: keyHint
        )
    }

    /// The endpoint may be asked for its list. A stored key always qualifies; without
    /// one, only a provider that serves without a key (the local Ollama preset, or a
    /// loopback address typed by hand) does.
    private var mayDiscoverModels: Bool {
        if hasStoredKey { return true }
        if preset?.needsKey == false { return true }
        guard let url = configuredURL else { return false }
        return TransportPolicy.isLoopback(url.host)
    }

    /// Reads the provider's list, or a fresh cache. One request at a time; a second tap
    /// while a fetch is running changes nothing.
    ///
    /// A failure only ever writes one fixed caption. The selected model is never touched:
    /// a list that could not be read is not permission to rename the configuration.
    private func refreshModels(for explicitConfig: LLMConfig? = nil, force: Bool = false) async {
        guard !isFetchingModels, mayDiscoverModels else { return }
        let config = explicitConfig ?? draftConfig
        let key = storedKey
        if !force, let cached = ProviderClient.shared.cachedModelIDs(config: config, key: key) {
            modelOptions = cached
            modelListNotice = cached.isEmpty ? "No models were returned." : nil
            return
        }
        isFetchingModels = true
        modelListNotice = nil
        // Announced once per fetch; the row then stays quiet until the result lands.
        AccessibilityNotification.Announcement("Loading models").post()
        defer { isFetchingModels = false }
        do {
            let ids = try await ProviderClient.shared.modelIDs(config: config, key: key)
            modelOptions = ids
            modelListNotice = ids.isEmpty ? "No models were returned." : nil
        } catch let error as ProviderClient.ModelListError {
            // A second tap, and a key removed mid-flight, are not failures to report.
            guard error != .busy, error != .discarded else { return }
            modelListNotice = error.errorDescription
        } catch {
            modelListNotice = ProviderClient.ModelListError.network.errorDescription
        }
    }

    private func load() {
        isLoading = true
        defer { isLoading = false }
        providers = ProviderPreset.catalog
        saved = LocalSettings.savedProviders()
        let config = LocalSettings.config()
        if config.provider == "custom",
           let matched = ProviderPreset.matchingLegacyHost(config.baseURL) {
            // Resolve the retired id in memory, by the stored address's host. This writes
            // nothing: the stored copy keeps its `custom` id and its exact base URL until
            // the user saves, so no destination is repointed behind their back.
            provider = matched.id
            model = config.model.isEmpty ? matched.model : config.model
            baseURL = config.baseURL
        } else {
            provider = config.provider
            model = config.model
            baseURL = config.baseURL
        }
        hasStoredKey = config.hasKey
        keyHint = config.keyHint
        speechBaseURL = LocalSettings.speechBaseURL()
        hasStoredSpeechKey = LocalSettings.hasSpeechKey
        speechKeyHint = LocalSettings.speechKeyHint()
        speechKey = ""
        removeSpeechKey = false
        privacy = LocalSettings.policy()
        autoAnalyze = LocalSettings.autoAnalyze
        // Read-only: a cached list from earlier in this launch. Opening the screen never
        // makes a request, so this is the only way the menu can already be there.
        modelOptions = ProviderClient.shared.cachedModelIDs(config: draftConfig, key: storedKey) ?? []
        modelListNotice = nil
    }
    /// Switching providers restores whatever that provider already has stored,
    /// so hopping between them never means re-typing a model name or a base URL.
    private func applyPreset(_ id: String, from previousID: String, previousAddress: String) {
        let preset = ProviderPreset.preset(id)
        if let stored = saved[id] {
            model = stored.model.isEmpty ? preset.model : stored.model
            baseURL = stored.baseURL.isEmpty ? preset.baseURL : stored.baseURL
        } else {
            model = preset.model
            baseURL = preset.baseURL
        }
        // One key at a time: what sits in the Keychain belongs to whichever provider
        // was last saved, and this screen cannot pretend otherwise.
        let current = LocalSettings.config()
        hasStoredKey = current.hasKey
        keyHint = current.keyHint
        apiKey = ""
        removeKey = false
        testSummary = nil
        errorMessage = nil

        // The list belongs to the old endpoint: drop it instead of letting the previous
        // provider's models appear under the new one. The address the user was looking
        // at wins over the stored one, because that is what was just on screen.
        let trimmedPrevious = previousAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let oldAddress = trimmedPrevious.isEmpty
            ? (saved[previousID]?.baseURL ?? ProviderPreset.preset(previousID).baseURL)
            : previousAddress
        ProviderClient.shared.forgetCachedModelIDs(baseURL: oldAddress)
        modelOptions = ProviderClient.shared.cachedModelIDs(config: draftConfig, key: storedKey) ?? []
        modelListNotice = nil
        // Refetch only when this screen can actually ask: a stored key, or a keyless
        // endpoint such as the local Ollama box.
        if mayDiscoverModels, modelOptions.isEmpty {
            Task { await refreshModels() }
        }
    }

    private func save() {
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

        LocalSettings.save(LLMConfig(
            provider: provider,
            model: model,
            baseURL: baseURL,
            hasKey: hasStoredKey,
            keyHint: keyHint
        ))
        if let key {
            // A refused Keychain write must not be reported as "Saved".
            if let failure = KeychainHelper.describe(LocalSettings.saveKey(key)) {
                errorMessage = failure
                return
            }
        }

        LocalSettings.saveSpeechBaseURL(speechBaseURL)
        if removeSpeechKey, hasStoredSpeechKey {
            // An empty value deletes the item; `hasSpeechKey` and the Transcribe button
            // follow from the notification `saveSpeechKey` posts.
            if let failure = KeychainHelper.describe(LocalSettings.saveSpeechKey("")) {
                errorMessage = failure
                return
            }
        } else if !speechKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let failure = KeychainHelper.describe(LocalSettings.saveSpeechKey(speechKey)) {
                errorMessage = failure
                return
            }
        }
        speechBaseURL = LocalSettings.speechBaseURL()
        hasStoredSpeechKey = LocalSettings.hasSpeechKey
        speechKeyHint = LocalSettings.speechKeyHint()
        speechKey = ""
        removeSpeechKey = false

        let updated = LocalSettings.config()
        hasStoredKey = updated.hasKey
        keyHint = updated.keyHint
        saved = LocalSettings.savedProviders()
        apiKey = ""
        removeKey = false
        // A changed provider, address or key invalidates the consent; the switch is off
        // now and has to be confirmed again.
        autoAnalyze = LocalSettings.autoAnalyze
        testSummary = "Saved. Provider \(updated.provider), model \(updated.model)."
        // Discovery is a side effect of a save, never a step inside it: everything above
        // has been written and reported before a request is even started. A removed key
        // leaves no endpoint to ask, so the list goes back to the field.
        modelOptions = ProviderClient.shared.cachedModelIDs(config: draftConfig, key: storedKey) ?? []
        modelListNotice = nil
        if mayDiscoverModels {
            Task { await refreshModels() }
        }
    }

    /// The consent sheet's confirm: record the consent first, then enable the switch.
    /// Without a stored provider both fail and the toggle stays off.
    private func confirmAutoAnalyze() {
        defer { showsAutoConsent = false }
        guard LocalSettings.confirmAutoAnalyze() else {
            autoAnalyze = false
            LocalSettings.setAutoAnalyze(false)
            errorMessage = "Add a provider and a key first."
            return
        }
        LocalSettings.setAutoAnalyze(true)
        autoAnalyze = LocalSettings.autoAnalyze
    }

    private func cancelAutoAnalyze() {
        showsAutoConsent = false
        autoAnalyze = false
        LocalSettings.setAutoAnalyze(false)
    }

    private func testConnection() async {
        isTesting = true
        errorMessage = nil
        testSummary = nil
        defer { isTesting = false }
        let config = LocalSettings.config()
        do {
            let reply = try await ProviderClient.shared.test(config: config, key: storedKey)
            // The provider's own words, capped and stripped: a test reply is untrusted
            // text, and this screen is the one place it is quoted back.
            let echo = PayloadBuilder.sanitize(reply.text, limit: 160)
            testSummary = "Reached \(config.provider) · \(config.model) · "
                + "\(reply.latencyMs) ms · \"\(echo)\""
            // A provider that just answered is a good moment to learn its list. The
            // fetch is separate from the test's own state: it never delays this result.
            // It asks with the configuration the test just proved, not a draft.
            Task { await refreshModels(for: config) }
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

/// The consent an automatic run needs before the switch may be stored as on.
///
/// The field list is exact on purpose: "a summary" is not a description a person can
/// agree to. The preview link leads to a payload built by the same builder the run uses.
private struct AutoAnalysisConsentSheet: View {
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()

                ScrollView {
                    VStack(alignment: .leading, spacing: Space.l) {
                        Text("Each morning, after a night is saved, this iPhone sends your provider a text payload without a tap. It contains only these fields:")
                            .font(TypeScale.body.font)
                            .fixedSize(horizontal: false, vertical: true)

                        VStack(alignment: .leading, spacing: Space.m) {
                            fieldRow(
                                "Movement summary",
                                "Sample count and the accelerometer's movement percentiles for the night."
                            )
                            fieldRow(
                                "Sound-level metrics",
                                "How many events were detected, how long they lasted, and their peak and mean levels. No clip and no words."
                            )
                            fieldRow(
                                "Session times",
                                "Night length and times as offsets from the start of the night."
                            )
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card(padding: Space.xl)

                        Text("Never in an automatic run: transcripts, the per-event list and the audio itself. Those stay manual, and a manual run still follows your Privacy choices.")
                            .font(TypeScale.caption.font)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        NavigationLink {
                            AutomaticPayloadPreview()
                        } label: {
                            LabeledContent {
                                Image(systemName: "chevron.right")
                                    .font(.system(.footnote, design: .rounded).weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                            } label: {
                                Text("What gets sent")
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .card(padding: Space.xl)

                        VStack(spacing: Space.m) {
                            Button("Turn on automatic analysis") {
                                onConfirm()
                            }
                            .buttonStyle(PrimaryButtonStyle())
                            .frame(minHeight: 44)

                            Button("Cancel") {
                                onCancel()
                            }
                            .buttonStyle(SoftButtonStyle())
                            .frame(minHeight: 44)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, Space.l)
                    .padding(.top, Space.l)
                    .padding(.bottom, Space.xl)
                }
            }
            .navigationTitle("Automatic analysis")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func fieldRow(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title)
                .font(TypeScale.body.font)
                .fixedSize(horizontal: false, vertical: true)
            Text(detail)
                .font(TypeScale.caption.font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The automatic run's payload shape, from example numbers. Built by `PayloadBuilder`,
/// so the preview cannot drift from what a run would send.
private struct AutomaticPayloadPreview: View {
    private var preview: JSONValue? {
        JSONValue.decode(object: PayloadBuilder.aggregatePreview())
    }

    var body: some View {
        if let preview {
            PayloadView(
                payload: .object(["untrusted_session_data": preview]),
                caption: "The shape an automatic run sends, with example numbers. Your night supplies the values. No transcript and no event row can appear here."
            )
        } else {
            VStack(alignment: .leading, spacing: Space.m) {
                Text("The preview could not be built.")
                    .font(TypeScale.body.font)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(Space.l)
            .background(AppBackground())
        }
    }
}
