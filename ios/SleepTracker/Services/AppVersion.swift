import Foundation

/// The version the user sees, taken from the bundle and nowhere else.
///
/// It used to be a string literal in `SettingsView` ("0.1.0"), which is a lie the
/// moment somebody bumps `VERSION`: the About row would keep claiming the old number
/// while the build ships the new one. `scripts/version.sh` writes the version into
/// `ios/project.yml`, the build puts it into the Info.plist, and this reads it back.
enum AppVersion {
    /// `0.2.0`, or "unknown" if the Info.plist has no version — which means the
    /// project file lost the key, and saying so beats inventing a number.
    static var short: String {
        let value = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        return (value?.isEmpty == false) ? value! : "unknown"
    }

    /// `3` for the third build ever, not per version: `scripts/version.sh` counts it
    /// up on every bump, so "which binary am I looking at" has one monotonic answer.
    /// Nil when the Info.plist carries no build number.
    static var build: String? {
        guard let value = Bundle.main.infoDictionary?["CFBundleVersion"] as? String,
              !value.isEmpty else { return nil }
        return value
    }

    /// "0.2.0 (3)" — the form that tells a tester which build they are looking at.
    static var display: String {
        build.map { "\(short) (\($0))" } ?? short
    }
}
