import Foundation

/// Diagnostic only: `-appearance.probe YES` walks the stored appearance through
/// `Dark → Light → System` on a timer and appends every step to
/// `Documents/appearance-probe.log`.
///
/// It exists for the one claim no screenshot can otherwise make without a hand on the
/// screen: the switch takes effect **without a relaunch**, and returning to `System`
/// resumes following the phone. `simctl` cannot tap (no Simulator.app here, no click
/// bridge), and a `defaults write` from outside the process lands in a different domain —
/// the app only reads that on its next launch, which is precisely the case this probe is
/// *not* about.
///
/// The writes go through `UserDefaults.standard`, i.e. the same route `@AppStorage` uses,
/// so what is driven here is the production path and not a shortcut around it. Each run
/// ends on `.system`, which is also the state a normal install starts in. Inert without
/// the flag: a launch that does not pass `-appearance.probe YES` runs none of this.
enum AppearanceProbe {
    private static let fileName = "appearance-probe.log"

    static func runIfRequested() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "appearance.probe") else { return }

        // `-appearance.probeStep 6` seconds per step: long enough to take a screenshot
        // between two steps, short enough that one run fits in half a minute.
        let configured = defaults.double(forKey: "appearance.probeStep")
        let step = configured > 0 ? configured : 6

        record("probe starting, step \(Int(step))s, stored=\(defaults.string(forKey: AppAppearance.storageKey) ?? "nil")")
        for (index, appearance) in [AppAppearance.dark, .light, .system].enumerated() {
            let delay = step * Double(index + 1)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                defaults.set(appearance.rawValue, forKey: AppAppearance.storageKey)
                record("set \(appearance.rawValue)")
            }
        }
    }

    /// Milliseconds since the epoch, so a capture time printed by the shell lines up with
    /// a step without a timezone in the way.
    private static func record(_ message: String) {
        let line = String(format: "%.3f %@\n", Date().timeIntervalSince1970, message)
        let url = AppPaths.documents.appendingPathComponent(fileName)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}
