import AppKit
import Carbon

// Run with an ephemeral bundle identifier so that even persistence checks stay isolated.
guard let bundleID = Bundle.main.bundleIdentifier, bundleID.hasPrefix("local.clipsa.check.") else {
  fatalError("Use Tools/check.sh to run with an isolated defaults domain")
}
let defaults = Preferences.defaults
let board = NSPasteboard.withUniqueName()
defer { board.releaseGlobally() }
let root = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(Preferences.domainName)
let history = try History(root: root, board: board)

func copy(_ text: String) {
  board.clearContents()
  board.setString(text, forType: .string)
  history.poll()
}

func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags, type: NSEvent.EventType = .keyDown) -> NSEvent {
  NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0,
                   windowNumber: 0, context: nil, characters: "v", charactersIgnoringModifiers: "v",
                   isARepeat: false, keyCode: code)!
}

func scroll(momentum: CGMomentumScrollPhase = .none, phase: CGScrollPhase? = nil) -> NSEvent {
  let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 2, wheel2: 0, wheel3: 0)!
  event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: Int64(momentum.rawValue))
  event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase?.rawValue ?? 0))
  return NSEvent(cgEvent: event)!
}

func checkInputFilter() {
  var held: NSEvent.ModifierFlags = [.command, .shift]
  precondition(!Transfer.interruptsPaste(key(55, .shift, type: .flagsChanged), heldModifiers: &held))
  precondition(!Transfer.interruptsPaste(key(56, [], type: .flagsChanged), heldModifiers: &held))
  precondition(Transfer.interruptsPaste(key(55, .command, type: .flagsChanged), heldModifiers: &held))
  for phase: CGMomentumScrollPhase in [.begin, .continuous, .end] {
    let inertia = scroll(momentum: phase)
    precondition(!inertia.momentumPhase.isEmpty)
    precondition(!Transfer.interruptsPaste(inertia, heldModifiers: &held))
  }
  precondition(!Transfer.interruptsPaste(scroll(phase: .ended), heldModifiers: &held))
  precondition(Transfer.interruptsPaste(scroll(phase: .changed), heldModifiers: &held))
  precondition(Transfer.interruptsPaste(scroll(), heldModifiers: &held))
  precondition(Transfer.interruptsPaste(key(53, []), heldModifiers: &held))
}

func checkRecorder() {
  let app = NSApplication.shared
  app.setActivationPolicy(.accessory)
  let shortcut = Shortcut()
  // Never register a real keyboard shortcut in this test.
  precondition(!shortcut.change(UInt32(kVK_ANSI_V), UInt32(cmdKey)))
  let settings = Settings(shortcut, history)
  precondition(!settings.login.isEnabled)
  settings.selectSection(.shortcuts)
  let recorder = settings.recorder
  recorder.title = shortcut.label
  recorder.performClick(nil)
  precondition(recorder.recording)
  _ = recorder.performKeyEquivalent(with: key(9, .command))
  precondition(recorder.recording && settings.note.stringValue.contains("⌘V"))
  var captured = false
  recorder.recorded = { _ in captured = true }
  _ = recorder.performKeyEquivalent(with: key(9, [.option, .shift]))
  precondition(captured)
  captured = false
  settings.selectSection(.exclusions)
  precondition(settings.window.makeFirstResponder(settings.excluded))
  _ = settings.window.performKeyEquivalent(with: key(9, .command))
  precondition(!captured && !recorder.recording && recorder.title == shortcut.label)
  settings.selectSection(.shortcuts)
  recorder.performClick(nil)
  settings.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: settings.window))
  precondition(!recorder.recording && recorder.title == shortcut.label)
}

