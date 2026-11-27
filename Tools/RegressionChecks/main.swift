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
  precondition(settings.window.makeFirstResponder(settings.excluded))
  _ = settings.window.performKeyEquivalent(with: key(9, .command))
  precondition(!captured && !recorder.recording && recorder.title == shortcut.label)
  recorder.performClick(nil)
  settings.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: settings.window))
  precondition(!recorder.recording && recorder.title == shortcut.label)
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
  precondition(Shortcut().mods == UInt32(optionKey) && defaults.object(forKey: "keyMods") == nil)
  checkInputFilter()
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
