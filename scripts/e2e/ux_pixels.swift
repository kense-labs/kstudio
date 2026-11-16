import AppKit
import CoreGraphics
import Foundation

// Read-only PNG metrics for UI/UX auditing. No window focus, no pointer
// movement, no input injection. Prints one JSON object per image.

func fail(_ message: String, _ code: Int32) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(code)
}

let args = CommandLine.arguments
guard args.count > 1 else { fail("usage: ux_pixels <png>", 2) }
let url = URL(fileURLWithPath: args[1])
guard let image = NSImage(contentsOf: url),
      let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fail("cannot read PNG: \(args[1])", 1)
}
let width = cg.width
let height = cg.height
guard width > 0, height > 0 else { fail("empty image", 1) }

guard let ctx = CGContext(data: nil, width: width, height: height,
                          bitsPerComponent: 8, bytesPerRow: width * 4,
                          space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
      let base = ctx.data else { fail("cannot create bitmap", 1) }
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
let rowBytes = ctx.bytesPerRow
let pixels = base.bindMemory(to: UInt8.self, capacity: rowBytes * height)

func luma(_ r: Int, _ g: Int, _ b: Int) -> Double {
    (0.2126 * Double(r) + 0.7152 * Double(g) + 0.0722 * Double(b)) / 255.0
}

let step = max(1, Int(sqrt(Double(width * height) / 110000.0)))
var lumas: [Double] = []
var colors = Set<UInt32>()
var gridColors = Array(repeating: Set<UInt32>(), count: 9)
var gridLuma = Array(repeating: 0.0, count: 9)
var gridCount = Array(repeating: 0, count: 9)
var edge = 0
var samples = 0
var darkCount = 0
var leftInk = 0, leftN = 0, rightInk = 0, rightN = 0
var bgCounts: [UInt32: Int] = [:]

var y = 0
while y < height {
    var x = 0
    while x < width {
        let off = y * rowBytes + x * 4
        let r = Int(pixels[off]), g = Int(pixels[off + 1]), b = Int(pixels[off + 2])
        let l = luma(r, g, b)
        // 5-bit quantisation per channel keeps color counting stable.
        let key = UInt32((r >> 3) << 10 | (g >> 3) << 5 | (b >> 3))
        colors.insert(key)
        lumas.append(l)
        if l < 0.22 { darkCount += 1 }
        let gx = min(2, x * 3 / width), gy = min(2, y * 3 / height)
        let gi = gy * 3 + gx
        gridColors[gi].insert(key)
        gridLuma[gi] += l
        gridCount[gi] += 1
        bgCounts[key, default: 0] += 1
        // Horizontal edge strength (layout/text density proxy).
        if x + step < width {
            let o2 = off + step * 4
            let l2 = luma(Int(pixels[o2]), Int(pixels[o2 + 1]), Int(pixels[o2 + 2]))
            if abs(l - l2) > 0.10 { edge += 1 }
        }
        samples += 1
        // Ink near the left/right crop edges signals clipped content.
        if x < width / 30 {
            leftN += 1
            if l > 0.45 { leftInk += 1 }
        }
        if x > width - width / 30 {
            rightN += 1
            if l > 0.45 { rightInk += 1 }
        }
        x += step
    }
    y += step
}

let sorted = lumas.sorted()
func pct(_ p: Double) -> Double {
    sorted[min(sorted.count - 1, max(0, Int(p * Double(sorted.count))))]
}
let mean = lumas.reduce(0, +) / Double(max(1, lumas.count))
let variance = lumas.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) } / Double(max(1, lumas.count))
let std = sqrt(variance)
let bgKey = bgCounts.max(by: { $0.value < $1.value })?.key ?? 0
let bgR = Int((bgKey >> 10) & 31) << 3
let bgG = Int((bgKey >> 5) & 31) << 3
let bgB = Int(bgKey & 31) << 3
let bgL = luma(bgR, bgG, bgB)
// Text occupies a tiny share of a full-window screenshot; use the 99th
// percentile rather than p90 so foreground luminance is not swamped by the
// dark background. This is an approximation, not a WCAG measurement.
let fgL = pct(0.99)
func contrast(_ a: Double, _ b: Double) -> Double {
    (max(a, b) + 0.05) / (min(a, b) + 0.05)
}

let gridEntropy = gridColors.enumerated().map { i, set -> [String: Any] in
    ["cell": i, "colors": set.count,
     "luma": gridCount[i] > 0 ? gridLuma[i] / Double(gridCount[i]) : 0]
}
let emptyCells = gridColors.filter { $0.count < 4 }.count

let out: [String: Any] = [
    "width": width, "height": height, "step": step, "samples": samples,
    "distinct_colors": colors.count,
    "luma_mean": mean, "luma_std": std,
    "luma_p10": pct(0.10), "luma_p90": pct(0.90),
    "dark_ratio": Double(darkCount) / Double(max(1, samples)),
    "bg_luma": bgL, "fg_luma": fgL,
    "contrast_est": contrast(bgL, fgL),
    "edge_density": Double(edge) / Double(max(1, samples)),
    "grid": gridEntropy,
    "empty_cells": emptyCells,
    "left_edge_ink": Double(leftInk) / Double(max(1, leftN)),
    "right_edge_ink": Double(rightInk) / Double(max(1, rightN)),
]
let data = try! JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])
FileHandle.standardOutput.write(data)
FileHandle.standardOutput.write("\n".data(using: .utf8)!)
