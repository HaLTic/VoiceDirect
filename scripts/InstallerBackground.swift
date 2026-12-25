import AppKit

// Finder uses points for icon positions. Draw both 1x and 2x representations.
let destination = URL(fileURLWithPath: CommandLine.arguments[1])
let width = 600, height = 332
func color(_ rgb: Int) -> NSColor {
  NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
          green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
}
func text(_ value: String, _ size: CGFloat, _ weight: NSFont.Weight, _ top: CGFloat, _ rgb: Int) {
  let font = NSFont.systemFont(ofSize: size, weight: weight)
  let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color(rgb)]
  let title = value as NSString
  let bounds = title.size(withAttributes: attributes)
  title.draw(at: NSPoint(x: round((600 - bounds.width) / 2), y: 332 - top - bounds.height),
             withAttributes: attributes)
}

for scale in [1, 2] {
  let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: width * scale, pixelsHigh: height * scale,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState()
  let context = NSGraphicsContext(bitmapImageRep: bitmap)!
  NSGraphicsContext.current = context
  context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
  NSGradient(starting: color(0xf6f9ff), ending: color(0xe5f8f6))!
    .draw(in: NSRect(x: 0, y: 0, width: 600, height: 332), angle: -32)
  text("Install VoiceDirect", 27, .bold, 31, 0x152344)
  text("Drag VoiceDirect to the Applications folder.", 15, .regular, 73, 0x405672)
  // The app and Applications folder are real Finder items placed on either side.
  let arrow = NSBezierPath()
  arrow.move(to: NSPoint(x: 261, y: 142))
  arrow.line(to: NSPoint(x: 339, y: 142))
  arrow.move(to: NSPoint(x: 321, y: 160))
  arrow.line(to: NSPoint(x: 339, y: 142))
  arrow.line(to: NSPoint(x: 321, y: 124))
  arrow.lineWidth = 5
  arrow.lineCapStyle = .round
  arrow.lineJoinStyle = .round
  color(0x147e86).setStroke()
  arrow.stroke()
  NSGraphicsContext.restoreGraphicsState()
  let name = scale == 1 ? "Installer.png" : "Installer@2x.png"
  try bitmap.representation(using: .png, properties: [:])!
    .write(to: destination.appendingPathComponent(name))
}
