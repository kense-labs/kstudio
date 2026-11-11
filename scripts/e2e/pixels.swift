import AppKit
import CoreGraphics
import Foundation

// Read-only PNG sampling for blank-screen detection. Takes one argument (a PNG
// path), samples the image on a coarse grid and prints JSON to stdout with the
// number of distinct sampled colors and the normalized luminance spread. It
// never focuses a window, moves the pointer or injects any input.

func fail(_ message: String, _ code: Int32) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(code)
}

let args = CommandLine.arguments
guard args.count > 1 else { fail("usage: pixels <png>", 2) }

let url = URL(fileURLWithPath: args[1])
guard let image = NSImage(contentsOf: url),
      let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fail("cannot read PNG: \(args[1])", 1)
}
let width = cg.width
let height = cg.height
guard width > 0, height > 0 else { fail("empty image", 1) }

// Draw into a known 8-bit RGBA buffer so sampling does not depend on the PNG's
// native pixel format. Read the context's real bytesPerRow to tolerate padding.
guard let ctx = CGContext(data: nil, width: width, height: height,
                          bitsPerComponent: 8, bytesPerRow: width * 4,
                          space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
      let base = ctx.data else {
    fail("cannot create bitmap context", 1)
}
ctx.draw(cg, in: CGRect(x: 0, y: 0,
                        width: CGFloat(width), height: CGFloat(height)))
let rowBytes = ctx.bytesPerRow
let pixels = base.bindMemory(to: UInt8.self, capacity: rowBytes * height)

// Step-sample the whole image (roughly a 100x100 grid). This is cheap and still
// catches any solid/near-solid frame; a real UI always yields many colors.
let stepX = max(1, width / 100)
let stepY = max(1, height / 100)
var colors = Set<UInt32>()
var minLum = 1.0
var maxLum = 0.0
var y = 0
while y < height {
    var x = 0
    while x < width {
        let off = y * rowBytes + x * 4
        let r = UInt32(pixels[off])
        let g = UInt32(pixels[off + 1])
        let b = UInt32(pixels[off + 2])
        colors.insert((r << 16) | (g << 8) | b)
        let lum = (0.2126 * Double(r) + 0.7152 * Double(g)
                   + 0.0722 * Double(b)) / 255.0
        if lum < minLum { minLum = lum }
        if lum > maxLum { maxLum = lum }
        x += stepX
    }
    y += stepY
}

// Only blank-screen statistics are needed. Frame-to-frame stability checking
// was removed: screencapture -x -l cannot capture a background window on the
// CI host, and live charts/clocks make byte-identical frames impossible.
let payload: [String: Any] = [
    "distinct": colors.count,
    "luminance_spread": maxLum - minLum,
    "width": width,
    "height": height,
]
guard let data = try? JSONSerialization.data(withJSONObject: payload),
      let text = String(data: data, encoding: .utf8) else {
    fail("cannot encode stats", 1)
}
print(text)
