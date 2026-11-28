import AppKit
import SwiftUI
import WidgetKit

/// Captures the shipped SwiftUI views, without the device's WidgetKit chrome. Run from
/// the repo root. Pass an output directory to keep historical round-1 stills untouched.
///
///     swiftc -D WIDGET_RENDER -parse-as-library -O -o /tmp/render-widget \
///       scripts/render-widget.swift ios/SleepTrackerWidget/*.swift ios/Shared/*.swift \
///       ios/SleepTracker/Models/SleepStage.swift ios/SleepTracker/Services/SleepScore.swift
///     /tmp/render-widget /tmp/widget-stills
@main
struct RenderWidget {
    private struct Surface {
        let name: String
        let family: WidgetFamily?
        let layout: SleepAccessoryWidgetView.Layout?
        let size: CGSize
        let inset: CGFloat
    }

    @MainActor
    static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let outputDir = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "docs/design/screenshots")
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let now = WidgetPreviewCases.now
        let fresh = WidgetPreviewCases.fresh.snapshot
        let start = now.addingTimeInterval(67 * 60)
        // A tile that cannot start would render the "start in the app" hint instead of the
        // pill, so the stills describe a phone that has granted the microphone and allows
        // Live Activities — the configuration the start affordance is for.
        let startable = WidgetCapability(microphone: .granted, startMode: .background, liveActivities: true)
        let armed = WidgetSnapshot(phase: .armed, armedStartsAt: start, lastNightSeconds: fresh.lastNightSeconds,
                                   lastNightEndedAt: fresh.lastNightEndedAt, lastNightScore: fresh.lastNightScore,
                                   capability: startable)
        var expired = fresh
        expired.lastNightEndedAt = Calendar.current.date(byAdding: .day, value: -8, to: now)
        var missingScore = fresh
        missingScore.lastNightScore = nil
        let micOff = WidgetSnapshot(
            lastNightSeconds: fresh.lastNightSeconds, lastNightEndedAt: fresh.lastNightEndedAt,
            lastNightScore: fresh.lastNightScore,
            capability: .init(microphone: .denied, startMode: .background, liveActivities: true))
        let startFailure = WidgetSnapshot(
            lastNightSeconds: fresh.lastNightSeconds, lastNightEndedAt: fresh.lastNightEndedAt,
            lastNightScore: fresh.lastNightScore,
            capability: startable, lastStartFailureAt: now)
        let states: [(name: String, entry: SleepTimeEntry)] = [
            ("placeholder", WidgetPreviewCases.sample),
            ("empty", .init(date: now, snapshot: .init(capability: startable))),
            ("idle", WidgetPreviewCases.fresh),
            ("aged", WidgetPreviewCases.stale),
            ("expired", .init(date: now, snapshot: expired)),
            ("armed", .init(date: now, snapshot: armed)),
            ("armed-empty", .init(date: now, snapshot: .init(phase: .armed, armedStartsAt: start, capability: startable))),
            ("waiting", .init(date: start.addingTimeInterval(1), snapshot: armed)),
            ("overdue", .init(date: start.addingTimeInterval(WidgetBridge.armedGrace + 1), snapshot: armed)),
            ("recording", .init(date: now, snapshot: .init(phase: .recording, startedAt: now.addingTimeInterval(-13_282),
                                                          sessionID: UUID()))),
            // The stat clock is 24-hour, so a 12-hour phone cannot clip the rail.
            ("recording-24h", .init(date: now, snapshot: .init(phase: .recording,
                                                               startedAt: now.addingTimeInterval(-33_282),
                                                               sessionID: UUID()))),
            ("stale-recording", WidgetPreviewCases.staleRecording),
            ("redacted", WidgetPreviewCases.fresh),
            ("dead-channel", .init(date: now, snapshot: .init(), channelAvailable: false)),
            ("no-score", .init(date: now, snapshot: missingScore)),
            ("score-only", WidgetPreviewCases.scoreOnly),
            ("disabled-start", WidgetPreviewCases.disabledStart),
            ("mic-off", .init(date: now, snapshot: micOff)),
            ("start-failure", .init(date: now, snapshot: startFailure)),
        ]
        let surfaces = [
            Surface(name: "small", family: .systemSmall, layout: nil, size: CGSize(width: 155, height: 155), inset: 16),
            Surface(name: "medium", family: .systemMedium, layout: nil, size: CGSize(width: 338, height: 158), inset: 16),
            // The narrow 329 pt class is a real device width; render it beside 338 so a
            // lower-band regression is visible without a simulator.
            Surface(name: "medium-329", family: .systemMedium, layout: nil, size: CGSize(width: 329, height: 158), inset: 16),
            Surface(name: "accessory-circular", family: nil, layout: .circular, size: CGSize(width: 72, height: 72), inset: 7),
            Surface(name: "accessory-rectangular", family: nil, layout: .rectangular, size: CGSize(width: 157, height: 72), inset: 11),
        ]

        for (name, entry) in states {
            for surface in surfaces {
                let url = outputDir.appendingPathComponent("widget-\(surface.name)-\(name).png")
                let view = tile(entry: entry, surface: surface)
                    .environment(\.colorScheme, .dark)
                    .redacted(reason: name == "redacted" ? .privacy : [])
                    .frame(width: surface.size.width, height: surface.size.height)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 3
                guard let image = renderer.cgImage,
                      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                    throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: url])
                }
                try png.write(to: url, options: .atomic)
                print("wrote \(url.lastPathComponent) \(image.width)×\(image.height) px")
            }
        }
    }

    @ViewBuilder
    private static func tile(entry: SleepTimeEntry, surface: Surface) -> some View {
        if let family = surface.family {
            SleepTimeWidgetView(entry: entry, familyOverride: family)
                .background(WidgetTheme.NightBackground())
                .clipShape(RoundedRectangle(cornerRadius: 24))
        } else {
            SleepAccessoryWidgetView(entry: entry, layoutOverride: surface.layout)
                .padding(surface.inset)
                .background {
                    // WidgetKit provides the disc on iOS; this approximates its chrome.
                    if surface.layout == .circular { Circle().fill(.white.opacity(0.12)) }
                }
                .background(Color(white: 0.12))
        }
    }
}