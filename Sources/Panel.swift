import AppKit

final class ShelfWindow: NSPanel {
  var handle: ((NSEvent) -> Bool)?
  override var canBecomeKey: Bool { true }
  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown || event.type == .keyUp, handle?(event) == true { return }
    super.sendEvent(event)
  }
}
final class Flipped: NSView {
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }
}

final class Card: NSView, NSDraggingSource {
  let clip: Clip
  let art: NSImage?
  let icon: NSImage?
  weak var shelf: Shelf?
  var rank: Int? { didSet { needsDisplay = true } }
  override var isFlipped: Bool { true }
  init(_ clip: Clip, thumbnail: NSImage?, icon: NSImage?, shelf: Shelf) {
    self.clip = clip
    art = thumbnail
    self.icon = icon
    self.shelf = shelf
    super.init(frame: .zero)
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityLabel(clip.kind == .image ? "Изображение" : clip.text)
  }
  required init?(coder: NSCoder) { fatalError() }
  override func draw(_ dirtyRect: NSRect) {
    let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    let rect = bounds.insetBy(dx: 1.5, dy: 1.5)
    let path = NSBezierPath(roundedRect: rect, xRadius: 11, yRadius: 11)
    NSColor(white: dark ? 0.19 : 0.946, alpha: 1).setFill()
    path.fill()
    (rank == nil ? NSColor(white: dark ? 0.28 : 0.88, alpha: 1) : NSColor.systemBlue).setStroke()
    path.lineWidth = 3
    path.stroke()
    icon?.draw(
      in: NSRect(x: 9, y: 10, width: 27, height: 27), from: .zero, operation: .sourceOver,
      fraction: 1, respectFlipped: true, hints: nil)
    let age = max(0, Int(Date().timeIntervalSince(clip.date)))
    let time =
      age < 60
      ? "Только что"
      : age < 3600 ? "\(age/60) мин" : age < 86400 ? "\(age/3600) ч" : "\(age/86400) д"
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 11, weight: .medium),
      .foregroundColor: NSColor.secondaryLabelColor,
    ]
    (time as NSString).draw(
      at: NSPoint(
        x: bounds.width - (time as NSString).size(withAttributes: attrs).width - 10, y: 10),
      withAttributes: attrs)
    let area = NSRect(x: 12, y: 51, width: bounds.width - 24, height: bounds.height - 61)
    if let image = art {
      let scale = min(area.width / image.size.width, area.height / image.size.height)
      let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
      let r = NSRect(
        x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width,
        height: size.height)
      NSGraphicsContext.saveGraphicsState()
      NSBezierPath(roundedRect: r, xRadius: 10, yRadius: 10).addClip()
      image.draw(
        in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
      NSGraphicsContext.restoreGraphicsState()
    } else if let text = clip.text {
      (String(text.prefix(800)) as NSString).draw(
        with: NSRect(x: 12, y: 43, width: bounds.width - 24, height: bounds.height - 50),
        options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
        attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor])
    }
    if let rank {
      let s = "\(rank)" as NSString
      let a: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold),
        .foregroundColor: NSColor.white,
      ]
      let w = max(20, s.size(withAttributes: a).width + 10)
      let r = NSRect(x: bounds.width - w - 7, y: bounds.height - 25, width: w, height: 19)
      NSColor.systemBlue.setFill()
      NSBezierPath(roundedRect: r, xRadius: 9, yRadius: 9).fill()
      s.draw(
        at: NSPoint(x: r.midX - s.size(withAttributes: a).width / 2, y: r.minY + 2),
        withAttributes: a)
    }
  }
  override func mouseDown(with event: NSEvent) {
    guard let shelf else { return }
    window?.makeFirstResponder(shelf.canvas)
    if event.clickCount == 2 {
      shelf.select(clip.id, flags: [])
      shelf.performPaste()
      return
    }
    let plain = event.modifierFlags.intersection([.command, .shift]).isEmpty
    let delay = plain && shelf.selected.contains(clip.id)
    if !delay { shelf.select(clip.id, flags: event.modifierFlags) }
    let start = event.locationInWindow
    while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
      if next.type == .leftMouseUp {
        if delay { shelf.select(clip.id, flags: []) }
        return
      }
      if hypot(next.locationInWindow.x - start.x, next.locationInWindow.y - start.y) >= 4 {
        shelf.drag(from: self, event: next)
        return
      }
    }
  }
  override func accessibilityPerformPress() -> Bool {
    shelf?.select(clip.id, flags: [])
    return true
  }
  func draggingSession(
    _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
  ) -> NSDragOperation { .copy }
  func draggingSession(
    _ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation
  ) {
    shelf?.dragEnded(accepted: !operation.isEmpty)
  }
}

