import Foundation

/// Deletes everything one night owns, and reports what actually happened.
///
/// Deletion used to be a handful of `try?` calls in `deleteSession`: clips by their
/// stored absolute path, a chart cache, a morning note — and nothing at all for the
/// analysis file. `AnalysisStore.delete` existed, was correct, and had **zero call
/// sites**, so a deleted night kept its analysis *and* its pretty-printed payload
/// snapshot (`StoredAnalysis.payloadJSON`), which carries that night's transcript
/// excerpts, readable on disk indefinitely. That is the difference between "the row is
/// gone from a list" and "the evidence is gone from the device", and only the second
/// one is a promise this app can make.
///
/// The second half of the bug is quieter: `FileManager.removeItem(at: event.clipURL)`
/// trusts a path iOS invalidates on every reinstall (see `ClipLocator`). After an app
/// update the path points nowhere, the call fails, `try?` eats the error, and the audio
/// survives a swipe that looked successful.
///
/// So this type does two things `try?` cannot: it takes **resolved** URLs, and it
/// returns a report. A caller that gets `isComplete == false` can say so and let the
/// user retry — which is why nothing here is silent.
///
/// Nothing in here knows about `AppPaths`, so a harness can point it at a temporary
/// tree instead of the real library.
enum SessionPurge {
    /// Everything one night wrote to disk, already resolved by the caller.
    ///
    /// - `analysis`: the AI result plus the payload snapshot that produced it.
    /// - `insights`: the prepared chart cache.
    /// - `clips`: audio that still exists on this device, resolved by file name. Clips
    ///   already collected by retention are simply not in this list — a missing clip is
    ///   not a deletion failure.
    struct Targets {
        var analysis: URL
        var insights: URL
        var clips: [URL]

        init(analysis: URL, insights: URL, clips: [URL] = []) {
            self.analysis = analysis
            self.insights = insights
            self.clips = clips
        }
    }

    struct Failure: Equatable {
        /// `<directory>/<file>`, so two stores holding a `<uuid>.json` stay distinguishable.
        var name: String
        var reason: String
    }

    struct Report: Equatable {
        var removed: [String] = []
        /// Already gone before the purge ran. Not an error: clips are collected after one
        /// night, and a retried purge meets its own earlier work.
        var absent: [String] = []
        var failed: [Failure] = []

        /// The only thing a caller may treat as "this night is gone".
        var isComplete: Bool { failed.isEmpty }
    }

    static func run(_ targets: Targets, fileManager: FileManager = .default) -> Report {
        var report = Report()
        // Analysis first: it is the artifact with the transcript inside it, so it is the
        // one worth removing even if everything after it fails.
        for url in [targets.analysis, targets.insights] + targets.clips {
            let name = label(for: url)
            guard fileManager.fileExists(atPath: url.path) else {
                report.absent.append(name)
                continue
            }
            do {
                try fileManager.removeItem(at: url)
                report.removed.append(name)
            } catch {
                // Keep going: one undeletable chart must not save the analysis.
                report.failed.append(Failure(name: name, reason: error.localizedDescription))
            }
        }
        return report
    }

    /// `Analysis/<uuid>.json` rather than `<uuid>.json` — the analysis, the chart cache
    /// and the clips all carry the same night's id, and a report is only useful if two
    /// entries in it cannot be mistaken for each other.
    static func label(for url: URL) -> String {
        let file = url.lastPathComponent
        let directory = url.deletingLastPathComponent().lastPathComponent
        return directory.isEmpty ? file : "\(directory)/\(file)"
    }
}
