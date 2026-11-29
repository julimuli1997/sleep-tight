import Foundation
import AVFoundation

/// The manual transcription path's arithmetic, without a simulator or a network.
///
/// Three promises are numbers, and all three failed silently when they were wrong:
///
/// 1. **Part chunking.** 16 kHz mono 16-bit is 32 000 bytes per second, and a part is
///    1 280 000 bytes (40 s). A 121-second clip is four parts whose last part is only
///    32 000 bytes; getting this off by one uploads a `data` chunk the endpoint cannot
///    decode, or drops the tail of the night.
/// 2. **The WAV header.** 44 bytes at fixed offsets; one wrong field decodes as silence.
/// 3. **The cost sentence.** It used to be hardcoded as "About $0.001 for 40 seconds",
///    which a 6-second clip repeated. It is now derived from the clip's own length and
///    the list price, rounded up so it never understates the bill.
///
/// It also pins the merge that keeps a paid transcript: `AnalysisEngine.enrich` only
/// fills what was missing, so folding its result into the live row must not erase a
/// transcript that arrived while it ran.
///
///     swiftc -parse-as-library -O -o /tmp/verify-speech \
///       scripts/verify-speech.swift \
///       ios/SleepTracker/Services/SpeechTranscriptionService.swift \
///       ios/SleepTracker/Services/TransportPolicy.swift \
///       ios/SleepTracker/Services/PayloadBuilder.swift \
///       ios/SleepTracker/Services/LLMSettings.swift \
///       ios/SleepTracker/Services/AudioFeatures.swift \
///       ios/SleepTracker/Models/SleepSession.swift \
///       ios/SleepTracker/Services/RequestBudget.swift \
///       ios/SleepTracker/Services/ProviderClient.swift \
///       ios/SleepTracker/Services/LocalSettings.swift \
///       ios/SleepTracker/Services/KeychainHelper.swift \
///       ios/SleepTracker/Services/StableHash.swift \
///       ios/SleepTracker/Services/AppPaths.swift && /tmp/verify-speech
@main
struct VerifySpeech {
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
        partCountChecks()
        byteBoundaryChecks()
        headerChecks()
        estimateChecks()
        endpointChecks()
        mergeChecks()

