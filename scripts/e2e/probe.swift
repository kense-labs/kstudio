import AppKit
import CoreGraphics

// Read-only: the frontmost app and the pointer location. Never moves or clicks.
let application = NSWorkspace.shared.frontmostApplication
let name = application?.localizedName ?? "unknown"
let location = CGEvent(source: nil)?.location ?? CGPoint.zero
let payload: [String: Any] = [
    "frontmost": name,
    "frontmost_pid": application?.processIdentifier ?? -1,
    "mouse_x": Int(location.x),
    "mouse_y": Int(location.y),
]
if let data = try? JSONSerialization.data(withJSONObject: payload),
   let text = String(data: data, encoding: .utf8) {
    print(text)
}
