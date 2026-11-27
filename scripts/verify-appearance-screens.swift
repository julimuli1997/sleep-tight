import Foundation
import SwiftUI

// The screen-side half of the appearance gate: `scripts/check.sh appearance` proves the
// *model* (persistence, fallback, mapping); this proves the fourteen screens it paints.
//
//   scripts/check.sh appearance-screens
//
// Three things are checked, all of them source-derived so a review does not depend on
// somebody re-reading 6 000 lines:
//
// 1. Every paint decision that names a literal colour (`Color(red:…)`, `Color.white`,
//    `Color.black`) is either guarded by a `scheme ==` test — both branches present, so
//    both appearances are drawn — or listed below with a written reason. A new literal
//    fails; a listed one that disappeared fails too, so the list cannot rot.
//    Semantic colours (`.primary`, `.secondary`, `.clear`, `Color.accentColor`) are
//    exempt: they *are* the adaptive answer.
// 2. The one application point. `.preferredColorScheme` and
//    `UIWindow.overrideUserInterfaceStyle` are each asserted to appear exactly once, in
//    `AppearanceScope.swift`; a second site is exactly how the SwiftUI environment and the
//    UIKit trait collection drift apart (the app would show one appearance and the sheet
//    chrome another). `Theme.adaptive`'s dynamic provider is pinned the same way.
// 3. The two tokens the switch's contrast defects were fixed with — `Theme.indigo` (the
//    player glyph, was #5E5CE6 at 2.99:1) and `Theme.coralText` (the fading timer, was
//    `.orange` at 2.20:1) — are re-measured against `Surface.cardBase` from the real
//    `ColorTokens.swift`. Their values are read out of `Theme.swift`, so editing the token
//    cannot quietly drop it below the 4.5:1 text target that motivated it.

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
struct ScreensAudit {
    /// Every screen and sheet the appearance reaches. A renamed file must fail loudly here
    /// rather than silently shrink the audit.
    static let screens = [
        "RecordingView.swift", "HistoryView.swift", "InsightsView.swift", "SoundsView.swift",
        "SettingsView.swift", "AISettingsView.swift", "PrivacyView.swift", "ScheduleSheet.swift",
        "ClipPlayerView.swift", "HypnogramChart.swift", "Starfield.swift", "SeasonalKit.swift",
        "Theme.swift", "ContentView.swift",
    ]

    /// A literal paint site that is not scheme-guarded, with the reason it is allowed to be.
    /// `count` is exact: a second copy of the same line fails, and so does deleting the last.
    struct Exception {
        let file: String
        let needle: String
        let count: Int
        let reason: String
    }

    static let exceptions: [Exception] = [
        .init(file: "RecordingView.swift",
              needle: "Capsule().fill(Color(red: 0.937, green: 0.545, blue: 0.502))", count: 1,
              reason: "candy-cane base under the level meter; Christmas Eve only (Season.isChristmasEve), decoration, carries no information"),
        .init(file: "RecordingView.swift",
              needle: ".fill(Color.white)", count: 1,
              reason: "candy-cane stripes, masked onto the base above; same one-day decoration"),
        .init(file: "Starfield.swift",
              needle: "with: .color(Color.white.opacity(alpha))", count: 1,
              reason: "snowflake; inside `if Season.isChristmasEve`, decoration only"),
        .init(file: "SeasonalKit.swift",
              needle: ".fill(Color.white.opacity(0.95))", count: 1,
              reason: "ChipSnow — snow on the star chip's top edge, Christmas Eve only"),
        .init(file: "SeasonalKit.swift",
              needle: ".fill(Color.white.opacity(0.9))", count: 1,
              reason: "ChipSnow second drift, Christmas Eve only"),
        .init(file: "SeasonalKit.swift",
              needle: ".fill(Color.white.opacity(0.85))", count: 1,
              reason: "ChipSnow third drift, Christmas Eve only"),
        .init(file: "SeasonalKit.swift",
              needle: ".fill(Color.white)", count: 1,
              reason: "berry glint on the mistletoe sprig — a specular highlight, decoration only"),
        .init(file: "Theme.swift",
              needle: ".strokeBorder(.white.opacity(isEnabled ? 0.18 : 0), lineWidth: 1)", count: 1,
              reason: "top hairline on the primary button's brand gradient; a highlight on a fixed brand fill, not ink on a surface"),
        .init(file: "ContentView.swift",
              needle: ".background(Color.black)", count: 1,
              reason: "WidthProbe letterbox, reached only with the `-ui.width` diagnostic default; never painted on a normal launch"),
    ]

