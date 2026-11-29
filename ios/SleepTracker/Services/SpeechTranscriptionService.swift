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

    /// List price, in US dollars, for one audio hour.
    static let pricePerAudioHour = 0.116
    /// Part length. A 40-second part is about $0.001 and well inside the 120-second limit.
    static let partSeconds: Double = 40
    /// The endpoint's stated maximum for one part.
    static let maximumPartBytes = 8 * 1024 * 1024
    /// One part, one request, one minute.
    static let timeoutPerPart: TimeInterval = 60

    static let sampleRate: Double = 16_000
    static let bytesPerFrame = 2
    static let bytesPerPart = 16_000 * 2 * 40
    private static let wavHeaderBytes = 44

    /// What the estimate row needs. The cost is based on whole parts, because that is
    /// what the endpoint bills and what this run will upload.
    struct Estimate: Equatable, Sendable {
        let durationSeconds: Double
        let parts: Int
        let billedSeconds: Double
        let costUSD: Double

        /// "About $0.001 for 40 seconds." for one part, "3 parts, about $0.004."
        /// otherwise. Caption metadata only — the transcript itself carries no cost.
        var summary: String {
            if parts == 1 { return "About $0.001 for 40 seconds." }
            return "\(parts) parts, about \(Self.dollars(costUSD))."
        }

        private static func dollars(_ value: Double) -> String {
            if value < 0.01 { return String(format: "$%.3f", value) }
            return String(format: "$%.2f", value)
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

    /// `{base}/v1/tools/asr`, tolerating a base the user already ended in `/v1`.
    static func endpoint(for baseURL: String) -> URL? {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard !base.isEmpty else { return nil }
        let suffix = base.lowercased().hasSuffix("/v1") ? "/tools/asr" : "/v1/tools/asr"
        return URL(string: base + suffix)
    }

    // MARK: - Estimate

    /// The clip's own duration, rounded up to whole parts. Reads the asset header only;
    /// no audio is decoded and nothing is written.
    func estimate(for clipURL: URL) async -> Estimate {
        let asset = AVURLAsset(url: clipURL)
        let loaded = try? await asset.load(.duration)
        let raw = loaded.map { CMTimeGetSeconds($0) } ?? 0
        let duration = raw.isFinite && raw > 0 ? raw : Self.partSeconds
        let parts = max(1, Int(ceil(duration / Self.partSeconds)))
        let billed = Double(parts) * Self.partSeconds
        return Estimate(
            durationSeconds: duration,
            parts: parts,
            billedSeconds: billed,
            costUSD: billed / 3600 * Self.pricePerAudioHour
        )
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
            let cleaned = part.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { texts.append(cleaned) }
            durationMs += part.durationMs ?? 0
        }

        // A cancelled task receives the URLSession error before the last check. The
        // caller also checks, but keeping the guard here makes "cancelled writes
        // nothing" a property of the service as well.
        try Task.checkCancellation()
        return Result(
            text: texts.joined(separator: " "),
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

        while reader.status == .reading, let sample = output.copyNextSampleBuffer() {
            defer { CMSampleBufferInvalidate(sample) }
            if Task.isCancelled {
                reader.cancelReading()
                throw CancellationError()
            }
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
                let room = Self.bytesPerPart - payload.count
                let take = min(room, chunk.count - offset)
                payload.append(contentsOf: chunk[(offset)..<(offset + take)])
                offset += take
                if payload.count >= Self.bytesPerPart { try flushPart() }
            }
        }

        if Task.isCancelled {
            reader.cancelReading()
            throw CancellationError()
        }
        if reader.status == .failed { throw SpeechTranscriptionError.audioUnreadable }
        if !payload.isEmpty { try flushPart() }
        return urls
    }

    /// Canonical 44-byte PCM WAVE header. Every part gets its own so each upload is a
    /// complete file the endpoint can decode without seeing the others.
    private static func wavHeader(payloadByteCount: Int) -> Data {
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
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if Task.isCancelled { throw SpeechTranscriptionError.cancelled }
            throw SpeechTranscriptionError.network
        }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else {
            throw SpeechTranscriptionError.network
        }

        switch http.statusCode {
        case 200..<300:
            break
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

/// Whether this launch already asked to send this night's audio to a given host.
///
/// Consent is per night and per host: later clips of the same night do not ask again,
/// while a changed speech address asks once more. It is memory only; a new launch asks
/// again because that is when the destination may have changed.
@MainActor
enum SpeechTranscriptionConsent {
    private static var consented: [UUID: String] = [:]

    static func hasConsented(sessionID: UUID, host: String) -> Bool {
        consented[sessionID] == host
    }

    static func record(sessionID: UUID, host: String) {
        consented[sessionID] = host
    }
}
