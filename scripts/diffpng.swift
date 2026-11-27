import Foundation
import CoreGraphics
import ImageIO

// PNG diff for the appearance captures — CoreGraphics only, because the Mac this runs on
// has no Pillow/ImageMagick and installing one to compare two screenshots is not evidence.
//
//     swiftc -O diffpng.swift -o diffpng
//     ./diffpng "<label>" shots/a.png shots/b.png [skipTopPixels]
//
// The status bar is excluded (the clock runs between two shots). Rows are top-down.

struct Bitmap {
    let width: Int
    let height: Int
    let bytes: [UInt8]
}

func load(_ path: String) -> Bitmap? {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    let width = image.width
    let height = image.height
    var data = [UInt8](repeating: 0, count: width * height * 4)
    let space = CGColorSpaceCreateDeviceRGB()
    guard let context = data.withUnsafeMutableBytes({ buffer -> CGContext? in
        CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                  bytesPerRow: width * 4, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }) else { return nil }
    // Flip so row 0 is the top row.
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: 1, y: -1)
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return Bitmap(width: width, height: height, bytes: data)
}

let arguments = CommandLine.arguments
guard arguments.count >= 4 else {
    print("usage: diffpng <label> <a.png> <b.png> [skipTop]")
    exit(2)
}
let label = arguments[1]
guard let a = load(arguments[2]), let b = load(arguments[3]) else {
    print("\(label): could not read a PNG")
    exit(1)
}
guard a.width == b.width && a.height == b.height else {
    print("\(label): SIZE MISMATCH \(a.width)x\(a.height) vs \(b.width)x\(b.height)")
    exit(1)
}
let skipTop = arguments.count > 4 ? Int(arguments[4]) ?? 210 : 210

var differing = 0
var maxDelta = 0
var sumDelta = 0
var minX = a.width, minY = a.height, maxX = -1, maxY = -1

for y in skipTop..<a.height {
    for x in 0..<a.width {
        let index = (y * a.width + x) * 4
        var pixelDelta = 0
        for channel in 0..<3 {
            let delta = abs(Int(a.bytes[index + channel]) - Int(b.bytes[index + channel]))
            pixelDelta = max(pixelDelta, delta)
        }
        if pixelDelta > 0 {
            differing += 1
            sumDelta += pixelDelta
            if pixelDelta > maxDelta { maxDelta = pixelDelta }
            minX = min(minX, x); maxX = max(maxX, x)
            minY = min(minY, y); maxY = max(maxY, y)
        }
    }
}

let total = (a.height - skipTop) * a.width
let share = 100.0 * Double(differing) / Double(total)
let mean = differing == 0 ? 0 : Double(sumDelta) / Double(differing)
let verdict = differing == 0 ? "IDENTICAL" : String(format: "DIFFERS %.2f%%", share)
let box = differing == 0 ? "-" : "\(minX),\(minY) → \(maxX),\(maxY)"
print(String(format: "%-62@ %-16@ differing %7d/%d (%.3f%%)  max %3d  mean %6.2f  bbox %@",
             label as NSString, verdict as NSString, differing, total, share, maxDelta, mean, box as NSString))
exit(differing == 0 ? 0 : 3)
