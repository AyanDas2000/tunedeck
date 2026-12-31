import CoreAudio
import IOBluetooth
import SwiftUI

@main
struct TunedeckApp: App {
  @NSApplicationDelegateAdaptor(Delegate.self) var delegate
  var body: some Scene {
    MenuBarExtra {
      Panel(devices: delegate.devices)
    } label: {
      Image(nsImage: MenuIcon.image).accessibilityLabel("Tunedeck")
    }
    .menuBarExtraStyle(.window)
  }
}

/// Add --pretend-unknown (names forgotten) or --pretend-plain (control services forgotten too) to test new models.
/// Developer checks, run as `open -n Tunedeck.app --args ...`:
///   --report FILE                       read every supported device, write what it found, quit
///   --report FILE --steps "Tribit/preset/4 realme/tone/1,0,-1"
///                                       also make these changes in order and check each one
///   --early "Tribit/preset/1003"        with --report: also make this change before the device is ready
///   --wide-log FILE                     note when the widening starts and stops
///   --volume-log FILE                   note volume changes as devices come and go
///   --reconnect NAME                    with --volume-log: drop a device, reconnect it, check its volume
///   --time-open FILE                    open the panel three times, note how long each took, quit
///   --switch-check FILE                 try every output and microphone, then put the first choice back
///   --reopen-check FILE                 open the panel as the app drawer does and note the windows
///   --theme-check FILE                  try both automatic themes on this Mac and note the colours
///   --theme-image FILE                  with --snapshot, colour the panel from this picture
///   --live-check FILE                   note what the live view shows for six seconds
///   --snapshot FOLDER                   save pictures of the panel, light and dark, with live data
///                                       (add --scrolled to see it scrolled down)
final class Delegate: NSObject, NSApplicationDelegate {
  let devices = Devices()
  private lazy var floating = Floating(devices)
  private lazy var welcome = WelcomeWindow(devices) { [weak self] in self?.floating.show() }
  private var lines: [String] = []

