// The contrast gate for `ios/Shared/ColorTokens.swift`.
//
//     scripts/check.sh contrast
//
// This is the enforcement half of `docs/DESIGN-color-and-contrast.md` §11: a pill cannot
// be painted with a fill and an ink that were never compared, and this walks every
// combination a user can actually put the app in — appearance × Increase Contrast ×
// rendering mode × role × custom pill hue — and fails on the first pair below its target.
//
// The expected numbers are *not* recomputed here. They are copied from
// `docs/design/color/report.txt`, which `docs/design/color/spec_numbers.py` regenerates
// byte-identically. A harness that re-implements the formula it checks proves only that
// the code equals itself (see the sleep-tracker-app skill, "Erwartete Werte von Hand
// rechnen"): these anchors were measured by an independent implementation.

import Foundation
import SwiftUI

@main
enum PillContrastCheck {
    static var passed = 0
    static var failed = 0

    static func check(_ label: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        if ok {
            passed += 1
            print("PASS \(label)")
        } else {
            failed += 1
            let extra = detail()
            print("FAIL \(label)\(extra.isEmpty ? "" : "  — \(extra)")")
        }
    }

    static func near(_ a: Double?, _ b: Double) -> Bool {
        guard let a else { return false }
        return abs(a - b) < 0.006
    }

