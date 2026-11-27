import AppKit
import ApplicationServices
import Carbon

struct FocusTarget {
  let app: NSRunningApplication
  let window: AXUIElement?
  let field: AXUIElement?
  static func element(_ root: AXUIElement, _ key: String) -> AXUIElement? {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(root, key as CFString, &v) == .success, let v,
      CFGetTypeID(v) == AXUIElementGetTypeID()
    else { return nil }
    return (v as! AXUIElement)
  }
  private static func attribute(_ item: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(item, key as CFString, &value) == .success else {
      return nil
    }
    return value
  }

  private static func input(in app: AXUIElement) -> AXUIElement? {
    guard let focused = element(app, kAXFocusedUIElementAttribute) else { return nil }
    let candidate = element(focused, kAXFocusedUIElementAttribute) ?? focused
    let role = attribute(candidate, kAXRoleAttribute) as? String
    let textRoles = [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole]
    guard
      role.map(textRoles.contains) == true || attribute(candidate, "AXEditable") as? Bool == true
    else { return nil }
    return candidate
  }

  init?() {
    guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid()
    else { return nil }
    self.app = app
    let root = AXUIElementCreateApplication(app.processIdentifier)
    window = Self.element(root, kAXFocusedWindowAttribute)
    field = Self.input(in: root)
  }
  func matches() -> Bool {
    guard !app.isTerminated, app.isActive, let window, let field else { return false }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    guard let now = Self.element(root, kAXFocusedWindowAttribute),
      let focus = Self.input(in: root)
    else { return false }
    let sheets = Self.attribute(now, "AXSheets") as? [AXUIElement] ?? []
    return sheets.isEmpty && CFEqual(now, window) && CFEqual(focus, field)
  }
}

enum SendMode: String {
  case sequence, batch

  func effective(for entries: [Clip]) -> SendMode {
    // Chat editors commonly consume either files or plain text from one paste event.
    guard self == .batch, let first = entries.first else { return self }
    return entries.contains { $0.kind != first.kind } ? .sequence : .batch
  }
}

