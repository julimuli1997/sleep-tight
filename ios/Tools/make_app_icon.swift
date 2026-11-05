// App icon generator for Sleep Tracker — "The Listening Moon".
//
// A crescent moon (the app's `.moon.fill` identity) in a deep indigo-to-violet
// night, with a three-bar audio level meter resting in the crescent's bay:
// the app does not just watch you sleep, it listens.
//
// Regenerate the shipping asset with:
//
//   xcrun swift ios/Tools/make_app_icon.swift \
//       ios/SleepTracker/Assets.xcassets/AppIcon.appiconset/AppIcon.png
//
// Requirements this script honours (see the ios-app-development skill):
//   * 1024x1024, `noneSkipLast` so the PNG carries NO alpha channel
//   * full-bleed background, corners covered (iOS masks them)
//   * glyph inside ~80% of the canvas
//   * punches holes with a transparency layer + destinationOut (never even-odd)
//   * gradients use drawsBeforeStart/AfterEndLocation so no transparent wedges

import AppKit
import CoreGraphics
import Foundation

// --- CONFIG ------------------------------------------------------------------
let canvas = 1024
let center = CGFloat(canvas) / 2

// Night: brand indigo (#4F46E5 territory) pulled down into near-black.
let nightTop: UInt32 = 0x0B0D26
let nightMid: UInt32 = 0x191545
let nightBottom: UInt32 = 0x33206B

// Moon body: warm cream fading to soft gold, so it reads warm against the
// cold violet field instead of disappearing into it.
let moonLight: UInt32 = 0xFFFBEC
let moonWarm: UInt32 = 0xF6DCA4

let moonCenter = CGPoint(x: 438, y: 520)
let moonRadius: CGFloat = 286
let cutoutCenter = CGPoint(x: 689, y: 683)   // up-and-right = crescent opens NE
let cutoutRadius: CGFloat = 252

// Audio meter in the crescent's bay.
// Three bars only — five would turn to hairlines at 60px. Shared baseline so it
// reads as a level meter rather than a bar chart; the crest peaks in the middle
// (a meter's silhouette) but sits low enough to fill the bay's open mouth.
let barWidth: CGFloat = 58
let barCenters: [CGFloat] = [496, 590, 684]
let barHeights: [CGFloat] = [150, 215, 180]
let barBaseline: CGFloat = 770
let barColor: UInt32 = 0xFFF4D4

// Background dust, not a star chart: (x, y, radius, alpha).
let dust: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
    (826, 286, 12, 0.85),
    (196, 846, 9, 0.55),
    (880, 566, 7, 0.45),
]
// One four-point sparkle for character at large sizes.
let sparkle = (x: CGFloat(864), y: CGFloat(872), size: CGFloat(56))
// -----------------------------------------------------------------------------

let output: URL = {
    if CommandLine.arguments.count > 1 { return URL(fileURLWithPath: CommandLine.arguments[1]) }
    return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("AppIcon.png")
}()

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
}

let space = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(data: nil, width: canvas, height: canvas, bitsPerComponent: 8,
                          bytesPerRow: 0, space: space,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
else { fatalError("could not create bitmap context") }

// --- background ---------------------------------------------------------------
// Diagonal, corner to corner, with both end-cap options so no corner is left
// unpainted (an unpainted corner shows as a black wedge).
let bg = CGGradient(colorsSpace: space,
                    colors: [color(nightTop), color(nightMid), color(nightBottom)] as CFArray,
                    locations: [0.0, 0.55, 1.0])!
ctx.drawLinearGradient(bg,
                       start: CGPoint(x: 0, y: CGFloat(canvas)),
                       end: CGPoint(x: CGFloat(canvas), y: 0),
                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

// Indigo bloom behind the moon: lifts the crescent off the field and gives the
// flat gradient a light source.
let bloom = CGGradient(colorsSpace: space,
                       colors: [color(0x6E5BE0, 0.55), color(0x43308F, 0.28), color(0x43308F, 0.0)] as CFArray,
                       locations: [0.0, 0.55, 1.0])!
ctx.drawRadialGradient(bloom,
                       startCenter: CGPoint(x: moonCenter.x, y: moonCenter.y + 40), startRadius: 0,
                       endCenter: CGPoint(x: moonCenter.x, y: moonCenter.y + 40), endRadius: 660,
                       options: [.drawsAfterEndLocation])

// --- background dust ----------------------------------------------------------
for (x, y, r, a) in dust {
    ctx.saveGState()
    ctx.setAlpha(a)
    ctx.setShadow(offset: .zero, blur: 24, color: color(0xC9B8FF, 0.55))
    ctx.setFillColor(color(0xEDE6FF))
    ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    ctx.restoreGState()
}

// Four-point sparkle: concave sides, straight-ish arms. Drawn from the centre
// outward with quadratic curves pinched toward the middle.
do {
    let s = sparkle.size
    let p = CGMutablePath()
    p.move(to: CGPoint(x: sparkle.x, y: sparkle.y + s))
    p.addQuadCurve(to: CGPoint(x: sparkle.x + s * 0.26, y: sparkle.y + s * 0.26),
                   control: CGPoint(x: sparkle.x + s * 0.1, y: sparkle.y + s * 0.1))
    p.addQuadCurve(to: CGPoint(x: sparkle.x + s, y: sparkle.y),
                   control: CGPoint(x: sparkle.x + s * 0.1, y: sparkle.y + s * 0.1))
    p.addQuadCurve(to: CGPoint(x: sparkle.x + s * 0.26, y: sparkle.y - s * 0.26),
                   control: CGPoint(x: sparkle.x + s * 0.1, y: sparkle.y - s * 0.1))
    p.addQuadCurve(to: CGPoint(x: sparkle.x, y: sparkle.y - s),
                   control: CGPoint(x: sparkle.x + s * 0.1, y: sparkle.y - s * 0.1))
    p.addQuadCurve(to: CGPoint(x: sparkle.x - s * 0.26, y: sparkle.y - s * 0.26),
                   control: CGPoint(x: sparkle.x - s * 0.1, y: sparkle.y - s * 0.1))
    p.addQuadCurve(to: CGPoint(x: sparkle.x - s, y: sparkle.y),
                   control: CGPoint(x: sparkle.x - s * 0.1, y: sparkle.y - s * 0.1))
    p.addQuadCurve(to: CGPoint(x: sparkle.x - s * 0.26, y: sparkle.y + s * 0.26),
                   control: CGPoint(x: sparkle.x - s * 0.1, y: sparkle.y + s * 0.1))
    p.addQuadCurve(to: CGPoint(x: sparkle.x, y: sparkle.y + s),
                   control: CGPoint(x: sparkle.x + s * 0.1, y: sparkle.y + s * 0.1))
    p.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 30, color: color(0xC9B8FF, 0.65))
    ctx.addPath(p)
    ctx.setFillColor(color(0xF4EFFF, 0.92))
    ctx.fillPath()
    ctx.restoreGState()
}

// --- crescent moon ------------------------------------------------------------
// The shadow goes on BEFORE the transparency layer so it composites the whole
// group. The cutout is destinationOut inside the layer, so it cannot erase the
// night gradient behind the moon (which would leave transparency = black).
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 44, color: color(0x0A0620, 0.55))
ctx.beginTransparencyLayer(auxiliaryInfo: nil)

