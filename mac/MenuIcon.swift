import AppKit
import SwiftUI

/// The app icon's wave and dot, small, as a template so the menu bar tints it. mac/icon/make.swift draws the same shape.
enum MenuIcon {
  static let image: NSImage = {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
      let wave = NSBezierPath(), y = 8.5
      for i in 0...120 {
        let u = Double(i) / 120, v = min(1, u / 0.92)
        let point = NSPoint(x: 1.8 + u * 10.4, y: y + 6.2 * (0.5 + 0.5 * cos(.pi * v)) * sin(v * 3 * .pi))
        i == 0 ? wave.move(to: point) : wave.line(to: point)
      }
      (wave.lineWidth, wave.lineCapStyle, wave.lineJoinStyle) = (2.1, .round, .round)
      NSColor.black.set()
      wave.stroke()
      NSBezierPath(ovalIn: NSRect(x: 14.7 - 2.3, y: y - 2.3, width: 4.6, height: 4.6)).fill()
      return true
    }
    image.isTemplate = true
    return image
  }()
}