final class Transfer {
  private let history: History
  private var board: NSPasteboard { history.board }
  private let files = FileManager.default
  private let exports: URL
  private let signature: Int64 = 0x4353_4845_4C46
  private var monitor: Any?
  private var localMonitor: Any?
  private var run: UUID?
  var isRunning: Bool { run != nil }
  private var timer: Timer?
  private var sent = 0
  private var heldModifiers: NSEvent.ModifierFlags = []
  var status: (String) -> Void = { _ in }
  init(history: History) throws {
    self.history = history
    exports = history.root.appendingPathComponent("Transfers", isDirectory: true)
    try files.createDirectory(
      at: exports, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    cleanExports()
  }
  func cleanExports() {
    let dirs =
      (try? files.contentsOfDirectory(at: exports, includingPropertiesForKeys: [.creationDateKey]))
      ?? []
    for dir in dirs {
      if let created = try? dir.resourceValues(forKeys: [.creationDateKey]).creationDate,
        Date().timeIntervalSince(created) > 86400
      {
        try? files.removeItem(at: dir)
      }
    }
  }
  func representations(_ entries: [Clip]) throws -> [NSPasteboardItem] {
    cleanExports()
    let folder = exports.appendingPathComponent(UUID().uuidString, isDirectory: true)
    if entries.contains(where: { $0.kind == .image }) {
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    return try entries.enumerated().map { offset, entry in
      let item = NSPasteboardItem()
      item.setString("Clipsa", forType: History.marker)
      if entry.kind == .image {
        let dest = folder.appendingPathComponent(String(format: "%02d.png", offset + 1))
        let src = history.url(entry)
        try files.copyItem(at: src, to: dest)
        item.setString(dest.absoluteString, forType: .fileURL)
        item.setData(try Data(contentsOf: dest, options: .mappedIfSafe), forType: .png)
      } else {
        item.setString(entry.text ?? "", forType: .string)
      }
      return item
    }
  }
  func copy(_ entries: [Clip]) throws {
    let objects = try representations(entries)
    guard !objects.isEmpty else { return }
    board.clearContents()
    if !board.writeObjects(objects) { throw CocoaError(.fileWriteUnknown) }
  }
  func cancel(_ reason: String = "Передача остановлена") {
    guard run != nil else { return }
    finish()
    status("\(reason). Команд вставки отправлено: \(sent).")
  }
  private func finish() {
    timer?.invalidate()
    timer = nil
    run = nil
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
    if let localMonitor { NSEvent.removeMonitor(localMonitor) }
    localMonitor = nil
  }
  static func interruptsPaste(_ event: NSEvent, heldModifiers: inout NSEvent.ModifierFlags) -> Bool {
    switch event.type {
    case .flagsChanged:
      let current = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
      defer { heldModifiers = current }
      return !current.subtracting(heldModifiers).isEmpty
    case .scrollWheel:
      guard event.momentumPhase.isEmpty else { return false }
      // A mouse wheel has no gesture phases. A trackpad gesture can end after paste starts.
      return event.phase.isEmpty || !event.phase.intersection([.began, .changed]).isEmpty
    default:
      return true
    }
  }
  private func observe(_ e: NSEvent) {
    guard e.cgEvent?.getIntegerValueField(.eventSourceUserData) != signature else { return }
    if Self.interruptsPaste(e, heldModifiers: &heldModifiers) { cancel("Ввод пользователя") }
  }
  func start(_ entries: [Clip], target: FocusTarget, mode: SendMode) {
    cancel()
    guard AXIsProcessTrusted() else {
      status("Для вставки разрешите Clipsa в Универсальном доступе.")
      return
    }
    guard target.window != nil, target.field != nil else {
      status("Откройте историю из поля ввода. Для этой цели доступно перетаскивание.")
      return
    }
    let objects: [NSPasteboardItem]
    do { objects = try representations(entries) } catch {
      status(error.localizedDescription)
      return
    }
    guard !objects.isEmpty else { return }
    let batches = mode.effective(for: entries) == .batch ? [objects] : objects.map { [$0] }
    let token = UUID()
    run = token
    sent = 0
    var expected = board.changeCount
    var earliest = Date().addingTimeInterval(0.18)
    let deadline = Date().addingTimeInterval(1.0)
    var started = false
    heldModifiers = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
    let mask: NSEvent.EventTypeMask = [
      .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .leftMouseDragged,
      .flagsChanged,
    ]
    monitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
      self?.observe(event)
    }
    localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
      self?.observe(event)
      return event
    }
    guard monitor != nil else {
      cancel("Наблюдение за вводом недоступно")
      return
    }
    let tick = Timer(timeInterval: 0.025, repeats: true) { [weak self] _ in
      guard let self, self.run == token else { return }
      guard self.board.changeCount == expected else {
        self.cancel("Изменился буфер")
        return
      }
      guard target.matches() else {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let switchedApp = front != nil && front != getpid() && front != target.app.processIdentifier
        if started || Date() >= deadline || switchedApp {
          self.cancel("Изменилось окно или поле")
        }
        return
      }
      guard Date() >= earliest else { return }
      started = true
      guard
        let down = CGEvent(
          keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
        let up = CGEvent(
          keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
      else {
        self.cancel("Событие клавиатуры недоступно")
        return
      }
      self.board.clearContents()
      guard self.board.writeObjects(batches[self.sent]) else {
        self.cancel("Ошибка записи буфера")
        return
      }
      expected = self.board.changeCount
      guard target.matches() else {
        self.cancel("Цель изменилась")
        return
      }
      for e in [down, up] {
        e.flags = .maskCommand
        e.setIntegerValueField(.eventSourceUserData, value: self.signature)
        e.postToPid(target.app.processIdentifier)
      }
      self.sent += 1
      if self.sent == batches.count {
        self.finish()
        self.status("Команд вставки отправлено: \(self.sent).")
      } else {
        earliest = Date().addingTimeInterval(0.55)
      }
    }
    timer = tick
    RunLoop.main.add(tick, forMode: .common)
  }
}