// Body: clip to the outer circle, then fill that clip with a vertical cream
// gradient plus a soft highlight in the upper-left.
ctx.saveGState()
ctx.addEllipse(in: CGRect(x: moonCenter.x - moonRadius, y: moonCenter.y - moonRadius,
                          width: moonRadius * 2, height: moonRadius * 2))
ctx.clip()

let body = CGGradient(colorsSpace: space,
                      colors: [color(moonLight), color(0xFFF2CF), color(moonWarm)] as CFArray,
                      locations: [0.0, 0.52, 1.0])!
ctx.drawLinearGradient(body,
                       start: CGPoint(x: moonCenter.x - 40, y: moonCenter.y + moonRadius),
                       end: CGPoint(x: moonCenter.x + 40, y: moonCenter.y - moonRadius),
                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

let sheen = CGGradient(colorsSpace: space,
                       colors: [color(0xFFFFFF, 0.55), color(0xFFFFFF, 0.0)] as CFArray,
                       locations: [0.0, 1.0])!
ctx.drawRadialGradient(sheen,
                       startCenter: CGPoint(x: moonCenter.x - 110, y: moonCenter.y + 120), startRadius: 0,
                       endCenter: CGPoint(x: moonCenter.x - 110, y: moonCenter.y + 120), endRadius: 280,
                       options: [])
ctx.restoreGState()

// Punch the bay.
ctx.setBlendMode(.destinationOut)
ctx.addEllipse(in: CGRect(x: cutoutCenter.x - cutoutRadius, y: cutoutCenter.y - cutoutRadius,
                          width: cutoutRadius * 2, height: cutoutRadius * 2))
ctx.fillPath()
ctx.setBlendMode(.normal)
ctx.endTransparencyLayer()
ctx.restoreGState()

// --- audio meter --------------------------------------------------------------
// Warm pool behind the meter: the same light that lights the moon spills into
// the bay, so the bars read as part of the mark rather than a sticker on top.
ctx.drawRadialGradient(
    CGGradient(colorsSpace: space,
               colors: [color(0xFFCE86, 0.22), color(0xFFB45A, 0.0)] as CFArray,
               locations: [0.0, 1.0])!,
    startCenter: CGPoint(x: 596, y: 640), startRadius: 0,
    endCenter: CGPoint(x: 596, y: 640), endRadius: 300,
    options: [.drawsAfterEndLocation])

// Pill bars, rounded caps = radius = half width. Drawn on the canvas (no cutout),
// so the glow reads as light spilling into the bay.
for (index, barCenterX) in barCenters.enumerated() {
    let top = barBaseline - barHeights[index]
    let rect = CGRect(x: barCenterX - barWidth / 2, y: top, width: barWidth,
                      height: barHeights[index])

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 34, color: color(0xFFE9B0, 0.42))
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2,
                       transform: nil))
    let g = CGGradient(colorsSpace: space,
                       colors: [color(0xFFFDF4), color(barColor), color(0xF0CE8C)] as CFArray,
                       locations: [0.0, 0.45, 1.0])!
    ctx.clip()
    ctx.drawLinearGradient(g,
                           start: CGPoint(x: rect.midX, y: rect.maxY),
                           end: CGPoint(x: rect.midX, y: rect.minY),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}

// --- vignette -----------------------------------------------------------------
// Corner darkening ties the composition together; drawsAfterEndLocation so the
// outer radius reaches the corners.
let vignette = CGGradient(colorsSpace: space,
                          colors: [color(0x000000, 0.0), color(0x000000, 0.30)] as CFArray,
                          locations: [0.62, 1.0])!
ctx.drawRadialGradient(vignette,
                       startCenter: CGPoint(x: center, y: center), startRadius: 520,
                       endCenter: CGPoint(x: center, y: center), endRadius: 780,
                       options: [.drawsAfterEndLocation])

// --- write --------------------------------------------------------------------
guard let image = ctx.makeImage() else { fatalError("no image") }
guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
    fatalError("no png")
}
try png.write(to: output)
print("wrote \(output.path) (\(canvas)x\(canvas), \(png.count) bytes)")