func checkHotEdge() {
  let settings = Settings(Shortcut(), history)
  // Four distinct sections expose the existing preferences and the new controls.
  let sidebar = settings.window.contentView!.subviews.compactMap { $0 as? NSVisualEffectView }.first!
  let table = (sidebar.subviews.first as! NSScrollView).documentView as! NSTableView
  precondition(table.numberOfRows == 5 && settings.limit.window === settings.window)
  settings.selectSection(.exclusions)
  precondition(settings.excluded.window === settings.window && settings.recorder.window == nil)
  settings.selectSection(.edge)
  precondition(settings.edgeSwitch.window === settings.window && !HotEdge.enabled && HotEdge.delay == 0.2)
  var changes = 0
  settings.edgeChanged = { changes += 1 }
  settings.edgeSwitch.performClick(nil)
  precondition(HotEdge.enabled && settings.edgeDelay.isEnabled && changes == 1)
  settings.edgeDelay.selectItem(at: 3)
  _ = settings.edgeDelay.sendAction(settings.edgeDelay.action, to: settings.edgeDelay.target)
  precondition(HotEdge.delay == 0.5 && changes == 2)
  settings.edgeSwitch.performClick(nil)
  precondition(!HotEdge.enabled && !settings.edgeDelay.isEnabled && changes == 3)

  let screen = NSScreen.main!
  let edgePoint = NSPoint(x: screen.frame.maxX - 1, y: screen.visibleFrame.midY)
  let middle = NSPoint(x: screen.frame.midX, y: edgePoint.y)
  var point = middle
  var opens = 0
  let edge = HotEdge(pointer: { point }) { actual in
    precondition(actual == screen)
    opens += 1
  }
  func move(_ to: NSPoint, moving: Bool = true) { point = to; edge.track(moving: moving) }
  func dwell(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
  edge.configure(enabled: true, delay: 0.1)
  move(edgePoint)
  move(middle)
  dwell(0.14)
  precondition(opens == 0)
  move(edgePoint)
  dwell(0.04)
  precondition(opens == 0)
  dwell(0.11)
  precondition(opens == 1)
  move(edgePoint)
  dwell(0.14)
  precondition(opens == 1)
  move(middle)
  move(edgePoint, moving: false)
  move(edgePoint)
  dwell(0.14)
  precondition(opens == 1)
  move(middle)
  move(edgePoint)
  dwell(0.14)
  precondition(opens == 2)
  move(middle)
  move(edgePoint)
  edge.configure(enabled: false, delay: 0.2)
  dwell(0.14)
  precondition(opens == 2)
  // A secondary display may have a negative origin and different menu-bar placement.
  let second = NSRect(x: -1600, y: -200, width: 1600, height: 1000)
  precondition(HotEdge.contains(NSPoint(x: -1, y: 50), frame: second, visible: second))
  precondition(!HotEdge.contains(NSPoint(x: 1, y: 50), frame: second, visible: second))
  precondition(!HotEdge.contains(NSPoint(x: -1, y: 799), frame: second, visible: second))
  print("OK: settings sidebar and persistence, edge dwell, leave, repeat, drag, disable and display coordinates.")
}

func checkDrag() throws {
  let transfer = try Transfer(history: history)
  let shelf = Shelf(history, transfer)
  // Build the actual shelf offscreen, so testing does not take focus from the user's app.
  shelf.window.setContentSize(NSSize(width: 274, height: 600))
  shelf.scroll.frame = NSRect(x: 0, y: 118, width: 274, height: 482)
  shelf.rebuild()
  let clips = Array(history.items.reversed())
  let first = clips[0].id, second = clips[1].id, fourth = clips[3].id
  func click(_ id: UUID, count: Int = 1) {
    let card = shelf.canvas.subviews.compactMap { $0 as? Card }.first { $0.clip.id == id }!
    let point = card.convert(NSPoint(x: 15, y: 15), to: nil)
    func event(_ type: NSEvent.EventType) -> NSEvent {
      NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                         windowNumber: shelf.window.windowNumber, context: nil, eventNumber: 0,
                         clickCount: count, pressure: 1)!
    }
    shelf.window.postEvent(event(.leftMouseUp), atStart: true)
    card.mouseDown(with: event(.leftMouseDown))
  }
  var accessRequests = 0
  shelf.permission = { accessRequests += 1 }
  shelf.select(first, flags: [])
  let single = try transfer.representations(shelf.clipsForDrag(fourth, flags: []))
  precondition(single.map { $0.string(forType: .string) } == [clips[3].text])
  precondition(shelf.selected == [fourth])
  click(second)
  click(first)
  click(second)
  precondition(shelf.selected == [fourth, first])
  let group = try transfer.representations(shelf.clipsForDrag(first, flags: []))
  precondition(group.map { $0.string(forType: .string) } == [clips[3].text, clips[0].text])
  shelf.select(first, flags: [])
  precondition(shelf.clipsForDrag(fourth, flags: .shift).map(\.id) == Array(clips.prefix(4)).map(\.id))
  click(second)
  click(second, count: 2)
  precondition(shelf.ordered.map(\.id) == [second])
  precondition(accessRequests == (AXIsProcessTrusted() ? 0 : 1))
  // A mouse event with a double-click count on a different tile is still an ordinary click.
  click(first)
  click(fourth, count: 2)
  precondition(shelf.ordered.map(\.id) == [second, first, fourth])
  print("OK: single unselected drag, ordered group drag, mouse click toggle and shift range.")
}

if CommandLine.arguments.contains("--seed") {
  precondition(Preferences.domainName == bundleID)
  defaults.set(20, forKey: "limit")
  defaults.set(true, forKey: "pinPanel")
  defaults.set("primary.example", forKey: "excluded")
  defaults.set(Int(kVK_ANSI_V), forKey: "keyCode")
  defaults.set(optionKey | shiftKey, forKey: "keyMods")
  defaults.set("V", forKey: "keyName")
  for n in 1...20 { copy("normal-\(n)") }
  precondition(history.items.count == 20)
  defaults.synchronize()
} else if Preferences.isTestProfile {
  precondition(Preferences.domainName == bundleID + ".test")
  precondition(defaults.object(forKey: "limit") == nil && !defaults.bool(forKey: "pinPanel"))
  precondition(!Preferences.excluded.contains("primary.example") && history.items.isEmpty)
  precondition(Shortcut().mods == UInt32(optionKey))
  defaults.set(8, forKey: "limit")
  defaults.set("test.example", forKey: "excluded")
  defaults.set(Int(kVK_ANSI_V), forKey: "keyCode")
  defaults.set(cmdKey, forKey: "keyMods")
  defaults.set("V", forKey: "keyName")
  for n in 1...16 { copy("test-\(n)") }
  precondition(history.items.count == 8 && history.items.first?.text == "test-9")
  checkRecorder()
  checkHotEdge()
  precondition(Shortcut().mods == UInt32(optionKey) && defaults.object(forKey: "keyMods") == nil)
  checkInputFilter()
  try checkDrag()
  try checkRecognition(in: root.appendingPathComponent("recognition"))
  defaults.synchronize()
} else {
  precondition(Preferences.limit == 20 && defaults.bool(forKey: "pinPanel"))
  precondition(Preferences.excluded == ["primary.example"] && history.items.count == 20)
  precondition(Shortcut().mods == UInt32(optionKey | shiftKey))
  copy("after-test")
  precondition(history.items.count == 20 && history.items.first?.text == "normal-2")
  defaults.removePersistentDomain(forName: bundleID + ".test")
  defaults.removePersistentDomain(forName: bundleID)
  print("OK: independent profiles across launches, recorder focus and reserved paste, momentum and modifier releases.")
}
