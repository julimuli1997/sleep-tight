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
// What this file cannot assert is the SwiftUI/UIKit half — `ColorScheme` and
// `UIUserInterfaceStyle` do not exist without the frameworks. That mapping is proved by
// the forced-appearance captures (`-app.appearance light` on a dark phone must be
// pixel-identical to `system light`), per the design contract §7.2.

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

    static func main() {
        guard let defaults = UserDefaults(suiteName: suite) else {
            print("  FAIL could not open the harness suite \"\(suite)\"")
            exit(1)
        }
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

        defaults.removePersistentDomain(forName: suite)
        print(failures == 0 ? "\nALL CHECKS PASSED" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }

    static func quoted(_ text: String) -> String {
        "\"" + text.unicodeScalars.map { scalar in
            scalar.value < 32 ? String(format: "\\u{%X}", scalar.value) : String(Character(scalar))
        }.joined() + "\""
    }

    /// Every `occurrence` of `needle` in the `.swift` files under `relative`, from the repo
    /// root — `#filePath` is `scripts/…`, so the gate does not depend on the caller's cwd.
    static func occurrences(of needle: String, under relative: String) -> Int {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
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
