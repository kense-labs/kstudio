// Decode an agent-desktop frame offscreen. No access to display, windows or input.
import Foundation
import CoreGraphics
import ImageIO

func inspect(_ url: URL, toast: Bool, windowWidth: Double) -> String? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          CGImageSourceGetCount(source) == 1,
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
        return "Cannot decode image"
    }
    let width = image.width, height = image.height
    guard width >= 64, height >= 64, width <= 16384, height <= 16384,
          let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
          let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else {
        return "Invalid window dimensions"
    }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    defer { withExtendedLifetime(context) {} }
    func opaque(_ x: Int, _ y: Int) -> Bool { bytes[(y * width + x) * 4 + 3] >= 230 }
    guard let left = (0..<width).first(where: { opaque($0, height/2) }),
          let right = (0..<width).last(where: { opaque($0, height/2) }),
          let bottom = (0..<height).last(where: { opaque(width/2, $0) }) else {
        return "Transparent frame"
    }
    // In an empty untitled editor the only text in this region belongs
    // to the notification. Exclude severity icon, controls and status bar.
    let scale = Double(right - left + 1) / windowWidth
    let x0 = toast ? right - Int(416 * scale) : left + 6
    let x1 = toast ? right - Int(82 * scale) : right - 6
    let y0 = toast ? bottom - Int(115 * scale) : 6
    let y1 = toast ? bottom - Int(41 * scale) : bottom - 6
    guard x0 > 0, y0 > 0, x0 < x1, y0 < y1 else { return "Missing content area" }
    // Count high-contrast changes across glyph strokes. A flat fill or
    // horizontal window border cannot qualify as text.
    var rows = 0
    for y in y0..<y1 {
        var edges = 0
        for x in x0..<x1 where opaque(x, y) && opaque(x-1, y) {
            let i = (y * width + x) * 4
            if abs(Int(bytes[i+1]) - Int(bytes[i-3])) >= 36 { edges += 1 }
            if edges >= 8 { rows += 1; break }
        }
        if rows >= 4 { return nil }
    }
    return toast ? "No visible notification text" : "Blank window"
}

let args = CommandLine.arguments
guard args.count >= 4, let width = Double(args[2]), width.isFinite, width >= 64 else {
    exit(2)
}
var failures = 0
for file in args.dropFirst(3) {
    autoreleasepool {
        let url = URL(fileURLWithPath: file)
        if let error = inspect(url, toast: args[1] == "toast", windowWidth: width) {
            print("\(url.lastPathComponent) \(error)")
            failures += 1
        }
    }
}
exit(failures == 0 ? 0 : 1)
