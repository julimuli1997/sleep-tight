import Foundation
import Security

/// All settings that used to live on the server: provider, model, base URL and the
/// six data-sharing switches. The key is the only secret and stays in the Keychain.
enum LocalSettings {
    private static let configKey = "provider.config"
    private static let policyKey = "privacy.policy"
    /// Per-provider model/base URL, so hopping between providers never means
    /// re-typing either. The server kept this as a `provider_settings` row; there is
    /// no row now, only this dictionary.
    private static let savedKey = "provider.saved"
    /// Opt-in automatic analysis. Absent means off: `UserDefaults.bool` returns
    /// `false`, so an install that never touched the switch sends nothing on its own.
    private static let autoAnalyzeKey = "analysis.auto"
    /// The provider/address/key the user consented to for automatic analysis. A run is
    /// only allowed while this still matches what is stored.
    private static let autoConsentKey = "analysis.auto.consent"
    /// Nights the OS saved while no run could start (another recording, another run, no
    /// configuration). Persisted so the queue survives a relaunch.
    private static let pendingAutoKey = "analysis.auto.pending"
    /// The manual speech endpoint's address. The key is in the Keychain, under its own
    /// account — never `providerKey`.
    private static let speechBaseURLKey = "speech.baseURL"

    /// The switch moved. A running automatic analysis cancels itself on this.
    static let autoAnalyzeDidChange = Notification.Name("analysis.auto.didChange")
    /// Provider, address or key changed. Rows re-read whether a key exists; a stale
    /// `hasKey` made the graph offer "No key yet" after a key had just been added.
    static let providerConfigDidChange = Notification.Name("provider.config.didChange")
    /// The speech address or speech key changed. The player re-reads whether the
    /// transcribe affordance may be offered; the model provider's key is untouched.
    static let speechConfigDidChange = Notification.Name("speech.config.didChange")

    /// Defaults are the provider this project actually runs against, so a fresh install
    /// works as soon as the key is pasted. Nothing is hidden: the sheet shows the base
    /// URL and the model.
    ///
    /// The retired `custom` preset is not seeded any more: a new install starts on a
    /// shipped preset, never on a legacy configuration. This touches no stored value —
    /// `config()` reads the stored copy first and only falls back here when none exists.
    ///
    /// Manual runs only. An unattended run reads `storedConfig()` and refuses when
    /// nothing was stored: a baked endpoint must never receive a night the user did
    /// not configure.
    static var defaultConfig: LLMConfig {
        let preset = ProviderPreset.preset("opencode-go")
        return LLMConfig(
            provider: preset.id,
            model: preset.model,
            baseURL: preset.baseURL,
            hasKey: KeychainHelper.loadProviderKey() != nil,
            keyHint: nil
        )
    }

    static func config() -> LLMConfig {
        var config: LLMConfig
        if let data = UserDefaults.standard.data(forKey: configKey),
           let stored = try? JSONDecoder().decode(LLMConfig.self, from: data) {
            config = stored
        } else {
            config = defaultConfig
        }
        let key = KeychainHelper.loadProviderKey()
        config.hasKey = key != nil
        config.keyHint = key.map { lastFour($0) }
        return config
    }

    /// The configuration this device stored, or `nil` when none was saved or the stored
    /// copy cannot be decoded.
    ///
    /// This is the only configuration an automatic run may use. `config()` keeps its
    /// convenience fallback for a tapped run; an unattended morning must never invent
    /// a provider, an endpoint or a model.
    static func storedConfig() -> LLMConfig? {
        guard let data = UserDefaults.standard.data(forKey: configKey),
              var stored = try? JSONDecoder().decode(LLMConfig.self, from: data),
              !stored.provider.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !stored.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !stored.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        let key = KeychainHelper.loadProviderKey()
        stored.hasKey = key != nil
        stored.keyHint = key.map { lastFour($0) }
        return stored
    }

