import Foundation

/// Retention limits, at file scope so they are usable as default arguments
/// without crossing the store's actor isolation.
enum ClipStorageLimits {
    /// 500 MB of clips is roughly 50 nights at ~10 MB per hour of retained clips.
    static let byteBudget: Int64 = 500 * 1024 * 1024
    static let maxAgeDays = 30
}

/// Where clips live on the device.
///
/// One directory, on purpose. There used to be a second one (`Cache/`) for clips
/// downloaded from the backend; with no backend every clip on this phone was recorded
/// on this phone, so a cache tier would be an empty folder plus a policy nobody needs.
///
/// Clips live in Application Support, not `tmp`: iOS purges `tmp` whenever it likes
/// and `clipURL` is persisted in the session JSON, so a purged file leaves a dangling
/// URL and replay fails weeks later for no visible reason. They are excluded from
/// iCloud backup — the audio is a local cache of one night, not a library.
@MainActor
final class AudioClipStore {
    static let shared = AudioClipStore()

    private let fileManager = FileManager.default
    private let rootOverride: URL?

    private var root: URL {
        if let rootOverride { return rootOverride }
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("SleepTracker", isDirectory: true)
    }

    var clipsDirectory: URL { root.appendingPathComponent("Clips", isDirectory: true) }

    /// - Parameter rootDirectory: only for tests; the app uses Application Support.
    init(rootDirectory: URL? = nil) {
        rootOverride = rootDirectory
        try? fileManager.createDirectory(at: clipsDirectory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = clipsDirectory
        try? mutable.setResourceValues(values)
        // One-time cleanup: clips downloaded from the retired backend sit in `Cache/`
        // and are neither playable nor counted by retention. They are the last
        // artefact of a server this app no longer has.
        try? fileManager.removeItem(at: root.appendingPathComponent("Cache", isDirectory: true))
    }

    // MARK: - Local clips

    /// Moves/extracts a freshly produced clip into managed storage.
    @discardableResult
    func adopt(_ source: URL, for event: AudioEvent) throws -> URL {
        let destination = clipsDirectory.appendingPathComponent(
            "clip_\(event.id.uuidString).\(source.pathExtension.isEmpty ? "m4a" : source.pathExtension)"
        )
        if fileManager.fileExists(atPath: destination.path) {
            try? fileManager.removeItem(at: destination)
        }
        do {
            try fileManager.moveItem(at: source, to: destination)
        } catch {
            // Different volume (or a copy-only source): fall back to copying.
            try fileManager.copyItem(at: source, to: destination)
        }
        return destination
    }

    /// Deletes one stored clip. The "audio lives one night" rule needs a way to drop a
    /// file without waiting for the budget to push it out. Resolves by name first so a
    /// stale container path still deletes the real file.
    @discardableResult
    func delete(_ url: URL) -> Bool {
        guard let resolved = ClipLocator.resolve(url) else { return false }
        return (try? FileManager.default.removeItem(at: resolved)) != nil
    }

    /// A playable local file for this event, if one exists.
    ///
    /// Resolved by file name, not by the stored absolute path: see `ClipLocator` — an
    /// app update moves the container and every stored path with it.
    func localURL(for event: AudioEvent) -> URL? {
        ClipLocator.resolve(event.clipURL)
    }

    // MARK: - Retention

    struct RetentionReport: Equatable {
        var removedFiles = 0
        var freedBytes: Int64 = 0
        var remainingBytes: Int64 = 0
    }

    /// Keeps the newest clips within a byte budget and an age limit, oldest first.
    ///
    /// Byte budget rather than "last N sessions": a night with 200 events should not
    /// cost the same disk as a quiet one.
    @discardableResult
    func enforceRetention(
        maxBytes: Int64 = ClipStorageLimits.byteBudget,
        maxAgeDays: Int = ClipStorageLimits.maxAgeDays
    ) -> RetentionReport {
        var report = RetentionReport()
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let entries = try? fileManager.contentsOfDirectory(
            at: clipsDirectory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return report }

        let cutoff = Date().addingTimeInterval(-Double(maxAgeDays) * 86_400)
        var files: [(url: URL, date: Date, size: Int64)] = []
        for url in entries {
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  let size = values.fileSize
            else { continue }
            files.append((url, values.contentModificationDate ?? .distantPast, Int64(size)))
        }
        files.sort { $0.date > $1.date }

        var used: Int64 = 0
        for file in files {
            let tooOld = file.date < cutoff
            let overBudget = used + file.size > maxBytes
            if tooOld || overBudget {
                if (try? fileManager.removeItem(at: file.url)) != nil {
                    report.removedFiles += 1
                    report.freedBytes += file.size
                }
                continue
            }
            used += file.size
        }
        report.remainingBytes = used
        return report
    }

    func totalBytes() -> Int64 {
        guard let entries = try? fileManager.contentsOfDirectory(
            at: clipsDirectory,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for url in entries {
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }
}
