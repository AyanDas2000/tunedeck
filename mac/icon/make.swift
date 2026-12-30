// swift mac/icon/make.swift OUT.iconset   draws the app icon at the sizes macOS needs.
// A volume dial: lit arc around a soft knob. Three big shapes, so it still reads at menu size.
import AppKit
func rgb(_ v: Int, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat(v >> 16) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a) }
let mid = NSPoint(x: 512, y: 500)
func circle(_ r: CGFloat, _ c: NSPoint = mid) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)) }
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
func at(_ degrees: Double, _ r: CGFloat) -> NSPoint { NSPoint(x: mid.x + r * cos(degrees * .pi / 180), y: mid.y + r * sin(degrees * .pi / 180)) }
func shadow(_ c: NSColor, _ blur: CGFloat, _ dy: CGFloat, _ scale: CGFloat) {
  let s = NSShadow(); s.shadowColor = c; s.shadowBlurRadius = blur * scale; s.shadowOffset = NSSize(width: 0, height: dy * scale); s.set()
}
func draw(_ px: Int) -> Data {
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  let g = NSGraphicsContext(bitmapImageRep: rep)!
  NSGraphicsContext.current = g
  let scale = CGFloat(px) / 1024
  let t = NSAffineTransform(); t.scale(by: scale); t.concat()
  let body = tile()
  NSGradient(colors: [rgb(0x17685F), rgb(0x0C3F3B), rgb(0x061F1E)], atLocations: [0, 0.5, 1], colorSpace: .sRGB)!.draw(in: body, angle: -90)
  body.addClip()
  NSGradient(starting: rgb(0x7FF5E0, 0.26), ending: rgb(0x7FF5E0, 0))!.draw(fromCenter: NSPoint(x: 512, y: 880), radius: 0, toCenter: NSPoint(x: 512, y: 880), radius: 620, options: [])
  // Track, then the lit part from lower left, clockwise.
  let from = 225.0, to = -45.0, lit = 22.0, r: CGFloat = 296, w: CGFloat = 62
  let track = NSBezierPath(); track.appendArc(withCenter: mid, radius: r, startAngle: from, endAngle: to, clockwise: true)
  track.lineWidth = w; track.lineCapStyle = .round; rgb(0x021413, 0.55).setStroke(); track.stroke()
  g.saveGraphicsState()
  shadow(rgb(0x4CF0D6, 0.55), 46, 0, scale)
  g.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
  let steps = 150
  for i in 0..<steps {
    let a = from + (lit - from) * Double(i) / Double(steps), b = from + (lit - from) * Double(i + 1) / Double(steps), x = CGFloat(i) / CGFloat(steps - 1)
    let part = NSBezierPath(); part.appendArc(withCenter: mid, radius: r, startAngle: a, endAngle: b - 0.4, clockwise: true)
    part.lineWidth = w; part.lineCapStyle = i == 0 || i == steps - 1 ? .round : .butt
    rgb(0x1FA596).blended(withFraction: x, of: rgb(0xB4FFEF))!.setStroke(); part.stroke()
  }
  g.cgContext.endTransparencyLayer()
  g.restoreGraphicsState()
  // Knob: raised disc, lit rim, slightly hollow face.
  g.saveGraphicsState(); shadow(rgb(0x000000, 0.6), 60, -30, scale); rgb(0x12312F).setFill(); circle(212).fill(); g.restoreGraphicsState()
  NSGradient(starting: rgb(0xF6FFFD), ending: rgb(0x9CC9C3))!.draw(in: circle(212), angle: -90)
  NSGradient(starting: rgb(0xD3EAE6), ending: rgb(0xFBFFFE))!.draw(in: circle(194), angle: -90)
  // Pointer, aimed at the end of the lit arc.
  let hand = NSBezierPath(); hand.move(to: at(lit, 92)); hand.line(to: at(lit, 150))
  hand.lineWidth = 44; hand.lineCapStyle = .round; rgb(0x0B5C54).setStroke(); hand.stroke()
  g.flushGraphics()
  return rep.representation(using: .png, properties: [:])!
}
let out = CommandLine.arguments[1]
try! FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
// Nothing below 64 pixels: macOS puts a grey tile behind hand-made small ones, but shrinks a larger one cleanly.
for (name, px) in [("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
  try! draw(px).write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
