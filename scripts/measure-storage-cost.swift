import Foundation

/// What a 200-night history costs, measured rather than assumed.
///
/// The storage path encodes and writes the **whole list** on every save, on the main
/// actor: `SleepSessionManager.saveSessions` builds one `JSONEncoder`, encodes
/// `savedSessions` (motion samples included — ~28 k per night) and writes the result
/// atomically. QC measured 577 ms in `init` and 369 ms per save at 200 nights; this
/// harness exists so the number has a committed, reproducible source *before* anybody
/// changes the storage format. It prints; it does not assert a budget — a wall-clock
/// assertion on a shared machine is a flaky gate, and the decision this informs is a
/// comparison between two implementations, not a threshold.
///
///     swiftc -parse-as-library -O -o /tmp/storage-cost \
///       scripts/measure-storage-cost.swift \
///       ios/SleepTracker/Models/SleepSession.swift \
///       ios/SleepTracker/Services/AudioFeatures.swift && /tmp/storage-cost --nights 200
@main
struct MeasureStorageCost {
    struct Options {
        var nights = 200
        /// Samples per night. 06:00–22:00 at 25 Hz is ~28 k; a real night is in this range.
        var samples = 28_000
        var events = 50
    }

    static func main() {
        var options = Options()
        var arguments = Array(CommandLine.arguments.dropFirst())
        while !arguments.isEmpty {
            let flag = arguments.removeFirst()
            let value = arguments.first.flatMap(Int.init)
            if let value, arguments.count > 0 { arguments.removeFirst() }
            switch flag {
            case "--nights": options.nights = value ?? options.nights
            case "--samples": options.samples = value ?? options.samples
            case "--events": options.events = value ?? options.events
            default:
                print("usage: measure-storage-cost [--nights N] [--samples N] [--events N]")
                exit(2)
            }
        }

        print("building \(options.nights) nights × \(options.samples) samples × \(options.events) events…")
        let buildStart = Date()
        let sessions = makeSessions(options)
        let buildMs = ms(since: buildStart)
        print(String(format: "  fixture built in %.0f ms", buildMs))

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        // Encoding is the cost the save path pays; do it once to a data blob so the write
        // is measured separately and the encoder is not warmed by the timing loop.
        let encodeMs = median(of: 3) { _ = try? encoder.encode(sessions) }
        let data = (try? encoder.encode(sessions)) ?? Data()
        print(String(format: "encode all nights   %.0f ms   (%@)", encodeMs, bytes(data.count)))

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("storage-cost-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("sessions.json")

        let saveMs = median(of: 3) {
            // Exactly what `saveSessions` does: encode, then one atomic write.
            if let blob = try? encoder.encode(sessions) {
                try? blob.write(to: file, options: .atomic)
            }
        }
        print(String(format: "one save (encode+write, whole list)  %.0f ms", saveMs))
        print(String(format: "  on disk: %@", bytes((try? Data(contentsOf: file))?.count ?? 0)))

        let loadMs = median(of: 3) {
            if let blob = try? Data(contentsOf: file) {
                _ = try? decoder.decode([SleepSession].self, from: blob)
            }
        }
        print(String(format: "launch (read+decode)                %.0f ms", loadMs))

        // The same list without motion samples: this is the share of the cost that is the
        // per-sample record, and therefore the share a separate per-night file would remove
        // from every save.
        var trimmed = sessions
        for index in trimmed.indices { trimmed[index].motionSamples = [] }
        let trimmedMs = median(of: 3) { _ = try? encoder.encode(trimmed) }
        let trimmedSize = (try? encoder.encode(trimmed))?.count ?? 0
        print(String(format: "encode without motion              %.0f ms   (%@)", trimmedMs, bytes(trimmedSize)))
        let motionShare = data.count > 0 ? Double(data.count - trimmedSize) / Double(data.count) * 100 : 0
        print(String(format: "  motion samples are %.0f %% of the file", motionShare))

        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Fixture

    static func makeSessions(_ options: Options) -> [SleepSession] {
        var sessions: [SleepSession] = []
        sessions.reserveCapacity(options.nights)
        let calendar = Calendar(identifier: .gregorian)
        let base = Date(timeIntervalSince1970: 1_760_000_000)
        for night in 0..<options.nights {
            let start = base.addingTimeInterval(Double(-night) * 86_400)
            let end = start.addingTimeInterval(8 * 3_600)
            var samples: [MotionSampleData] = []
            samples.reserveCapacity(options.samples)
            let interval = (end.timeIntervalSince(start)) / Double(options.samples)
            for sample in 0..<options.samples {
                samples.append(
                    MotionSampleData(
                        timestamp: start.addingTimeInterval(Double(sample) * interval),
                        accX: Double(sample % 97) / 100,
                        accY: Double(sample % 89) / 100,
                        accZ: Double(sample % 83) / 100
                    )
                )
            }
            var events: [AudioEvent] = []
            events.reserveCapacity(options.events)
            for event in 0..<options.events {
                events.append(
                    AudioEvent(
                        occurredAt: start.addingTimeInterval(Double(event) * 600),
                        durationSeconds: 30,
                        eventType: event % 3 == 0 ? "snoring" : (event % 3 == 1 ? "noise" : "talking"),
                        clipURL: URL(fileURLWithPath: "/dev/null/clip_\(night)_\(event).m4a"),
                        transcript: "an event transcript of realistic length, about one sentence"
                    )
                )
            }
            sessions.append(
                SleepSession(
                    startedAt: start,
                    endedAt: end,
                    status: "completed",
                    events: events,
                    motionSamples: samples
                )
            )
            _ = calendar
        }
        return sessions
    }

    // MARK: - Timing

    static func ms(since start: Date) -> Double {
        Date().timeIntervalSince(start) * 1000
    }

    static func median(of runs: Int, _ body: () -> Void) -> Double {
        var samples: [Double] = []
        for _ in 0..<runs {
            let start = Date()
            body()
            samples.append(ms(since: start))
        }
        samples.sort()
        return samples[samples.count / 2]
    }

    static func bytes(_ count: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(count))
    }
}
