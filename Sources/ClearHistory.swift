import AppKit

func confirmHistoryClear(
  _ history: History, in window: NSWindow, includingPasteboard: Bool,
  report: @escaping (String) -> Void
) {
  guard window.attachedSheet == nil else { return }
  let alert = NSAlert()
  alert.messageText = "Очистить историю Clipsa?"
  alert.informativeText = "Будут удалены все сохранённые тексты и изображения, включая записи за пределами поиска."
  let clipboard = NSButton(checkboxWithTitle: "Также очистить буфер macOS", target: nil, action: nil)
  clipboard.sizeToFit()
  clipboard.state = includingPasteboard ? .on : .off
  alert.accessoryView = clipboard
  alert.addButton(withTitle: "Отмена")
  alert.addButton(withTitle: "Очистить").hasDestructiveAction = true
  alert.beginSheetModal(for: window) { response in
    guard response == .alertSecondButtonReturn else { return }
    do {
      try history.clear(includingPasteboard: clipboard.state == .on)
      report("История очищена.")
    } catch { report(error.localizedDescription) }
  }
}
