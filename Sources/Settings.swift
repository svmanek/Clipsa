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

enum SettingsSection: Int, CaseIterable {
  case general, edge, shortcuts, exclusions, recognition

  var title: String {
    switch self {
    case .general: return "Основные"
    case .edge: return "Горячий край"
    case .shortcuts: return "Сочетания клавиш"
    case .exclusions: return "Исключения"
    case .recognition: return "Распознавание"
    }
  }
  var symbol: String {
    switch self {
    case .general: return "gearshape"
    case .edge: return "sidebar.right"
    case .shortcuts: return "keyboard"
    case .exclusions: return "eye.slash"
    case .recognition: return "text.viewfinder"
    }
  }
}

final class Settings: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 664, height: 326), styleMask: [.titled, .closable],
    backing: .buffered, defer: false)
  let hotkey: Shortcut, history: History
  let recorder = Recorder(), limit = NSTextField(), excluded = NSTextField(), ignoredTypes = NSTextField()
  let login = NSButton(checkboxWithTitle: "Запускать при входе в macOS", target: nil, action: nil)
  let note = NSTextField(wrappingLabelWithString: "")
  private let apiKey = NSSecureTextField()
  let edgeSwitch = NSSwitch(), edgeDelay = NSPopUpButton()
  var edgeChanged: () -> Void = {}
  private let sidebar = NSTableView(), page = NSView()
  private var section: SettingsSection { SettingsSection(rawValue: sidebar.selectedRow) ?? .general }

  init(_ hotkey: Shortcut, _ history: History) {
    self.hotkey = hotkey
    self.history = history
    super.init()
    window.delegate = self
    window.title = "Настройки Clipsa"
    window.isReleasedWhenClosed = false
    window.center()
    let content = window.contentView!
    let nav = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 192, height: 326))
    nav.material = .sidebar
    nav.blendingMode = .behindWindow
    content.addSubview(nav)
    let scroll = NSScrollView(frame: nav.bounds.insetBy(dx: 0, dy: 14))
    scroll.drawsBackground = false
    let column = NSTableColumn(identifier: .init("section"))
    sidebar.frame = scroll.contentView.bounds
    sidebar.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    column.width = 160
    sidebar.addTableColumn(column)
    sidebar.headerView = nil
    sidebar.style = .sourceList
    sidebar.backgroundColor = .clear
    sidebar.rowHeight = 34
    sidebar.allowsEmptySelection = false
    sidebar.dataSource = self
    sidebar.delegate = self
    sidebar.setAccessibilityLabel("Разделы настроек")
    scroll.documentView = sidebar
    sidebar.sizeLastColumnToFit()
    nav.addSubview(scroll)
    let divider = NSBox(frame: NSRect(x: 191, y: 0, width: 1, height: 326))
    divider.boxType = .separator
    content.addSubview(divider)
    page.frame = NSRect(x: 192, y: 0, width: 472, height: 326)
    content.addSubview(page)

    recorder.bezelStyle = .rounded
    recorder.target = self
    recorder.action = #selector(record)
    recorder.setAccessibilityLabel("Сочетание для вызова истории")
    recorder.recorded = { [weak self] in self?.recorded($0) }
    limit.setAccessibilityLabel("Лимит истории")
    excluded.setAccessibilityLabel("Исключённые приложения")
    ignoredTypes.setAccessibilityLabel("Дополнительные типы буфера")
    login.isEnabled = !Preferences.isTestProfile
    if Preferences.isTestProfile { login.toolTip = "Автозапуск настраивается в обычном профиле." }
    login.target = self
    login.action = #selector(toggleLogin)
    edgeSwitch.setAccessibilityLabel("Открывать панель у правого края")
    edgeSwitch.target = self
    edgeSwitch.action = #selector(setEdgeEnabled)
    edgeDelay.setAccessibilityLabel("Задержка открытия")
    for delay in HotEdge.delays {
      edgeDelay.addItem(withTitle: delay.formatted(.number.locale(Locale(identifier: "ru_RU"))) + " с")
    }
    edgeDelay.target = self
    edgeDelay.action = #selector(setEdgeDelay)
    note.textColor = .secondaryLabelColor
    note.font = .systemFont(ofSize: 12)
    loadValues()
    sidebar.reloadData()
    selectSection(.general)
  }

  func numberOfRows(in tableView: NSTableView) -> Int { SettingsSection.allCases.count }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    guard let section = SettingsSection(rawValue: row) else { return nil }
    let cell = NSTableCellView()
    let icon = NSImageView(image: NSImage(systemSymbolName: section.symbol, accessibilityDescription: nil)!)
    icon.contentTintColor = .controlAccentColor
    let title = NSTextField(labelWithString: section.title)
    title.font = .systemFont(ofSize: 13, weight: .medium)
    for view in [icon, title] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(view)
    }
    cell.imageView = icon
    cell.textField = title
    NSLayoutConstraint.activate([
      icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 3),
      icon.widthAnchor.constraint(equalToConstant: 18),
      icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
      title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
      title.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor),
      title.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
    ])
    return cell
  }

  func selectSection(_ choice: SettingsSection) {
    sidebar.selectRowIndexes(IndexSet(integer: choice.rawValue), byExtendingSelection: false)
  }
  func tableViewSelectionDidChange(_ notification: Notification) {
    recorder.endRecording()
    apiKey.stringValue = ""
    window.makeFirstResponder(sidebar)
    renderPage()
  }

  private func renderPage() {
    page.subviews.forEach { $0.removeFromSuperview() }
    note.stringValue = ""
    func add(_ item: NSView, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
      item.frame = NSRect(x: x, y: y, width: width, height: height)
      page.addSubview(item)
    }
    func label(_ text: String, _ y: CGFloat, secondary: Bool = false) {
      let field = NSTextField(wrappingLabelWithString: text)
      field.font = .systemFont(ofSize: secondary ? 12 : 13, weight: secondary ? .regular : .medium)
      if secondary { field.textColor = .secondaryLabelColor }
      add(field, 24, y, 418, secondary ? 35 : 21)
    }
    func button(_ title: String, _ action: Selector) -> NSButton {
      NSButton(title: title, target: self, action: action)
    }
    let heading = NSTextField(labelWithString: section.title)
    heading.font = .systemFont(ofSize: 23, weight: .semibold)
    add(heading, 24, 268, 420, 32)
    switch section {
    case .general:
      add(login, 23, 220, 402, 24)
      label("Лимит истории", 175)
      add(limit, 24, 142, 94, 24)
      let units = NSTextField(labelWithString: "записей (8–1000)")
      units.textColor = .secondaryLabelColor
      add(units, 128, 143, 256, 21)
      add(button("Очистить историю…", #selector(clearAll)), 19, 86, 158, 30)
    case .edge:
      label("Открывать панель у правого края", 221)
      add(edgeSwitch, 399, 218, 42, 28)
      label("Подведите указатель к правому краю экрана и задержите его там.", 179, secondary: true)
      let line = NSBox()
      line.boxType = .separator
      add(line, 24, 154, 418, 1)
      label("Задержка открытия", 107)
      add(edgeDelay, 343, 102, 104, 30)
    case .shortcuts:
      label("Вызов истории", 222)
      add(recorder, 224, 216, 221, 30)
      label("Нажмите на сочетание, чтобы записать новое. Esc отменяет запись.", 171, secondary: true)
      add(button("Сочетание для снимка области…", #selector(screenshotSettings)), 19, 108, 258, 32)
    case .recognition:
      label("Apple Vision · на этом Mac", 225)
      label("В меню «…» выбранного изображения нажмите «Распознать текст». Результат появится отдельной текстовой карточкой.", 184, secondary: true)
      label("OpenAI · GPT-6.1 Terra", 148)
      label("Команда «Распознать через OpenAI…» отправляет выбранный снимок в OpenAI. Запрос оплачивается по тарифу API.", 109, secondary: true)
      apiKey.placeholderString = "Новый API-ключ"
      apiKey.setAccessibilityLabel("API-ключ OpenAI")
      add(apiKey, 24, 76, 418, 26)
      add(button("Сохранить ключ", #selector(saveKey)), 20, 40, 144, 30)
      add(button("Удалить ключ", #selector(removeKey)), 168, 40, 126, 30)
    case .exclusions:
      label("Исключённые приложения", 227)
      add(excluded, 24, 192, 418, 26)
      label("Укажите идентификаторы приложений через пробел.", 152, secondary: true)
      label("Дополнительные типы буфера", 122)
      add(ignoredTypes, 24, 87, 418, 26)
      label("Скрытые и временные данные исключаются автоматически.", 46, secondary: true)
    }
    let hasSave = section == .general || section == .exclusions
    add(note, 24, 8, hasSave ? 293 : 418, section == .recognition ? 26 : (section == .exclusions ? 36 : 62))
    if hasSave { add(button("Сохранить", #selector(saveSettings)), 326, 10, 120, 32) }
    window.recalculateKeyViewLoop()
  }

  private func loadValues() {
    recorder.endRecording()
    recorder.title = hotkey.label
    ignoredTypes.stringValue = Preferences.defaults.string(forKey: "ignoredTypes") ?? ""
    limit.integerValue = Preferences.limit
    excluded.stringValue = Preferences.excluded.sorted().joined(separator: " ")
    login.state = SMAppService.mainApp.status == .enabled ? .on : .off
    edgeSwitch.state = HotEdge.enabled ? .on : .off
    edgeDelay.selectItem(at: HotEdge.delays.firstIndex(of: HotEdge.delay)!)
    edgeDelay.isEnabled = HotEdge.enabled
  }
  func show() {
    if !window.isVisible { loadValues(); note.stringValue = "" }
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }
  @objc private func setEdgeEnabled() {
    let enabled = edgeSwitch.state == .on
    Preferences.defaults.set(enabled, forKey: "hotEdgeEnabled")
    edgeDelay.isEnabled = enabled
    edgeChanged()
  }
  @objc private func setEdgeDelay() {
    let index = edgeDelay.indexOfSelectedItem
    guard HotEdge.delays.indices.contains(index) else { return }
    Preferences.defaults.set(HotEdge.delays[index], forKey: "hotEdgeDelay")
    edgeChanged()
  }
  @objc private func record() {
    recorder.beginRecording()
  }
  func windowDidResignKey(_ notification: Notification) { recorder.endRecording() }
  func windowWillClose(_ notification: Notification) { recorder.endRecording(); apiKey.stringValue = "" }
  @objc private func saveKey() {
    do {
      try RecognitionKey.save(apiKey.stringValue)
      apiKey.stringValue = ""
      note.stringValue = "Ключ сохранён в Связке ключей macOS."
    } catch { note.stringValue = error.localizedDescription }
  }
  @objc private func removeKey() {
    do {
      try RecognitionKey.remove()
      apiKey.stringValue = ""
      note.stringValue = "Ключ удалён."
    } catch { note.stringValue = error.localizedDescription }
  }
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
    guard let maxItems = Int(limit.stringValue), (8...1000).contains(maxItems) else {
      selectSection(.general)
      note.stringValue = "Введите число от 8 до 1000."
      return
    }
    Preferences.defaults.set(maxItems, forKey: "limit")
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
