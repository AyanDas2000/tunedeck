import AppKit
import SwiftUI

/// The same panel in a window of its own, for when Tunedeck is opened from the app drawer or Spotlight.
/// (macOS offers no way to open a menu bar panel from code.) It closes when you click elsewhere.
final class Floating: NSPanel, NSWindowDelegate {
  private let devices: Devices
  private var top = NSPoint.zero
  override var canBecomeKey: Bool { true }

  init(_ devices: Devices) {
    self.devices = devices
    super.init(contentRect: NSRect(x: 0, y: 0, width: 360, height: 500), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    (isReleasedWhenClosed, level, delegate) = (false, .popUpMenu, self)
    (backgroundColor, isOpaque, hasShadow) = (.clear, false, true)
    collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
  }
  func show() {
    guard !isVisible else { return makeKeyAndOrderFront(nil) }
    let host = NSHostingController(rootView: Panel(devices: devices).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)))
    host.sizingOptions = .preferredContentSize
    contentViewController = host
    let area = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
    let icon = NSApp.windows.first { $0.className == "NSStatusBarWindow" && area.minX...area.maxX ~= $0.frame.midX }?.frame.midX ?? area.maxX
    top = NSPoint(x: min(max(icon - 180, area.minX + 8), area.maxX - 368), y: area.maxY - 6)
    setFrameTopLeftPoint(top)
    makeKeyAndOrderFront(nil)
    DispatchQueue.main.async { self.makeFirstResponder(nil) } // no focus ring until Tab is pressed
  }
  func hide() {
    guard isVisible else { return }
    orderOut(nil)
    contentViewController = nil
    devices.panelClosed()
  }
  func windowDidResize(_ note: Notification) { setFrameTopLeftPoint(top) }
  func windowDidResignKey(_ note: Notification) { hide() }
  override func cancelOperation(_ sender: Any?) { hide() } // Escape
}
