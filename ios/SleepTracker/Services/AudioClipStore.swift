import Foundation

/// Retention limits, at file scope so they are usable as default arguments
/// without crossing the store's actor isolation.
enum ClipStorageLimits {
    /// 500 MB of clips is roughly 50 nights at ~10 MB per hour of retained clips.
    static let byteBudget: Int64 = 500 * 1024 * 1024
    static let maxAgeDays = 30
}

/// Where clips live on the device, and how a remote clip becomes a playable one.
///
/// Two directories, on purpose:
///
/// * `Clips/` — clips that belong to a session stored on this device. Replay must
///   work offline, so these are kept until retention says otherwise.
/// * `Cache/` — clips downloaded for a session that lives on the backend. Safe to
///   drop at any time.
///
/// Both live in Application Support, not `tmp`: iOS purges `tmp` whenever it
/// likes, and `clipURL` is persisted in the session JSON. A purged file leaves a
/// dangling URL and replay fails weeks later for no visible reason. Both are
/// excluded from iCloud backup — the backend is the source of truth for a clip.
@MainActor
final class AudioClipStore {
    static let shared = AudioClipStore()

    enum StoreError: LocalizedError {
        case notAvailable
        case downloadFailed(String)

        var errorDescription: String? {
            switch self {
            case .notAvailable: return "This clip is no longer available on the backend."
            case .downloadFailed(let message): return message
            }
        }
    }

    private let fileManager = FileManager.default
    private let rootOverride: URL?

    private var root: URL {
        if let rootOverride { return rootOverride }
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("SleepTracker", isDirectory: true)
    }

    var clipsDirectory: URL { root.appendingPathComponent("Clips", isDirectory: true) }
    var cacheDirectory: URL { root.appendingPathComponent("Cache", isDirectory: true) }

    /// - Parameter rootDirectory: only for tests; the app uses Application Support.
    init(rootDirectory: URL? = nil) {
        rootOverride = rootDirectory
        for directory in [clipsDirectory, cacheDirectory] {
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutable = directory
            try? mutable.setResourceValues(values)
        }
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

    /// A playable local file for this event, if one exists.
    ///
    /// Also checks the legacy Documents/SleepSessions location so sessions
    /// recorded before clips moved out of Documents still play.
    /// Deletes one stored clip. The "audio lives one night" rule needs a way to drop a
    /// file without waiting for the budget to push it out.
    @discardableResult
    func delete(_ url: URL) -> Bool {
        (try? FileManager.default.removeItem(at: url)) != nil
    }

    func localURL(for event: AudioEvent) -> URL? {
        guard let stored = event.clipURL else { return nil }
        if fileManager.fileExists(atPath: stored.path) { return stored }

        let legacy = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SleepSessions")
            .appendingPathComponent(stored.lastPathComponent)
        return fileManager.fileExists(atPath: legacy.path) ? legacy : nil
    }

    // MARK: - Downloads

    func cachedURL(sessionID: Int, eventID: Int, fileExtension: String = "m4a") -> URL {
        cacheDirectory.appendingPathComponent("s\(sessionID)_e\(eventID).\(fileExtension)")
    }

    /// Local file, or an authenticated download into the cache.
    ///
    /// The audio endpoint requires a Bearer token, which `AVPlayer` cannot send —
    /// so playback is never a stream. Download-then-play also means a second tap
    /// is instant, and the clip survives a network drop mid-night.
    func url(for event: AudioEvent, sessionID: Int, apiClient: APIClient) async throws -> URL {
        if let local = localURL(for: event) { return local }

        let remoteID = event.remoteID.flatMap { $0 > 0 ? $0 : nil }
        guard let eventID = remoteID else {
            throw StoreError.downloadFailed("This clip was never uploaded, and the local copy is gone.")
        }

        let cached = cachedURL(sessionID: sessionID, eventID: eventID)
        if fileManager.fileExists(atPath: cached.path) { return cached }

        do {
            let data = try await apiClient.downloadClip(sessionID: sessionID, eventID: eventID)
            try data.write(to: cached, options: .atomic)
            return cached
        } catch let error as APIError {
            throw StoreError.downloadFailed(error.errorDescription ?? "Download failed.")
        }
    }

    /// Same, addressed by remote ids only (used when a finding cites an event
    /// that has no local counterpart, e.g. a session recorded on another device).
    func url(sessionID: Int, eventID: Int, apiClient: APIClient) async throws -> URL {
        let cached = cachedURL(sessionID: sessionID, eventID: eventID)
        if fileManager.fileExists(atPath: cached.path) { return cached }
        do {
            let data = try await apiClient.downloadClip(sessionID: sessionID, eventID: eventID)
            try data.write(to: cached, options: .atomic)
            return cached
        } catch let error as APIError {
            throw StoreError.downloadFailed(error.errorDescription ?? "Download failed.")
        }
    }

    // MARK: - Retention

    struct RetentionReport: Equatable {
        var removedFiles = 0
        var freedBytes: Int64 = 0
        var remainingBytes: Int64 = 0
    }

    /// Keeps the newest clips within a byte budget and an age limit, oldest first.
    ///
    /// Byte budget rather than "last N sessions": a night with 200 events should
    /// not cost the same disk as a quiet one.
    ///
    /// Stored clips are served from the budget first and the cache takes what is
    /// left — a cache entry can always be re-downloaded, a clip cannot. Getting
    /// this order wrong starves the clips while the cache sits full.
    @discardableResult
    func enforceRetention(
        maxBytes: Int64 = ClipStorageLimits.byteBudget,
        maxAgeDays: Int = ClipStorageLimits.maxAgeDays
    ) -> RetentionReport {
        var report = RetentionReport()

        for directory in [clipsDirectory, cacheDirectory] {
            report = enforce(in: directory, budget: maxBytes - report.remainingBytes, maxAgeDays: maxAgeDays, into: report)
        }
        // Report the total still on disk, not just the last directory's subtotal.
        report.remainingBytes = totalBytes()
        return report
    }

    private func enforce(
        in directory: URL,
        budget: Int64,
        maxAgeDays: Int,
        into report: RetentionReport
    ) -> RetentionReport {
        var report = report
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let entries = try? fileManager.contentsOfDirectory(
            at: directory,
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
            let overBudget = used + file.size > budget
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
        var total: Int64 = 0
        for directory in [cacheDirectory, clipsDirectory] {
            guard let entries = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.fileSizeKey]
            ) else { continue }
            for url in entries {
                if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                    total += Int64(size)
                }
            }
        }
        return total
    }
}
