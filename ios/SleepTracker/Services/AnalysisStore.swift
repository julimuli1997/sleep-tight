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
    static func url(for sessionID: UUID) -> URL {
        AppPaths.ensure(AppPaths.analysis)
            .appendingPathComponent("\(sessionID.uuidString).json")
    }

    @discardableResult
    static func save(_ stored: StoredAnalysis, for sessionID: UUID) -> Bool {
        JSONFileStore.save(stored, to: url(for: sessionID))
    }

    static func load(for sessionID: UUID) -> StoredAnalysis? {
        JSONFileStore.load(StoredAnalysis.self, from: url(for: sessionID))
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
