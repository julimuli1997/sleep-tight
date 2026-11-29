import AVFoundation
import CoreMedia
import Foundation

/// One manual, per-clip speech-to-text run against a user-configured endpoint.
///
/// This is deliberately separate from `SpeechTranscriber`: automatic analysis still
/// uses Apple's on-device recognizer, while this service sends the clip the user tapped
/// to the speech address in AI settings, with its own Keychain account. Nothing here
/// retries, streams or logs.
///
/// Audio preparation is local and never shelled out:
/// `AVAssetReader` decodes the clip straight to 16 kHz, mono, 16-bit PCM, and the
/// service writes 40-second WAV parts into a private temporary directory. Every part
/// is uploaded on its own, in order, with one request and a 60-second timeout. The
/// temporary directory is removed on success, on throw and on cancellation.
final class SpeechTranscriptionService: @unchecked Sendable {
    static let shared = SpeechTranscriptionService()

    /// List price, in US dollars, for one audio hour. Rendered by `priceLabel`, so the
    /// settings screen and the estimate row can never quote different numbers.
    static let pricePerAudioHour = 0.116
    /// "$0.116 per audio hour" — the one place the price is spelled out for the UI.
    static var priceLabel: String {
        String(format: "$%.3f per audio hour", pricePerAudioHour)
    }
    /// Part length. A 40-second part is well inside the 120-second limit.
    static let partSeconds: Double = 40
    /// The endpoint's stated maximum for one part.
    static let maximumPartBytes = 8 * 1024 * 1024
    /// One part, one request, one minute.
    static let timeoutPerPart: TimeInterval = 60

    static let sampleRate: Double = 16_000
    static let bytesPerFrame = 2

    /// How many whole parts a clip of this length makes.
    static func partCount(forSeconds seconds: Double) -> Int {
        let valid = seconds.isFinite && seconds > 0 ? seconds : partSeconds
        return max(1, Int(ceil(valid / partSeconds)))
    }

    /// The estimate for a known duration — the single source of the number.
    ///
    /// The cost is billed per whole part; the sentence names the clip's *own* length, so
    /// a 6-second clip never claims to be 40 seconds long. Both the row and the harness
    /// call this, which is what stops a hardcoded "$0.001 for 40 seconds" coming back.
    static func estimate(durationSeconds: Double) -> Estimate {
        let duration = durationSeconds.isFinite && durationSeconds > 0
            ? durationSeconds
            : partSeconds
        let parts = partCount(forSeconds: duration)
        let billed = Double(parts) * partSeconds
        return Estimate(
            durationSeconds: duration,
            parts: parts,
            billedSeconds: billed,
            costUSD: billed / 3_600 * pricePerAudioHour
        )
    }

    /// What the estimate row needs.
    struct Estimate: Equatable, Sendable {
        let durationSeconds: Double
        let parts: Int
        let billedSeconds: Double
        let costUSD: Double

        /// "About $0.0013 for 6 seconds." / "About $0.0052 for 121 seconds in 4 parts."
        /// Caption metadata only — the transcript itself carries no cost.
        var summary: String {
            let seconds = max(1, Int(durationSeconds.rounded()))
            let length = seconds == 1 ? "1 second" : "\(seconds) seconds"
            let partsText = parts == 1 ? "" : " in \(parts) parts"
            return "About \(Self.dollars(costUSD)) for \(length)\(partsText)."
        }

        /// Rounded **up**, so the estimate never promises less than the list price at the
        /// precision it prints: four decimals below a cent, two above.
        private static func dollars(_ value: Double) -> String {
            if value < 0.01 {
                let tenThousandths = (value * 10_000).rounded(.up)
                return String(format: "$%.4f", tenThousandths / 10_000)
            }
            let cents = (value * 100).rounded(.up)
            return String(format: "$%.2f", cents / 100)
        }
    }

    struct Result: Equatable, Sendable {
        let text: String
        let durationMs: Int?
        let partCount: Int
    }

    enum SpeechTranscriptionError: LocalizedError, Equatable {
        case noKey
        case cleartext(String)
        case noAudio
        case audioUnreadable
        /// 413, or a part that somehow assembled larger than the endpoint allows.
        case tooLarge
        /// No response at all: DNS, TLS, offline, timeout.
        case network
        /// 401.
        case unauthorized
        case rateLimited
        /// 504 only: the gateway gave up on the part.
        case gatewayTimeout
        case unexpectedStatus(Int)
        /// 2xx, but not `{ "text": "…", "duration_ms": n }`.
        case malformedResponse
        /// A 3xx, or a redirect the session refused. Following it would resend this
        /// clip's audio and the key to an origin the policy never judged.
        case redirected
        /// The reply crossed the size cap and was cut while arriving. Nothing was parsed.
        case replyTooLarge
        case cancelled

