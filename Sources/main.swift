import AppKit
import ApplicationServices

final class App: NSObject, NSApplicationDelegate {
  var history: History!, transfer: Transfer!, shelf: Shelf!, settings: Settings!,
    statusItem: NSStatusItem!
  let shortcut = Shortcut()
  var lastStatus = "Готово"
  func applicationDidFinishLaunching(_ notification: Notification) {
    let fm = FileManager.default
    let qa = CommandLine.arguments.contains("--test-profile")
    let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    let root = base.appendingPathComponent(
      qa ? "local.clipshelf.mac.test" : "local.clipshelf.mac", isDirectory: true)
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
    shelf.permission = { [weak self] in self?.access() }
    history.changed = { [weak self] in
      if self?.shelf.window.isVisible == true { self?.shelf.rebuild() }
    }
    transfer.status = { [weak self] t in self?.report(t) }
    history.failed = { [weak self] t in self?.report(t) }
    statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    statusItem.button?.image = NSImage(
      systemSymbolName: "square.stack.3d.up", accessibilityDescription: "ClipShelf")
    statusItem.button?.target = self
    statusItem.button?.action = #selector(statusClick)
    statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    statusItem.button?.toolTip = "ClipShelf"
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
      for (t, s) in [
        ("История", #selector(toggle)), ("Настройки…", #selector(prefs)),
        ("Разрешить вставку…", #selector(access)), ("Завершить ClipShelf", #selector(quit)),
      ] {
        let i = menu.addItem(withTitle: t, action: s, keyEquivalent: "")
        i.target = self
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
    shelf.dismiss()
    let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    if !AXIsProcessTrustedWithOptions(opts) {
      report("Разрешите ClipShelf в Универсальном доступе, затем снова откройте историю.")
    }
  }
  @objc func quit() { NSApp.terminate(nil) }
}
let app = NSApplication.shared
let delegate = App()
app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()
