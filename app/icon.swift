import AppKit

let dir = "VoiceDirect.iconset"
try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
for n in [16, 32, 128, 256, 512] {
  for k in 1...2 {
    let size = n * k
    let scale = CGFloat(size) / 1024
    let bmp = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bmp)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let c = context.cgContext
    c.scaleBy(x: scale, y: scale)
    let box = NSBezierPath(
      roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 188, yRadius: 188)
    c.saveGState()
    c.setShadow(
      offset: CGSize(width: 0, height: -13 * scale), blur: 22 * scale,
      color: NSColor.black.withAlphaComponent(0.25).cgColor)
    NSColor.black.setFill()
    box.fill()
    c.restoreGState()
    NSGradient(
      starting: NSColor(srgbRed: 0.17, green: 0.23, blue: 0.4, alpha: 1),
      ending: NSColor(srgbRed: 0.03, green: 0.05, blue: 0.13, alpha: 1))!.draw(in: box, angle: -65)
    NSColor.white.withAlphaComponent(0.16).setStroke()
    box.lineWidth = 4
    box.stroke()
    let wave = NSBezierPath()
    let heights: [CGFloat] = [128, 320, 528, 276, 412, 218, 92]
    for (i, h) in heights.enumerated() {
      let x = CGFloat(212 + i * 100)
      wave.appendRoundedRect(
        NSRect(x: x - 34, y: 512 - h / 2, width: 68, height: h), xRadius: 34, yRadius: 34)
    }
    NSGradient(
      starting: NSColor(srgbRed: 0.30, green: 0.68, blue: 1, alpha: 1),
      ending: NSColor(srgbRed: 0.33, green: 1, blue: 0.78, alpha: 1))!.draw(in: wave, angle: 35)
    NSGraphicsContext.restoreGraphicsState()
    try bmp.representation(using: .png, properties: [:])!.write(
      to: URL(fileURLWithPath: "\(dir)/icon_\(n)x\(n)\(k==1 ? "" : "@2x").png"))
  }
}
