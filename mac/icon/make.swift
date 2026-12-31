// swift mac/icon/make.swift OUT.iconset   draws the app icon at the sizes macOS needs.
// A loud wave that settles into a flat line and a dot: noise into quiet. Few, thick shapes, so it still reads small.
import AppKit
func rgb(_ v: Int, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat(v >> 16) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a) }
/// Rounded tile with the smooth corners macOS uses.
func tile() -> NSBezierPath {
  let p = NSBezierPath(), n = 5.0, r = 412.0
  for i in 0...720 {
    let t = Double(i) / 720 * 2 * .pi, c = cos(t), s = sin(t)
    let q = NSPoint(x: 512 + r * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n), y: 512 + r * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n))
    i == 0 ? p.move(to: q) : p.line(to: q)
  }
  p.close()
  return p
}
/// The wave: one and a half turns that die away smoothly. mac/MenuIcon.swift draws the same shape.
func wave(from x0: Double, to x1: Double, y: Double, height: Double) -> NSBezierPath {
  let p = NSBezierPath(), settled = 0.92
  for i in 0...300 {
    let u = Double(i) / 300, v = min(1, u / settled)
    let q = NSPoint(x: x0 + u * (x1 - x0), y: y + height * (0.5 + 0.5 * cos(.pi * v)) * sin(v * 3 * .pi))
    i == 0 ? p.move(to: q) : p.line(to: q)
  }
  (p.lineCapStyle, p.lineJoinStyle) = (.round, .round)
  return p
}
func draw(_ px: Int) -> Data {
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  let g = NSGraphicsContext(bitmapImageRep: rep)!
  NSGraphicsContext.current = g
  let scale = CGFloat(px) / 1024
  let t = NSAffineTransform(); t.scale(by: scale); t.concat()
  let body = tile()
  NSGradient(starting: rgb(0xD3F8EA), ending: rgb(0x6FD8C0))!.draw(in: body, angle: -90)
  let y = 488.0, line = wave(from: 214, to: 720, y: y, height: 250) // a little low: the first peak is the tallest
  line.lineWidth = 82; rgb(0x12302F).setStroke(); line.stroke()
  rgb(0xFF6A4D).setFill(); NSBezierPath(ovalIn: NSRect(x: 774 - 84, y: y - 84, width: 168, height: 168)).fill()
  // A soft light edge at the top.
  body.addClip()
  g.cgContext.addPath(body.cgPath); g.cgContext.setLineWidth(8); g.cgContext.replacePathWithStrokedPath(); g.cgContext.clip()
  NSGradient(starting: rgb(0xFFFFFF, 0.55), ending: rgb(0xFFFFFF, 0))!.draw(from: NSPoint(x: 0, y: 924), to: NSPoint(x: 0, y: 620), options: [])
  g.flushGraphics()
  return rep.representation(using: .png, properties: [:])!
}
let out = CommandLine.arguments[1]
try! FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
// Nothing below 64 pixels: macOS puts a grey tile behind hand-made small ones, but shrinks a larger one cleanly.
for (name, px) in [("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
  try! draw(px).write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
