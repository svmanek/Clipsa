import AppKit
import CryptoKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let width = 400
let height = 260
var input = [Data]()
for n in 1...8 {
  let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
    bitsPerPixel: 0)!
  let context = NSGraphicsContext(bitmapImageRep: rep)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = context
  NSColor(calibratedHue: CGFloat(n - 1) / 8, saturation: 0.8, brightness: 0.68, alpha: 1).setFill()
  NSBezierPath(rect: NSRect(x: 0, y: 0, width: width, height: height)).fill()
  let attributes: [NSAttributedString.Key: Any] = [
    .font: NSFont.monospacedDigitSystemFont(ofSize: 126, weight: .semibold),
    .foregroundColor: NSColor.white,
  ]
  let label = NSString(format: "%02d", n)
  let bounds = label.size(withAttributes: attributes)
  label.draw(
    at: NSPoint(x: (CGFloat(width) - bounds.width) / 2, y: (CGFloat(height) - bounds.height) / 2),
    withAttributes: attributes)
  NSGraphicsContext.restoreGraphicsState()
  let bytes = rep.representation(using: .png, properties: [:])!
  try bytes.write(to: folder.appendingPathComponent(String(format: "%02d.png", n)))
  input.append(bytes)
}
let board = NSPasteboard(name: .init(rawValue: "local.clipboard-test.\(UUID())"))
defer { board.releaseGlobally() }
for count in [3, 8] {
  let sample = Array(input.prefix(count))
  let items = sample.map { data in
    let item = NSPasteboardItem()
    precondition(item.setData(data, forType: .png))
    return item
  }
  board.clearContents()
  precondition(board.writeObjects(items))
  let result = board.pasteboardItems?.compactMap { $0.data(forType: .png) }
  precondition(result == sample)
  print("\(count)/\(count) ordered PNG items from the private pasteboard, byte-for-byte equal")
}
