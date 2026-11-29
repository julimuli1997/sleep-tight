import Foundation

/// Where this app keeps its files, spelled out once.
///
/// These paths used to be built by hand in six files, each with its own string literal.
/// A typo in one of them does not fail loudly: it creates a *second* directory, and
/// whatever lands there is invisible to retention, to History and to the storage row.
///
/// Nothing here creates a directory on read — `ensure` does, and only the stores that
/// own the directory call it.
enum AppPaths {
    /// `Documents/` — the session file lives here, plus the clips recorded before they
    /// moved into Application Support.
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// `Documents/SleepSessions/` — `sessions.json` and the legacy clip location.
    static var sessions: URL {
        documents.appendingPathComponent("SleepSessions", isDirectory: true)
    }

    /// Applies that treatment to the directory and to a file that already exists.
    ///
    /// The file case is the upgrade path: a `sessions.json` written by a build that knew
    /// neither attribute gets both here, before the next read, so transcripts do not
    /// wait for a re-save to stop being backed up.
    ///
    /// `completeUntilFirstUserAuthentication`, not `complete`: the morning save can run
    /// right after the phone wakes, before that session's first unlock — the same class
    /// `AnalysisStore` and `AudioClipStore` use.
    ///
    /// - Parameter directory: only for harnesses; the app uses `sessions`.
    static func hardenSessions(in directory: URL? = nil) {
        let folder = directory ?? sessions
        var folderValues = URLResourceValues()
        folderValues.isExcludedFromBackup = true
        var mutableFolder = folder
        try? mutableFolder.setResourceValues(folderValues)

        let file = folder.appendingPathComponent("sessions.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        var fileValues = URLResourceValues()
        fileValues.isExcludedFromBackup = true
        var mutableFile = file
        try? mutableFile.setResourceValues(fileValues)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: file.path
        )
    }

    /// `Application Support/SleepTracker/` — everything the app owns and nothing the
    /// user does.
    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SleepTracker", isDirectory: true)
    }

    /// Recorded clips. Excluded from backup: the audio is a one-night cache.
    static var clips: URL { root.appendingPathComponent("Clips", isDirectory: true) }
    /// One analysis per night, next to the payload that produced it. `AnalysisStore`
    /// excludes this directory from backup and writes its files with an explicit
    /// protection class, like `Clips`.
    static var analysis: URL { root.appendingPathComponent("Analysis", isDirectory: true) }
    /// Prepared chart data per night.
    static var insights: URL { root.appendingPathComponent("Insights", isDirectory: true) }
    /// The sleep-sound library. Included in the backup, unlike `clips`.
    static var sounds: URL { root.appendingPathComponent("Sounds", isDirectory: true) }

    /// Creates the directory when it is missing and hands the URL back.
    @discardableResult
    static func ensure(_ url: URL) -> URL {
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }
}