        print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
        if failures > 0 { exit(1) }
    }

    // MARK: - Part count

    static func partCountChecks() {
        let service = SpeechTranscriptionService.self
        check("39 s is one part", service.partCount(forSeconds: 39) == 1,
              "got \(service.partCount(forSeconds: 39))")
        check("40 s is one part, exactly", service.partCount(forSeconds: 40) == 1,
              "got \(service.partCount(forSeconds: 40))")
        check("80 s is two parts", service.partCount(forSeconds: 80) == 2,
              "got \(service.partCount(forSeconds: 80))")
        check("121 s is four parts", service.partCount(forSeconds: 121) == 4,
              "got \(service.partCount(forSeconds: 121))")
        check("an unknown duration is one part", service.partCount(forSeconds: 0) == 1,
              "got \(service.partCount(forSeconds: 0))")
    }

    // MARK: - Byte boundaries

    static func byteBoundaryChecks() {
        let bytesPerSecond = Int(SpeechTranscriptionService.sampleRate)
            * SpeechTranscriptionService.bytesPerFrame
        check("one part is 1 280 000 bytes of PCM",
              SpeechPartPlanner.bytesPerPart == 1_280_000,
              "got \(SpeechPartPlanner.bytesPerPart)")

        let cases: [(seconds: Int, parts: Int, last: Int)] = [
            (39, 1, 1_248_000),
            (40, 1, 1_280_000),
            (80, 2, 1_280_000),
            (121, 4, 32_000),
        ]
        for item in cases {
            let total = item.seconds * bytesPerSecond
            let split = SpeechPartPlanner.split(totalBytes: total)
            check("\(item.seconds) s splits into \(item.parts) part(s)",
                  split.parts == item.parts, "got \(split.parts)")
            check("\(item.seconds) s last part is \(item.last) bytes",
                  split.lastPartBytes == item.last, "got \(split.lastPartBytes)")

            // The same answer from the planner the writer actually uses, fed one block
            // at a time; the final leftover is the part `flushPart` writes at the end.
            var planner = SpeechPartPlanner()
            var offset = 0
            var flushed = 0
            while offset < total {
                let take = min(planner.room, total - offset)
                offset += take
                if planner.take(take) { flushed += 1 }
            }
            let parts = flushed + (planner.buffered > 0 ? 1 : 0)
            check("\(item.seconds) s produces \(item.parts) flush(es) through take()",
                  parts == item.parts, "got \(parts) (\(flushed) full + \(planner.buffered))")
            check("\(item.seconds) s final buffered payload is \(item.last) bytes",
                  planner.buffered == (item.parts > flushed ? item.last : 0),
                  "got \(planner.buffered)")
        }
    }

    // MARK: - WAV header

    static func headerChecks() {
        for payload in [1_280_000, 32_000] {
            let header = SpeechTranscriptionService.wavHeader(payloadByteCount: payload)
            check("header for \(payload) bytes is 44 bytes", header.count == 44,
                  "got \(header.count)")
            check("header plus \(payload) payload bytes is a whole file",
                  header.count + payload == 44 + payload)
            check("header for \(payload) bytes starts with RIFF",
                  string(header, at: 0, count: 4) == "RIFF")
            check("header for \(payload) bytes has the RIFF size",
                  uint32(header, at: 4) == UInt32(36 + payload), "got \(uint32(header, at: 4))")
            check("header for \(payload) bytes says WAVE", string(header, at: 8, count: 4) == "WAVE")
            check("header for \(payload) bytes names the fmt chunk",
                  string(header, at: 12, count: 4) == "fmt ")
            check("fmt chunk is 16 bytes", uint32(header, at: 16) == 16)
            check("format is PCM", uint16(header, at: 20) == 1)
            check("one channel", uint16(header, at: 22) == 1)
            check("16 000 samples per second", uint32(header, at: 24) == 16_000)
            check("32 000 bytes per second", uint32(header, at: 28) == 32_000)
            check("block align is 2", uint16(header, at: 32) == 2)
            check("16 bits per sample", uint16(header, at: 34) == 16)
            check("data chunk follows", string(header, at: 36, count: 4) == "data")
            check("data size is the payload", uint32(header, at: 40) == UInt32(payload),
                  "got \(uint32(header, at: 40))")
        }
    }

    // MARK: - Cost

    static func estimateChecks() {
        let pricePerSecond = SpeechTranscriptionService.pricePerAudioHour / 3_600

        let six = SpeechTranscriptionService.estimate(durationSeconds: 6)
        check("6 s is billed as one part", six.parts == 1 && six.billedSeconds == 40,
              "parts \(six.parts) billed \(six.billedSeconds)")
        check("6 s is priced from one part's seconds",
              abs(six.costUSD - 40 * pricePerSecond) < 1e-12, "got \(six.costUSD)")
        check("a 6 s clip does not claim 40 seconds",
              six.summary.contains("6 seconds") && !six.summary.contains("40 seconds"),
              "got \(six.summary)")
        check("the 6 s sentence starts with a price", six.summary.hasPrefix("About $"),
              "got \(six.summary)")
        check("the 6 s price is rounded up, never down",
              parsedDollars(six.summary).map { $0 >= six.costUSD && $0 - six.costUSD < 0.0001 } == true,
              "got \(six.summary) for \(six.costUSD)")

        let forty = SpeechTranscriptionService.estimate(durationSeconds: 40)
        check("40 s is one part, 40 seconds long",
              forty.parts == 1 && forty.summary.contains("40 seconds"), "got \(forty.summary)")
        check("6 s and 40 s cost the same, and say so differently",
              abs(six.costUSD - forty.costUSD) < 1e-12 && six.summary != forty.summary,
              "\(six.summary) vs \(forty.summary)")

        let long = SpeechTranscriptionService.estimate(durationSeconds: 121)
        check("121 s is four parts", long.parts == 4, "got \(long.parts)")
        check("121 s is billed as 160 seconds", long.billedSeconds == 160,
              "got \(long.billedSeconds)")
        check("121 s names its own length and its parts",
              long.summary.contains("121 seconds") && long.summary.contains("in 4 parts"),
              "got \(long.summary)")
        check("121 s price is rounded up, never down",
              parsedDollars(long.summary).map { $0 >= long.costUSD && $0 - long.costUSD < 0.0001 } == true,
              "got \(long.summary) for \(long.costUSD)")
        check("the settings label is the same price",
              SpeechTranscriptionService.priceLabel == String(
                  format: "$%.3f per audio hour",
                  SpeechTranscriptionService.pricePerAudioHour
              ), "got \(SpeechTranscriptionService.priceLabel)")
    }

    /// "$0.0013" → 0.0013, for the rounding-up assertion.
    static func parsedDollars(_ summary: String) -> Double? {
        guard let start = summary.range(of: "$")?.upperBound else { return nil }
        let rest = summary[start...]
        let digits = rest.prefix { $0.isNumber || $0 == "." }
        return Double(digits)
    }

    // MARK: - Endpoint

    static func endpointChecks() {
        let service = SpeechTranscriptionService.self
        check("a bare host gets the full path",
              service.endpoint(for: "https://api.example.com")?.absoluteString
                  == "https://api.example.com/v1/tools/asr")
        check("a /v1 base is not doubled",
              service.endpoint(for: "https://api.example.com/v1")?.absoluteString
                  == "https://api.example.com/v1/tools/asr")
        check("a pasted full path is left alone",
              service.endpoint(for: "https://api.example.com/v1/tools/asr")?.absoluteString
                  == "https://api.example.com/v1/tools/asr")
        check("a trailing slash and the full path do not 404",
              service.endpoint(for: "https://api.example.com/v1/tools/asr/")?.absoluteString
                  == "https://api.example.com/v1/tools/asr")
        check("an empty address is not an endpoint", service.endpoint(for: "  ") == nil)
    }

    // MARK: - Merge

    static func mergeChecks() {
        let eventID = UUID()
        let features = AudioFeatures(
            durationSeconds: 30,
            sampleRate: 16_000,
            peakDbfs: -12,
            rmsDbfs: -30,
            zcrPerSecond: 100,
            spectralCentroidHz: 400,
            bandEnergyDb: ["low_60_300": -20]
        )
        var live = SleepSession(startedAt: Date(timeIntervalSince1970: 0))
        live.events = [
            AudioEvent(id: eventID, occurredAt: Date(timeIntervalSince1970: 60),
                       transcript: "paid transcript", features: features)
        ]
        live.analyzedAt = Date(timeIntervalSince1970: 500)
        live.transcriptChangedAt = Date(timeIntervalSince1970: 400)

        // What `enrich` returns when the transcript was written after it took its
        // snapshot: the same event, with no transcript and no metrics.
        var enriched = live
        enriched.events = [
            AudioEvent(id: eventID, occurredAt: Date(timeIntervalSince1970: 60))
        ]
        enriched.analyzedAt = nil
        enriched.transcriptChangedAt = nil

        let merged = live.merged(with: enriched)
        check("merge keeps the live transcript",
              merged.events.first?.transcript == "paid transcript",
              "got \(merged.events.first?.transcript ?? "nil")")
        check("merge keeps the live metrics",
              merged.events.first?.features == features)
        check("merge keeps when the transcript changed",
              merged.transcriptChangedAt == live.transcriptChangedAt)
        check("merge keeps the analysed timestamp", merged.analyzedAt == live.analyzedAt)
        check("merge does not duplicate the event", merged.events.count == 1,
              "got \(merged.events.count)")

        // The other direction: enrich filled a blank and the live row had nothing.
        var blank = live
        blank.events = [AudioEvent(id: eventID, occurredAt: Date(timeIntervalSince1970: 60))]
        var computed = blank
        computed.events = [
            AudioEvent(id: eventID, occurredAt: Date(timeIntervalSince1970: 60),
                       transcript: "automatic transcript", features: features)
        ]
        let filled = blank.merged(with: computed)
        check("merge takes what enrichment computed when the row had nothing",
              filled.events.first?.transcript == "automatic transcript"
                  && filled.events.first?.features == features)

        // An event the snapshot predates is still part of the night.
        let lateID = UUID()
        var withLate = blank
        withLate.events.append(AudioEvent(id: lateID, occurredAt: Date(timeIntervalSince1970: 120),
                                          transcript: "arrived later"))
        let joined = withLate.merged(with: computed)
        check("merge keeps an event the snapshot predates", joined.events.count == 2,
              "got \(joined.events.count)")
        check("merge keeps the late event's transcript",
              joined.events.first(where: { $0.id == lateID })?.transcript == "arrived later")
    }

    // MARK: - Byte readers

    static func string(_ data: Data, at offset: Int, count: Int) -> String? {
        guard offset + count <= data.count else { return nil }
        return String(data: data[offset..<(offset + count)], encoding: .utf8)
    }

    static func uint16(_ data: Data, at offset: Int) -> UInt16? {
        guard offset + 2 <= data.count else { return nil }
        return data[offset..<(offset + 2)].withUnsafeBytes { $0.loadUnaligned(as: UInt16.self) }
    }

    static func uint32(_ data: Data, at offset: Int) -> UInt32? {
        guard offset + 4 <= data.count else { return nil }
        return data[offset..<(offset + 4)].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
    }
}
