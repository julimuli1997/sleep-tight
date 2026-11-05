import Foundation

// End-to-end check of the real APIClient against a running backend.
//
// This exists because the upload button once crashed the app: a refactor turned
// `perform` into a call to itself, so the first request of any kind blew the
// stack. Nothing about that is visible in a build - only in a request.
//
//   scripts/ios.sh smoke [--url http://127.0.0.1:8001] [--clip storage/1_....m4a]
//
// It compiles the delivered `Services/APIClient.swift` unchanged and drives every
// route the app uses: register, login, create session, multipart event upload,
// motion, analysis trigger, authenticated clip download, and the 401 path.
@main
struct APISmoke {
    nonisolated(unsafe) static var failures = 0
    nonisolated(unsafe) static var checks = 0

    static func pass(_ name: String, _ detail: String = "") {
        checks += 1
        print("  ok   \(name)\(detail.isEmpty ? "" : " — \(detail)")")
    }

    static func fail(_ name: String, _ reason: String) {
        checks += 1
        failures += 1
        print("  FAIL \(name) — \(reason)")
    }

    @MainActor
    static func main() async {
        var base = "http://127.0.0.1:8001"
        var clipPath = ""
        var args = Array(CommandLine.arguments.dropFirst())
        while let flag = args.first {
            args.removeFirst()
            switch flag {
            case "--url": base = args.isEmpty ? base : args.removeFirst()
            case "--clip": clipPath = args.isEmpty ? "" : args.removeFirst()
            default: print("  ?    ignoring unknown argument \(flag)")
            }
        }

        guard !clipPath.isEmpty else {
            FileHandle.standardError.write("error: --clip <file.m4a> is required\n".data(using: .utf8)!)
            exit(2)
        }
        let clipURL = URL(fileURLWithPath: clipPath)
        guard FileManager.default.fileExists(atPath: clipURL.path) else {
            FileHandle.standardError.write("error: clip not found at \(clipURL.path)\n".data(using: .utf8)!)
            exit(2)
        }

        print("backend \(base)")
        print("clip    \(clipURL.lastPathComponent) (\((try? Data(contentsOf: clipURL).count) ?? 0) bytes)\n")

        KeychainHelper.apiURL = base
        let api = APIClient()
        let user = "smoke\(Int(Date().timeIntervalSince1970))"

        // 1. Register + login. This is the call that recursed forever.
        do {
            try await api.register(username: user, email: "\(user)@example.com", password: "supersecret123")
            pass("register + login", "isAuthenticated=\(api.isAuthenticated)")
        } catch {
            fail("register + login", "\(error)")
            print("\nCannot continue without a session.")
            exit(1)
        }

        // 2. Create the session container.
        var sessionID = 0
        do {
            sessionID = try await api.createSession(startedAt: Date().addingTimeInterval(-3600), endedAt: Date())
            pass("createSession", "id=\(sessionID)")
        } catch {
            fail("createSession", "\(error)")
        }

        guard sessionID != 0 else {
            print("\n\(failures) FAILED")
            exit(1)
        }

        // 3. Multipart event upload with a real clip.
        var eventID = 0
        do {
            eventID = try await api.uploadEvent(
                sessionID: sessionID,
                occurredAt: Date().addingTimeInterval(-1800),
                eventType: "snoring",
                durationSeconds: 20,
                audioFileURL: clipURL
            )
            pass("uploadEvent", "multipart, id=\(eventID)")
        } catch {
            fail("uploadEvent", "\(error)")
        }

        // 4. Motion batch.
        do {
            let samples = (0..<5).map { index in
                MotionSampleData(
                    timestamp: Date().addingTimeInterval(Double(index)),
                    accX: 0.01, accY: -0.02, accZ: 0.99
                )
            }
            try await api.uploadMotionData(sessionID: sessionID, samples: samples)
            pass("uploadMotionData", "5 samples")
        } catch {
            fail("uploadMotionData", "\(error)")
        }

        // 5. Kick off the analysis (202, runs in the worker).
        do {
            try await api.triggerAnalysis(sessionID: sessionID)
            pass("triggerAnalysis", "accepted")
        } catch {
            fail("triggerAnalysis", "\(error)")
        }

        // 6. Authenticated clip download - the replay path.
        if eventID != 0 {
            do {
                let data = try await api.downloadClip(sessionID: sessionID, eventID: eventID)
                pass("downloadClip", "\(data.count) bytes round-tripped")
                if data != (try? Data(contentsOf: clipURL)) {
                    fail("downloadClip content", "bytes differ from the uploaded file")
                } else {
                    pass("downloadClip content", "identical to the uploaded file")
                }
            } catch {
                fail("downloadClip", "\(error)")
            }
        }

        // 7. A dead token must log the client out instead of looping or crashing.
        KeychainHelper.token = "not-a-real-token"
        do {
            _ = try await api.downloadClip(sessionID: sessionID, eventID: max(eventID, 1))
            fail("401 handling", "request unexpectedly succeeded with a bogus token")
        } catch {
            if api.isAuthenticated {
                fail("401 handling", "still authenticated after a 401")
            } else {
                pass("401 handling", "logged out on 401")
            }
        }

        print(failures == 0 ? "\nALL \(checks) CHECKS PASSED" : "\n\(failures) of \(checks) CHECKS FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
