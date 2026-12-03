import Foundation

@main
struct VerifyAnalysisAPI {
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

        let localA = UUID(uuidString: "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA")!
        let localB = UUID(uuidString: "BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB")!
        let payload = """
        {"analysis":{"id":"CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC",
        "sessionId":"DDDDDDDD-DDDD-4DDD-8DDD-DDDDDDDDDDDD",
        "payload":{"events":[]},"modelUsed":"stub-sleep-v1","confidence":0.4,
        "createdAt":"2026-12-03T09:47:44.014Z",
        "result":{"summary":"Stub analysis.","qualityScore":6,"confidence":0.4,
        "findings":[{"label":"stub","detail":"Deterministic.","confidence":0.4,
        "eventIDs":[1,2]}],
        "recommendations":["Configure a provider."],"model":"stub-sleep-v1",
        "createdAt":"2026-12-03T09:47:44.014Z","rawReply":"{\\"summary\\":\\"Stub\\"}"}}}
        """.data(using: .utf8)!

        do {
            let result = try AnalysisAPI.decodeResult(from: payload)
            check("envelope and closed result decode", result.model == "stub-sleep-v1")
            check("qualityScore decodes", result.qualityScore == 6)
            check("fractional createdAt decodes", result.createdAt.timeIntervalSince1970 > 0)

            let analysis = result.sessionAnalysis(eventIDMap: [1: localA, 2: localB])
            check("summary maps", analysis.summary == "Stub analysis.")
            check("model maps", analysis.model == "stub-sleep-v1")
            check("first finding maps", analysis.findings.first?.label == "stub")
            check("eventIDs stay as sent", analysis.findings.first?.eventIDs == [1, 2])
            check(
                "eventIDs map to local event ids",
                analysis.findings.first?.localEventIDs == [localA, localB]
            )
            check("rawReply is preserved", analysis.rawReply.contains("Stub"))
        } catch {
            check("envelope and closed result decode", false)
            print("decode error: \(error)")
        }

        check("whole-second ISO parses", AnalysisAPI.date(from: "2026-12-03T09:47:44Z") != nil)
        check("fractional ISO parses", AnalysisAPI.date(from: "2026-12-03T09:47:44.014Z") != nil)

        if failures == 0 {
            print("ALL PASS")
        } else {
            print("\(failures) FAILURE(S)")
            exit(1)
        }
    }
}
