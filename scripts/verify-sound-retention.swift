import Foundation

/// Retention must never touch the sound library.
///
/// This is the one invariant the Sounds feature can destroy silently: `AudioClipStore`
/// deletes audio to stay inside 500 MB / 30 days, and if the sounds lived under the same
/// root, a full Clips directory would eat a library the user built by hand. The check
/// fills Clips past a budget, runs the real `enforceRetention`, and asserts every sound
/// byte is still there.
///
/// Second check: `ClipLocator` resolves by file name. iOS hands the app a new data
/// container on reinstall, so a stored absolute `file://` path points at a directory
/// that no longer exists — that bug once made the analysis payload arrive without
/// metrics while the audio sat on disk.
///
///     swiftc -parse-as-library -O -o /tmp/verify-retention \\
///       scripts/verify-sound-retention.swift \\
///       ios/SleepTracker/Services/AudioClipStore.swift \\
///       ios/SleepTracker/Services/ClipLocator.swift \\
///       ios/SleepTracker/Models/SleepSession.swift \\
///       ios/SleepTracker/Services/AudioFeatures.swift && /tmp/verify-retention
@main
struct VerifySoundRetention {
    static var failures = 0

    static func check(_ label: String, _ condition: Bool, _ detail: String = "") {
        if condition {
            print("PASS \(label)")
        } else {
            failures += 1
            print("FAIL \(label) \(detail)")
        }
    }

    @MainActor
    static func main() {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("sleep-retention-\(UUID().uuidString)", isDirectory: true)
        let clips = root.appendingPathComponent("Clips", isDirectory: true)
        let sounds = root.appendingPathComponent("Sounds", isDirectory: true)
        try? FileManager.default.createDirectory(at: clips, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: sounds, withIntermediateDirectories: true)

        // 5 clips, 1 KB each, oldest first — the budget below keeps roughly two.
        let now = Date()
        for index in 0..<5 {
            let url = clips.appendingPathComponent("clip_\(index).m4a")
            try? Data(repeating: UInt8(index), count: 1024).write(to: url)
            try? FileManager.default.setAttributes(
                [.modificationDate: now.addingTimeInterval(Double(-index) * 3_600)],
                ofItemAtPath: url.path
            )
        }
        // Three sounds with distinct content, so the byte comparison means something.
        var soundBytes: [String: Data] = [:]
        for name in ["bundled_rain.m4a", "bundled_waves.m4a", "sound_user.mp3"] {
            let data = Data(repeating: UInt8(name.count), count: 2048 + name.count)
            try? data.write(to: sounds.appendingPathComponent(name))
            soundBytes[name] = data
        }

        let store = AudioClipStore(rootDirectory: root)
        let clipsBefore = (try? FileManager.default.contentsOfDirectory(atPath: clips.path))?.count ?? 0
        let report = store.enforceRetention(maxBytes: 2_500, maxAgeDays: 30)
        let clipsAfter = (try? FileManager.default.contentsOfDirectory(atPath: clips.path))?.count ?? 0

        check("retention removed clips", report.removedFiles > 0, "removed \(report.removedFiles)")
        check("clips shrank", clipsAfter < clipsBefore, "\(clipsBefore) → \(clipsAfter)")

        let soundsAfter = (try? FileManager.default.contentsOfDirectory(atPath: sounds.path)) ?? []
        check("every sound survived", soundsAfter.count == soundBytes.count,
              "\(soundsAfter.count) of \(soundBytes.count) left")
        for (name, expected) in soundBytes {
            let actual = try? Data(contentsOf: sounds.appendingPathComponent(name))
            check("sound \(name) unchanged", actual == expected)
        }

        // ClipLocator: a path from a previous install (different container UUID) must
        // still resolve, because only the file name is stable.
        let stale = URL(string: "file:///var/mobile/Containers/Data/Application/0000DEAD-BEEF/Library/Application%20Support/SleepTracker/Clips/clip_0.m4a")
        // The harness points the locator at its own Clips tree, so the real library
        // on this Mac is never touched.
        let resolved = ClipLocator.resolve(stale, in: clips)
        check("stale container path resolves by name",
              resolved?.lastPathComponent == "clip_0.m4a",
              "got \(resolved?.path ?? "nil")")

        let missing = URL(fileURLWithPath: "/var/mobile/nowhere/clip_999.m4a")
        check("a genuinely missing clip resolves to nil", ClipLocator.resolve(missing, in: clips) == nil)

        try? FileManager.default.removeItem(at: root)

        print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
        if failures > 0 { exit(1) }
    }
}
