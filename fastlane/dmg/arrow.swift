import AppKit

let size = NSSize(width: 540, height: 300)
let center = NSPoint(x: 270, y: 170)
let config = NSImage.SymbolConfiguration(pointSize: 44, weight: .medium)
  .applying(.init(paletteColors: [NSColor(white: 0.6, alpha: 1)]))
let arrow = NSImage(systemSymbolName: "arrow.right", accessibilityDescription: nil)!
  .withSymbolConfiguration(config)!
let image = NSImage(size: size)

for scale in 1...2 {
  let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  rep.size = size
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  arrow.draw(at: NSPoint(x: center.x - arrow.size.width / 2, y: center.y - arrow.size.height / 2),
             from: .zero, operation: .sourceOver, fraction: 1)
  image.addRepresentation(rep)
}

try image.tiffRepresentation!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
