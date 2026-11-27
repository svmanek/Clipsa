import AppKit
import ImageIO
import UniformTypeIdentifiers

let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: root) }
let board = NSPasteboard(name: .init(rawValue: "Clipsa-QA-" + UUID().uuidString))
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
let export = try Data(contentsOf: urls[0])
try Data("receiver-edited".utf8).write(to: urls[0])
let original = try Data(contentsOf: next.url(next.items[0]))
precondition(original == image)
try export.write(to: urls[0])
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

let custom = "local.clipshelf.test.confidential"
UserDefaults.standard.setVolatileDomain(
  ["ignoredTypes": custom, "limit": 8], forName: UserDefaults.argumentDomain)
let privateItem = textItem("synthetic")
privateItem.setString("1", forType: .init(custom))
offer([privateItem])
precondition(history.items.map(\.id) == ids)
offer((1...12).map { textItem("limit-\($0)") })
precondition(history.items.compactMap(\.text) == (5...12).map { "limit-\($0)" })
let tiff = NSPasteboardItem()
let bitmap = NSBitmapImageRep(data: image)!
tiff.setData(bitmap.tiffRepresentation!, forType: .tiff)
offer([tiff])
let converted = try Data(contentsOf: history.url(history.items.last!))
let decoded = NSBitmapImageRep(data: converted)!
precondition(decoded.pixelsWide == bitmap.pixelsWide && decoded.pixelsHigh == bitmap.pixelsHigh)
print("OK: configurable exclusions, history limit, TIFF import dimensions.")

let small = NSBitmapImageRep(
  bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 10,
  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
  isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let crop = NSPasteboardItem()
crop.setData(small.representation(using: .png, properties: [:])!, forType: .png)
offer([crop])
precondition(history.thumbnail(history.items.last!)?.size == NSSize(width: 32, height: 10))
print("OK: tiny thumbnails keep their original pixel dimensions.")

// A copy made before confirmation must not reappear on the next polling tick.
board.clearContents()
precondition(board.writeObjects([textItem("pending")]))
try history.clear(includingPasteboard: false)
history.poll()
precondition(history.items.isEmpty && board.string(forType: .string) == "pending")
offer([textItem("after clearing")])
precondition(history.items.map(\.text) == ["after clearing"])
try history.clear(includingPasteboard: true)
history.poll()
precondition(history.items.isEmpty && (board.pasteboardItems ?? []).isEmpty)
let reloadedAfterClear = try History(root: root, board: board)
precondition(reloadedAfterClear.items.isEmpty)
print("OK: clearing all history with or without clearing the pasteboard, including pending changes.")

// Finder also supplies a thumbnail and a display name when copying a file or folder.
let finder = root.appendingPathComponent("finder-fixtures", isDirectory: true)
try FileManager.default.createDirectory(at: finder, withIntermediateDirectories: true)
let icon = small.tiffRepresentation!
func finderItem(_ url: URL) -> NSPasteboardItem {
  let item = textItem(url.lastPathComponent)
  item.setString("com.apple.finder", forType: History.source)
  item.setString(url.absoluteString, forType: .fileURL)
  item.setData(icon, forType: .tiff)
  return item
}
let folder = finder.appendingPathComponent("Folder.png", isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let pdf = finder.appendingPathComponent("report.pdf")
let zip = finder.appendingPathComponent("archive.zip")
let broken = finder.appendingPathComponent("broken.jpg")
for file in [pdf, zip, broken] { try Data("test".utf8).write(to: file) }
let unsupported = [folder, pdf, zip, broken, finder.appendingPathComponent("missing.png")]
offer(unsupported.map(finderItem))
precondition(history.items.isEmpty)
let pngFile = finder.appendingPathComponent("Photo with spaces.png")
try image.write(to: pngFile)
let jpeg = finder.appendingPathComponent("Rotated photo.jpg")
let jpegWriter = CGImageDestinationCreateWithURL(jpeg as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(jpegWriter, bitmap.cgImage!, [kCGImagePropertyOrientation: 6] as CFDictionary)
precondition(CGImageDestinationFinalize(jpegWriter))
offer([finderItem(pdf), finderItem(pngFile), finderItem(folder), finderItem(jpeg), textItem("plain text")])
precondition(history.items.map(\.kind) == [.image, .image, .text])
let pngCopy = try Data(contentsOf: history.url(history.items[0]))
precondition(pngCopy == image && history.items[2].text == "plain text")
let decodedJPEG = try Data(contentsOf: history.url(history.items[1]))
let rotated = NSBitmapImageRep(data: decodedJPEG)!
precondition(rotated.pixelsWide == bitmap.pixelsHigh && rotated.pixelsHigh == bitmap.pixelsWide)
let concealedFile = finderItem(pngFile)
concealedFile.setString("1", forType: .init("org.nspasteboard.ConcealedType"))
offer([finderItem(jpeg), concealedFile])
precondition(history.items.count == 3)
print("OK: Finder files/folders skip icon and name, original image bytes, JPEG orientation and mixed copy order.")

let textClip = Clip(id: UUID(), date: Date(), source: "", kind: .text, text: "mix")
let imageClip = Clip(id: UUID(), date: Date(), source: "", kind: .image, text: nil)
for mixed in [[textClip, imageClip], [imageClip, textClip], [imageClip, textClip, imageClip]] {
  precondition(SendMode.batch.effective(for: mixed) == .sequence)
}
precondition(SendMode.batch.effective(for: [imageClip, imageClip]) == .batch)
precondition(SendMode.sequence.effective(for: [imageClip, imageClip]) == .sequence)
print("OK: mixed selections use ordered single-item pastes and homogeneous batches keep their mode.")