  private func argument(_ name: String) -> String? {
    let args = CommandLine.arguments
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
  }
  /// Opening the app again, from the app drawer or Spotlight, opens the panel.
  func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
    WelcomeWindow.seen ? floating.show() : welcome.show()
    return false
  }
  private func after(_ seconds: Double, _ work: @escaping () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
  }

  func applicationDidFinishLaunching(_ note: Notification) {
    if let path = argument("--wide-log") {
      Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in (self.devices.mixer.meters() + [self.devices.effects.meter()].compactMap { $0 }).forEach { self.devices.effects.log($0) } }
      devices.mixer.log = { self.devices.effects.log("app " + $0) }
      devices.effects.log = { s in
        self.lines.append(s)
        try? (self.lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
      }
    }
    // Copies started for checks leave the volume to the real one.
    if argument("--report") == nil, argument("--snapshot") == nil, argument("--switch-check") == nil, argument("--live-check") == nil, argument("--login-check") == nil, argument("--theme-check") == nil {
      if let path = argument("--volume-log") {
        let start = Date()
        devices.volumes.log = { s in
          self.lines.append(String(format: "%5.2f ", Date().timeIntervalSince(start)) + s)
          try? (self.lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
      }
      devices.log = { self.devices.volumes.log($0) }
      devices.volumes.begin()
      DispatchQueue.main.async {
        self.devices.begin()
        if !WelcomeWindow.seen || CommandLine.arguments.contains("--welcome") { self.welcome.show() }
      }
      _ = devices.mixer // starts applying saved app volumes
      if let name = argument("--reconnect") { reconnect(name) }
    }
    if let path = argument("--reopen-check") {
      func note(_ what: String) {
        lines.append(what + ": " + NSApp.windows.map { "\(type(of: $0)) \(Int($0.frame.width))x\(Int($0.frame.height)) \($0.isVisible ? "shown" : "hidden") content \($0.contentView.map { "\(type(of: $0))" } ?? "-")" }.joined(separator: "; "))
        try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
      }
      after(3) { note("before"); _ = self.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false) }
      after(5) { note("after"); NSApp.terminate(nil) }
    }
    if let path = argument("--theme-check") {
      let look = devices.look
      look.log = { self.lines.append($0) }
      look.visible = true
      look.choose(.wallpaper, save: false)
      after(12) { look.choose(.music, save: false) }
      after(30) {
        self.lines.append("note: \(look.note ?? "none")")
        try? self.lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
      }
    }
    if let path = argument("--login-check") { // switches Open at login on and off again; --keep leaves it on
      devices.access.openAtLogin(true)
      lines.append("on: \(devices.access.login.rawValue) \(devices.access.loginProblem ?? "")") // 1 is on, 2 waits for a yes in System Settings
      if !CommandLine.arguments.contains("--keep") {
        devices.access.openAtLogin(false)
        lines.append("off: \(devices.access.login.rawValue)")
      }
      try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
      NSApp.terminate(nil)
    }
    if let path = argument("--live-check") { liveCheck(path) }
    if let path = argument("--switch-check") { switchCheck(path) }
    if let path = argument("--time-open") { timeOpen(path) }
    if let path = argument("--report") { report(to: path, steps: (argument("--steps") ?? "").split(separator: " ").map(String.init)) }
    if let folder = argument("--snapshot") { snapshot(to: folder) }
  }

  /// Drops one device, changes the remembered level by a little so the result cannot be luck, reconnects,
  /// and puts the original level back.
  private func reconnect(_ name: String) {
    let log = devices.volumes.log
    guard let link = IOBluetoothDevice.pairedDevices()?.compactMap({ $0 as? IOBluetoothDevice }).first(where: { $0.name == name }),
          let id = HAL.output(named: name), let before = HAL.volume(id) else { return log("FAIL \(name) not connected") }
    let uid = HAL.text(id, kAudioDevicePropertyDeviceUID)
    let want = before > 0.3 ? before - 0.15 : before + 0.05
    after(2) {
      func tabs() -> String { "tabs: " + (["Mac"] + self.devices.links.map(\.shortName)).joined(separator: ", ") }
      log(tabs())
      log("closing: \(link.closeConnection())")
      self.after(4) {
        log("\(tabs()), Bluetooth still connected: \(link.isConnected())")
        log("gone: \(HAL.output(named: name) == nil)")
        self.devices.volumes.remember(uid, want)
        log("opening: \(link.openConnection())")
        self.after(10) {
          log(tabs())
          let got = HAL.output(named: name).flatMap { HAL.volume($0) }
          log("\(got.map { abs($0 - want) < 0.04 } == true ? "PASS" : "FAIL") was \(before), wanted \(want), got \(got ?? -1)")
          self.devices.volumes.restore(uid, before)
        }
      }
    }
  }

  /// Opens the panel three times in a plain window (macOS ignores simulated clicks on the menu bar icon) and
  /// notes how long until it is drawn, shows controls, and has them confirmed by the device.
  private func timeOpen(_ path: String) {
    func run(_ n: Int) {
      guard n <= 3 else { return NSApp.terminate(nil) }
      let start = Date()
      func ms() -> Int { Int(Date().timeIntervalSince(start) * 1000) }
      var drawn: Int?, shown: Int?, fresh: Int?
      let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 760), styleMask: [.borderless], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = NSHostingView(rootView: Panel(devices: devices))
      window.orderFrontRegardless()
      let poll = Timer(timeInterval: 0.005, repeats: true) { _ in
        if drawn == nil { drawn = ms() } // the main thread is free, so the panel is on screen
        if shown == nil, self.devices.current?.showing == true { shown = ms() }
        if fresh == nil, self.devices.current?.phase == .ready, self.devices.current?.confirmed == true { fresh = ms() }
      }
      RunLoop.main.add(poll, forMode: .common)
      after(5) {
        poll.invalidate()
        self.lines.append("open \(n): panel \(drawn ?? -1) ms, controls \(shown ?? -1) ms, confirmed by device \(fresh ?? -1) ms")
        try? (self.lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        window.orderOut(nil)
        window.contentView = nil
        self.devices.panelClosed()
        self.after(6) { run(n + 1) } // past the point where the panel lets the devices go
      }
    }
    after(3) {
      self.devices.selected = self.devices.links.last?.id ?? "mac"
      run(1)
    }
  }

  /// Chooses every output and microphone in turn, checks that macOS agrees, and puts the first choice back.
  private func switchCheck(_ path: String) {
    let sound = devices.sound
    sound.refresh()
    let before = (sound.output.current, sound.input.current)
    var steps = sound.output.devices.map { ($0, false) } + sound.input.devices.map { ($0, true) }
    func now(_ input: Bool) -> AudioObjectID {
      HAL.number(HAL.system, input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0))
    }
    func next() {
      guard !steps.isEmpty else {
        sound.choose(before.0, input: false)
        sound.choose(before.1, input: true)
        return after(1.5) {
          self.lines.append("restored \(now(false) == before.0 && now(true) == before.1)")
          try? self.lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
          NSApp.terminate(nil)
        }
      }
      let (d, input) = steps.removeFirst()
      sound.choose(d.id, input: input)
      after(1.5) { // long enough for another app to have changed it back
        let level = HAL.volume(d.id, input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput)
        self.lines.append("\(now(input) == d.id ? "PASS" : "FAIL") \(input ? "mic" : "output") \(d.name), level \(level.map { "\($0)" } ?? "none")")
        next()
      }
    }
    next()
  }

  /// Watches whatever plays for six seconds, as the open panel would, and writes the bars once a second.
  private func liveCheck(_ path: String) {
    devices.live.visible = true
    var last = Date(), n = 0
    Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { t in
      let now = Date()
      let bars = self.devices.live.bars(32, dt: now.timeIntervalSince(last))
      last = now
      n += 1
      if n % 30 == 0 { self.lines.append("\(self.devices.live.running) " + bars.map { String(Int(($0 * 9).rounded())) }.joined()) }
      if n >= 180 {
        t.invalidate()
        self.devices.live.visible = false
        self.lines.append("closed: running \(self.devices.live.running)")
        try? self.lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
      }
    }
  }

  private func report(to path: String, steps: [String]) {
    let start = Date()
    func add(_ s: String) {
      lines.append(String(format: "%5.1f ", Date().timeIntervalSince(start)) + s)
      try? (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }
    devices.scan()
    for link in devices.links {
      link.log = { add("[\(link.name)] \($0)") }
      link.connect()
    }
    // A pick made before the device is ready must still reach it.
    if let early = argument("--early")?.split(separator: "/").map(String.init), early.count == 3, let value = Int32(early[2]),
       let link = devices.links.first(where: { $0.name.contains(early[0]) }) {
      add("early pick while \(link.phase)")
      link.set(early[1], [value])
    }
    func finish() {
      for link in devices.links {
        add("== \(link.name) driver \(link.kind) tested \(link.tested) \(link.phase) battery \(link.state.battery.map(String.init) ?? "?") error \(link.state.error ?? "none")")
        for c in link.state.controls {
          add("   \(c.id) = \(c.values) \(c.options?.first { $0.value == c.values.first }?.label ?? "")")
        }
        link.close()
      }
      add("done")
      NSApp.terminate(nil)
    }
    func run(_ i: Int) {
      guard i < steps.count else { return finish() }
      let part = steps[i].split(separator: "/").map(String.init)
      guard part.count == 3, let link = devices.links.first(where: { $0.name.contains(part[0]) }) else {
        add("FAIL \(steps[i]) no such device")
        return run(i + 1)
      }
      let want = part[2].split(separator: ",").compactMap { Int32($0) }
      link.set(part[1], want)
      after(3) { // longer than the panel shows an unconfirmed pick, so this is the device's own answer
        let got = link.state.controls.first { $0.id == part[1] }?.values ?? []
        add("\(got == want && link.settled ? "PASS" : "FAIL") \(steps[i]) reads \(got) \(link.settled ? "" : "NOT CONFIRMED BY DEVICE ")\(link.state.error ?? "")")
        run(i + 1)
      }
    }
    after(5) { run(0) }
  }

  private func snapshot(to folder: String) {
    if let path = argument("--theme-image"), let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil), let p = Palette(picture: s) {
      devices.look.show(p)
    }
    devices.scan()
    devices.sound.refresh()
    devices.links.forEach { $0.connect() }
    var shots: [(String, NSAppearance.Name, String)] = [("mac", .aqua, "mac-light"), ("mac", .darkAqua, "mac-dark"), ("settings", .aqua, "settings-light"), ("settings", .darkAqua, "settings-dark"), ("welcome", .aqua, "welcome-light"), ("welcome", .darkAqua, "welcome-dark")]
    for (i, link) in devices.links.enumerated() {
      shots += [(link.id, .aqua, "\(i)-light"), (link.id, .darkAqua, "\(i)-dark")]
    }
    func next() {
      guard !shots.isEmpty else {
        devices.links.forEach { $0.close() }
        return NSApp.terminate(nil)
      }
      let (tab, look, name) = shots.removeFirst()
      if tab != "settings", tab != "welcome" { devices.selected = tab }
      let content = tab == "welcome" ? AnyView(Welcome(devices: devices, access: devices.access) {}) : AnyView(Panel(devices: devices, settings: tab == "settings"))
      let view = NSHostingView(rootView: content
        .environment(\.controlActiveState, .key).background(Color(nsColor: .windowBackgroundColor)))
      let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 760), styleMask: [.borderless], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: look)
      window.contentView = view
      window.orderBack(nil)
      after(0.6) {
        window.setContentSize(view.fittingSize)
        self.after(0.4) {
          if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
          }
          window.orderOut(nil)
          next()
        }
      }
    }
    after(5, next)
  }
}