        var errorDescription: String? {
            switch self {
            case .noKey:
                return "Add a speech key in AI settings."
            case .cleartext(let host):
                return "The speech address \(host) is not encrypted. Use https://, or run the service on this iPhone."
            case .noAudio:
                return "This clip has no audio to transcribe."
            case .audioUnreadable:
                return "This clip's audio could not be read."
            case .tooLarge:
                return "The clip part was too large to send."
            case .network:
                return "Could not reach the speech service. Check the address and the network."
            case .unauthorized:
                return "The speech service rejected the key (401). Check it in AI settings."
            case .rateLimited:
                return "The speech service is rate limiting requests (429). Nothing was retried."
            case .gatewayTimeout:
                return "The speech service timed out (504). Try again."
            case .unexpectedStatus(let status):
                return "The speech service answered \(status). Nothing was changed."
            case .malformedResponse:
                return "The speech service's answer could not be read."
            case .redirected:
                return "The speech address redirected somewhere else, so nothing was sent. Use the final address."
            case .replyTooLarge:
                return "The speech service's answer was larger than this app holds and was discarded."
            case .cancelled:
                return "Stopped. Nothing else was sent."
            }
        }
    }

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = SpeechTranscriptionService.timeoutPerPart
        configuration.timeoutIntervalForResource = SpeechTranscriptionService.timeoutPerPart
        return URLSession(configuration: configuration)
    }()

    // MARK: - Endpoint

    /// `{base}/v1/tools/asr`, tolerating a base the user already ended in `/v1` — or the
    /// full path copied from the service's docs.
    static func endpoint(for baseURL: String) -> URL? {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard !base.isEmpty else { return nil }
        let lowered = base.lowercased()
        if lowered.hasSuffix("/v1/tools/asr") { return URL(string: base) }
        let suffix = lowered.hasSuffix("/v1") ? "/tools/asr" : "/v1/tools/asr"
        return URL(string: base + suffix)
    }

    // MARK: - Estimate

    /// The clip's own duration, rounded up to whole parts. Reads the asset header only;
    /// no audio is decoded and nothing is written.
    func estimate(for clipURL: URL) async -> Estimate {
        let asset = AVURLAsset(url: clipURL)
        let loaded = try? await asset.load(.duration)
        let raw = loaded.map { CMTimeGetSeconds($0) } ?? 0
        return Self.estimate(durationSeconds: raw)
    }

    // MARK: - Run

    /// Converts the clip, sends each 40-second part in order, and joins the replies with
    /// a single space. Throws on the first failure and sends no further part. A cancelled
    /// run throws and writes nothing.
    ///
    /// - Parameter progress: part number (1-based) and total, called before each upload.
    ///   It is not called after the last reply.
    func transcribe(
        clipURL: URL,
        endpoint: URL,
        key: String,
        progress: ((Int, Int) -> Void)? = nil
    ) async throws -> Result {
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SpeechTranscriptionError.noKey
        }
        // Policy first: no conversion, no body and no credential before the address passes.
        // Cleartext would expose both the key and the clip, so the whole run is refused.
        guard TransportPolicy.mayTransmitSessionData(to: endpoint) else {
            throw SpeechTranscriptionError.cleartext(TransportPolicy.hostDescription(endpoint))
        }

        let prepared = try await prepareParts(clipURL: clipURL)
        // The one cleanup point. Success, throw and cancellation all pass through it.
        defer { Self.removeTemporaryDirectory(prepared.directory) }

        guard !prepared.parts.isEmpty else { throw SpeechTranscriptionError.noAudio }

        var texts: [String] = []
        var remaining = PayloadBuilder.maximumTotalTranscriptChars
        var durationMs = 0
        for (index, partURL) in prepared.parts.enumerated() {
            try Task.checkCancellation()
            progress?(index + 1, prepared.parts.count)

            let part = try await upload(
                partURL: partURL,
                index: index + 1,
                endpoint: endpoint,
                key: key
            )
            // Sanitised here, before it is joined, returned and stored — not only on
            // egress. The transcript is untrusted text that outlives the run in
            // `sessions.json`, so the control/bidi stripping and both budgets apply to
            // what this service hands back, not just to what a payload later quotes.
            let cleaned = PayloadBuilder.sanitize(
                part.text,
                limit: min(PayloadBuilder.maximumTranscriptChars, max(0, remaining))
            )
            if !cleaned.isEmpty {
                texts.append(cleaned)
                remaining = max(0, remaining - cleaned.count)
            }
            durationMs += part.durationMs ?? 0
        }

        // A cancelled task receives the URLSession error before the last check. The
        // caller also checks, but keeping the guard here makes "cancelled writes
        // nothing" a property of the service as well.
        try Task.checkCancellation()
        // The join adds a space per boundary; the total budget is the cap either way.
        let joined = texts.joined(separator: " ")
        return Result(
            text: String(joined.prefix(PayloadBuilder.maximumTotalTranscriptChars)),
            durationMs: durationMs > 0 ? durationMs : nil,
            partCount: prepared.parts.count
        )
    }

    // MARK: - Audio preparation

    private struct PreparedParts {
        let directory: URL
        let parts: [URL]
    }

    private func prepareParts(clipURL: URL) async throws -> PreparedParts {
        guard FileManager.default.fileExists(atPath: clipURL.path) else {
            throw SpeechTranscriptionError.noAudio
        }

        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory
            .appendingPathComponent("speech-\(UUID().uuidString)", isDirectory: true)
        do {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
            )
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutable = directory
            try mutable.setResourceValues(values)

            let asset = AVURLAsset(url: clipURL)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            guard let track = tracks.first else { throw SpeechTranscriptionError.noAudio }

            try Task.checkCancellation()
            let parts = try Self.writeParts(asset: asset, track: track, to: directory)
            guard !parts.isEmpty else { throw SpeechTranscriptionError.noAudio }
            return PreparedParts(directory: directory, parts: parts)
        } catch {
            // A throw inside preparation must not leave even the directory behind.
            Self.removeTemporaryDirectory(directory)
            if error is CancellationError { throw CancellationError() }
            if let known = error as? SpeechTranscriptionError { throw known }
            throw SpeechTranscriptionError.audioUnreadable
        }
    }

    /// 16 kHz, mono, signed 16-bit little-endian PCM. `AVAssetReader` performs the
    /// decode and the sample-rate conversion; the output is written by hand as a
    /// canonical RIFF/WAVE file so no third converter or shell tool is involved.
    private static let pcmOutputSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: sampleRate,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
    ]

    private static func writeParts(
        asset: AVAsset,
        track: AVAssetTrack,
        to directory: URL
    ) throws -> [URL] {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: pcmOutputSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw SpeechTranscriptionError.audioUnreadable }
        reader.add(output)
        guard reader.startReading() else { throw SpeechTranscriptionError.audioUnreadable }

        var urls: [URL] = []
        var payload = Data()
        var partNumber = 0
        var planner = SpeechPartPlanner()

        func flushPart() throws {
            partNumber += 1
            let url = directory.appendingPathComponent("part-\(partNumber).wav")
            var data = Self.wavHeader(payloadByteCount: payload.count)
            data.append(payload)
            guard data.count <= Self.maximumPartBytes else { throw SpeechTranscriptionError.tooLarge }
            try data.write(
                to: url,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
            urls.append(url)
            payload.removeAll(keepingCapacity: true)
        }

        while true {
            if Task.isCancelled {
                reader.cancelReading()
                throw CancellationError()
            }
            switch reader.status {
            case .reading:
                // `copyNextSampleBuffer` returning nil while the reader is *still
                // reading* means the decode stopped without saying why. Treating that as
                // the end of the clip uploads half the audio and calls the short result
                // complete; it is unreadable audio, not a finished clip.
                guard let sample = output.copyNextSampleBuffer() else {
                    reader.cancelReading()
                    throw SpeechTranscriptionError.audioUnreadable
                }
                defer { CMSampleBufferInvalidate(sample) }
                guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
                let length = CMBlockBufferGetDataLength(block)
                guard length > 0 else { continue }

                var chunk = Data(count: length)
                let copied: OSStatus = chunk.withUnsafeMutableBytes { raw in
                    guard let base = raw.baseAddress else { return OSStatus(-1) }
                    return CMBlockBufferCopyDataBytes(
                        block,
                        atOffset: 0,
                        dataLength: length,
                        destination: base
                    )
                }
                guard copied == noErr else { throw SpeechTranscriptionError.audioUnreadable }

                var offset = 0
                while offset < chunk.count {
                    let take = min(planner.room, chunk.count - offset)
                    payload.append(contentsOf: chunk[(offset)..<(offset + take)])
                    offset += take
                    if planner.take(take) { try flushPart() }
                }

            case .completed:
                if !payload.isEmpty { try flushPart() }
                return urls

            case .failed, .unknown:
                // `.unknown` is not reached after a successful `startReading()`, but it
                // carries no audio either way: nothing is reported as complete.
                throw SpeechTranscriptionError.audioUnreadable

            case .cancelled:
                // The check above is the only place this service cancels the reader, so
                // a `.cancelled` status here was caused by something else: the audio is
                // incomplete and must not be reported as a finished transcript.
                throw SpeechTranscriptionError.audioUnreadable

            @unknown default:
                throw SpeechTranscriptionError.audioUnreadable
            }
        }
    }

    /// Canonical 44-byte PCM WAVE header. Every part gets its own so each upload is a
    /// complete file the endpoint can decode without seeing the others.
    ///
    /// Internal rather than private: `scripts/verify-speech.swift` asserts every offset
    /// and the size fields, because a header that is one byte off decodes as silence.
    static func wavHeader(payloadByteCount: Int) -> Data {
        var header = Data()
        header.append(contentsOf: Array("RIFF".utf8))
        appendLittleEndian(UInt32(36 + payloadByteCount), to: &header)
        header.append(contentsOf: Array("WAVE".utf8))
        header.append(contentsOf: Array("fmt ".utf8))
        appendLittleEndian(UInt32(16), to: &header)
        appendLittleEndian(UInt16(1), to: &header)                 // PCM
        appendLittleEndian(UInt16(1), to: &header)                 // mono
        appendLittleEndian(UInt32(sampleRate), to: &header)        // samples per second
        appendLittleEndian(UInt32(sampleRate) * 2, to: &header)    // byte rate
        appendLittleEndian(UInt16(2), to: &header)                 // block align
        appendLittleEndian(UInt16(16), to: &header)                // bits per sample
        header.append(contentsOf: Array("data".utf8))
        appendLittleEndian(UInt32(payloadByteCount), to: &header)
        return header
    }

    private static func appendLittleEndian<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }

    private static func removeTemporaryDirectory(_ directory: URL) {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Deletes leftover `speech-*` directories from a launch that was killed mid-run.
    ///
    /// The service removes its own directory on success, throw and cancel; only a
    /// process kill leaves one behind. `tmp` would purge it eventually, but the
    /// converted parts are a night's speech, so they are swept at launch instead of
    /// being left to the system's discretion.
    static func sweepTemporaryDirectories() {
        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(
            at: fileManager.temporaryDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        for entry in entries where entry.lastPathComponent.hasPrefix("speech-") {
            try? fileManager.removeItem(at: entry)
        }
    }

    // MARK: - Upload

    private struct ASRReply: Decodable {
        let text: String
        let durationMs: Int?

        enum CodingKeys: String, CodingKey {
            case text
            case durationMs = "duration_ms"
        }
    }

    private struct UploadReply {
        let text: String
        let durationMs: Int?
    }

    /// Watches one reply while it arrives: refuses every redirect and cuts the body at
    /// `ProviderClient.maximumReplyBytes`.
    ///
    /// Refusing is the whole point. A 3xx would make `URLSession` re-send the same
    /// multipart body — this clip's audio — and the same `Authorization` header to an
    /// origin `TransportPolicy` never judged and the consent line never named; with
    /// `NSAllowsLocalNetworking` a redirect into the LAN would even be cleartext.
    /// Returning `nil` stops the hop and hands the 3xx back as the task's response,
    /// which `upload` treats as a refusal. Refusing same-host redirects too: scheme,
    /// host and port equality is not something this code can prove from a `URLRequest`.
    private final class ReplyGuard: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        let limit: Int
        private(set) var exceeded = false
        private(set) var redirected = false
        private var received = 0

        init(limit: Int) {
            self.limit = limit
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            redirected = true
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            received += data.count
            guard received > limit, !exceeded else { return }
            exceeded = true
            dataTask.cancel()
        }
    }

    private func upload(
        partURL: URL,
        index: Int,
        endpoint: URL,
        key: String
    ) async throws -> UploadReply {
        try Task.checkCancellation()

        let audio = try Data(contentsOf: partURL, options: .mappedIfSafe)
        guard audio.count <= Self.maximumPartBytes else {
            throw SpeechTranscriptionError.tooLarge
        }

        // Checked again per part: the policy is about this request, not only the run.
        guard TransportPolicy.mayAttachCredentials(to: endpoint) else {
            throw SpeechTranscriptionError.cleartext(TransportPolicy.hostDescription(endpoint))
        }

        let boundary = "SleepTight-\(UUID().uuidString)"
        var body = Data()
        body.append(contentsOf: Array("--\(boundary)\r\n".utf8))
        body.append(contentsOf: Array(
            "Content-Disposition: form-data; name=\"file\"; filename=\"part-\(index).wav\"\r\n".utf8
        ))
        body.append(contentsOf: Array("Content-Type: audio/wav\r\n\r\n".utf8))
        body.append(audio)
        body.append(contentsOf: Array("\r\n--\(boundary)--\r\n".utf8))

        let budget = RequestBudget(maximumRequests: 1, seconds: Self.timeoutPerPart)
        guard case .allowed = budget.takeRequest() else {
            throw SpeechTranscriptionError.network
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.timeoutPerPart
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.httpBody = body

        let data: Data
        let response: URLResponse
        // One cap for the reply. An ASR answer is a few kB, so the provider's 2 MB limit
        // is generous; the point is that a hostile endpoint cannot allocate without bound.
        let replyGuard = ReplyGuard(limit: ProviderClient.maximumReplyBytes)
        do {
            (data, response) = try await session.data(for: request, delegate: replyGuard)
        } catch {
            if replyGuard.exceeded { throw SpeechTranscriptionError.replyTooLarge }
            if replyGuard.redirected { throw SpeechTranscriptionError.redirected }
            if Task.isCancelled { throw SpeechTranscriptionError.cancelled }
            throw SpeechTranscriptionError.network
        }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else {
            throw SpeechTranscriptionError.network
        }
        // Belt and braces: a session that handed the redirect back instead of throwing
        // still reports it, so a 3xx can never reach the decoder as if it were a reply.
        if replyGuard.redirected { throw SpeechTranscriptionError.redirected }
        if replyGuard.exceeded || data.count > ProviderClient.maximumReplyBytes {
            throw SpeechTranscriptionError.replyTooLarge
        }

        switch http.statusCode {
        case 200..<300:
            break
        case 300..<400:
            throw SpeechTranscriptionError.redirected
        case 401:
            throw SpeechTranscriptionError.unauthorized
        case 413:
            throw SpeechTranscriptionError.tooLarge
        case 429:
            throw SpeechTranscriptionError.rateLimited
        case 504:
            throw SpeechTranscriptionError.gatewayTimeout
        default:
            // The body is never read for copy: it can echo the request and the clip.
            throw SpeechTranscriptionError.unexpectedStatus(http.statusCode)
        }

        guard let decoded = try? JSONDecoder().decode(ASRReply.self, from: data) else {
            throw SpeechTranscriptionError.malformedResponse
        }
        return UploadReply(text: decoded.text, durationMs: decoded.durationMs)
    }
}

/// How a 16 kHz mono PCM stream becomes parts. Pure arithmetic on purpose:
/// `scripts/verify-speech.swift` drives it without an `AVAsset`, and `writeParts` uses
/// the same numbers, so the part count in the estimate and the bytes actually uploaded
/// cannot drift apart.
struct SpeechPartPlanner {
    static let bytesPerPart = Int(SpeechTranscriptionService.sampleRate)
        * SpeechTranscriptionService.bytesPerFrame
        * Int(SpeechTranscriptionService.partSeconds)

    private(set) var buffered = 0
    private(set) var completedParts = 0

    /// Free space in the current part.
    var room: Int { Self.bytesPerPart - buffered }

    /// Buffers up to `count` bytes, never more than one part. Returns true when that
    /// filled a part, which the caller must flush.
    mutating func take(_ count: Int) -> Bool {
        buffered += min(count, room)
        guard buffered >= Self.bytesPerPart else { return false }
        completedParts += 1
        buffered = 0
        return true
    }

    /// The part count and the final part's payload size for a total byte count — the
    /// property a "complete" transcript depends on.
    static func split(totalBytes: Int) -> (parts: Int, lastPartBytes: Int) {
        guard totalBytes > 0 else { return (0, 0) }
        let parts = (totalBytes + bytesPerPart - 1) / bytesPerPart
        return (parts, totalBytes - (parts - 1) * bytesPerPart)
    }
}

/// Whether this launch already asked to send this night's audio to a given endpoint.
///
/// Consent is per night and per endpoint identity (`host:port`, so two services on one
/// host are two destinations): later clips of the same night do not ask again, while a
/// changed speech address asks once more. It is memory only; a new launch asks again
/// because that is when the destination may have changed.
@MainActor
enum SpeechTranscriptionConsent {
    private static var consented: [UUID: String] = [:]

    static func hasConsented(sessionID: UUID, hostIdentity: String) -> Bool {
        consented[sessionID] == hostIdentity
    }

    static func record(sessionID: UUID, hostIdentity: String) {
        consented[sessionID] = hostIdentity
    }
}
