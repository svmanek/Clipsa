import AppKit
import Carbon
import ServiceManagement

final class Shortcut {
  private var ref: EventHotKeyRef?
  private var handler: EventHandlerRef?
  var action: () -> Void = {}
  var code: UInt32 {
    UInt32(Preferences.defaults.object(forKey: "keyCode") as? Int ?? Int(kVK_ANSI_V))
  }
  var mods: UInt32 { UInt32(Preferences.defaults.object(forKey: "keyMods") as? Int ?? optionKey) }
  init() {
    // Older versions could save the system paste shortcut while recording lost focus.
    if Self.isPaste(code, mods) {
      for key in ["keyCode", "keyMods", "keyName"] { Preferences.defaults.removeObject(forKey: key) }
    }
  }
  static func isPaste(_ key: UInt32, _ modifiers: UInt32) -> Bool {
    key == UInt32(kVK_ANSI_V) && modifiers == UInt32(cmdKey)
  }
  func install() -> Bool {
    var type = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let result = InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, context in
        guard let context, let event else { return OSStatus(eventNotHandledErr) }
        var id = EventHotKeyID()
        guard
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
            MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
          id.signature == 0x436c_5368
        else { return OSStatus(eventNotHandledErr) }
        Unmanaged<Shortcut>.fromOpaque(context).takeUnretainedValue().action()
        return noErr
      }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    return result == noErr && register(code, mods)
  }
  private func register(_ k: UInt32, _ m: UInt32) -> Bool {
    RegisterEventHotKey(
      k, m, EventHotKeyID(signature: 0x436c_5368, id: 1), GetApplicationEventTarget(), 0, &ref)
      == noErr
  }
  func change(_ k: UInt32, _ m: UInt32) -> Bool {
    guard !Self.isPaste(k, m) else { return false }
    if let ref { UnregisterEventHotKey(ref) }
    ref = nil
    guard register(k, m) else {
      _ = register(code, mods)
      return false
    }
    Preferences.defaults.set(Int(k), forKey: "keyCode")
    Preferences.defaults.set(Int(m), forKey: "keyMods")
    return true
  }
  var label: String {
    let symbols = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
    let p = symbols.filter { mods & UInt32($0.0) != 0 }.map { $0.1 }.joined()
    return p + (Preferences.defaults.string(forKey: "keyName") ?? "V")
  }
}
final class Recorder: NSButton {
  var recorded: ((NSEvent) -> Void)?
  private var idleTitle: String?
  var recording: Bool { idleTitle != nil }
  private var capturing: Bool { recording && window?.firstResponder === self }