final class Shelf: NSObject, NSSearchFieldDelegate, NSWindowDelegate {
  let window = ShelfWindow(
    contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
    defer: false)
  let canvas = Flipped(), scroll = NSScrollView(), search = NSSearchField(), bar = NSView()
  private let notice = NSTextField(labelWithString: ""), pasteButton = NSButton()
  private var preview: NSPanel?, previewing = false
  private var cards = [Card](), visible = [Clip](), icons = [String: NSImage]()
  private(set) var selected = Set<UUID>()
  private var anchor: UUID?, cursor: UUID?, pendingEnter = false
  private let history: History, transfer: Transfer
  private var target: FocusTarget?
  var preferences: () -> Void = {}
  var permission: () -> Void = {}
  var mode: SendMode {
    SendMode(rawValue: Preferences.defaults.string(forKey: "mode") ?? "") ?? .sequence
  }
  init(_ history: History, _ transfer: Transfer) {
    self.history = history
    self.transfer = transfer
    super.init()
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = true
    window.level = .floating
    window.hidesOnDeactivate = false
    window.isReleasedWhenClosed = false
    window.becomesKeyOnlyIfNeeded = false
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    window.delegate = self
    let effect = NSVisualEffectView()
    effect.material = .hudWindow
    effect.state = .active
    effect.blendingMode = .behindWindow
    effect.wantsLayer = true
    effect.layer?.cornerRadius = 19
    effect.layer?.masksToBounds = true
    window.contentView = effect
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.scrollerStyle = .overlay
    scroll.documentView = canvas
    effect.addSubview(scroll)
    effect.addSubview(bar)
    bar.addSubview(search)
    bar.addSubview(notice)
    search.placeholderString = "Поиск"
    search.delegate = self
    search.sendsSearchStringImmediately = true
    search.setAccessibilityLabel("Поиск по истории")
    search.font = .systemFont(ofSize: 12)
    notice.font = .systemFont(ofSize: 10)
    notice.textColor = .secondaryLabelColor
    notice.lineBreakMode = .byTruncatingTail
    func button(
      _ symbol: String, _ title: String, _ action: Selector, _ x: CGFloat, _ width: CGFloat
    ) -> NSButton {
      let b = NSButton(
        image: NSImage(systemSymbolName: symbol, accessibilityDescription: title)!, target: self,
        action: action)
      b.isBordered = false
      b.toolTip = title
      b.setAccessibilityLabel(title)
      b.frame = NSRect(x: x, y: 7, width: width, height: 27)
      bar.addSubview(b)
      return b
    }
    _ = button("eye", "Быстрый просмотр (пробел)", #selector(showPreview), 8, 30)
    _ = button("trash", "Удалить выбранное", #selector(deleteSelected), 44, 30)
    pasteButton.title = "Вставить"
    pasteButton.bezelStyle = .rounded
    pasteButton.target = self
    pasteButton.action = #selector(performPaste)
    pasteButton.frame = NSRect(x: 111, y: 6, width: 82, height: 29)
    bar.addSubview(pasteButton)
    _ = button("ellipsis.circle", "Способ передачи и действия", #selector(menuAction(_:)), 194, 30)
    _ = button("gearshape", "Настройки", #selector(openSettings), 232, 30)
    window.handle = { [weak self] in self?.key($0) ?? false }
  }
  func show(target: FocusTarget?) {
    if window.isVisible {
      dismiss()
      return
    }
    self.target = target
    search.stringValue = ""
    notice.stringValue = ""
    pendingEnter = false
    let screen =
      NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen
      .main!
    let area = screen.frame
    let top = screen.visibleFrame.maxY
    window.setFrame(
      NSRect(
        x: area.maxX - 282, y: area.minY + 8, width: 274, height: max(220, top - area.minY - 16)),
      display: false)
    let h = window.frame.height
    scroll.frame = NSRect(x: 0, y: 86, width: 274, height: h - 86)
    bar.frame = NSRect(x: 0, y: 0, width: 274, height: 86)
    search.frame = NSRect(x: 12, y: 53, width: 250, height: 24)
    notice.frame = NSRect(x: 12, y: 34, width: 250, height: 14)
    selected = []
    anchor = nil
    cursor = nil
    rebuild()
    if let first = visible.first { select(first.id, flags: []) }
    scroll.contentView.scroll(to: .zero)
    scroll.reflectScrolledClipView(scroll.contentView)
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(canvas)
  }
  func dismiss() {
    preview?.orderOut(nil)
    previewing = false
    pendingEnter = false
    window.orderOut(nil)
  }
  func rebuild() {
    guard let content = window.contentView, content.bounds.width > 0 else { return }
    let q = search.stringValue
    visible = history.items.reversed().filter {
      q.isEmpty || ($0.text?.localizedCaseInsensitiveContains(q) ?? false)
    }
    selected.formIntersection(visible.map(\.id))
    cards.forEach { $0.removeFromSuperview() }
    cards.removeAll(keepingCapacity: true)
    var y: CGFloat = 16
    for clip in visible {
      if icons[clip.source] == nil,
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: clip.source)
      {
        icons[clip.source] = NSWorkspace.shared.icon(forFile: url.path)
      }
      let card = Card(
        clip, thumbnail: clip.kind == .image ? history.thumbnail(clip) : nil,
        icon: icons[clip.source], shelf: self)
      let height: CGFloat = clip.kind == .image ? 180 : 90
      card.frame = NSRect(x: 12, y: y, width: 250, height: height)
      canvas.addSubview(card)
      cards.append(card)
      y += height + 10
    }
    canvas.frame = NSRect(x: 0, y: 0, width: 274, height: max(scroll.contentSize.height, y + 4))
    update()
  }
  var ordered: [Clip] { history.items.filter { selected.contains($0.id) } }
  private func update() {
    let ranks = Dictionary(
      uniqueKeysWithValues: ordered.enumerated().map { ($0.element.id, $0.offset + 1) })
    for card in cards {
      card.rank = ranks[card.clip.id]
      card.setAccessibilitySelected(card.rank != nil)
    }
    pasteButton.isEnabled = !selected.isEmpty
    let text =
      visible.isEmpty
      ? (search.stringValue.isEmpty ? "История пуста" : "Совпадений нет")
      : selected.isEmpty
        ? "Выберите записи"
        : "Выбрано: \(selected.count) · \(mode == .sequence ? "по очереди" : "пакетом")"
    notice.stringValue = text
    notice.toolTip = text
  }
  func say(_ s: String) {
    notice.stringValue = s
    notice.toolTip = s
  }
  func select(_ id: UUID, flags: NSEvent.ModifierFlags) {
    if flags.contains(.shift), let anchor, let a = visible.firstIndex(where: { $0.id == anchor }),
      let b = visible.firstIndex(where: { $0.id == id })
    {
      let range = Set(visible[min(a, b)...max(a, b)].map(\.id))
      if flags.contains(.command) { selected.formUnion(range) } else { selected = range }
    } else if flags.contains(.command) {
      if !selected.insert(id).inserted { selected.remove(id) }
      anchor = id
    } else {
      selected = [id]
      anchor = id
    }
    cursor = id
    update()
  }
  func controlTextDidChange(_ obj: Notification) {
    rebuild()
    if let f = visible.first { select(f.id, flags: []) }
  }
  private func key(_ e: NSEvent) -> Bool {
    if e.keyCode == 53 && e.type == .keyDown {
      if previewing { closePreview() } else { dismiss() }
      return true
    }
    if e.type == .keyUp {
      if pendingEnter && [36, 76].contains(e.keyCode) {
        pendingEnter = false
        performPaste()
        return true
      }
      return false
    }
    if e.modifierFlags.contains(.command), e.keyCode == 3 {
      window.makeFirstResponder(search)
      return true
    }
    let editing = search.currentEditor() != nil && window.firstResponder === search.currentEditor()
    if editing {
      if e.modifierFlags.contains(.command), e.keyCode == 0 {
        search.currentEditor()?.selectAll(nil)
        return true
      }
      if [125, 36, 76].contains(e.keyCode) {
        window.makeFirstResponder(canvas)
        return true
      }
      return false
    }
    if e.modifierFlags.contains(.command), e.keyCode == 0 {
      selected = Set(visible.map(\.id))
      update()
      return true
    }
    switch e.keyCode {
    case 36, 76:
      pendingEnter = true
      return true
    case 49:
      showPreview()
      return true
    case 51, 117:
      deleteSelected()
      return true
    case 125, 126, 123, 124:
      guard !visible.isEmpty else { return true }
      let i = visible.firstIndex(where: { $0.id == cursor }) ?? 0
      let n = max(0, min(visible.count - 1, i + ([125, 124].contains(e.keyCode) ? 1 : -1)))
      select(visible[n].id, flags: e.modifierFlags)
      canvas.scrollToVisible(cards[n].frame)
      return true
    default: return false
    }
  }
  @objc func performPaste() {
    let entries = ordered
    guard !entries.isEmpty else { return }
    guard AXIsProcessTrusted() else {
      permission()
      return
    }
    guard let target else {
      say("Сначала откройте историю из нужного окна.")
      return
    }
    dismiss()
    transfer.start(entries, target: target, mode: mode)
  }
  @objc func deleteSelected() {
    guard !selected.isEmpty else { return }
    do { try history.remove(selected) } catch { say(error.localizedDescription) }
  }
  @objc func openSettings() {
    dismiss()
    preferences()
  }
  func closePreview() {
    preview?.orderOut(nil)
    previewing = false
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(canvas)
  }
  @objc func showPreview() {
    if previewing {
      closePreview()
      return
    }
    guard let clip = visible.first(where: { $0.id == cursor }) ?? ordered.first,
      let screen = window.screen
    else { return }
    let panel = ShelfWindow(
      contentRect: .zero, styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
      backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.level = .floating
    panel.title = clip.kind == .image ? "Изображение" : "Текст"
    let w = min(750, screen.visibleFrame.width - 315)
    let h = min(560, screen.visibleFrame.height - 40)
    panel.setFrame(
      NSRect(x: window.frame.minX - w - 9, y: window.frame.midY - h / 2, width: w, height: h),
      display: false)
    if clip.kind == .image {
      let v = NSImageView()
      v.image = NSImage(contentsOf: history.url(clip))
      v.imageScaling = .scaleProportionallyUpOrDown
      panel.contentView = v
    } else {
      let sv = NSScrollView()
      let v = NSTextView()
      v.string = clip.text ?? ""
      v.isEditable = false
      v.isVerticallyResizable = true
      v.autoresizingMask = [.width]
      sv.hasVerticalScroller = true
      sv.documentView = v
      panel.contentView = sv
      v.frame = sv.bounds
    }
    panel.handle = { [weak self] e in
      if e.type == .keyDown, [53, 49].contains(e.keyCode) {
        self?.closePreview()
        return true
      }
      return false
    }
    preview = panel
    previewing = true
    panel.delegate = self
    panel.makeKeyAndOrderFront(nil)
  }
  func windowWillClose(_ n: Notification) {
    if let w = n.object as? NSWindow, w === preview { previewing = false }
  }
  @objc private func menuAction(_ sender: NSButton) {
    let menu = NSMenu()
    for (title, raw) in [("Вставлять по очереди", "sequence"), ("Вставлять пакетом", "batch")] {
      let item = NSMenuItem(title: title, action: #selector(setMode(_:)), keyEquivalent: "")
      item.representedObject = raw
      item.target = self
      item.state = mode.rawValue == raw ? .on : .off
      menu.addItem(item)
    }
    menu.addItem(.separator())
    let c = menu.addItem(
      withTitle: "Скопировать выбранное", action: #selector(copyOnly), keyEquivalent: "")
    c.target = self
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
  }
  @objc private func setMode(_ sender: NSMenuItem) {
    Preferences.defaults.set(sender.representedObject, forKey: "mode")
    update()
  }
  @objc private func copyOnly() {
    do {
      try transfer.copy(ordered)
      dismiss()
    } catch { say(error.localizedDescription) }
  }
  func drag(from card: Card, event: NSEvent) {
    let clips = ordered
    guard !clips.isEmpty else { return }
    do {
      let objects = try transfer.representations(clips)
      let dragging = zip(objects, clips).enumerated().map { n, pair -> NSDraggingItem in
        let item = NSDraggingItem(pasteboardWriter: pair.0)
        let image =
          history.thumbnail(pair.1) ?? NSImage(
            systemSymbolName: "doc.text", accessibilityDescription: nil)!
        let p = card.convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(
          NSRect(x: p.x + CGFloat(min(n, 3)) * 3, y: p.y, width: 80, height: 54), contents: image)
        return item
      }
      let session = card.beginDraggingSession(with: dragging, event: event, source: card)
      session.draggingFormation = .pile
    } catch { say(error.localizedDescription) }
  }
  func dragEnded(accepted: Bool) { if accepted { dismiss() } }
}
