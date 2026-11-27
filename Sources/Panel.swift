import AppKit

final class ShelfWindow: NSPanel {
  var handle: ((NSEvent) -> Bool)?
  var secondaryClick: (() -> Void)?
  private var secondaryClickStarted = false
  override var canBecomeKey: Bool { true }
  override func sendEvent(_ event: NSEvent) {
    if attachedSheet != nil {
      super.sendEvent(event)
      return
    }
    if let secondaryClick {
      if event.type == .rightMouseDown {
        secondaryClickStarted = true
        return
      }
      if event.type == .rightMouseUp {
        let inside = contentView?.frame.contains(event.locationInWindow) == true
        let shouldPaste = secondaryClickStarted && inside
        secondaryClickStarted = false
        if shouldPaste { secondaryClick() }
        return
      }
    }
    if event.type == .keyDown || event.type == .keyUp, handle?(event) == true { return }
    super.sendEvent(event)
  }
}
final class Flipped: NSView {
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }
}

/// Tints the live, blurred backdrop without intercepting card or footer clicks.
private final class ShelfTint: NSView {
  let footerHeight: CGFloat
  init(footerHeight: CGFloat) { self.footerHeight = footerHeight; super.init(frame: .zero) }
  required init?(coder: NSCoder) { fatalError() }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
  override func draw(_ dirtyRect: NSRect) {
    let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    let listTint = NSColor(white: dark ? 0.48 : 1, alpha: dark ? 0.12 : 0.32)
    let barTint = NSColor(white: dark ? 0 : 0.12, alpha: dark ? 0.32 : 0.16)
    let edge = min(footerHeight, bounds.height)
    barTint.setFill()
    NSRect(x: 0, y: 0, width: bounds.width, height: edge).fill()
    let blend = min(16, max(0, bounds.height - edge))
    NSGradient(starting: barTint, ending: listTint)?.draw(
      in: NSRect(x: 0, y: edge, width: bounds.width, height: blend), angle: 90)
    listTint.setFill()
    NSRect(x: 0, y: edge + blend, width: bounds.width, height: max(0, bounds.height - edge - blend)).fill()
  }
}

private extension Clip.Kind {
  var title: String { self == .text ? "Текст" : "Изображение" }
  var badgeTint: NSColor { self == .text ? .systemIndigo : .systemTeal }
}

