import Foundation
import OSLog
import Speech

/// Developer affordances for checking the analysis path on a real device.
///
/// A phone cannot be tapped by a script, so the two things that need a real device —
/// storing the provider key and running one real analysis — happen at launch when an
/// explicit launch argument asks for them. Both are inert otherwise, exactly like
/// `-alarm.probe`. Everything is logged to a file in `Documents/`, because
/// `Logger`/os_log never shows up in `devicectl --console` (see the `ios-runtime`
/// reference); the log is then pulled with
/// `xcrun devicectl device copy from --domain-type appDataContainer …`.
///
/// ```
/// -provider.importKey YES   read Documents/provider-key.import, store it as the
///                           provider key, delete the file. For a phone that has never
///                           had a key typed in — the key never appears in a command
///                           line or a launch argument, only in a file that is removed
///                           in the same run.
/// -analysis.probe YES       run one real analysis for the newest finished night and
///                           log what came back.
/// -sounds.probe YES         seed the sound library, play the first sample for a few
///                           seconds and log whether the engine ran — nobody can hear
///                           a phone from here.
/// ```
@MainActor
enum AnalysisProbe {
    private static let logName = "analysis-probe.log"
    private static let importedKeyName = "provider-key.import"
    private static let payloadName = "analysis-probe-payload.json"

