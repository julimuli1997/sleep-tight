import Foundation

// The System / Light / Dark choice is one string in `UserDefaults`, and the whole app's
// look hangs off it. Every way it can fail is silent: a value that resolves to the wrong
// case paints the wrong scheme, a fallback that throws breaks the launch, and a key the
// widget can also read lets the extension disagree with the phone. This harness drives the
// real model file, not a copy of its rules.
//
//   scripts/check.sh appearance
//
// The suite is its own (`sleep-tight.verify-appearance`), never `.standard`: the harness
// must neither touch nor be confused by the appearance this machine happens to have
// stored. `UserDefaults(suiteName:)` is the API `@AppStorage` writes through, so the round
// trip is real persistence and not a mock.
//
// A relaunch is a second *process*, not a second `UserDefaults` object: cfprefsd hands the
// same cached domain to an in-process re-read, so an in-process "reload" would pass even if
// nothing had been flushed to disk. Sections 8 and 9 therefore re-execute this binary.
//
// What this file cannot assert is the SwiftUI/UIKit half — `ColorScheme` and
// `UIUserInterfaceStyle` do not exist without the frameworks. That mapping is proved by
// the forced-appearance captures (`-app.appearance light` on a dark phone must be
// pixel-identical to `system light`), per the design contract §7.2, and structurally by
// `scripts/check.sh appearance-screens`.

nonisolated(unsafe) var failures = 0

func check(_ name: String, _ condition: Bool, _ detail: String) {
    if condition {
        print("  PASS \(name) — \(detail)")
    } else {
        failures += 1
        print("  FAIL \(name) — \(detail)")
    }
}

@main
struct Harness {
    static let suite = "sleep-tight.verify-appearance"

    /// Set once in `main()` from `locateRoot()`.
    static var repoRoot: URL!

