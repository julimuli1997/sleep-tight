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

    /// Defaults are the provider this project actually ran against, so a fresh
    /// install works as soon as the key is pasted. Nothing is hidden: the sheet shows
    /// the base URL and the model.
    static var defaultConfig: LLMConfig {
        LLMConfig(
            provider: "custom",
            model: "deepseek-v4.1-flash",
            baseURL: "https://ollama.com/v1",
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
        if trimmed.isEmpty {
            KeychainHelper.deleteProviderKey()
            return errSecSuccess
        }
        return KeychainHelper.saveProviderKey(trimmed)
    }

    /// Whether a saved night is analysed without a tap. Off by default, and off for
    /// every install that never touched the switch.
    static var autoAnalyze: Bool {
        UserDefaults.standard.bool(forKey: autoAnalyzeKey)
    }

    static func setAutoAnalyze(_ isOn: Bool) {
        UserDefaults.standard.set(isOn, forKey: autoAnalyzeKey)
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