    /// Paint roles. A literal in one of these is a colour somebody chose on purpose (unlike
    /// a mask or a shadow parameter, which are alpha only).
    static let paintRoles = [
        ".fill(", ".background(", ".foregroundStyle(", ".foregroundColor(", ".tint(",
        ".stroke(", ".strokeBorder(", "with: .color(",
    ]

    static let literals = ["Color(red:", ".white", ".black"]
    static let semantic = ["Color.primary", "Color.secondary", "Color.clear",
                           ".primary)", ".secondary)", ".clear)"]

    /// Set once in `main()` from `locateRoot()`.
    static var repoRoot: URL!

    /// The repo root, found rather than assumed. `#filePath` is whatever `check.sh` passed
    /// (`scripts/…`, i.e. relative), so resolving it against the *caller's* cwd is only
    /// correct when the caller happens to sit at the root — and a harness that scans nothing
    /// still prints "0 hits" for every "must be zero" gate. Walk up from both the cwd and the
    /// script's own directory looking for a file only the repo has.
    static func locateRoot() -> URL? {
        let anchors = ["ios/SleepTracker/Views/Theme.swift"]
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
        guard let root = locateRoot() else {
            print("  FAIL could not find the repo root (looked for ios/SleepTracker/Views/Theme.swift) — run it from the repo root or set SLEEP_TIGHT_ROOT")
            exit(1)
        }
        repoRoot = root
        let views = root.appendingPathComponent("ios/SleepTracker/Views")

        // 1. The literal-colour audit.
        var unmatched: [String] = []
        var matchedCounts = [String: Int]()
        var paintSites = 0

        for screen in screens {
            let url = views.appendingPathComponent(screen)
            guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                check("\(screen) exists", false, "could not read \(url.path)")
                continue
            }
            check("\(screen) is audited", true, "\(text.split(separator: "\n").count) lines")

            let lines = text.components(separatedBy: "\n")
            for (index, line) in lines.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard !trimmed.hasPrefix("//") else { continue }
                guard paintRoles.contains(where: { line.contains($0) }) else { continue }
                guard literals.contains(where: { line.contains($0) }) else { continue }
                guard !semantic.contains(where: { line.contains($0) }) else { continue }
                guard !isGuarded(lines: lines, at: index) else { continue }
                paintSites += 1

                let key = exceptions.firstIndex { exception in
                    exception.file == screen && trimmed.contains(exception.needle)
                }
                if let key {
                    matchedCounts["\(exceptions[key].file)|\(exceptions[key].needle)", default: 0] += 1
                } else {
                    unmatched.append("\(screen):\(index + 1): \(trimmed)")
                }
            }
        }

        check("no unguarded literal paint site is missing a reason",
              unmatched.isEmpty,
              unmatched.isEmpty ? "\(paintSites) site(s), all accounted for" : unmatched.joined(separator: " | "))

        for exception in exceptions {
            let seen = matchedCounts["\(exception.file)|\(exception.needle)"] ?? 0
            check("allowlist entry for \(exception.file) is still true",
                  seen == exception.count,
                  "\(exception.needle) → \(seen) hit(s), expected \(exception.count); \(exception.reason)")
        }

        // 2. The single application point. `occurrences` reports one entry per file with a
        //    count, so the assertion is on the sum — two calls in one file must fail too.
        let app = root.appendingPathComponent("ios/SleepTracker")
        let preferred = occurrences(of: ".preferredColorScheme(", under: app)
        check("`.preferredColorScheme` is applied exactly once, at the app root",
              preferred.reduce(0) { $0 + $1.count } == 1 && preferred.first?.file == "Views/AppearanceScope.swift",
              describe(preferred))

        let overrides = occurrences(of: "overrideUserInterfaceStyle =", under: app)
        check("the window style is assigned exactly once",
              overrides.reduce(0) { $0 + $1.count } == 1 && overrides.first?.file == "Views/AppearanceScope.swift",
              describe(overrides))

        let scope = text("Views/AppearanceScope.swift")
        check("`.system` clears the SwiftUI override instead of leaving it alone",
              scope.contains("case .system: return nil"),
              "colorScheme switch returns nil for .system")
        check("`.system` clears the UIKit override to .unspecified",
              scope.contains("case .unspecified: return .unspecified"),
              "interfaceStyle maps to UIKit's .unspecified")

        let appFile = text("SleepTrackerApp.swift")
        check("the scope is installed once, at the WindowGroup root",
              occurrences(of: "AppearanceScope()", under: app).reduce(0) { $0 + $1.count } == 1
                && appFile.contains(".modifier(AppearanceScope())"),
              "SleepTrackerApp.swift")

        let theme = text("Views/Theme.swift")
        check("`Theme.adaptive` reads the trait collection, not the SwiftUI environment",
              theme.contains("trait.userInterfaceStyle == .dark"),
              "adaptive() dynamic provider")

        // 3. The two tokens the switch made necessary, re-measured.
        for token in ["indigo", "coralText"] {
            guard let halves = adaptiveHalves(of: token, in: theme) else {
                check("Theme.\(token) is an adaptive token", false, "could not parse its light/dark halves")
                continue
            }
            let light = RGB(halves.light.0, halves.light.1, halves.light.2)
            let dark = RGB(halves.dark.0, halves.dark.1, halves.dark.2)
            let lightRatio = light.contrast(Surface.cardBase(.light))
            let darkRatio = dark.contrast(Surface.cardBase(.dark))
            check("Theme.\(token) text clears 4.5:1 in light mode", lightRatio >= 4.5 - 0.005,
                  String(format: "%.2f:1 on the light card base", lightRatio))
            check("Theme.\(token) text clears 4.5:1 in dark mode", darkRatio >= 4.5 - 0.005,
                  String(format: "%.2f:1 on the dark card base", darkRatio))
        }

        print(failures == 0 ? "\nALL CHECKS PASSED" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }

    /// Both branches present: the literal is the light half or the dark half of a
    /// `scheme ==` decision, so the other appearance has its own value right there.
    static func isGuarded(lines: [String], at index: Int) -> Bool {
        let lower = max(0, index - 5)
        let window = lines[lower...index].joined(separator: " ")
        return window.contains("scheme ==") || window.contains("scheme !=") || window.contains("isDark")
    }

    /// `static let coralText = adaptive(light: (0.796, 0.271, 0.231), dark: (…)` — the six
    /// numbers, in source order.
    static func adaptiveHalves(of token: String, in source: String) -> (light: (Double, Double, Double), dark: (Double, Double, Double))? {
        let marker = "static let \(token) = adaptive(light: ("
        guard let range = source.range(of: marker) else { return nil }
        let line = source[range.upperBound...].prefix { $0 != "\n" }

        var numbers: [Double] = []
        var current = ""
        for character in line {
            if character.isNumber || character == "." {
                current.append(character)
            } else if !current.isEmpty {
                numbers.append(Double(current) ?? -1)
                current = ""
            }
        }
        if !current.isEmpty { numbers.append(Double(current) ?? -1) }
        guard numbers.count >= 6 else { return nil }
        return ((numbers[0], numbers[1], numbers[2]), (numbers[3], numbers[4], numbers[5]))
    }

    static func text(_ relative: String) -> String {
        (try? String(contentsOf: repoRoot.appendingPathComponent("ios/SleepTracker").appendingPathComponent(relative),
                     encoding: .utf8)) ?? ""
    }

    struct Hit {
        let file: String
        let count: Int
    }

    static func occurrences(of needle: String, under directory: URL) -> [Hit] {
        guard let walker = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) else {
            return []
        }
        var hits: [Hit] = []
        for case let file as URL in walker where file.pathExtension == "swift" {
            guard let body = try? String(contentsOf: file, encoding: .utf8) else { continue }
            var count = 0
            var rest = Substring(body)
            while let range = rest.range(of: needle) {
                count += 1
                rest = rest[range.upperBound...]
            }
            if count > 0 {
                let path = file.path.replacingOccurrences(of: directory.path + "/", with: "")
                hits.append(Hit(file: path, count: count))
            }
        }
        return hits
    }

    static func describe(_ hits: [Hit]) -> String {
        hits.isEmpty ? "0 hit(s)" : hits.map { "\($0.file)×\($0.count)" }.joined(separator: ", ")
    }
}