  func beginRecording() {
    guard !recording, window?.makeFirstResponder(self) == true else { return }
    idleTitle = title
    title = "Нажмите сочетание…"
  }
  func endRecording() {
    guard let idleTitle else { return }
    title = idleTitle
    self.idleTitle = nil
  }
  override func resignFirstResponder() -> Bool {
    let resigned = super.resignFirstResponder()
    if resigned { endRecording() }
    return resigned
  }
  override var acceptsFirstResponder: Bool { true }
  override func keyDown(with event: NSEvent) {
    if capturing { recorded?(event) } else { super.keyDown(with: event) }
  }
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if capturing {
      recorded?(event)
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
}

final class Settings: NSObject, NSWindowDelegate {
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 470, height: 475), styleMask: [.titled, .closable],
    backing: .buffered, defer: false)
  let hotkey: Shortcut, history: History
  let recorder = Recorder(), limit = NSTextField(), excluded = NSTextField(),
    ignoredTypes = NSTextField(),
    login = NSButton(checkboxWithTitle: "Запускать при входе в macOS", target: nil, action: nil)
  let note = NSTextField(wrappingLabelWithString: "")
  init(_ hotkey: Shortcut, _ history: History) {
    self.hotkey = hotkey
    self.history = history
    super.init()
    window.delegate = self
    window.title = "Настройки Clipsa"
    window.isReleasedWhenClosed = false
    window.center()
    let content = window.contentView!
    func label(_ s: String, _ y: CGFloat) {
      let l = NSTextField(labelWithString: s)
      l.frame = NSRect(x: 22, y: y, width: 420, height: 20)
      content.addSubview(l)
    }
    label("Вызов истории", 435)
    recorder.frame = NSRect(x: 20, y: 395, width: 180, height: 32)
    recorder.bezelStyle = .rounded
    recorder.target = self
    recorder.action = #selector(record)
    content.addSubview(recorder)
    recorder.recorded = { [weak self] in self?.recorded($0) }
    let shot = NSButton(
      title: "Сочетание для снимка области…", target: self, action: #selector(screenshotSettings))
    shot.frame = NSRect(x: 204, y: 395, width: 246, height: 32)
    content.addSubview(shot)
    label("Лимит истории (8–1000 записей)", 363)
    limit.frame = NSRect(x: 22, y: 330, width: 110, height: 26)
    content.addSubview(limit)
    label("Исключённые приложения · bundle ID через пробел", 289)
    excluded.frame = NSRect(x: 22, y: 249, width: 425, height: 34)
    content.addSubview(excluded)
    label("Дополнительные исключения · типы буфера через пробел", 219)
    ignoredTypes.frame = NSRect(x: 22, y: 179, width: 425, height: 30)
    content.addSubview(ignoredTypes)
    login.frame = NSRect(x: 22, y: 141, width: 395, height: 26)
    login.isEnabled = !Preferences.isTestProfile
    if Preferences.isTestProfile { login.toolTip = "Автозапуск настраивается в обычном профиле." }
    login.target = self
    login.action = #selector(toggleLogin)
    content.addSubview(login)
    note.frame = NSRect(x: 22, y: 77, width: 420, height: 55)
    note.textColor = .secondaryLabelColor
    content.addSubview(note)
    let clear = NSButton(title: "Очистить историю…", target: self, action: #selector(clearAll))
    clear.frame = NSRect(x: 17, y: 27, width: 161, height: 32)
    content.addSubview(clear)
    let save = NSButton(title: "Сохранить", target: self, action: #selector(saveSettings))
    save.frame = NSRect(x: 335, y: 27, width: 115, height: 32)
    content.addSubview(save)
  }
  func show() {
    recorder.endRecording()
    recorder.title = hotkey.label
    ignoredTypes.stringValue = Preferences.defaults.string(forKey: "ignoredTypes") ?? ""
    limit.integerValue = Preferences.limit
    excluded.stringValue = Preferences.excluded.sorted().joined(separator: " ")
    login.state = SMAppService.mainApp.status == .enabled ? .on : .off
    note.stringValue = "Скрытые и временные данные буфера автоматически исключаются."
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }
  @objc private func record() {
    recorder.beginRecording()
  }
  func windowDidResignKey(_ notification: Notification) { recorder.endRecording() }
  func windowWillClose(_ notification: Notification) { recorder.endRecording() }
  private func recorded(_ e: NSEvent) {
    if e.keyCode == 53 {
      recorder.endRecording()
      return
    }
    let f = e.modifierFlags
    guard !f.intersection([.option, .control, .command]).isEmpty else {
      note.stringValue = "Добавьте ⌥, ⌃ или ⌘."
      return
    }
    var m: UInt32 = 0
    for (key, mask) in [
      (NSEvent.ModifierFlags.option, optionKey), (.control, controlKey), (.shift, shiftKey),
      (.command, cmdKey),
    ] where f.contains(key) { m |= UInt32(mask) }
    if Shortcut.isPaste(UInt32(e.keyCode), m) {
      note.stringValue = "⌘V используется для вставки. Выберите другое сочетание."
      return
    }
    if hotkey.change(UInt32(e.keyCode), m) {
      Preferences.defaults.set(
        e.charactersIgnoringModifiers?.uppercased() ?? "#\(e.keyCode)", forKey: "keyName")
      note.stringValue = "Сочетание сохранено."
    } else {
      note.stringValue = "macOS не зарегистрировала сочетание. Выберите другое."
    }
    recorder.endRecording()
    recorder.title = hotkey.label
  }
  @objc private func screenshotSettings() {
    NSWorkspace.shared.open(
      URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Shortcuts")!)
    note.stringValue = "Сочетания клавиш → Снимки экрана → Скопировать выбранную область в буфер."
  }
  @objc private func saveSettings() {
    guard (8...1000).contains(limit.integerValue) else {
      note.stringValue = "Введите число от 8 до 1000."
      return
    }
    Preferences.defaults.set(limit.integerValue, forKey: "limit")
    Preferences.defaults.set(ignoredTypes.stringValue, forKey: "ignoredTypes")
    Preferences.defaults.set(excluded.stringValue, forKey: "excluded")
    do {
      try history.trim()
      window.close()
    } catch { note.stringValue = error.localizedDescription }
  }
  @objc private func clearAll() {
    confirmHistoryClear(history, in: window, includingPasteboard: false) { [weak self] message in
      self?.note.stringValue = message
    }
  }
  @objc private func toggleLogin() {
    guard !Preferences.isTestProfile else { return }
    do {
      if login.state == .on {
        try SMAppService.mainApp.register()
      } else {
        try SMAppService.mainApp.unregister()
      }
      if SMAppService.mainApp.status == .requiresApproval {
        SMAppService.openSystemSettingsLoginItems()
      }
    } catch { note.stringValue = error.localizedDescription }
    login.state = SMAppService.mainApp.status == .enabled ? .on : .off
  }
}
