import AppKit
import ApplicationServices

final class App: NSObject, NSApplicationDelegate {
  var history: History!, transfer: Transfer!, shelf: Shelf!, settings: Settings!,
    statusItem: NSStatusItem!
  let shortcut = Shortcut()
  lazy var hotEdge = HotEdge { [weak self] screen in
    guard let self, !self.shelf.window.isVisible, !self.transfer.isRunning,
      !self.settings.window.isKeyWindow, NSApp.modalWindow == nil,
      self.statusItem.menu == nil
    else { return }
    self.shelf.show(target: FocusTarget(), on: screen)
  }
  var lastStatus = "Готово"
  private var didRequestAccessibility = false
  func applicationDidFinishLaunching(_ notification: Notification) {
    let fm = FileManager.default
    let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    let root = base.appendingPathComponent(Preferences.domainName, isDirectory: true)
    do {
      history = try History(root: root)
      transfer = try Transfer(history: history)
    } catch {
      let a = NSAlert(error: error)
      a.runModal()
      NSApp.terminate(nil)
      return
    }
    shelf = Shelf(history, transfer)
    settings = Settings(shortcut, history)
    shelf.preferences = { [weak self] in self?.settings.show() }
    shelf.recognitionSettings = { [weak self] in
      self?.settings.selectSection(.recognition)
      self?.settings.show()
    }
    shelf.permission = { [weak self] in self?.access() }
    history.changed = { [weak self] in
      if self?.shelf.window.isVisible == true { self?.shelf.rebuild() }
    }
    transfer.status = { [weak self] t in self?.report(t) }
    history.failed = { [weak self] t in self?.report(t) }
    statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    // Keep the original status item's identity and the user's saved menu-bar position.
    let icon = NSImage(size: NSSize(width: 19, height: 19), flipped: false) { _ in
      NSColor.black.setStroke()
      let board = NSBezierPath(roundedRect: NSRect(x: 3.2, y: 1.6, width: 12.6, height: 14.5), xRadius: 2.5, yRadius: 2.5)
      board.lineWidth = 1.6
      board.stroke()
      NSColor.black.setFill()
      NSBezierPath(roundedRect: NSRect(x: 6.1, y: 14.5, width: 6.8, height: 3.6), xRadius: 1.5, yRadius: 1.5).fill()
      let c = NSBezierPath()
      c.appendArc(withCenter: NSPoint(x: 9.7, y: 8.6), radius: 3.1, startAngle: 42, endAngle: 318)
      c.lineWidth = 1.8
      c.lineCapStyle = .round
      c.stroke()
      return true
    }
    icon.isTemplate = true
    icon.accessibilityDescription = "Clipsa"
    statusItem.button?.image = icon
    statusItem.button?.setAccessibilityLabel("Clipsa")
    statusItem.button?.target = self
    statusItem.button?.action = #selector(statusClick)
    statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    statusItem.button?.toolTip = AXIsProcessTrusted()
      ? "Clipsa · Доступ к вставке разрешён" : "Clipsa · Для вставки нужен Универсальный доступ"
    settings.edgeChanged = { [weak self] in
      self?.hotEdge.configure(enabled: HotEdge.enabled, delay: HotEdge.delay)
    }
    settings.edgeChanged()
    shortcut.action = { [weak self] in self?.toggle() }
    if !shortcut.install() { report("Сочетание занято. Выберите другое в настройках.") }
    let menu = NSMenu()
    let edit = NSMenuItem()
    edit.submenu = NSMenu(title: "Правка")
    for (title, action, key) in [
      ("Выделить всё", "selectAll:", "a"), ("Скопировать", "copy:", "c"),
      ("Вставить", "paste:", "v"), ("Вырезать", "cut:", "x"),
    ] {
      edit.submenu?.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
    }
    menu.addItem(edit)
    NSApp.mainMenu = menu
    history.start()
  }
  func report(_ message: String) {
    lastStatus = message
    statusItem?.button?.toolTip = message
    shelf?.say(message)
  }
  @objc func toggle() {
    transfer.cancel()
    shelf.show(target: FocusTarget())
  }
  @objc func statusClick() {
    if NSApp.currentEvent?.type == .rightMouseUp
      || NSApp.currentEvent?.modifierFlags.contains(.control) == true
    {
      let menu = NSMenu()
      menu.addItem(withTitle: lastStatus, action: nil, keyEquivalent: "")
      menu.addItem(.separator())
      let trusted = AXIsProcessTrusted()
      for (t, s) in [
        ("История", #selector(toggle)), ("Настройки…", #selector(prefs)),
        (trusted ? "Доступ к вставке разрешён" : "Разрешить вставку…", #selector(access)), ("Завершить Clipsa", #selector(quit)),
      ] {
        let i = menu.addItem(withTitle: t, action: s, keyEquivalent: "")
        i.target = self
        if s == #selector(access), trusted { i.action = nil }
      }
      statusItem.menu = menu
      statusItem.button?.performClick(nil)
      statusItem.menu = nil
    } else {
      toggle()
    }
  }
  @objc func prefs() { settings.show() }
  @objc func access() {
    guard !AXIsProcessTrusted() else { report("Доступ к вставке разрешён."); return }
    shelf.dismiss()
    if !didRequestAccessibility {
      didRequestAccessibility = true
      let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
      if AXIsProcessTrustedWithOptions(options) { report("Доступ к вставке разрешён."); return }
    }
    // macOS may suppress a previously dismissed prompt. Open the pane on every explicit attempt.
    let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
    if NSWorkspace.shared.open(pane) {
      report("Включите Clipsa в Универсальном доступе и повторите вставку в нужном поле.")
    } else {
      report("Откройте Системные настройки → Конфиденциальность и безопасность → Универсальный доступ.")
    }
  }
  @objc func quit() { NSApp.terminate(nil) }
}
let app = NSApplication.shared
let delegate = App()
app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()
