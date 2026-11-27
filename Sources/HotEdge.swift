import AppKit

/// A single dwell timer runs only while the pointer is at a display's right edge.
final class HotEdge {
  static let delays: [TimeInterval] = [0.1, 0.2, 0.3, 0.5, 1, 2]
  static var delay: TimeInterval {
    let stored = Preferences.defaults.double(forKey: "hotEdgeDelay")
    return delays.contains(stored) ? stored : 0.2
  }
  static var enabled: Bool { Preferences.defaults.bool(forKey: "hotEdgeEnabled") }

  private let pointer: () -> NSPoint
  private let open: (NSScreen) -> Void
  private var globalMonitor: Any?, localMonitor: Any?, timer: Timer?
  private var occupied: NSScreen?
  private var dwell: TimeInterval = 0.2
  private var active = false

  init(pointer: @escaping () -> NSPoint = { NSEvent.mouseLocation }, open: @escaping (NSScreen) -> Void) {
    self.pointer = pointer
    self.open = open
  }

  static func contains(_ point: NSPoint, frame: NSRect, visible: @autoclosure () -> NSRect) -> Bool {
    guard frame.contains(point), point.x >= frame.maxX - 2 else { return false }
    let usable = visible()
    return point.y >= max(frame.minY + 3, usable.minY) && point.y < min(frame.maxY - 3, usable.maxY)
  }
  private func screenAtEdge() -> NSScreen? {
    let point = pointer()
    return NSScreen.screens.first { Self.contains(point, frame: $0.frame, visible: $0.visibleFrame) }
  }

  func configure(enabled: Bool, delay: TimeInterval) {
    stop()
    guard enabled else { return }
    active = true
    dwell = delay
    occupied = screenAtEdge()
    let mask: NSEvent.EventTypeMask = [
      .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
      .leftMouseDown, .rightMouseDown, .otherMouseDown,
    ]
    globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
      self?.track(moving: event.type == .mouseMoved)
    }
    localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
      self?.track(moving: event.type == .mouseMoved)
      return event
    }
  }

  func track(moving: Bool) {
    guard active else { return }
    let edge = screenAtEdge()
    if edge == occupied && moving { return }
    timer?.invalidate()
    timer = nil
    occupied = edge
    guard moving, let edge, NSEvent.pressedMouseButtons == 0 else { return }
    let pending = Timer(timeInterval: dwell, repeats: false) { [weak self] _ in
      guard let self else { return }
      self.timer = nil
      guard self.screenAtEdge() == edge else { self.occupied = nil; return }
      if NSEvent.pressedMouseButtons == 0 { self.open(edge) }
    }
    timer = pending
    RunLoop.main.add(pending, forMode: .common)
  }

  func stop() {
    active = false
    timer?.invalidate()
    timer = nil
    occupied = nil
    if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
    if let localMonitor { NSEvent.removeMonitor(localMonitor) }
    globalMonitor = nil
    localMonitor = nil
  }
  deinit { stop() }
}
