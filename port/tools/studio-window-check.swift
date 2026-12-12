import AppKit
import CoreGraphics

// A GPUI Move request can succeed in a test even if AppKit ignores it.
// Measure the real top-level frame after dragging both blank title bar regions.
guard CommandLine.arguments.count == 2, let pid = pid_t(CommandLine.arguments[1]), CGPreflightPostEventAccess() else {
    print("Requires macOS Accessibility access for the test runner.")
    exit(2)
}
func windows() -> [(pid_t, CGRect)] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.compactMap { item in
        guard item["kCGWindowLayer"] as? Int == 0, let owner = item["kCGWindowOwnerPID"] as? Int32,
              let data = item["kCGWindowBounds"] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: data) else { return nil }
        return (owner, frame)
    }
}
func frame() -> CGRect? {
    windows().first { $0.0 == pid && $0.1.width >= 800 && $0.1.height >= 300 }?.1
}
func check() -> Bool {
    for _ in 0..<150 {
        if frame() != nil { break }
        usleep(100000)
    }
    guard let app = NSRunningApplication(processIdentifier: pid), let pointer = CGEvent(source: nil)?.location else { return false }
    guard CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .mouseMoved) > 2,
          !CGEventSource.buttonState(.hidSystemState, button: .left) else { return false }
    app.activate(options: [])
    Thread.sleep(forTimeInterval: 1.6)
    defer { CGWarpMouseCursorPosition(pointer) }
    let source = CGEventSource(stateID: .hidSystemState)
    var previous = pointer
    func send(_ kind: CGEventType, _ point: CGPoint) {
        let event = CGEvent(mouseEventSource: source, mouseType: kind, mouseCursorPosition: point, mouseButton: .left)!
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        event.setIntegerValueField(.mouseEventDeltaX, value: Int64(point.x - previous.x))
        event.setIntegerValueField(.mouseEventDeltaY, value: Int64(point.y - previous.y))
        previous = point
        event.post(tap: .cghidEventTap)
    }
    for side in ["left", "right"] {
        guard let start = frame() else { return false }
        let point = CGPoint(x: side == "left" ? start.minX + 120 : start.maxX - 175, y: start.minY + 17)
        let sign: CGFloat = side == "left" ? 1 : -1
        guard windows().first(where: { $0.1.contains(point) })?.0 == pid else { return false }
        send(.mouseMoved, point)
        usleep(180000)
        guard windows().first(where: { $0.1.contains(point) })?.0 == pid,
              CGEvent(source: nil)?.location == point else { return false }
        send(.leftMouseDown, point)
        usleep(130000)
        var end = point
        for i in 1...18 {
            end = CGPoint(x: point.x + sign * CGFloat(i) * 3, y: point.y + sign * CGFloat(i) * 2)
            send(.leftMouseDragged, end)
            usleep(25000)
        }
        send(.leftMouseUp, end)
        usleep(380000)
        guard let moved = frame() else { return false }
        let dx = moved.minX - start.minX, dy = moved.minY - start.minY
        print("Title bar", side, "delta", dx, dy)
        guard dx * sign > 30, dy * sign > 15, start.size == moved.size else { return false }
    }
    return true
}
exit(check() ? 0 : 1)
