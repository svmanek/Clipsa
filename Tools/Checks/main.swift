import AppKit

let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: root) }
let board = NSPasteboard(name: .init(rawValue: "ClipShelf-QA-" + UUID().uuidString))
defer { board.releaseGlobally() }
let history = try History(root: root, board: board)
let image = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
func offer(_ items: [NSPasteboardItem]) {
  board.clearContents()
  precondition(board.writeObjects(items))
  history.poll()
}
func textItem(_ s: String) -> NSPasteboardItem {
  let item = NSPasteboardItem()
  item.setString(s, forType: .string)
  return item
}
let items = (1...8).map { _ in
  let i = NSPasteboardItem()
  i.setData(image, forType: .png)
  return i
}
offer(items)
precondition(history.items.count == 8)
for (i, entry) in history.items.enumerated() {
  let d = try Data(contentsOf: history.url(entry))
  precondition(d == image && history.thumbnail(entry) != nil && entry.id == history.items[i].id)
}
offer([textItem("Тест Test")])
let ids = history.items.map(\.id)
for type in History.blocked {
  let i = textItem("Synthetic secret")
  i.setString("1", forType: .init(type))
  offer([textItem("mixed"), i])
  precondition(history.items.map(\.id) == ids)
}
let excluded = "org.clipshelf.fake-vault"
UserDefaults.standard.setVolatileDomain(
  ["excluded": excluded], forName: UserDefaults.argumentDomain)
let i = textItem("Synthetic secret")
i.setString(excluded, forType: History.source)
offer([i])
precondition(history.items.map(\.id) == ids)
let next = try History(root: root, board: board)
precondition(next.items.map(\.id) == ids)
let tr = try Transfer(history: next)
let repr = try tr.representations(next.items)
let urls = repr.compactMap { $0.string(forType: .fileURL) }.compactMap(URL.init(string:))
precondition(urls.map(\.lastPathComponent) == (1...8).map { String(format: "%02d.png", $0) })
try next.remove(Set(ids))
let remaining = try History(root: root, board: board)
precondition(remaining.items.isEmpty)
for u in urls {
  let d = try Data(contentsOf: u)
  precondition(d == image)
}
print(
  "OK: ordered captures, thumbnails, persistence, all protected types, source exclusion, mixed protected batch, delete/clear, exported image lifetime and bytes."
)
