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
    private static var directory: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let url = base.appendingPathComponent("SleepTracker/Analysis", isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    static func url(for sessionID: UUID) -> URL? {
        directory?.appendingPathComponent("\(sessionID.uuidString).json")
    }

    @discardableResult
    static func save(_ stored: StoredAnalysis, for sessionID: UUID) -> Bool {
        guard let url = url(for: sessionID),
              let data = try? JSONEncoder().encode(stored) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    static func load(for sessionID: UUID) -> StoredAnalysis? {
        guard let url = url(for: sessionID),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(StoredAnalysis.self, from: data)
    }

    static func delete(for sessionID: UUID) {
        guard let url = url(for: sessionID) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Stable fingerprint of prompt + payload + model, so "the answer changed" can be
    /// told apart from "the question changed".
    static func fingerprint(payloadJSON: String, model: String) -> String {
        let canonical = PayloadBuilder.systemPrompt + "\u{1F}" + model + "\u{1F}" + payloadJSON
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325      // FNV-1a, 64 bit
        for byte in canonical.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
