import Foundation

/// A deleted night must leave nothing readable behind.
///
/// `AnalysisStore.delete` shipped with zero call sites, so a swipe-to-delete removed the
/// row, the clips and the chart cache — and left the analysis file, whose
/// `payloadJSON` snapshot contains that night's transcript excerpts, on disk forever.
/// This harness runs the real `SessionPurge` against a temporary tree and asserts the
/// three things that were wrong: the analysis goes, the clip is found by *name* after
/// its stored path has gone stale, and a failure is reported instead of swallowed.
///
///     swiftc -parse-as-library -O -o /tmp/verify-purge \
///       scripts/verify-session-purge.swift \
///       ios/SleepTracker/Services/SessionPurge.swift \
///       ios/SleepTracker/Services/ClipLocator.swift \
///       ios/SleepTracker/Services/AppPaths.swift \
///       ios/SleepTracker/Models/SleepSession.swift \
///       ios/SleepTracker/Services/AudioFeatures.swift && /tmp/verify-purge
@main
struct VerifySessionPurge {
    static var failures = 0

    static func check(_ label: String, _ condition: Bool, _ detail: String = "") {
        if condition {
            print("PASS \(label)")
        } else {
            failures += 1
            print("FAIL \(label) \(detail)")
        }
    }

    static func main() {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("sleep-purge-\(UUID().uuidString)", isDirectory: true)
        let analysis = root.appendingPathComponent("Analysis", isDirectory: true)
        let insights = root.appendingPathComponent("Insights", isDirectory: true)
        let clips = root.appendingPathComponent("Clips", isDirectory: true)
        for directory in [analysis, insights, clips] {
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        let night = UUID()
        let otherNight = UUID()

        func analyse(_ id: UUID, bytes: Int = 512) -> URL {
            let url = analysis.appendingPathComponent("\(id.uuidString).json")
            try? Data(repeating: 0x7B, count: bytes).write(to: url)
            return url
        }
        func chart(_ id: UUID) -> URL {
            let url = insights.appendingPathComponent("\(id.uuidString).json")
            try? Data(repeating: 0x5B, count: 256).write(to: url)
            return url
        }
        func clip(_ name: String) -> URL {
            let url = clips.appendingPathComponent(name)
            try? Data(repeating: 0x00, count: 1024).write(to: url)
            return url
        }

        let nightAnalysis = analyse(night)
        let nightChart = chart(night)
        let nightClip = clip("clip_1.m4a")
        // A second night in the same three directories: the purge must not reach it.
        let otherAnalysis = analyse(otherNight)
        let otherChart = chart(otherNight)
        let otherClip = clip("clip_2.m4a")

        // The session file remembers the container the app had *yesterday*. iOS hands a
        // new one on reinstall, so this path is the one `try?` used to fail on silently.
        let staleStoredPath = URL(fileURLWithPath:
            "/var/mobile/Containers/Data/Application/8E6D2B1A-0000-0000-0000-000000000000/Documents/SleepSessions/clip_1.m4a")
        let resolved = ClipLocator.resolve(staleStoredPath, in: clips)
        check("clip resolves by name, not by stale stored path",
              resolved?.path == nightClip.path,
              "got \(resolved?.path ?? "nil")")

        let targets = SessionPurge.Targets(
            analysis: nightAnalysis,
            insights: nightChart,
            clips: [resolved].compactMap { $0 }
        )
        let report = SessionPurge.run(targets)

        check("report is complete", report.isComplete, "\(report.failed)")
        check("three artifacts removed", report.removed.count == 3, "\(report.removed)")
        check("nothing reported absent on a first purge", report.absent.isEmpty, "\(report.absent)")
        check("analysis file is gone", !fm.fileExists(atPath: nightAnalysis.path))
        check("payload snapshot is gone with it", !fm.fileExists(atPath: nightAnalysis.path))
        check("chart cache is gone", !fm.fileExists(atPath: nightChart.path))
        check("clip is gone", !fm.fileExists(atPath: nightClip.path))
        check("labels name their directory",
              report.removed.contains("Analysis/\(night.uuidString).json"),
              "\(report.removed)")

        check("other night's analysis survives", fm.fileExists(atPath: otherAnalysis.path))
        check("other night's chart survives", fm.fileExists(atPath: otherChart.path))
        check("other night's clip survives", fm.fileExists(atPath: otherClip.path))

        // A retried delete meets its own earlier work: absent, not failed.
        let rerun = SessionPurge.run(targets)
        check("second purge is complete", rerun.isComplete, "\(rerun.failed)")
        check("second purge removes nothing", rerun.removed.isEmpty, "\(rerun.removed)")
        check("second purge reports three absent", rerun.absent.count == 3, "\(rerun.absent)")

        // Failure injection: a directory the process may not write to. `removeItem`
        // fails, and the caller has to hear about it — that is the whole point of the
        // report. Everything else is still attempted.
        let blockedAnalysis = analyse(night)
        let blockedChart = chart(night)
        let blockedClip = clip("clip_3.m4a")
        try? fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: analysis.path)
        let blocked = SessionPurge.run(.init(
            analysis: blockedAnalysis,
            insights: blockedChart,
            clips: [blockedClip]
        ))
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: analysis.path)

        check("undeletable analysis is a failure, not a success", !blocked.isComplete, "\(blocked)")
        check("failure names the analysis file",
              blocked.failed.contains { $0.name == "Analysis/\(night.uuidString).json" },
              "\(blocked.failed)")
        check("failure carries a reason",
              blocked.failed.allSatisfy { !$0.reason.isEmpty }, "\(blocked.failed)")
        check("the file really survived", fm.fileExists(atPath: blockedAnalysis.path))
        check("the purge kept going past the failure",
              !fm.fileExists(atPath: blockedChart.path) && !fm.fileExists(atPath: blockedClip.path))

        // …and the same call succeeds once the failure is gone, which is what makes the
        // swipe retryable instead of a one-way door.
        let retried = SessionPurge.run(.init(
            analysis: blockedAnalysis,
            insights: blockedChart,
            clips: [blockedClip]
        ))
        check("retry after the failure succeeds", retried.isComplete, "\(retried.failed)")
        check("retry removes the analysis", !fm.fileExists(atPath: blockedAnalysis.path))

        try? fm.removeItem(at: root)

        if failures == 0 {
            print("ALL PASS")
        } else {
            print("\(failures) FAILURE(S)")
            exit(1)
        }
    }
}
