// Decode an agent-desktop frame offscreen. No access to display, windows or input.
import Foundation
import CoreGraphics
import ImageIO

func inspect(_ url: URL, mode: String, windowWidth: Double) -> String? {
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
    let scale = Double(right - left + 1) / windowWidth
    func strokes(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int, edgesNeeded: Int = 8) -> Bool {
        guard x0 > 0, y0 > 0, x0 < x1, y0 < y1, x1 <= width, y1 <= height else { return false }
        // Require contrast across multiple rows. A flat fill or horizontal
        // window border cannot qualify as text.
        var rows = 0
        for y in y0..<y1 {
            var edges = 0
            for x in x0..<x1 where opaque(x, y) && opaque(x-1, y) {
                let i = (y * width + x) * 4
                if abs(Int(bytes[i+1]) - Int(bytes[i-3])) >= 36 { edges += 1 }
                if edges >= edgesNeeded { rows += 1; break }
            }
            if rows >= 4 { return true }
        }
        return false
    }
    func x(_ points: Int) -> Int { right - Int(Double(points) * scale) }
    func y(_ points: Int) -> Int { bottom - Int(Double(points) * scale) }
    if mode == "center" || mode == "compact-center" || mode == "recommendation" {
        // A single expanded recommendation includes a 34pt message, 34pt
        // action row and 22pt per extra line. Only the center has a title
        // and four aligned toolbar icons in the 35pt header above that item.
        let header = (0...5).contains { line in
            let middle = (mode == "compact-center" ? 89 : 123) + line * 22
            let top = y(middle + 9), end = y(middle - 9)
            guard strokes(x(452), x(270), top, end, edgesNeeded: 4) else { return false }
            return [99, 73, 47, 21].allSatisfy { offset in
                strokes(x(offset + 10), x(offset - 10), top, end, edgesNeeded: 2)
            }
        }
        if header != (mode != "recommendation") { return "Unexpected notification center visibility" }
    }
    // The plain alert fixture uses an untitled editor. Exclude the
    // severity icon, controls and status bar from the message check.
    let toast = mode != "window"
    if toast ? strokes(x(416), x(82), y(115), y(41)) : strokes(left + 6, right - 6, 6, bottom - 6) {
        return nil
    }
    return toast ? "No visible notification text" : "Blank window"
}

let args = CommandLine.arguments
guard args.count >= 4, ["window", "toast", "recommendation", "center", "compact-center"].contains(args[1]), let width = Double(args[2]), width.isFinite, width >= 64 else {
    exit(2)
}
var failures = 0
for file in args.dropFirst(3) {
    autoreleasepool {
        let url = URL(fileURLWithPath: file)
        if let error = inspect(url, mode: args[1], windowWidth: width) {
            print("\(url.lastPathComponent) \(error)")
            failures += 1
        }
    }
}
exit(failures == 0 ? 0 : 1)