    static func save(_ config: LLMConfig) {
        var copy = config
        copy.hasKey = false
        copy.keyHint = nil
        guard let data = try? JSONEncoder().encode(copy) else { return }
        UserDefaults.standard.set(data, forKey: configKey)

        var stored = rawSavedProviders()
        stored[copy.provider] = SavedProviderConfig(
            model: copy.model,
            baseURL: copy.baseURL,
            hasKey: false,
            keyHint: nil
        )
        if let encoded = try? JSONEncoder().encode(stored) {
            UserDefaults.standard.set(encoded, forKey: savedKey)
        }
        revalidateAutoConsent()
        NotificationCenter.default.post(name: providerConfigDidChange, object: nil)
    }

    /// What is stored per provider, with `hasKey`/`keyHint` taken from the Keychain
    /// rather than from the stored copy. The app holds exactly one key at a time (the
    /// current provider's), so a stored "has key: true" for a provider the user has
    /// since switched away from would be a claim nobody can back up.
    static func savedProviders() -> [String: SavedProviderConfig] {
        let key = KeychainHelper.loadProviderKey()
        let hint = key.map { lastFour($0) }
        var stored = rawSavedProviders()
        for (id, var entry) in stored {
            entry.hasKey = key != nil
            entry.keyHint = hint
            stored[id] = entry
        }
        return stored
    }

    private static func rawSavedProviders() -> [String: SavedProviderConfig] {
        guard let data = UserDefaults.standard.data(forKey: savedKey),
              let decoded = try? JSONDecoder().decode([String: SavedProviderConfig].self, from: data)
        else { return [:] }
        return decoded
    }

    static func apiKey() -> String? {
        let key = KeychainHelper.loadProviderKey()?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (key?.isEmpty ?? true) ? nil : key
    }

    /// Stores the key and hands the OSStatus back, so a failed Keychain write is not
    /// reported to the user as "Saved".
    @discardableResult
    static func saveKey(_ key: String) -> OSStatus {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let status: OSStatus
        if trimmed.isEmpty {
            KeychainHelper.deleteProviderKey()
            status = errSecSuccess
        } else {
            status = KeychainHelper.saveProviderKey(trimmed)
        }
        guard status == errSecSuccess else { return status }
        // A new (or removed) key is a different endpoint identity: automatic analysis
        // has to be consented to again.
        revalidateAutoConsent()
        NotificationCenter.default.post(name: providerConfigDidChange, object: nil)
        return status
    }

    // MARK: - Manual speech endpoint

    /// The default endpoint. A separate destination and a separate key from the model
    /// provider: the manual Transcribe action sends one clip's audio here.
    static let defaultSpeechBaseURL = "https://api.deepseek.com"

