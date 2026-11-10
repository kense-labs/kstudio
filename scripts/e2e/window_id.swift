import CoreGraphics
import Foundation

// Read-only: CGWindowNumber of the visible KStudio main window, used by
// `screencapture -x -l <id>` when agent-desktop's screenshot API is unavailable.
let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
    exit(1)
}
for info in list {
    let owner = info[kCGWindowOwnerName as String] as? String ?? ""
    let layer = info[kCGWindowLayer as String] as? Int ?? -1
    let bounds = info[kCGWindowBounds as String] as? [String: Any] ?? [:]
    let height = (bounds["Height"] as? NSNumber)?.intValue ?? 0
    let width = (bounds["Width"] as? NSNumber)?.intValue ?? 0
    if owner == "KStudio" && layer == 0 && height > 500 && width > 800 {
        if let number = info[kCGWindowNumber as String] as? NSNumber {
            print(number.intValue)
        }
    }
}
