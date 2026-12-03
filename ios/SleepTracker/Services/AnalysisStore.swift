import Foundation

/// Per-session analysis storage, next to the clips.
///
/// Deliberately **not** inside `sessions.json`: that file already carries the whole
/// night's motion samples (~28 k per night), and analysis results plus a payload
/// snapshot would make every save slower for data nobody needs at launch.
struct StoredAnalysis: Codable, Equatable {
    var analysis: SessionAnalysis
    /// Exactly what was sent, pretty-printed. The backend's `agent_runs` gave this for
    /// free; without it a strange analysis is undiagnosable forever.
    var payloadJSON: String
    var promptFingerprint: String
}

enum AnalysisStore {
    /// The file for one night. `directory` defaults to the app's own; the harness passes
    /// a temporary tree so `AnalysisOneShot` can be exercised without the real container.
    static func url(for sessionID: UUID, in directory: URL = AppPaths.analysis) -> URL {
        prepared(directory)
            .appendingPathComponent("\(sessionID.uuidString).json")
    }

    /// The directory in the state this store requires: present, excluded from backup,
    /// and holding files with an explicit protection class. An analysis carries the
    /// night's summary and the payload snapshot, so it gets the same treatment as a clip
    /// — there is no reason for either to be mirrored off the phone.
    private static func prepared(_ directory: URL) -> URL {
        let url = AppPaths.ensure(directory)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = url
        try? mutable.setResourceValues(values)
        return url
    }

    @discardableResult
    static func save(_ stored: StoredAnalysis, for sessionID: UUID, in directory: URL = AppPaths.analysis) -> Bool {
        let fileURL = url(for: sessionID, in: directory)
        guard JSONFileStore.save(stored, to: fileURL) else { return false }
        protect(fileURL)
        return true
    }

    /// `completeUntilFirstUserAuthentication`, not `complete`: the unattended run reads
    /// and writes this file while the phone is locked, and `complete` would make it
    /// unreadable until the next unlock. The class still keeps the file encrypted at
    /// rest and out of a backup restored on another device.
    private static func protect(_ fileURL: URL) {
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: fileURL.path
        )
    }

    static func load(for sessionID: UUID, in directory: URL = AppPaths.analysis) -> StoredAnalysis? {
        JSONFileStore.load(StoredAnalysis.self, from: url(for: sessionID, in: directory))
    }

    /// What a row may claim about a night's analysis — and the weaker claim wins.
    ///
    /// Two states were not enough. `session.analyzedAt != nil` says an analysis was once
    /// written; a file's existence says something is there; neither says the thing can be
    /// read. A truncated `Analysis/<uuid>.json` — a crash mid-write, a restore from a
    /// partial backup — is not "analysed" and not "never analysed", so it gets its own
    /// answer and renders as the weaker claim: "Recorded", with the detail view's
    /// "Analyze with AI" path, and never a sparkle over nothing.
    ///
    /// Read through `AnalysisCoordinator.analysisPresence`, which computes it once per
    /// list change. This function decodes, so it must not sit on a render path.
    enum Presence: Equatable {
        case analyzed
        /// No file at all: never analysed, or its analysis was deleted with the night.
        case notAnalyzed
        /// A file is there but could not be decoded. Counts as the weaker claim.
        case unknown
    }

    static func presence(in directory: URL, for sessionID: UUID) -> Presence {
        let fileURL = directory.appendingPathComponent("\(sessionID.uuidString).json")
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return .notAnalyzed }
        return load(for: sessionID, in: directory) == nil ? .unknown : .analyzed
    }

    /// The app's own directory. The directory form exists for the harness
    /// (`scripts/verify-analysis-one-shot.swift`), which must not touch the container.
    static func presence(for sessionID: UUID) -> Presence {
        presence(in: AppPaths.analysis, for: sessionID)
    }

    static func delete(for sessionID: UUID) {
        JSONFileStore.delete(at: url(for: sessionID))
    }

    /// Stable fingerprint of prompt + payload + model, so "the answer changed" can be
    /// told apart from "the question changed".
    static func fingerprint(payloadJSON: String, model: String) -> String {
        let canonical = PayloadBuilder.systemPrompt + "\u{1F}" + model + "\u{1F}" + payloadJSON
        return StableHash.fnv1a(canonical)
    }
}