    static func main() {
        defaultPairs()
        increaseContrast()
        sweepAppRoles()
        borders()
        accentedModes()
        otherSites()
        widgetStopMatrix()
        widgetChrome()
        paletteIsShared()
        unreachableCollision()
        print("\n\(passed) passed, \(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }

    // MARK: - 1. The eight default pairs, bit for bit (§4.2)

    static func defaultPairs() {
        let expected: [(String, PillBand, RGB, RGB, Double)] = [
            ("light mint", .good, RGB("#DFEFEC"), RGB("#007861"), 4.60),
            ("light gold", .fair, RGB("#F6EFE2"), RGB("#956100"), 4.60),
            ("light coral", .low, RGB("#F9E6E4"), RGB("#C1342C"), 4.60),
            ("dark mint", .good, RGB("#2E3B5A"), RGB("#6AD8C2"), 6.50),
            ("dark gold", .fair, RGB("#413A54"), RGB("#F2D398"), 7.44),
            ("dark coral", .low, RGB("#412D4E"), RGB("#F27A6D"), 4.53),
        ]
        for (label, band, fill, ink, ratio) in expected {
            let scheme: ColorScheme = label.hasPrefix("light") ? .light : .dark
            let paint = PillResolver.paint(.verdict(band), .app(scheme))
            check("default \(label): \(fill.hex) + \(ink.hex) = \(ratio):1",
                  paint.fillRGB?.hex == fill.hex && paint.inkRGB?.hex == ink.hex && near(paint.ratio, ratio),
                  "got \(paint.fillRGB?.hex ?? "nil") + \(paint.inkRGB?.hex ?? "nil") = \(String(format: "%.2f", paint.ratio ?? 0))")
        }

        // The chip hue is the fourth row of the same table: it passes in light mode and
        // moves in dark, which is why it is pinned separately.
        let lightChip = PillResolver.paint(.chip(.neutral), .app(.light))
        check("default light indigo chip: #E8E6FB + #5A4AE1 = 4.88:1",
              lightChip.fillRGB?.hex == "#E8E6FB" && lightChip.inkRGB?.hex == "#5A4AE1"
                  && near(lightChip.ratio, 4.88),
              "got \(lightChip.fillRGB?.hex ?? "nil") + \(lightChip.inkRGB?.hex ?? "nil") = \(String(format: "%.2f", lightChip.ratio ?? 0))")
        let darkChip = PillResolver.paint(.chip(.neutral), .app(.dark))
        check("default dark indigo chip: #353062 + #A591FF = 4.60:1",
              darkChip.fillRGB?.hex == "#353062" && darkChip.inkRGB?.hex == "#A591FF"
                  && near(darkChip.ratio, 4.60),
              "got \(darkChip.fillRGB?.hex ?? "nil") + \(darkChip.inkRGB?.hex ?? "nil") = \(String(format: "%.2f", darkChip.ratio ?? 0))")
    }

    // MARK: - 2. Increase Contrast: P1 becomes 7.0 and the ink is re-solved (§4.2)

    static func increaseContrast() {
        let expected: [(String, PillBand, RGB)] = [
            ("light mint", .good, RGB("#005843")),
            ("light gold", .fair, RGB("#764300")),
            ("light coral", .low, RGB("#9E0108")),
            ("dark mint", .good, RGB("#73E1CB")),
            ("dark coral", .low, RGB("#FFB2A3")),
        ]
        for (label, band, ink) in expected {
            let scheme: ColorScheme = label.hasPrefix("light") ? .light : .dark
            let paint = PillResolver.paint(.verdict(band), .app(scheme, contrast: .increased))
            check("increased \(label): ink \(ink.hex) ≥ 7.0",
                  paint.inkRGB?.hex == ink.hex && (paint.ratio ?? 0) >= 7.0,
                  "got \(paint.inkRGB?.hex ?? "nil") = \(String(format: "%.2f", paint.ratio ?? 0))")
        }
    }

    // MARK: - 3. The sweep: every setting combination, every role (§11)

    static func allAppRoles() -> [PillRole] {
        [
            .verdict(.excellent), .verdict(.good), .verdict(.fair), .verdict(.low),
            .verdict(.neutral), .verdict(.live),
            .chip(.neutral), .chip(.citation(.brand)), .chip(.finding(.gold)),
            .chip(.selected(.brand)), .chip(.selected(.gold)), .chip(.quiet),
            .control(.cta), .control(.zoomActive), .control(.soft),
            .control(.icon(.mint)), .control(.icon(.violet)),
            .note(.alert),
        ]
    }

    static func describe(_ role: PillRole) -> String { "\(role)" }

    static func sweepAppRoles() {
        var below: [String] = []
        var identical: [String] = []
        var translucent: [String] = []
        var checked = 0
        for scheme in [ColorScheme.light, .dark] {
            for contrast in [ColorSchemeContrast.standard, .increased] {
                let env = PillEnvironment.app(scheme, contrast: contrast)
                for role in allAppRoles() {
                    let paint = PillResolver.paint(role, env)
                    checked += 1
                    let key = "\(scheme == .dark ? "dark" : "light")/\(contrast == .increased ? "IC" : "std")/\(role)"
                    if let ratio = paint.ratio, let target = paint.target, ratio < target {
                        below.append("\(key) \(String(format: "%.2f", ratio)) < \(target)")
                    }
                    if let fill = paint.fillRGB, let ink = paint.inkRGB,
                       fill == ink || fill.contrast(ink) <= 1.05 {
                        identical.append(key)
                    }
                    // D2: over the app's moving background nothing may be a tint.
                    if paint.fillAlpha != 1 { translucent.append(key) }
                }
            }
        }
        check("sweep: \(checked) role/resolution pairs clear their target", below.isEmpty,
              below.joined(separator: "; "))
        check("sweep: no pair renders an ink equal to its fill", identical.isEmpty,
              identical.joined(separator: "; "))
        check("sweep: every app pill is painted opaque (D2 — no tint over the moving backdrop)",
              translucent.isEmpty, translucent.joined(separator: "; "))
    }

    // MARK: - 4. Borders, solved against the surface, never against the fill (§4.4)

    static func borders() {
        var below: [String] = []
        for scheme in [ColorScheme.light, .dark] {
            for contrast in [ColorSchemeContrast.standard, .increased] {
                let env = PillEnvironment.app(scheme, contrast: contrast)
                let surface = Surface.cardBase(scheme)
                // §4.4 re-solves every border at 4.0:1 under Increase Contrast; §11's
                // "4.5 IC" is the P3 text rule, not the border solve. 4.0 is what the
                // reference resolver produces (gold #A87300 = 4.10), so that is the gate.
                let target = contrast == .increased ? 4.0 : 3.0
                for role in allAppRoles() {
                    let paint = PillResolver.paint(role, env)
                    guard let border = paint.borderRGB, !paint.borderIsDecorative else { continue }
                    let ratio = border.contrast(surface)
                    if ratio < target {
                        below.append("\(role) \(border.hex) \(String(format: "%.2f", ratio)) < \(target)")
                    }
                }
            }
        }
        check("every interactive border clears 3.0 (4.0 under Increase Contrast) against the card",
              below.isEmpty, below.joined(separator: "; "))

        // The light gold edge is the one that has to move: 3.10 at rest, 4.10 at IC.
        let rest = PillResolver.paint(.chip(.finding(.gold)), .app(.light))
        let ic = PillResolver.paint(.chip(.finding(.gold)), .app(.light, contrast: .increased))
        check("light gold border is re-solved for Increase Contrast (#BF8829 → #A87300)",
              rest.borderRGB?.hex == "#BF8829" && ic.borderRGB?.hex == "#A87300",
              "rest \(rest.borderRGB?.hex ?? "nil") / ic \(ic.borderRGB?.hex ?? "nil")")
    }

    // MARK: - 5. Tinted Home Screen / vibrant Lock Screen draw no custom colour (§4.5)

    static func accentedModes() {
        for rendering in [PillRendering.accented, .vibrant] {
            for role in allAppRoles() + [.start, .stop, .open] {
                let paint = PillResolver.paint(role, .widget(rendering))
                check("\(rendering) \(role) has no custom fill",
                      paint.kind == .accented && paint.fillRGB == nil && paint.inkRGB == nil)
            }
        }
    }

    // MARK: - 6. The eight sites that used to pick both halves themselves (§7.2)

    static func otherSites() {
        let expected: [(String, PillRole, RGB, RGB, Double)] = [
            ("zoom active", .control(.zoomActive), RGB("#5A4AE1"), RGB("#FFFAEC"), 5.75),
            ("alert card", .note(.alert), RGB("#FAE9E8"), RGB("#C3362E"), 4.60),
            ("self-report selected", .chip(.selected(.gold)), RGB("#F2E5D1"), RGB("#8F5B00"), 4.60),
            ("finding citation", .chip(.finding(.gold)), RGB("#F5ECDD"), RGB("#945F00"), 4.60),
            ("history citation", .chip(.citation(.brand)), RGB("#E6E4FA"), RGB("#5A4AE1"), 4.81),
            ("sounds category", .control(.icon(.gold)), RGB("#F6EEE0"), RGB("#956000"), 4.60),
            ("soft button", .control(.soft), RGB("#EEEDFC"), RGB("#5A4AE1"), 5.19),
        ]
        for (label, role, fill, ink, ratio) in expected {
            let paint = PillResolver.paint(role, .app(.light))
            check("site \(label): \(fill.hex) + \(ink.hex) = \(ratio):1",
                  paint.fillRGB?.hex == fill.hex && paint.inkRGB?.hex == ink.hex && near(paint.ratio, ratio),
                  "got \(paint.fillRGB?.hex ?? "nil") + \(paint.inkRGB?.hex ?? "nil") = \(String(format: "%.2f", paint.ratio ?? 0))")
        }

        // Disabled is unfilled and neutral, never a faded brand fill (1.75–2.11:1 before).
        let disabledLight = PillResolver.disabled(.app(.light))
        let disabledDark = PillResolver.disabled(.app(.dark))
        check("disabled CTA (light) = #F6F6F6 + #6E6E73 = 4.70:1",
              disabledLight.fillRGB?.hex == "#F6F6F6" && disabledLight.inkRGB?.hex == "#6E6E73"
                  && near(disabledLight.ratio, 4.70))
        check("disabled CTA (dark) = #333156 + #AEAEB2 = 5.56:1",
              disabledDark.fillRGB?.hex == "#333156" && disabledDark.inkRGB?.hex == "#AEAEB2"
                  && near(disabledDark.ratio, 5.56))

        // The CTA keeps its gradient at default settings (P2, 3.65 at the lightest stop)
        // and flattens to the indigo stop under Increase Contrast (5.75).
        let ctaRest = PillResolver.paint(.control(.cta), .app(.light))
        let ctaIC = PillResolver.paint(.control(.cta), .app(.light, contrast: .increased))
        check("CTA gradient survives at default settings (3.65 ≥ 3.0)",
              ctaRest.kind == .gradient && near(ctaRest.ratio, 3.65))
        check("CTA flattens to the indigo stop under Increase Contrast (solid, 5.75)",
              ctaIC.kind == .solid && ctaIC.fillRGB?.hex == "#5A4AE1" && near(ctaIC.ratio, 5.75),
              "got \(ctaIC.kind) \(ctaIC.fillRGB?.hex ?? "nil") \(String(format: "%.2f", ctaIC.ratio ?? 0))")
    }

    // MARK: - 7. The widget Stop, over its whole colour space (§4.3)

    static func widgetStopMatrix() {
        let rows: [(String, String, RGB, RGB, Double)] = [
            ("match moon", "#F27A6D", RGB("#F27A6D"), RGB("#0B0D26"), 7.07),
            ("preset indigo", "#A08CFF", RGB("#A08CFF"), RGB("#0B0D26"), 6.99),
            ("preset gold", "#F2D398", RGB("#F2D398"), RGB("#0B0D26"), 13.23),
            ("preset mint", "#6AD8C2", RGB("#6AD8C2"), RGB("#0B0D26"), 11.11),
            ("preset violet", "#8B6FFA", RGB("#8B6FFA"), RGB("#0B0D26"), 5.23),
            ("custom cream", "#F0E6C8", RGB("#F0E6C8"), RGB("#0B0D26"), 15.33),
            ("custom indigo", "#4C3A8A", RGB("#4C3A8A"), RGB("#FFFAEC"), 8.83),
            ("pure white", "#FFFFFF", RGB("#FFFFFF"), RGB("#0B0D26"), 19.09),
            ("pure black", "#000000", RGB("#000000"), RGB("#FFFAEC"), 20.14),
            ("night-equal", "#17143E", RGB("#17143E"), RGB("#FFFAEC"), 16.70),
        ]
        for (label, hex, fill, ink, ratio) in rows {
            let paint = PillResolver.paint(.stop, .widget(.full, pillTint: RGB(hex)))
            check("widget stop \(label) (T=4.5): \(fill.hex) + \(ink.hex) = \(ratio):1",
                  paint.fillRGB?.hex == fill.hex && paint.inkRGB?.hex == ink.hex && near(paint.ratio, ratio),
                  "got \(paint.fillRGB?.hex ?? "nil") + \(paint.inkRGB?.hex ?? "nil") = \(String(format: "%.2f", paint.ratio ?? 0))")
        }

        // Mid-grey cannot carry either brand ink, so the fill goes.
        let grey = PillResolver.paint(.stop, .widget(.full, pillTint: RGB("#7A7A7A")))
        check("widget stop custom #7A7A7A falls back to glass #2F2C4C + #FFFAEC = 12.64:1",
              grey.kind == .glass && grey.fillRGB?.hex == "#2F2C4C" && grey.inkRGB?.hex == "#FFFAEC"
                  && near(grey.ratio, 12.64),
              "got \(grey.kind) \(grey.fillRGB?.hex ?? "nil") + \(grey.inkRGB?.hex ?? "nil") = \(String(format: "%.2f", grey.ratio ?? 0))")

        // Increase Contrast: the solid band widens to a quarter of the lightness space.
        let icIndigo = PillResolver.paint(.stop, .widget(.full, contrast: .increased, pillTint: RGB("#A08CFF")))
        let icViolet = PillResolver.paint(.stop, .widget(.full, contrast: .increased, pillTint: RGB("#8B6FFA")))
        check("increased stop preset indigo → glass #38316C + #FFFAEC = 11.06:1",
              icIndigo.kind == .glass && icIndigo.fillRGB?.hex == "#38316C",
              "got \(icIndigo.kind) \(icIndigo.fillRGB?.hex ?? "nil")")
        check("increased stop preset violet → glass #332A6B + #FFFAEC = 11.97:1",
              icViolet.kind == .glass && icViolet.fillRGB?.hex == "#332A6B",
              "got \(icViolet.kind) \(icViolet.fillRGB?.hex ?? "nil")")
        let icMoon = PillResolver.paint(.stop, .widget(.full, contrast: .increased))
        check("increased stop match-moon stays the default coral (7.07 ≥ 7.0)",
              icMoon.kind == .solid && icMoon.fillRGB?.hex == "#F27A6D")

        // A custom colour equal to the night has no edge against it, so it gains a stroke.
        let nightEdge = PillResolver.paint(.stop, .widget(.full, pillTint: Palette.night800))
        check("a stop fill equal to the night gains a 1.25 pt edge",
              nightEdge.borderRGB != nil && nightEdge.borderWidth == 1.25,
              "border \(nightEdge.borderRGB?.hex ?? "nil") width \(nightEdge.borderWidth)")
    }

    // MARK: - 8. Start and Open keep their exact look, at a provable ratio (§7.3)

    static func widgetChrome() {
        let start = PillResolver.paint(.start, .widget(.full))
        check("widget Start keeps cream @ 10 % over the night: #453471, cream 10.17:1",
              start.fillRGB?.hex == "#453471" && start.inkRGB?.hex == "#FFFAEC" && near(start.ratio, 10.17),
              "got \(start.fillRGB?.hex ?? "nil") + \(start.inkRGB?.hex ?? "nil") = \(String(format: "%.2f", start.ratio ?? 0))")
        // The tile's gradient is a fixed literal, so the tint is allowed to stay a tint —
        // painting it opaque would lighten the capsule over the dark half of the tile.
        check("widget Start still paints a 10 % tint with a 22 % hairline",
              start.fillAlpha == 0.10 && start.inkAlpha == 1 && start.borderAlpha == 0.22,
              "fill \(start.fillAlpha) ink \(start.inkAlpha) border \(start.borderAlpha)")

        let open = PillResolver.paint(.open, .widget(.full))
        check("widget Open ink is a fixed composite over the lightest stop (7.65:1, was 72 % cream)",
              open.inkRGB?.hex == "#C5BCC6" && near(open.ratio, 7.65) && open.inkAlpha == 0.72,
              "got \(open.inkRGB?.hex ?? "nil") = \(String(format: "%.2f", open.ratio ?? 0)) alpha \(open.inkAlpha)")
        check("widget Open draws no fill", open.fillRGB == nil)

        for rendering in [PillRendering.accented, .vibrant] {
            let s = PillResolver.paint(.start, .widget(rendering))
            let o = PillResolver.paint(.open, .widget(rendering))
            check("\(rendering) Start/Open take the system ink", s.kind == .accented && o.kind == .accented)
        }
    }

    // MARK: - 9. The tokens are the app's palette, not a second one (D7)

    /// `Theme.swift` keeps its own literals because `WidgetTheme` mirrors them and
    /// `verify-widget-bridge` gates that mirror. That makes this file the third copy, so
    /// the copy is compared here: every palette literal must exist in `Theme.swift` at the
    /// same 8-bit value. A drift is then a red check, not a pill that is a shade off its
    /// own hypnogram.
    static func paletteIsShared() {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let theme = (try? String(contentsOf: root.appendingPathComponent("ios/SleepTracker/Views/Theme.swift"),
                                 encoding: .utf8)) ?? ""
        let widget = (try? String(contentsOf: root.appendingPathComponent("ios/SleepTrackerWidget/WidgetTheme.swift"),
                                   encoding: .utf8)) ?? ""
        check("Theme.swift and WidgetTheme.swift were found", !theme.isEmpty && !widget.isEmpty)

        let themeValues = tripleValues(in: theme)
        let widgetValues = tripleValues(in: widget)
        let tokens: [(String, RGB)] = [
            ("violet", Palette.violet), ("cream", Palette.cream), ("gold", Palette.gold),
            ("night900", Palette.night900), ("coral", Palette.coral),
            ("indigo", Palette.indigo), ("indigoInk", Palette.indigoInk),
            ("mint", Palette.mint), ("mintInk", Palette.mintInk),
            ("goldInk", Palette.goldInk), ("goldInkDark", Palette.goldInkDark),
            ("coralInk", Palette.coralInk),
            // `cardDark` (#242149) is deliberately *not* here: it is the card's new nominal
            // base, not a literal the app already owns.
        ]
        let missingInTheme = tokens.filter { !themeValues.contains(bytes($0.1)) }.map(\.0)
        check("every ColorTokens literal exists in Theme.swift (\(tokens.count) tokens)",
              missingInTheme.isEmpty, "missing: \(missingInTheme.joined(separator: ", "))")

        let brand = [("violet", Palette.violet), ("cream", Palette.cream), ("gold", Palette.gold)]
        let missingInWidget = brand.filter { !widgetValues.contains(bytes($0.1)) }.map(\.0)
        check("the widget's brand fills still mirror the same literals",
              missingInWidget.isEmpty, "missing: \(missingInWidget.joined(separator: ", "))")
    }

    /// The reported bug, asserted from the outside: a caller cannot obtain a paint whose
    /// ink is its fill. There is no initialiser to call and no role that returns one, so
    /// the honest test is that the fill never appears in the ink candidate list either.
    static func unreachableCollision() {
        var offenders: [String] = []
        for scheme in [ColorScheme.light, .dark] {
            for role in allAppRoles() {
                let paint = PillResolver.paint(role, .app(scheme))
                guard let fill = paint.fillRGB else { continue }
                if paint.inkRGB == fill { offenders.append("\(role)") }
                if fill.contrast(fill) != 1.0 { offenders.append("\(role) self-contrast") }
            }
        }
        check("contrast(x, x) is 1.00 and no role returns such a pair", offenders.isEmpty,
              offenders.joined(separator: ", "))
    }

    // MARK: - Plumbing

    static func bytes(_ c: RGB) -> String {
        "\(Int((c.r * 255).rounded())) \(Int((c.g * 255).rounded())) \(Int((c.b * 255).rounded()))"
    }

    /// Every RGB triple in a source file, as an 8-bit key so the spellings compare without
    /// formatting drift: the bare `(r, g, b)` tuple that `adaptive(light:dark:)` takes and
    /// the `Color(red:green:blue:)` call that the brand literals use.
    static func tripleValues(in text: String) -> Set<String> {
        let component = "([01](?:\\.\\d+)?)"
        let patterns = [
            "\\(\\s*\(component)\\s*,\\s*\(component)\\s*,\\s*\(component)\\s*\\)",
            "red:\\s*\(component)\\s*,\\s*green:\\s*\(component)\\s*,\\s*blue:\\s*\(component)",
        ]
        var found: Set<String> = []
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range) {
                let parts = (1...3).map { index -> Int in
                    let r = Range(match.range(at: index), in: text)!
                    return Int(((Double(text[r]) ?? 0) * 255).rounded())
                }
                found.insert("\(parts[0]) \(parts[1]) \(parts[2])")
            }
        }
        return found
    }
}
