import Foundation

@main
struct VerifySyncHash {
    static func main() async {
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

        // Exercise the `{ "session": ... }` envelope through a stub URLProtocol.
        // The single-session endpoints wrap their result; the list endpoint does not.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubSessionProtocol.self]
        let api = SyncAPI(session: URLSession(configuration: configuration))
        do {
            let decoded = try await api.upload(session: session, accessToken: "test-token")
            check("session envelope decodes upload response", decoded.id == session.id)
            check("envelope keeps server status", decoded.status == "recorded")
        } catch {
            check("session envelope decodes upload response", false)
            print("envelope decode error: \(error)")
        }

        if failures == 0 {
            print("ALL PASS")
        } else {
            print("\(failures) FAILURE(S)")
            exit(1)
        }
    }
}

/// Returns one fixed `{ "session": ... }` response for every request.
final class StubSessionProtocol: URLProtocol {
    static let payload = Data("""
    {"session":{"id":"CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC",
    "startedAt":"2026-12-03T00:00:00.000Z","endedAt":"2026-12-03T06:00:00.000Z",
    "status":"recorded","title":null,"localHash":null,"serverHash":"abc",
    "createdAt":"2026-12-03T00:00:00.000Z","updatedAt":"2026-12-03T06:01:02.345Z",
    "motionSamples":[],"events":[]}}
    """.utf8)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
              let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
              )
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.payload)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