final class Card: NSView, NSDraggingSource {
  private static let badgeSymbols: [Clip.Kind: NSImage] = {
    let style = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
      .applying(NSImage.SymbolConfiguration(paletteColors: [.labelColor]))
    return [.text: "textformat", .image: "photo"].compactMapValues {
      NSImage(systemSymbolName: $0, accessibilityDescription: nil)?.withSymbolConfiguration(style)
    }
  }()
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
    toolTip = clip.kind.title + " · Двойной щелчок вставляет эту карточку"
    setAccessibilityLabel(
      clip.kind == .text ? [clip.kind.title, clip.text].compactMap { $0 }.joined(separator: ". ")
        : clip.kind.title)
  }
  required init?(coder: NSCoder) { fatalError() }
  // The thumbnail dimensions are in source pixels. Keep a small crop at or below
  // its native display size even on Retina screens.
  private func imageSize(_ image: NSImage, in area: NSRect, scale: CGFloat) -> NSSize {
    let natural = image.size
    guard natural.width > 0, natural.height > 0 else { return .zero }
    let fit = min(1 / max(1, scale), area.width / natural.width, area.height / natural.height)
    return NSSize(width: natural.width * fit, height: natural.height * fit)
  }

  override func draw(_ dirtyRect: NSRect) {
    let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    let rect = bounds.insetBy(dx: 1, dy: 1)
    let path = NSBezierPath(roundedRect: rect, xRadius: 11, yRadius: 11)
    NSColor(white: dark ? 0.16 : 1, alpha: dark ? 0.78 : 0.70).setFill()
    path.fill()
    (rank == nil ? NSColor(white: dark ? 1 : 0, alpha: dark ? 0.18 : 0.09) : NSColor.systemBlue).setStroke()
    path.lineWidth = 2
    path.stroke()
    let badge = NSRect(x: 6, y: 4, width: 23, height: 18)
    clip.kind.badgeTint.withAlphaComponent(dark ? 0.27 : 0.15).setFill()
    NSBezierPath(roundedRect: badge, xRadius: 5, yRadius: 5).fill()
    if let symbol = Self.badgeSymbols[clip.kind] {
      let size = symbol.size
      let dest = NSRect(x: badge.midX - size.width / 2, y: badge.midY - size.height / 2,
                        width: size.width, height: size.height)
      symbol.draw(in: dest, from: .zero, operation: .sourceOver, fraction: 1,
                  respectFlipped: true, hints: nil)
    }
    let age = max(0, Int(Date().timeIntervalSince(clip.date)))
    let time =
      age < 60
      ? "Сейчас"
      : age < 3600 ? "\(age/60) мин" : age < 86400 ? "\(age/3600) ч" : "\(age/86400) д"
    var timeEnd = bounds.width - 7
    if let rank {
      let s = "\(rank)" as NSString
      let a: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold),
        .foregroundColor: NSColor.white,
      ]
      let w = max(20, s.size(withAttributes: a).width + 10)
      let r = NSRect(x: bounds.width - w - 5, y: 4, width: w, height: 19)
      timeEnd = r.minX - 3
      NSColor.systemBlue.setFill()
      NSBezierPath(roundedRect: r, xRadius: 9, yRadius: 9).fill()
      s.draw(
        at: NSPoint(x: r.midX - s.size(withAttributes: a).width / 2, y: r.minY + 2),
        withAttributes: a)
    }
    let timeStyle = NSMutableParagraphStyle()
    timeStyle.lineBreakMode = .byTruncatingTail
    let attrs: [NSAttributedString.Key: Any] = [
      .paragraphStyle: timeStyle,
      .font: NSFont.systemFont(ofSize: 10, weight: .medium),
      .foregroundColor: NSColor.secondaryLabelColor,
    ]
    var timeStart: CGFloat = 33
    if let icon, (time as NSString).size(withAttributes: attrs).width <= timeEnd - 50 {
      icon.draw(
        in: NSRect(x: 33, y: 6, width: 14, height: 14), from: .zero, operation: .sourceOver,
        fraction: 1, respectFlipped: true, hints: nil)
      timeStart = 50
    }
    (time as NSString).draw(
      in: NSRect(x: timeStart, y: 7, width: max(0, timeEnd - timeStart), height: 14),
      withAttributes: attrs)
    if let image = art {
      let area = NSRect(x: 8, y: 24, width: bounds.width - 16, height: bounds.height - 32)
      let size = imageSize(image, in: area, scale: window?.backingScaleFactor ?? 1)
      let r = NSRect(
        x: area.midX - size.width / 2, y: area.midY - size.height / 2,
        width: size.width, height: size.height)
      NSGraphicsContext.saveGraphicsState()
      NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3).addClip()
      image.draw(
        in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
      NSGraphicsContext.restoreGraphicsState()
    } else if let text = clip.text {
      (String(text.prefix(800)) as NSString).draw(
        with: NSRect(x: 8, y: 26, width: bounds.width - 16, height: bounds.height - 32),
        options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
        attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor])
    }
  }
  override func mouseDown(with event: NSEvent) {
    guard let shelf else { return }
    window?.makeFirstResponder(shelf.canvas)
    let flags = event.modifierFlags.intersection([.command, .shift])
    // On mouse-up a click toggles membership. A drag uses the selection at gesture start.
    let start = event.locationInWindow
    while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
      if next.type == .leftMouseUp {
        shelf.click(clip, count: event.clickCount, flags: flags)
        return
      }
      if hypot(next.locationInWindow.x - start.x, next.locationInWindow.y - start.y) >= 4 {
        shelf.drag(from: self, event: next, flags: flags)
        return
      }
    }
  }
  override func accessibilityPerformPress() -> Bool {
    shelf?.select(clip.id, flags: [], mouseClick: true)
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
  private var outsideClicks: Any?
  private var activationObserver: NSObjectProtocol?
  private var dragging = false
  private var trackingMenu = false
  private var pinButton: NSButton!, deselectButton: NSButton!
  private let footerHeight: CGFloat = 118
  private var pinned: Bool { Preferences.defaults.bool(forKey: "pinPanel") }
  private var cards = [Card](), visible = [Clip](), icons = [String: NSImage]()
  private(set) var selected = [UUID]()
  private var anchor: UUID?, cursor: UUID?, pendingEnter = false
  private var lastClicked: UUID?
  private let history: History, transfer: Transfer
  private var target: FocusTarget?
  var preferences: () -> Void = {}
  var permission: () -> Void = {}
  var recognitionSettings: () -> Void = {}
  private var recognitionTask: Task<Void, Never>?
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
    effect.material = .sidebar
    effect.state = .active
    effect.blendingMode = .behindWindow
    effect.wantsLayer = true
    effect.layer?.cornerRadius = 19
    effect.layer?.masksToBounds = true
    window.contentView = effect
    let tint = ShelfTint(footerHeight: footerHeight)
    tint.frame = effect.bounds
    tint.autoresizingMask = [.width, .height]
    effect.addSubview(tint)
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
      b.frame = NSRect(x: x, y: 39, width: width, height: 27)
      bar.addSubview(b)
      return b
    }
    _ = button("eye", "Быстрый просмотр (пробел)", #selector(showPreview), 8, 30)
    pinButton = button("pin", "Закрепить панель", #selector(togglePin), 76, 27)
    _ = button("trash", "Удалить выбранное", #selector(deleteSelected), 44, 30)
    pasteButton.title = "Вставить"
    pasteButton.bezelStyle = .rounded
    pasteButton.target = self
    pasteButton.action = #selector(performPaste)
    pasteButton.frame = NSRect(x: 111, y: 38, width: 82, height: 29)
    bar.addSubview(pasteButton)
    _ = button("ellipsis.circle", "Способ передачи и действия", #selector(menuAction(_:)), 194, 30)
    _ = button("gearshape", "Настройки", #selector(openSettings), 232, 30)
    let close = button("xmark.circle", "Закрыть панель (Esc)", #selector(dismiss), 238, 28)
    close.frame.origin.y = 83

    let divider = NSBox()
    divider.boxType = .separator
    divider.frame = NSRect(x: 12, y: 34, width: 250, height: 1)
    bar.addSubview(divider)
    func footerButton(_ symbol: String, _ title: String, _ action: Selector, x: CGFloat) -> NSButton {
      let b = button(symbol, title, action, x, 124)
      b.title = title
      b.font = .systemFont(ofSize: 11, weight: .medium)
      b.imagePosition = .imageLeading
      b.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
      b.frame.origin.y = 5
      return b
    }
    deselectButton = footerButton("square.dashed", "Снять выделение", #selector(deselectAll), x: 8)
    _ = footerButton("eraser", "Очистить всё…", #selector(clearAll), x: 142)
    pasteButton.toolTip = "Вставить выбранное (Return или правый клик в панели)"
    window.handle = { [weak self] in self?.key($0) ?? false }
    window.secondaryClick = { [weak self] in self?.performPaste() }
  }
  func show(target: FocusTarget?, on requestedScreen: NSScreen? = nil) {
    guard window.attachedSheet == nil else { return }
    if window.isVisible {
      dismiss()
      return
    }
    self.target = target
    lastClicked = nil
    search.stringValue = ""
    notice.stringValue = ""
    pendingEnter = false
    guard let screen = requestedScreen ?? NSScreen.screens.first(where: {
      NSMouseInRect(NSEvent.mouseLocation, $0.frame, false)
    }) ?? NSScreen.main else { return }
    let area = screen.frame
    let top = screen.visibleFrame.maxY
    window.setFrame(
      NSRect(
        x: area.maxX - 282, y: area.minY + 8, width: 274, height: max(220, top - area.minY - 16)),
      display: false)
    let h = window.frame.height
    scroll.frame = NSRect(x: 0, y: footerHeight, width: 274, height: h - footerHeight)
    bar.frame = NSRect(x: 0, y: 0, width: 274, height: footerHeight)
    search.frame = NSRect(x: 12, y: 85, width: 221, height: 24)
    notice.frame = NSRect(x: 12, y: 66, width: 250, height: 14)
    selected = []
    anchor = nil
    cursor = nil
    rebuild()
    if let first = visible.first { select(first.id, flags: []) }
    scroll.contentView.scroll(to: .zero)
    scroll.reflectScrolledClipView(scroll.contentView)
    updatePin()
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(canvas)
    outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [
      .leftMouseDown, .rightMouseDown, .otherMouseDown,
    ]) { [weak self] _ in
      self?.dismissIfUnpinned()
    }
    activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] note in
      guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
        app.processIdentifier != ProcessInfo.processInfo.processIdentifier
      else { return }
      self?.dismissIfUnpinned()
    }
  }

  private func dismissIfUnpinned() {
    if !pinned && !dragging && !trackingMenu && window.attachedSheet == nil { dismiss() }
  }

  private func updatePin() {
    let title = pinned ? "Открепить панель" : "Закрепить панель"
    pinButton.image = NSImage(
      systemSymbolName: pinned ? "pin.fill" : "pin", accessibilityDescription: title)
    pinButton.contentTintColor = pinned ? .controlAccentColor : nil
    pinButton.toolTip = title
    pinButton.setAccessibilityLabel(title)
  }

  @objc private func togglePin() {
    Preferences.defaults.set(!pinned, forKey: "pinPanel")
    updatePin()
  }

  @objc func dismiss() {
    if let outsideClicks {
      NSEvent.removeMonitor(outsideClicks)
      self.outsideClicks = nil
    }
    if let activationObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
      self.activationObserver = nil
    }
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
    let visibleIDs = Set(visible.map(\.id))
    selected.removeAll { !visibleIDs.contains($0) }
    cards.forEach { $0.removeFromSuperview() }
    cards.removeAll(keepingCapacity: true)
    let inset: CGFloat = 9
    let gap: CGFloat = 6
    let side = floor((scroll.contentSize.width - 2 * inset - gap) / 2)
    let verticalInset: CGFloat = 10
    for (index, clip) in visible.enumerated() {
      if icons[clip.source] == nil,
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: clip.source)
      {
        icons[clip.source] = NSWorkspace.shared.icon(forFile: url.path)
      }
      let card = Card(
        clip, thumbnail: clip.kind == .image ? history.thumbnail(clip) : nil,
        icon: icons[clip.source], shelf: self)
      card.frame = NSRect(
        x: inset + CGFloat(index % 2) * (side + gap),
        y: verticalInset + CGFloat(index / 2) * (side + gap),
        width: side, height: side)
      canvas.addSubview(card)
      cards.append(card)
    }
    let rows = (visible.count + 1) / 2
    let contentHeight = 2 * verticalInset + CGFloat(rows) * side + CGFloat(max(0, rows - 1)) * gap
    canvas.frame = NSRect(
      x: 0, y: 0, width: scroll.contentSize.width,
      height: max(scroll.contentSize.height, contentHeight))
    update()
  }
  var ordered: [Clip] {
    let byID = Dictionary(uniqueKeysWithValues: visible.map { ($0.id, $0) })
    return selected.compactMap { byID[$0] }
  }
  private func update() {
    let ranks = Dictionary(
      uniqueKeysWithValues: selected.enumerated().map { ($0.element, $0.offset + 1) })
    for card in cards {
      card.rank = ranks[card.clip.id]
      card.setAccessibilitySelected(card.rank != nil)
      card.setAccessibilityValue(card.rank.map { String($0) } ?? "")
    }
    deselectButton.isEnabled = !selected.isEmpty
    pasteButton.isEnabled = !selected.isEmpty
    let text =
      visible.isEmpty
      ? (history.items.isEmpty ? "История пуста" : "Совпадений нет")
      : selected.isEmpty
        ? "Выберите записи"
        : "Выбрано: \(selected.count) · \(mode.effective(for: ordered) == .sequence ? "по очереди" : "пакетом")"
    notice.stringValue = text
    notice.toolTip = text
  }
  func say(_ s: String) {
    notice.stringValue = s
    notice.toolTip = s
  }
  private func appendUnselected(_ ids: [UUID]) {
    let existing = Set(selected)
    selected.append(contentsOf: ids.filter { !existing.contains($0) })
  }
  func select(_ id: UUID, flags: NSEvent.ModifierFlags, mouseClick: Bool = false) {
    if flags.contains(.shift), let anchor, let a = visible.firstIndex(where: { $0.id == anchor }),
      let b = visible.firstIndex(where: { $0.id == id })
    {
      var range = visible[min(a, b)...max(a, b)].map(\.id)
      if a > b { range.reverse() }
      if flags.contains(.command) { appendUnselected(range) } else { selected = range }
    } else {
      if mouseClick || flags.contains(.command) {
        if let i = selected.firstIndex(of: id) {
          selected.remove(at: i)
        } else if mouseClick && flags.contains(.command) {
          selected = [id]
        } else {
          selected.append(id)
        }
      } else {
        selected = [id]
      }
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
    if e.keyCode == 43, e.modifierFlags.intersection([.command, .option, .control, .shift]) == .command {
      openSettings()
      return true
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
      appendUnselected(visible.map(\.id))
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
      let n: Int
      switch e.keyCode {
      case 125: n = i / 2 < (visible.count - 1) / 2 ? min(i + 2, visible.count - 1) : i
      case 126: n = i >= 2 ? i - 2 : i
      case 123: n = max(0, i - 1)
      default: n = min(visible.count - 1, i + 1)
      }
      select(visible[n].id, flags: e.modifierFlags)
      canvas.scrollToVisible(cards[n].frame)
      return true
    default: return false
    }
  }
  func click(_ clip: Clip, count: Int, flags: NSEvent.ModifierFlags) {
    if count == 2, flags.isEmpty, lastClicked == clip.id {
      lastClicked = nil
      select(clip.id, flags: [])
      performPaste()
    } else {
      lastClicked = flags.isEmpty ? clip.id : nil
      select(clip.id, flags: flags, mouseClick: true)
    }
  }
  @objc func performPaste() {
    let entries = ordered
    guard !entries.isEmpty else { return }
    guard AXIsProcessTrusted() else {
      say("Нужен доступ к вставке. Откройте «…» → «Разрешить вставку».")
      return
    }
    guard let target else {
      say("Сначала откройте историю из нужного окна.")
      return
    }
    let shelfHadFocus = NSRunningApplication.current.isActive
    dismiss()
    if shelfHadFocus && !target.app.isActive { target.app.activate(options: []) }
    transfer.start(entries, target: target, mode: mode)
  }
  @objc private func deselectAll() {
    selected.removeAll()
    anchor = nil
    pendingEnter = false
    if previewing { closePreview() }
    window.makeFirstResponder(canvas)
    update()
  }
  @objc private func clearAll() {
    if previewing { closePreview() }
    pendingEnter = false
    confirmHistoryClear(history, in: window, includingPasteboard: true) { [weak self] message in
      self?.say(message)
    }
  }
  @objc func deleteSelected() {
    guard !selected.isEmpty else { return }
    do { try history.remove(Set(selected)) } catch { say(error.localizedDescription) }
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
    let area = screen.visibleFrame
    let maxWidth = max(160, min(750, window.frame.minX - area.minX - 10))
    let maxHeight = max(100, min(560, area.height - 40))
    var contentSize = NSSize(width: maxWidth, height: maxHeight - 30)
    var image: NSImage?
    if clip.kind == .image, let loaded = NSImage(contentsOf: history.url(clip)),
      let rep = loaded.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0
    {
      loaded.size = NSSize(
        width: CGFloat(rep.pixelsWide) / screen.backingScaleFactor,
        height: CGFloat(rep.pixelsHigh) / screen.backingScaleFactor)
      let fit = min(1, maxWidth / loaded.size.width, contentSize.height / loaded.size.height)
      contentSize = NSSize(
        width: max(180, ceil(loaded.size.width * fit)),
        height: max(46, ceil(loaded.size.height * fit)))
      image = loaded
    }
    panel.setContentSize(contentSize)
    panel.setFrameOrigin(
      NSPoint(
        x: max(area.minX, window.frame.minX - panel.frame.width - 9),
        y: min(
          area.maxY - panel.frame.height, max(area.minY, window.frame.midY - panel.frame.height / 2)
        )))
    if clip.kind == .image {
      let v = NSImageView()
      v.image = image
      v.imageScaling = .scaleProportionallyDown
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
    menu.autoenablesItems = false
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
    c.isEnabled = !selected.isEmpty
    if !AXIsProcessTrusted() {
      menu.addItem(withTitle: "Разрешить вставку…", action: #selector(requestPasteAccess), keyEquivalent: "").target = self
    }
    menu.addItem(.separator())
    let canRead = recognitionTask == nil && selected.count == 1 && ordered.first?.kind == .image
    for (title, action) in [("Распознать текст", #selector(readOnMac)),
                            ("Распознать через OpenAI…", #selector(readInCloud))] {
      let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
      item.image = NSImage(systemSymbolName: action == #selector(readOnMac) ? "text.viewfinder" : "cloud",
                           accessibilityDescription: nil)
      item.target = self
      item.isEnabled = canRead
      item.toolTip = action == #selector(readOnMac) ? "Прочитать один снимок на Mac" : "Отправить один выбранный снимок в OpenAI"
    }
    if recognitionTask != nil {
      menu.addItem(withTitle: "Отменить распознавание", action: #selector(cancelRecognition), keyEquivalent: "").target = self
    }
    trackingMenu = true
    defer { trackingMenu = false }
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
  }
  @objc private func requestPasteAccess() { permission() }
  @objc private func readOnMac() { recognize(.local) }
  @objc private func readInCloud() { recognize(.openAI) }
  @objc private func cancelRecognition() { recognitionTask?.cancel() }
  func recognize(_ engine: Recognition) {
    guard recognitionTask == nil, selected.count == 1, let clip = ordered.first, clip.kind == .image else { return }
    let source = history.url(clip)
    say(engine == .local ? "Распознаю текст на Mac…" : "Распознаю текст через OpenAI…")
    recognitionTask = Task { @MainActor [weak self] in
      guard let self else { return }
      defer { self.recognitionTask = nil }
      do {
        let text = try await engine.text(at: source)
        try Task.checkCancellation()
        let focusResult = self.window.isVisible && self.selected == [clip.id]
        guard let result = try self.history.addRecognition(text, from: clip.id) else {
          self.say("Исходная карточка удалена.")
          return
        }
        if focusResult, self.visible.contains(where: { $0.id == result.id }) {
          self.select(result.id, flags: [])
          if let card = self.cards.first(where: { $0.clip.id == result.id }) {
            self.canvas.scrollToVisible(card.frame)
          }
        }
        self.say("Текст добавлен в историю.")
      } catch {
        if Task.isCancelled { self.say("Распознавание отменено.") }
        else if case RecognitionError.missingKey = error, self.window.isVisible {
          self.dismiss()
          self.recognitionSettings()
        } else { self.say(error.localizedDescription) }
      }
    }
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
  func clipsForDrag(_ id: UUID, flags: NSEvent.ModifierFlags) -> [Clip] {
    if flags.contains(.shift) {
      select(id, flags: flags, mouseClick: true)
    } else if !selected.contains(id) {
      select(id, flags: [])
    }
    return ordered
  }
  func drag(from card: Card, event: NSEvent, flags: NSEvent.ModifierFlags) {
    let clips = clipsForDrag(card.clip.id, flags: flags)
    guard !clips.isEmpty else { return }
    do {
      let objects = try transfer.representations(clips)
      let draggingItems = zip(objects, clips).enumerated().map { n, pair -> NSDraggingItem in
        let item = NSDraggingItem(pasteboardWriter: pair.0)
        let image =
          history.thumbnail(pair.1) ?? NSImage(
            systemSymbolName: "doc.text", accessibilityDescription: nil)!
        let p = card.convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(
          NSRect(x: p.x + CGFloat(min(n, 3)) * 3, y: p.y, width: 80, height: 54), contents: image)
        return item
      }
      dragging = true
      let session = card.beginDraggingSession(with: draggingItems, event: event, source: card)
      session.draggingFormation = .pile
    } catch { say(error.localizedDescription) }
  }
  func dragEnded(accepted: Bool) {
    dragging = false
    if accepted { dismiss() }
  }
}
