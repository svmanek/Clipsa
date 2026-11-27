import AppKit

let dir = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
  for factor in 1...2 {
    let n = size * factor
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let c = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = c
    c.cgContext.scaleBy(x: CGFloat(n) / 256, y: CGFloat(n) / 256)
    let outline = NSBezierPath(
      roundedRect: NSRect(x: 11, y: 11, width: 234, height: 234), xRadius: 54, yRadius: 54)
    NSGradient(
      starting: NSColor(srgbRed: 0.18, green: 0.47, blue: 0.63, alpha: 1),
      ending: NSColor(srgbRed: 0.09, green: 0.18, blue: 0.32, alpha: 1))!.draw(
        in: outline, angle: -60)
    for (x, y, alpha) in [(45, 50, 0.35), (59, 66, 0.65), (73, 82, 1.0)] {
      NSColor(white: 1, alpha: alpha).setFill()
      NSBezierPath(
        roundedRect: NSRect(x: x, y: y, width: 133, height: 115), xRadius: 15, yRadius: 15
      ).fill()
    }
    NSColor(srgbRed: 0.19, green: 0.51, blue: 0.65, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 92, y: 110, width: 95, height: 65), xRadius: 8, yRadius: 8)
      .fill()
    NSGraphicsContext.restoreGraphicsState()
    let name = "icon_\(size)x\(size)" + (factor == 2 ? "@2x" : "") + ".png"
    try rep.representation(using: .png, properties: [:])!.write(
      to: dir.appendingPathComponent(name))
  }
}
