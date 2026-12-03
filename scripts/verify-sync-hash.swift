import Foundation

@main
struct VerifySyncHash {
    static func main() {
        var failures = 0

        func check(_ label: String, _ condition: Bool) {
            if condition {
                print("PASS \(label)")
            } else {
                print("FAIL \(label)")
                failures += 1
            }
        }

        let start = Date(timeIntervalSince1970: 1_766_000_000)
        let end = start.addingTimeInterval(6 * 3600)
        let eventA = AudioEvent(
            id: UUID(uuidString: "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA")!,
            occurredAt: start.addingTimeInterval(3600),
            durationSeconds: 30,
            eventType: "snore",
            transcript: "zzz",
            features: AudioFeatures(
                durationSeconds: 30,
                sampleRate: 16_000,
                peakDbfs: -3.2,
                rmsDbfs: -29.9,
                zcrPerSecond: 2187,
                spectralCentroidHz: 1619,
                bandEnergyDb: ["speech_300_3400": -30, "low_60_300": -20]
            )
        )
        let eventB = AudioEvent(
            id: UUID(uuidString: "BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB")!,
            occurredAt: start.addingTimeInterval(7200),
            durationSeconds: 30,
            eventType: "speech"
        )
        var session = SleepSession(
            id: UUID(uuidString: "CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC")!,
            startedAt: start,
            endedAt: end,
            status: "recorded",
            events: [eventA, eventB],
            motionSamples: [
                MotionSampleData(
                    id: UUID(uuidString: "DDDDDDDD-DDDD-4DDD-8DDD-DDDDDDDDDDDD")!,
                    timestamp: start,
                    accX: 0.01,
                    accY: 0.02,
                    accZ: 0.98
                )
            ]
        )

        let first = SyncAPI.localHash(for: session)
        let second = SyncAPI.localHash(for: session)
        check("localHash is stable across calls", first != nil && first == second)
        check("localHash is 64 lowercase hex characters", first?.count == 64)
        check("completed session produces a body", SyncAPI.body(for: session) != nil)
        check("body localHash matches the canonical hash", SyncAPI.body(for: session)?.localHash == first)

        session.events.reverse()
        check("event order does not change localHash", SyncAPI.localHash(for: session) == first)

        session.events[0].transcript = "changed"
        check("changing a transcript changes localHash", SyncAPI.localHash(for: session) != first)

        var unfinished = session
        unfinished.endedAt = nil
        check("unfinished session has no localHash", SyncAPI.localHash(for: unfinished) == nil)
        check("unfinished session has no body", SyncAPI.body(for: unfinished) == nil)

        check(
            "fractional ISO-8601 decodes",
            SyncAPI.date(from: "2026-12-03T09:47:44.014Z") != nil
        )
        check(
            "whole-second ISO-8601 decodes",
            SyncAPI.date(from: "2026-12-03T09:47:44Z") != nil
        )

        if failures == 0 {
            print("ALL PASS")
        } else {
            print("\(failures) FAILURE(S)")
            exit(1)
        }
    }
}
