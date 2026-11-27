import Foundation

/// The appearance the user chose for the app: follow the iPhone, or hold one appearance.
///
/// Foundation-only, and deliberately so: `scripts/check.sh appearance` compiles this file
/// with plain `swiftc` and asserts the persistence and the mapping without a simulator,
/// exactly like `ArmingPolicy.swift`. The bridges to SwiftUI's `ColorScheme` and UIKit's
/// `UIUserInterfaceStyle` live in `Views/AppearanceScope.swift`, where those frameworks
/// exist — and this type lives in the **app** target, not `ios/Shared/`, so the widget
/// extension cannot name it and therefore cannot follow it.
enum AppAppearance: String, CaseIterable, Codable, Sendable, Hashable {
    /// Follow the iPhone. The default, and what a missing value resolves to.
    case system = "system"
    case light = "light"
    case dark = "dark"

    /// The one storage key. Written here and nowhere else: both `@AppStorage` sites read
    /// `AppAppearance.storageKey`, so a typo cannot make the picker and the window
    /// disagree — which would present as "the switch does nothing".
    static let storageKey = "app.appearance"

    /// The menu's copy, in `allCases` order. Sentence case; `System` first because it is
    /// the default.
    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    /// Neutral on purpose: this is the mapping the off-device harness asserts. The
    /// `UIUserInterfaceStyle` value of the same name is one step away, in the app's UIKit
    /// bridge.
    var interfaceStyle: AppInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// Missing, empty or unrecognised → `.system`. Never throws, and never writes back: a
    /// build that merely *reads* a value it does not understand must not destroy it, or a
    /// downgrade and a re-upgrade would silently reset the user's choice.
    static func resolving(_ raw: String) -> AppAppearance {
        AppAppearance(rawValue: raw) ?? .system
    }

    /// What `@AppStorage` wrote, resolved. `string(forKey:)` is nil for a missing key and
    /// for a value that is not a string, so both fall into the same rule.
    static func stored(in defaults: UserDefaults = .standard) -> AppAppearance {
        resolving(defaults.string(forKey: storageKey) ?? "")
    }
}

/// A window's appearance without UIKit, so `swiftc` can assert the mapping off-device.
enum AppInterfaceStyle: Equatable, Sendable {
    case unspecified
    case light
    case dark
}