    static func runIfRequested(manager: SleepSessionManager) async {
        let defaults = UserDefaults.standard
        let importKey = defaults.bool(forKey: "provider.importKey")
        let shouldAnalyze = defaults.bool(forKey: "analysis.probe")
        let shouldProbeSounds = defaults.bool(forKey: "sounds.probe")
        guard importKey || shouldAnalyze || shouldProbeSounds else { return }

        if importKey { importProviderKey() }
        if shouldProbeSounds { await runSoundsProbe() }
        guard shouldAnalyze else { return }
        // Do not choose local-vs-backend before the Keychain session has been
        // restored: an early probe would look like local mode and demand a key.
        if let auth = manager.authStore {
            let deadline = Date().addingTimeInterval(10)
            while auth.isBootstrapping && Date() < deadline {
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        await runAnalysis(manager: manager)
    }

    // MARK: - Steps

    private static func importProviderKey() {
        let file = documentsDirectory.appendingPathComponent(importedKeyName)
        guard let raw = try? String(contentsOf: file, encoding: .utf8) else {
            record("key import: no \(importedKeyName) in Documents — nothing stored")
            return
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        LocalSettings.saveKey(trimmed)
        try? FileManager.default.removeItem(at: file)
        let config = LocalSettings.config()
        // Length and the last four characters only: the value itself never reaches a log.
        record("key import: \(trimmed.isEmpty ? "cleared" : "stored \(trimmed.count) chars, hint \(config.keyHint ?? "—")")")
    }

    private static func runAnalysis(manager: SleepSessionManager) async {
        record("analysis probe: storage error: \(manager.storageError ?? "none")")
        guard let session = manager.savedSessions.first(where: { $0.status != "recording" }) else {
            record("analysis probe: no finished night on this device")
            return
        }

        let config = LocalSettings.config()
        record("analysis probe: \(manager.savedSessions.count) saved night(s) before the run")
        record("analysis probe: container \(NSHomeDirectory())")
        for event in session.events {
            let path = event.clipURL?.path ?? "nil"
            let exists = event.clipURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            record("analysis probe: event \(event.id.uuidString.prefix(8)) type=\(event.eventType) "
                   + "clip=\(path) exists=\(exists) features=\(event.features != nil)")
        }
        record("analysis probe: session \(session.id.uuidString.prefix(8)) "
               + "events=\(session.events.count) motion=\(session.motionSamples.count) "
               + "provider=\(config.provider) model=\(config.model) hasKey=\(config.hasKey) "
               + "policy.transcripts=\(LocalSettings.policy().transcripts)")

        // An unattended run must not sit behind a permission prompt: if speech
        // recognition has never been decided, the run keeps metrics and says so.
        let transcriber: Transcriber?
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            transcriber = SpeechTranscriber.shared
            record("analysis probe: speech authorized, transcribing")
        case .notDetermined:
            transcriber = nil
            record("analysis probe: speech not decided yet — skipping transcripts so the run cannot hang on a prompt")
        default:
            transcriber = nil
            record("analysis probe: speech not available — metrics only")
        }

        let started = Date()
        // The one-shot rule applies here too: a night that already has a stored analysis
        // is not sent again, and without this line the probe would read like a real run.
        if manager.isAnalyzed(session.id) {
            record("analysis probe: night \(session.id.uuidString.prefix(8)) already analysed — the stored result is returned, nothing is sent")
        }
        do {
            let analysis = try await manager.analyzeSession(session, transcriber: transcriber)
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            record("analysis probe: \(manager.savedSessions.count) saved night(s) after the run")
            record("analysis probe: OK in \(elapsed) ms — quality=\(analysis.qualityScore) "
                   + "confidence=\(analysis.confidence) findings=\(analysis.findings.count) "
                   + "recommendations=\(analysis.recommendations.count) model=\(analysis.model)")
            record("analysis probe: summary=\(oneLine(analysis.summary, limit: 400))")
            for finding in analysis.findings {
                record("analysis probe: finding \(finding.label) "
                       + "(\(Int((finding.confidence * 100).rounded()))%) cites=\(finding.eventIDs) "
                       + "mapped=\(finding.localEventIDs?.map { $0.uuidString.prefix(8) } ?? [])")
            }
            record("analysis probe: raw reply=\(oneLine(analysis.rawReply, limit: 600))")

            if let stored = AnalysisStore.load(for: session.id) {
                record("analysis probe: stored payload \(stored.payloadJSON.count) chars, "
                       + "fingerprint \(stored.promptFingerprint.prefix(12))")
                try? stored.payloadJSON.write(
                    to: documentsDirectory.appendingPathComponent(payloadName),
                    atomically: true,
                    encoding: .utf8
                )
            }
        } catch {
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            record("analysis probe: FAILED in \(elapsed) ms — \(message)")
        }
    }

    /// Library + playback, reported as numbers: whether the bundled samples were found,
    /// the file decoded into a buffer, and `AVAudioEngine` actually started. Those are
    /// the three places this feature fails silently.
    private static func runSoundsProbe() async {
        let library = SoundLibrary.shared
        record("sounds probe: \(library.sounds.count) sound(s), "
               + ByteCountFormatter.string(fromByteCount: library.totalBytes, countStyle: .file))
        for sound in library.sounds {
            let exists = FileManager.default.fileExists(atPath: library.url(for: sound).path)
            record("sounds probe: \(sound.title) [\(sound.category.rawValue)] file=\(sound.filename) "
                   + "exists=\(exists) bundled=\(sound.isBundled) volume=\(sound.volume) soften=\(sound.softenLoop)")
        }
        guard let first = library.sounds.first else {
            record("sounds probe: library is empty — nothing to play")
            return
        }

        let player = SoundPlayer.shared
        let started = Date()
        do {
            try await player.play(first, url: library.url(for: first), minutes: nil)
            record("sounds probe: playing \(first.title), timer=\(player.timer.isRunning)")
            try? await Task.sleep(for: .seconds(4))
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            record("sounds probe: after \(elapsed) ms isPlaying=\(player.isPlaying) "
                   + "volume=\(String(format: "%.2f", player.volume)) error=\(player.errorMessage ?? "none")")
            player.stop()
            record("sounds probe: stopped")
        } catch {
            record("sounds probe: FAILED — \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)")
        }
    }

    // MARK: - Log

    private static var documentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Append-only, timestamped: the log survives app relaunches, so a second probe run
    /// cannot erase the evidence of the first.
    private static func record(_ line: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let entry = "\(stamp) \(line)\n"
        Logger(subsystem: "com.julimuli1997.SleepTracker", category: "probe")
            .notice("probe: \(line, privacy: .public)")

        let url = documentsDirectory.appendingPathComponent(logName)
        guard let data = entry.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func oneLine(_ text: String, limit: Int) -> String {
        let collapsed = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return String(collapsed.prefix(limit))
    }
}
