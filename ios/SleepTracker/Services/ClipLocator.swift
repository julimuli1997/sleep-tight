import Foundation

/// Finds a clip on disk from what the session file remembers about it.
///
/// The session file stores an absolute `file://` URL, and iOS hands an app a **new
/// data container** when it is reinstalled — the UUID in
/// `/var/mobile/Containers/Data/Application/<UUID>/…` changes. The path saved yesterday
/// then points into a directory that no longer exists, and the consequences are silent:
/// playback greys out, `AudioFeatures` measures nothing, and the analysis payload
/// arrives at the model without metrics while the audio is sitting right there under a
/// different UUID.
///
/// The file *name* is the stable part (`clip_<event uuid>.m4a`), so it is resolved
/// first and the stored path is only the fallback. A recorded night therefore survives
/// an app update, which is exactly what a reinstall during development is.
enum ClipLocator {
    static func clipsDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("SleepTracker/Clips", isDirectory: true)
    }

    /// Clips recorded before they moved into Application Support.
    private static func legacyDirectory() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SleepSessions")
    }

    /// The existing file for this stored URL, or nil when the audio is gone (it is kept
    /// for one night) or the event never had a clip.
    ///
    /// - Parameter directory: where to look first; defaults to the app's `Clips/`. The
    ///   parameter exists so a harness can point at a temporary tree instead of
    ///   touching the real library.
    static func resolve(_ stored: URL?, in directory: URL? = nil) -> URL? {
        guard let stored else { return nil }
        let fileManager = FileManager.default
        let clips = directory ?? clipsDirectory()

        // Name first: it is the only part of the path that survives a reinstall.
        let name = stored.lastPathComponent
        if !name.isEmpty {
            let current = clips.appendingPathComponent(name)
            if fileManager.fileExists(atPath: current.path) { return current }
            let legacy = legacyDirectory().appendingPathComponent(name)
            if fileManager.fileExists(atPath: legacy.path) { return legacy }
        }
        // Same container as when it was written (the common case).
        if fileManager.fileExists(atPath: stored.path) { return stored }
        return nil
    }
}

extension AudioEvent {
    /// The clip on this device, if it is still there.
    var resolvedClipURL: URL? { ClipLocator.resolve(clipURL) }
}