    static func locateRoot() -> URL? {
        let anchors = ["ios/SleepTracker/Services/AppAppearance.swift", "ios/SleepTracker/Views/Theme.swift"]
        var starts: [URL] = []
        if let configured = ProcessInfo.processInfo.environment["SLEEP_TIGHT_ROOT"] {
            starts.append(URL(fileURLWithPath: configured))
        }
        starts.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
        starts.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent())
        for start in starts {
            var directory = start
            for _ in 0..<6 {
                if anchors.allSatisfy({
                    FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path)
                }) {
                    return directory
                }
                let parent = directory.deletingLastPathComponent()
                if parent.path == directory.path { break }
                directory = parent
            }
        }
        return nil
    }

    static func main() {
        let arguments = CommandLine.arguments

        // Child modes: the parent re-executes this binary so "relaunch" is a real process.
        if let index = arguments.firstIndex(of: "--child") {
            let phase = index + 1 < arguments.count ? arguments[index + 1] : ""
            let expected = index + 2 < arguments.count ? arguments[index + 2] : ""
            child(phase: phase, expected: expected)
            return
        }

        guard let defaults = UserDefaults(suiteName: suite) else {
            print("  FAIL could not open the harness suite \"\(suite)\"")
            exit(1)
        }
        // The source gates below need the repo, and `#filePath` is relative when `check.sh`
        // invokes the compiler — resolving it against the caller's cwd is only right if the
        // caller sits at the root. Find it, or fail: an unreadable tree would make every
        // "must be zero occurrences" gate pass without looking at anything.
        guard let root = locateRoot() else {
            print("  FAIL could not find the repo root (looked for ios/SleepTracker/Services/AppAppearance.swift) — run it from the repo root or set SLEEP_TIGHT_ROOT")
            exit(1)
        }
        repoRoot = root
        defaults.removePersistentDomain(forName: suite)
        let key = AppAppearance.storageKey

        // 1. A fresh install: System, and reading it must not create the key.
        check("a fresh install reads System", AppAppearance.stored(in: defaults) == .system,
              String(describing: AppAppearance.stored(in: defaults)))
        check("reading a fresh install writes nothing", defaults.object(forKey: key) == nil,
              defaults.object(forKey: key).map { "\($0)" } ?? "nil")

        // 2. Round trip, written the way `@AppStorage` writes it: one raw string.
        let writes: [(AppAppearance, String)] = [
            (.light, "light"), (.dark, "dark"), (.system, "system"), (.light, "light"),
        ]
        for (appearance, literal) in writes {
            defaults.set(appearance.rawValue, forKey: key)
            check("stores .\(literal) as the raw string \"\(literal)\"",
                  defaults.string(forKey: key) == literal,
                  defaults.string(forKey: key) ?? "nil")
            check("reads \"\(literal)\" back as .\(literal)",
                  AppAppearance.stored(in: defaults) == appearance,
                  String(describing: AppAppearance.stored(in: defaults)))
        }
        check("the last write wins", AppAppearance.stored(in: defaults) == .light,
              String(describing: AppAppearance.stored(in: defaults)))

        // 3. Unknown, empty and wrong-shape values resolve to System — and stay untouched,
        //    so a build that does not understand a value cannot reset it.
        for corrupt in ["sepia", "", "\u{0}", "Dark", "SYSTEM", " light", "dark ", "system\n"] {
            defaults.set(corrupt, forKey: key)
            let resolved = AppAppearance.stored(in: defaults)
            let survived = defaults.string(forKey: key) == corrupt
            check("\(quoted(corrupt)) resolves to System", resolved == .system, String(describing: resolved))
            check("\(quoted(corrupt)) is not written back", survived, defaults.string(forKey: key).map(quoted) ?? "nil")
        }

        defaults.set(42, forKey: key)
        check("a non-string value resolves to System", AppAppearance.stored(in: defaults) == .system,
              String(describing: AppAppearance.stored(in: defaults)))
        // Still 42: the read did not replace an unreadable value with a valid one.
        // (Whether `string(forKey:)` bridges the number to "42" is Foundation's business;
        // what matters is that the stored object was not rewritten.)
        check("a non-string value is left alone", defaults.integer(forKey: key) == 42,
              "\(defaults.integer(forKey: key))")

        defaults.removeObject(forKey: key)
        check("a missing key resolves to System", AppAppearance.stored(in: defaults) == .system,
              String(describing: AppAppearance.stored(in: defaults)))
        check("a missing key is still missing after the read", defaults.object(forKey: key) == nil,
              defaults.object(forKey: key).map { "\($0)" } ?? "nil")

        // 4. The copy. Compared as literals, because these three strings *are* the menu.
        check("titles are the menu's copy, in order",
              AppAppearance.allCases.map(\.title) == ["System", "Light", "Dark"],
              AppAppearance.allCases.map(\.title).joined(separator: ", "))

        // 5. The mapping. A fourth case must fail here, not ship silently.
        check("allCases is exactly system / light / dark, in that order",
              AppAppearance.allCases.map(\.rawValue) == ["system", "light", "dark"],
              AppAppearance.allCases.map(\.rawValue).joined(separator: ", "))
        check(".system maps to .unspecified", AppAppearance.system.interfaceStyle == .unspecified,
              String(describing: AppAppearance.system.interfaceStyle))
        check(".light maps to .light", AppAppearance.light.interfaceStyle == .light,
              String(describing: AppAppearance.light.interfaceStyle))
        check(".dark maps to .dark", AppAppearance.dark.interfaceStyle == .dark,
              String(describing: AppAppearance.dark.interfaceStyle))

        // 6. The key is the one the design contract names, and the one a launch argument
        //    can drive (`-app.appearance dark`).
        check("the storage key is \"app.appearance\"", key == "app.appearance", key)

        // 7. Source gates: the widget cannot follow the choice, and nobody re-spells the
        //    key at a call site.
        check("the widget extension never mentions the key",
              occurrences(of: "app.appearance", under: "ios/SleepTrackerWidget") == 0,
              "\(occurrences(of: "app.appearance", under: "ios/SleepTrackerWidget")) hit(s)")
        check("the key is spelled as a string literal once, where it is defined",
              occurrences(of: "\"app.appearance\"", under: "ios/SleepTracker") == 1,
              "\(occurrences(of: "\"app.appearance\"", under: "ios/SleepTracker")) hit(s)")
        check("the shared target does not carry the key",
              occurrences(of: "app.appearance", under: "ios/Shared") == 0,
              "\(occurrences(of: "app.appearance", under: "ios/Shared")) hit(s)")

        // The superseded contract (`t_2e85af80`: key `appearance.mode`, argument
        // `-ui.appearance`, type `AppearanceMode`) is retired by the delivery-lead decision
        // on `t_701b5074`. No alias and no fallback may exist: a second key is a second
        // source of truth, and a write to the old one would silently outlive this build.
        check("the superseded `appearance.mode` key appears nowhere in the app",
              occurrences(of: "appearance.mode", under: "ios") == 0,
              "\(occurrences(of: "appearance.mode", under: "ios")) hit(s)")
        check("the superseded `-ui.appearance` argument is not handled",
              occurrences(of: "ui.appearance", under: "ios") == 0,
              "\(occurrences(of: "ui.appearance", under: "ios")) hit(s)")

        // 8. A relaunch. The value is written the way `@AppStorage` writes it, flushed, and
        //    read by a *new process* — the only version of "persists across restart" that
        //    cannot pass on cfprefsd's in-process cache.
        defaults.set(AppAppearance.dark.rawValue, forKey: key)
        defaults.synchronize()
        let darkRelaunch = spawn(["--child", "relaunch", "dark"])
        check("a relaunch reads the stored .dark", darkRelaunch.ok, darkRelaunch.detail)

        defaults.set(AppAppearance.light.rawValue, forKey: key)
        defaults.synchronize()
        let lightRelaunch = spawn(["--child", "relaunch", "light"])
        check("a second relaunch reads the updated .light", lightRelaunch.ok, lightRelaunch.detail)

        defaults.set("sepia", forKey: key)
        defaults.synchronize()
        let corruptRelaunch = spawn(["--child", "relaunch", "system"])
        check("a relaunch resolves a stored corrupt value to System", corruptRelaunch.ok, corruptRelaunch.detail)
        check("that relaunch did not rewrite the corrupt value",
              defaults.string(forKey: key) == "sepia", defaults.string(forKey: key) ?? "nil")

        // 9. The launch-argument route. `-app.appearance <raw>` is how the forced appearance
        //    is captured on a host with no tap bridge: the argument lands in
        //    `NSArgumentDomain` under exactly this key, which is why the key may not be
        //    renamed without breaking every capture.
        let forced = spawn(["--child", "launch-argument", "dark", "-app.appearance", "dark"])
        check("`-app.appearance dark` is read as .dark", forced.ok, forced.detail)
        let unknown = spawn(["--child", "launch-argument", "system", "-app.appearance", "sepia"])
        check("a launch argument the app does not know falls back to System", unknown.ok, unknown.detail)

        // 10. The OS matrix. UIKit's `.unspecified` means "inherit the phone", so this is
        //     the whole rule: `.system` follows whatever the OS reports, `.light`/`.dark`
        //     ignore it until the user switches back. The live half of this claim (one
        //     process, phone flipped on the simulator) is in DESIGN §15; this pins the
        //     mapping the live run has to agree with.
        for os in [AppInterfaceStyle.light, .dark] {
            let name = os == .light ? "a light" : "a dark"
            check(".system on \(name) iPhone follows the iPhone",
                  effective(.system, on: os) == os, String(describing: effective(.system, on: os)))
            check(".light on \(name) iPhone stays Light",
                  effective(.light, on: os) == .light, String(describing: effective(.light, on: os)))
            check(".dark on \(name) iPhone stays Dark",
                  effective(.dark, on: os) == .dark, String(describing: effective(.dark, on: os)))
        }

        defaults.removePersistentDomain(forName: suite)
        print(failures == 0 ? "\nALL CHECKS PASSED" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }

    /// What the window ends up with, given the choice and the phone's own appearance.
    /// `AppInterfaceStyle.unspecified` is UIKit's "inherit", so it is replaced by the OS
    /// value; a forced choice is returned as-is. Mirrors `AppearanceScope`, which assigns
    /// `appearance.interfaceStyle.uiStyle` to every window.
    static func effective(_ appearance: AppAppearance, on os: AppInterfaceStyle) -> AppInterfaceStyle {
        appearance.interfaceStyle == .unspecified ? os : appearance.interfaceStyle
    }

    /// The child side of sections 8 and 9: one assertion, one exit code.
    static func child(phase: String, expected: String) {
        let resolved: AppAppearance
        let subject: String
        switch phase {
        case "relaunch":
            guard let defaults = UserDefaults(suiteName: suite) else {
                print("  FAIL child could not open the suite")
                exit(1)
            }
            resolved = AppAppearance.stored(in: defaults)
            subject = "the relaunched process"
        case "launch-argument":
            // `UserDefaults.standard` is where NSArgumentDomain is consulted, i.e. the same
            // read `@AppStorage` does.
            resolved = AppAppearance.stored(in: .standard)
            subject = "the launch-argument child"
        default:
            print("  FAIL unknown child phase \"\(phase)\"")
            exit(1)
        }
        check("\(subject) resolves to .\(expected)", resolved.rawValue == expected,
              "resolved .\(resolved.rawValue)")
        exit(failures == 0 ? 0 : 1)
    }

    struct ChildResult {
        let status: Int32
        let output: String
        /// A child that printed nothing — or printed no PASS — must not count as success: a
        /// silently skipped assertion would otherwise look identical to a passing one.
        var ok: Bool { status == 0 && output.contains("PASS") }
        var detail: String {
            let last = output.split(separator: "\n").last.map(String.init) ?? "no output"
            return "exit \(status), \(last)"
        }
    }

    static func spawn(_ arguments: [String]) -> ChildResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return ChildResult(status: -1, output: "could not spawn \(executablePath): \(error)")
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return ChildResult(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }

    static var executablePath: String {
        if let path = Bundle.main.executablePath { return path }
        let first = CommandLine.arguments[0]
        return first.hasPrefix("/") ? first : FileManager.default.currentDirectoryPath + "/" + first
    }

    static func quoted(_ text: String) -> String {
        "\"" + text.unicodeScalars.map { scalar in
            scalar.value < 32 ? String(format: "\\u{%X}", scalar.value) : String(Character(scalar))
        }.joined() + "\""
    }

    /// Every `occurrence` of `needle` in the `.swift` files under `relative`, from the repo
    /// root. Returns `-1` when the tree cannot be read, so a gate that asserts "zero hits"
    /// fails instead of passing vacuously.
    static func occurrences(of needle: String, under relative: String) -> Int {
        guard let root = repoRoot else { return -1 }
        let directory = root.appendingPathComponent(relative)
        guard let walker = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) else {
            return -1
        }
        var hits = 0
        for case let file as URL in walker where file.pathExtension == "swift" {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            var rest = Substring(text)
            while let range = rest.range(of: needle) {
                hits += 1
                rest = rest[range.upperBound...]
            }
        }
        return hits
    }
}
