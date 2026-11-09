import Foundation
import UIKit

/// Temporary layout instrument: writes the widths the Insights page actually gets to
/// `Documents/insights-layout.log`, so a screenshot that looks wrong can be explained by
/// numbers instead of guessed at. Inert unless `-insights.layoutProbe YES` is passed.
enum InsightsLayoutProbe {
    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: "insights.layoutProbe")
    }

    static func record(label: String, contentWidth: CGFloat) {
        guard isEnabled else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.first?.windows.first
        let bounds = window?.bounds ?? .zero
        let screen = window?.screen.bounds ?? .zero
        let trait = window?.traitCollection
        let textSize = trait?.preferredContentSizeCategory.rawValue ?? "?"
        let scale = trait?.displayScale ?? 0

        let line = String(
            format: "%@ %@ window=%.0fx%.0f screen=%.0fx%.0f scale=%.1f content=%.1f textSize=%@\n",
            ISO8601DateFormatter().string(from: Date()),
            label as NSString,
            bounds.width, bounds.height,
            screen.width, screen.height,
            scale,
            contentWidth,
            textSize as NSString
        )
        guard let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = base.appendingPathComponent("insights-layout.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}
