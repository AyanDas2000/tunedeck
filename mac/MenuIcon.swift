import AppKit
import SwiftUI

/// The app icon's dial, small, as a template so the menu bar tints it.
enum MenuIcon {
  static let image = draw(0.68)
  private static func draw(_ level: Double) -> NSImage {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
      let mid = NSPoint(x: 9, y: 8.2), end = 225 - 270 * level
      func arc(_ a: Double, _ b: Double, _ alpha: CGFloat) {
        let p = NSBezierPath()
        p.appendArc(withCenter: mid, radius: 7.2, startAngle: a, endAngle: b, clockwise: true)
        (p.lineWidth, p.lineCapStyle) = (1.9, .round)
        NSColor.black.withAlphaComponent(alpha).setStroke()
        p.stroke()
      }
      arc(225, -45, 0.28)
      arc(225, end, 1)
      NSColor.black.setFill()
      NSBezierPath(ovalIn: NSRect(x: mid.x - 4.1, y: mid.y - 4.1, width: 8.2, height: 8.2)).fill()
      let r = end * .pi / 180, hand = NSBezierPath()
      hand.move(to: NSPoint(x: mid.x + 1 * cos(r), y: mid.y + 1 * sin(r)))
      hand.line(to: NSPoint(x: mid.x + 2.9 * cos(r), y: mid.y + 2.9 * sin(r)))
      (hand.lineWidth, hand.lineCapStyle) = (1.5, .round)
      NSGraphicsContext.current?.compositingOperation = .destinationOut
      hand.stroke()
      return true
    }
    image.isTemplate = true
    return image
  }
}
