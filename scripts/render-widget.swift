import AppKit
import SwiftUI
import WidgetKit

/// The extension's `SleepTimeEntry` (`SleepTimeWidget.swift`) minus the `@main` widget
/// bundle, which cannot be linked into a command-line binary. `SleepTimeWidgetView` takes
/// this type by shape, so a field added there breaks this compile instead of rendering a
/// stale copy of a tile.
struct SleepTimeEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

/// Draws the widget — at both supported sizes, in all three states — into PNGs.
///
/// Why a renderer and not a screenshot: the Home Screen tile cannot be placed by a script,
/// and the extension has no window a simulator can capture. `ImageRenderer` draws the *real*
/// `SleepTimeWidgetView` through the *real* `WidgetTheme`, so what lands in
/// `docs/design/screenshots/widget-*.png` is the view that ships, at the points the widget
/// actually gets (155 × 155 and 338 × 155), not a mockup of it.
///
///     swiftc -parse-as-library -O -o /tmp/render-widget \
///       scripts/render-widget.swift \
///       ios/SleepTrackerWidget/SleepTimeWidgetView.swift \
///       ios/SleepTrackerWidget/WidgetTheme.swift \
///       ios/Shared/WidgetShared.swift && /tmp/render-widget
///
/// What it cannot show: the live timer ticking (`Text(_, style: .timer)` is drawn at the
/// entry's date), the system's own chrome around the tile, and the tinted/vibrant rendering
/// mode iOS may apply on a customised Home Screen — see docs/widget.md §5.
@main
struct RenderWidget {
    static let scale: CGFloat = 3
    static let outputDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("docs/design/screenshots")

    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let started = ISO8601DateFormatter().date(from: "2026-11-18T22:34:00Z")!
        let nightSeconds = 7 * 3_600 + 13 * 60

        let states: [(name: String, entry: SleepTimeEntry)] = [
            ("idle", SleepTimeEntry(date: started, snapshot: WidgetSnapshot(phase: .idle, lastNightSeconds: nightSeconds))),
            ("recording", SleepTimeEntry(date: started.addingTimeInterval(3 * 3_600 + 41 * 60),
                                         snapshot: WidgetSnapshot(phase: .recording, startedAt: started))),
            ("armed", SleepTimeEntry(date: started, snapshot: WidgetSnapshot(phase: .armed, armedStartsAt: started.addingTimeInterval(1_800)))),
            ("empty", SleepTimeEntry(date: started, snapshot: WidgetSnapshot())),
        ]

        for state in states {
            for (family, size) in [("small", CGSize(width: 155, height: 155)),
                                   ("medium", CGSize(width: 338, height: 155))] {
                let url = outputDir.appendingPathComponent("widget-\(family)-\(state.name).png")
                guard let image = render(entry: state.entry, size: size) else {
                    print("FAIL render \(url.lastPathComponent)")
                    continue
                }
                guard let png = pngData(from: image) else {
                    print("FAIL png \(url.lastPathComponent)")
                    continue
                }
                try? png.write(to: url)
                print("wrote \(url.lastPathComponent) \(Int(size.width))×\(Int(size.height)) @\(Int(scale))x")
            }
        }
    }

    @MainActor
    private static func render(entry: SleepTimeEntry, size: CGSize) -> NSImage? {
        let family: WidgetFamily = size.width > 200 ? .systemMedium : .systemSmall
        let view = ZStack {
            WidgetTheme.NightBackground()
            SleepTimeWidgetView(entry: entry, familyOverride: family)
        }
        .frame(width: size.width, height: size.height)
        // The corner radius the system gives a Home Screen widget; drawn here so the frame
        // reads as a tile instead of a square of gradient.
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))

        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        renderer.isOpaque = true
        return renderer.nsImage
    }

    private static func pngData(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }
}
