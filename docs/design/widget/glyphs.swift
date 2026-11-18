import AppKit
func render(_ name: String, out: String) {
    let conf = NSImage.SymbolConfiguration(pointSize: 200, weight: .regular)
    guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil),
          let sym = base.withSymbolConfiguration(conf) else {
        print("MISSING \(name)"); return
    }
    let px = 512
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    ctx.imageInterpolation = .high
    NSColor.clear.setFill(); NSRect(x: 0, y: 0, width: px, height: px).fill()
    let sz = sym.size
    let scale = min(CGFloat(px - 40) / sz.width, CGFloat(px - 40) / sz.height)
    let w = sz.width * scale, h = sz.height * scale
    sym.draw(in: NSRect(x: (CGFloat(px) - w)/2, y: (CGFloat(px) - h)/2, width: w, height: h))
    NSGraphicsContext.restoreGraphicsState()
    // flatten to a white-on-alpha mask
    let cg = rep.cgImage!
    var data = [UInt8](repeating: 0, count: px*px*4)
    let bctx = CGContext(data: &data, width: px, height: px, bitsPerComponent: 8, bytesPerRow: px*4,
                         space: CGColorSpaceCreateDeviceRGB(),
                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    bctx.draw(cg, in: CGRect(x: 0, y: 0, width: px, height: px))
    var minX = px, minY = px, maxX = 0, maxY = 0
    for y in 0..<px { for x in 0..<px {
        let a = data[(y*px + x)*4 + 3]
        if a > 8 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) }
        data[(y*px + x)*4] = a; data[(y*px+x)*4+1] = a; data[(y*px+x)*4+2] = a
    }}
    let cg2 = bctx.makeImage()!
    let crop = cg2.cropping(to: CGRect(x: minX, y: minY, width: maxX-minX+1, height: maxY-minY+1))!
    try! NSBitmapImageRep(cgImage: crop).representation(using: .png, properties: [:])!
        .write(to: URL(fileURLWithPath: out))
    print("\(name) -> \(out) \(crop.width)x\(crop.height)  aspect \(String(format: "%.3f", Double(crop.width)/Double(crop.height)))")
}
render("moon", out: "g-moon.png")
render("moon.fill", out: "g-moon-fill.png")
render("moon.stars.fill", out: "g-moon-stars-fill.png")
render("waveform", out: "g-waveform.png")