    static func speechBaseURL() -> String {
        let stored = UserDefaults.standard.string(forKey: speechBaseURLKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let stored, !stored.isEmpty else { return defaultSpeechBaseURL }
        return stored
    }

    /// Stores the address the user typed. Empty resets the default; the chat provider's
    /// address is a different key and is never read here.
    static func saveSpeechBaseURL(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: speechBaseURLKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: speechBaseURLKey)
        }
        NotificationCenter.default.post(name: speechConfigDidChange, object: nil)
    }

    static var hasSpeechKey: Bool {
        speechKey() != nil
    }

    static func speechKey() -> String? {
        let key = KeychainHelper.loadSpeechKey()?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (key?.isEmpty ?? true) ? nil : key
    }

    static func speechKeyHint() -> String? {
        guard let key = speechKey() else { return nil }
        return key.count <= 4 ? "••••" : String(key.suffix(4))
    }

    /// Writes the speech key into its own Keychain account. It never falls back to, or
    /// migrates, the chat provider key: the two credentials are not interchangeable.
    @discardableResult
    static func saveSpeechKey(_ key: String) -> OSStatus {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let status: OSStatus
        if trimmed.isEmpty {
            KeychainHelper.deleteSpeechKey()
            status = errSecSuccess
        } else {
            status = KeychainHelper.saveSpeechKey(trimmed)
        }
        guard status == errSecSuccess else { return status }
        NotificationCenter.default.post(name: speechConfigDidChange, object: nil)
        return status
    }

    /// Whether a saved night is analysed without a tap. Off by default, and off for
    /// every install that never touched the switch.
    static var autoAnalyze: Bool {
        UserDefaults.standard.bool(forKey: autoAnalyzeKey)
    }

    /// Turning the switch on requires consent for the *current* provider, address and
    /// key; without one the write is refused rather than stored and undone later.
    static func setAutoAnalyze(_ isOn: Bool) {
        if isOn {
            guard consentMatchesStoredConfig else { return }
            UserDefaults.standard.set(true, forKey: autoAnalyzeKey)
        } else {
            UserDefaults.standard.set(false, forKey: autoAnalyzeKey)
            UserDefaults.standard.removeObject(forKey: autoConsentKey)
        }
        NotificationCenter.default.post(name: autoAnalyzeDidChange, object: nil)
    }

    /// The switch is on *and* the consent still describes what is stored. The automatic
    /// runner checks this immediately before it sends.
    static var autoAnalyzeIsConfirmed: Bool {
        autoAnalyze && consentMatchesStoredConfig
    }

    /// Records consent for the provider, address and key stored right now. Returns
    /// `false` when there is nothing configured to consent to.
    @discardableResult
    static func confirmAutoAnalyze() -> Bool {
        guard storedConfig() != nil else { return false }
        UserDefaults.standard.set(autoConsentFingerprint(), forKey: autoConsentKey)
        return true
    }

    /// The switch goes off and the consent is forgotten. Used when the switch was turned
    /// off, when the key was removed, and when the provider changed underneath it.
    static func clearAutoAnalyze() {
        UserDefaults.standard.set(false, forKey: autoAnalyzeKey)
        UserDefaults.standard.removeObject(forKey: autoConsentKey)
        NotificationCenter.default.post(name: autoAnalyzeDidChange, object: nil)
    }

    /// Provider, address or key changed: the consent no longer describes where a night
    /// would go, so the switch returns to off and the sheet has to be confirmed again.
    static func revalidateAutoConsent() {
        guard autoAnalyze, !consentMatchesStoredConfig else { return }
        clearAutoAnalyze()
    }

    /// What the consent covers. Model names change too often to be part of it; the
    /// endpoint identity is provider + address + the stored key.
    private static func autoConsentFingerprint() -> String {
        let config = storedConfig()
        let key = apiKey() ?? ""
        return StableHash.fnv1a(
            (config?.provider ?? "") + "\u{1F}" + (config?.baseURL ?? "") + "\u{1F}" + key
        )
    }

    private static var consentMatchesStoredConfig: Bool {
        guard storedConfig() != nil,
              let consented = UserDefaults.standard.string(forKey: autoConsentKey)
        else { return false }
        return consented == autoConsentFingerprint()
    }

    /// Nights waiting for an unattended run. Persisted: the queue outlives the process
    /// that saved the night.
    static var pendingAutoSessions: Set<UUID> {
        get {
            let strings = UserDefaults.standard.stringArray(forKey: pendingAutoKey) ?? []
            return Set(strings.compactMap(UUID.init(uuidString:)))
        }
        set {
            UserDefaults.standard.set(newValue.map(\.uuidString).sorted(), forKey: pendingAutoKey)
        }
    }

    /// Sharing switches. Defaults match the retired server's policy: everything on,
    /// times redacted to offsets.
    static func policy() -> PrivacyPolicy {
        guard let data = UserDefaults.standard.data(forKey: policyKey),
              let stored = try? JSONDecoder().decode(PrivacyPolicy.self, from: data) else {
            return .default
        }
        return stored
    }

    static func save(_ policy: PrivacyPolicy) {
        guard let data = try? JSONEncoder().encode(policy) else { return }
        UserDefaults.standard.set(data, forKey: policyKey)
    }

    /// For the storage row: what this app actually occupies, since nothing is mirrored
    /// to a server any more.
    static func storageSummary() -> (clips: Int, clipBytes: Int64, analysisCount: Int) {
        var clips = 0
        var bytes: Int64 = 0
        if let files = try? FileManager.default.contentsOfDirectory(
            at: AppPaths.clips,
            includingPropertiesForKeys: [.fileSizeKey]
        ) {
            for file in files where file.pathExtension == "m4a" {
                clips += 1
                bytes += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        let analyses = (try? FileManager.default.contentsOfDirectory(atPath: AppPaths.analysis.path))?.count ?? 0
        return (clips, bytes, analyses)
    }

    private static func lastFour(_ key: String) -> String {
        key.count <= 4 ? "••••" : String(key.suffix(4))
    }
}
