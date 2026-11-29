import Foundation
import OSLog
import Speech

private let speechLog = Logger(subsystem: "com.julimuli1997.SleepTracker", category: "speech")

/// Automatic analysis' on-device transcription: the phone turns its own clips into text
/// so that only text ever reaches a model.
///
/// `requiresOnDeviceRecognition` is the whole point — it is what keeps the promise
/// that automatic analysis never uploads audio. If the language model is not installed
/// on this phone, transcription is *skipped*, not quietly rerouted over the network:
/// a silently online path would break the one guarantee that path is built on.
///
/// This is not the manual per-clip Transcribe action. That action sends the one clip
/// the user tapped to the speech endpoint configured in AI settings, through
/// `SpeechTranscriptionService`, and it is never started automatically.
final class SpeechTranscriber: Transcriber, @unchecked Sendable {
    static let shared = SpeechTranscriber()

    enum TranscriptionError: LocalizedError {
        case notAuthorized
        case recognizerUnavailable
        case onDeviceModelMissing
        case timedOut

        var errorDescription: String? {
            switch self {
            case .notAuthorized:
                return "Speech recognition is not allowed for Sleep Tight."
            case .recognizerUnavailable:
                return "The speech recognizer is not available right now."
            case .onDeviceModelMissing:
                return "No offline speech model is installed for this language."
            case .timedOut:
                return "Transcription took too long and was cancelled."
            }
        }
    }

    /// De-DE by default: the recordings are German in this household. A missing
    /// on-device model is reported, never replaced by a network request.
    private let localeIdentifier: String
    private var recognizer: SFSpeechRecognizer? { SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier)) }

    init(localeIdentifier: String = "de-DE") {
        self.localeIdentifier = localeIdentifier
    }

    /// True when the offline model for this language is installed. Callers use it to
    /// decide whether the payload will carry transcripts at all.
    var supportsOnDeviceTranscription: Bool {
        recognizer?.supportsOnDeviceRecognition ?? false
    }

    /// Asks once. A refusal is a supported state: the summary then works from
    /// acoustic metrics alone.
    func requestAuthorization() async -> Bool {
        let current = SFSpeechRecognizer.authorizationStatus()
        switch current {
        case .authorized:
            return true
        case .denied, .restricted:
            return false
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
        @unknown default:
            return false
        }
    }

    /// Transcribes one clip. Throws rather than returning a partial string: a
    /// half-sentence in the payload is worse than a missing transcript.
    func transcribeClip(url: URL, timeout: TimeInterval = 90) async throws -> String {
        guard await requestAuthorization() else { throw TranscriptionError.notAuthorized }
        guard let recognizer, recognizer.isAvailable else { throw TranscriptionError.recognizerUnavailable }
        guard recognizer.supportsOnDeviceRecognition else { throw TranscriptionError.onDeviceModelMissing }

        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.taskHint = .dictation

        let once = ResumeOnce()
        let handle = RecognitionHandle()
        return try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                    handle.task = recognizer.recognitionTask(with: request) { result, error in
                        if let error {
                            once.once { continuation.resume(throwing: error) }
                            return
                        }
                        guard let result, result.isFinal else { return }
                        let text = result.bestTranscription.formattedString
                        once.once { continuation.resume(returning: text) }
                    }
                }
            }
            group.addTask {
                try await Task.sleep(for: .seconds(timeout))
                throw TranscriptionError.timedOut
            }
            // On timeout this cancels the recognizer too, which makes it call back
            // and release the suspended continuation instead of leaving it behind.
            defer {
                group.cancelAll()
                handle.cancel()
            }
            guard let first = try await group.next() else {
                throw TranscriptionError.recognizerUnavailable
            }
            return first.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}

extension SpeechTranscriber {
    /// `Transcriber` conformance. A default argument does not satisfy a protocol
    /// requirement, so this delegates to the timeout-taking implementation.
    func transcribe(url: URL) async throws -> String {
        try await transcribeClip(url: url)
    }
}

/// Holds the recognizer's task so a timeout can cancel it.
private final class RecognitionHandle: @unchecked Sendable {
    var task: SFSpeechRecognitionTask?

    func cancel() {
        task?.cancel()
        task = nil
    }
}

/// Guards the continuation so a late callback cannot resume it twice — a crash that
/// only shows up on the slow path, which is exactly the path a night produces.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var didRun = false

    func once(_ body: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard !didRun else { return }
        didRun = true
        body()
    }
}
