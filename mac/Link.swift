import AppKit
import IOBluetooth

struct Control: Codable, Identifiable {
  struct Option: Codable, Hashable { let value: Int32; let label, icon, group: String }
  let kind, id, label: String
  var values: [Int32]
  var icon: String? = nil
  var options: [Option]? = nil
  var bands: [String]? = nil
  var min: Int32? = nil
  var max: Int32? = nil
  var note: String? = nil
}
struct DeviceState: Codable {
  var battery: Int? = nil
  var charging = false
  var firmware: String? = nil
  var error: String? = nil
  var controls: [Control] = []
  /// Values the device forgets, stored on the Mac and handed back on the next connection.
  var keep: [Int32]? = nil
}

/// One Bluetooth device with a driver. Everything runs on the main thread.
final class Link: NSObject, ObservableObject, Identifiable, IOBluetoothRFCOMMChannelDelegate {
  enum Phase: Equatable { case idle, connecting, ready, failed(String) }
  let device: IOBluetoothDevice
  /// Which driver speaks to it, or -1 when none does and only the Mac's own controls apply.
  private(set) var kind: Int32
  /// A model this app was built and tested with. Others are recognised by the control service they offer.
  private(set) var tested: Bool
  let name: String
  /// How Core Audio names this device's output.
  var output: String { id.uppercased() + ":output" }
  var id: String { device.addressString ?? name }
  @Published var phase = Phase.idle
  @Published var state = DeviceState()
  var log: ((String) -> Void)?
  /// The device itself has answered since this connection opened.
  private(set) var confirmed = false
  /// What is shown came from the device, with no pick still waiting to be sent or confirmed.
  var settled: Bool { phase == .ready && confirmed && waiting.isEmpty && pending.values.allSatisfy { $0.until < Date() } }
  /// Whether the panel has controls to draw.
  var showing: Bool { !state.controls.isEmpty }

  private var channel: IOBluetoothRFCOMMChannel?
  private var core: UnsafeMutableRawPointer?
  private var session = 0
  private var sending = false
  /// What the user just picked, shown until the device confirms it or the time runs out.
  private var pending: [String: (values: [Int32], until: Date)] = [:]
  /// Picks made before the device was ready, sent as soon as it can take them.
  private var waiting: [String: [Int32]] = [:]
  /// While the device is still answering, settings it has not reported yet stay as last known.
  private var filling = false
  private var reported: Set<String> = []
  private var keepKey: String { (Self.pretending ? "pretend.keep." : "keep.") + id }
  private var lastKey: String { (Self.pretending ? "pretend.last." : "last.") + id }

  /// For checks: forget model names (--pretend-unknown), and their control services too (--pretend-plain).
  private static let pretendPlain = CommandLine.arguments.contains("--pretend-plain")
  private static let pretending = pretendPlain || CommandLine.arguments.contains("--pretend-unknown")

  static func recognise(_ device: IOBluetoothDevice) -> (kind: Int32, tested: Bool) {
    let named = pretending ? -1 : td_match(device.name ?? "")
    if named >= 0 { return (named, true) }
    if !pretendPlain, let k = (0..<td_kinds()).first(where: { record(device, $0) != nil }) { return (k, false) }
    return (-1, false)
  }
  private static func record(_ device: IOBluetoothDevice, _ kind: Int32) -> IOBluetoothSDPServiceRecord? {
    var uuid = [UInt8](repeating: 0, count: 16)
    _ = td_service(kind, &uuid)
    return device.getServiceRecord(for: IOBluetoothSDPUUID(bytes: uuid, length: 16))
  }
  /// The device's list of services can arrive a little after it connects.
  func recogniseAgain() {
    guard kind < 0 else { return }
    let found = Self.recognise(device)
    if found.kind >= 0 {
      close()
      (kind, tested) = found
      connect()
    } else { state.battery = Self.battery(device) ?? state.battery }
  }
  /// The level macOS shows for headphones, where the device reports one.
  private static func battery(_ device: IOBluetoothDevice) -> Int? {
    for key in ["batteryPercentSingle", "batteryPercentCombined", "batteryPercentLeft"] where device.responds(to: Selector((key))) {
      if let n = device.value(forKey: key) as? Int, (1...100).contains(n) { return n }
    }
    return nil
  }

  init(device: IOBluetoothDevice) {
    self.device = device
    (kind, tested) = Self.recognise(device)
    name = device.name ?? "Unknown"
    super.init()
    // Only with a driver: controls remembered for a device nothing can talk to would do nothing.
    if kind >= 0, let data = UserDefaults.standard.data(forKey: lastKey), let last = try? JSONDecoder().decode(DeviceState.self, from: data) {
      state = last
      state.error = nil
    }
  }

  func connect() {
    guard phase != .connecting, phase != .ready else { return }
    let early = waiting
    close()
    waiting = early
    guard kind >= 0 else {
      if (device.services ?? []).isEmpty { device.performSDPQuery(nil) }
      state.battery = Self.battery(device)
      phase = .ready
      return
    }
    phase = .connecting
    var uuid = [UInt8](repeating: 0, count: 16)
    var number = tested ? td_service(kind, &uuid) : 0 // never guess a channel on an unknown model
    if let record = Self.record(device, kind) {
      var found: BluetoothRFCOMMChannelID = 0
      if record.getRFCOMMChannelID(&found) == kIOReturnSuccess { number = found }
    }
    guard number != 0 else {
      device.performSDPQuery(nil)
      return fail("Its control service was not found. Try again in a few seconds.")
    }
    log?("opening channel \(number)")
    var opened: IOBluetoothRFCOMMChannel?
    let result = device.openRFCOMMChannelAsync(&opened, withChannelID: number, delegate: self)
    guard result == kIOReturnSuccess else { return fail("Could not connect (\(result)).") }
    channel = opened
    let current = session
    DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
      guard let self, self.session == current, self.phase == .connecting else { return }
      self.fail("No answer. Close its phone app and try again.")
    }
  }

  func close() {
    session += 1
    sending = false
    pending = [:]
    waiting = [:]
    (confirmed, filling) = (false, false)
    let old = channel
    channel = nil
    old?.setDelegate(nil)
    _ = old?.close()
    if let core { td_free(core) }
    core = nil
    phase = .idle
  }

  func set(_ id: String, _ values: [Int32]) {
    if let i = state.controls.firstIndex(where: { $0.id == id }) { state.controls[i].values = values }
    guard let core, waiting[id] == nil, !filling || reported.contains(id) else { return waiting[id] = values }
    log?("set \(id) \(values)")
    td_set(core, id, values, values.count)
    pending[id] = (values, Date().addingTimeInterval(2.5))
    // If the device never confirms, go back to showing what it last reported.
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in self?.refresh() }
    pump()
  }

  private func fail(_ message: String) {
    close()
    if !tested { state.controls = [] } // fall back to the Mac's own controls
    log?("failed: \(message)")
    phase = .failed(message)
  }

  /// Sends queued messages one at a time, each after the pause its driver asked for.
  private func pump() {
    guard !sending, let core else { return }
    var buffer = [UInt8](repeating: 0, count: 512)
    var delay: UInt32 = 0
    let n = td_next(core, &buffer, buffer.count, &delay)
    guard n > 0 else { return }
    sending = true
    let current = session
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(Int(delay))) { [weak self] in
      guard let self, self.session == current, let channel = self.channel else { return }
      let result = channel.writeSync(&buffer, length: UInt16(n))
      self.log?("> \(hex(buffer.prefix(n)))\(result == kIOReturnSuccess ? "" : " error \(result)")")
      self.sending = false
      self.pump()
    }
  }

  private func refresh() {
    guard let core, let text = td_state(core) else { return }
    defer { td_string_free(text) }
    do {
      var next = try JSONDecoder().decode(DeviceState.self, from: Data(String(cString: text).utf8))
      if !tested {
        // Preset names and our own profiles belong to the tested models; the rest means the same across a family.
        next.controls.removeAll { $0.kind == "profiles" }
        next.battery = next.battery ?? Self.battery(device)
      }
      reported = Set(next.controls.filter { !$0.values.isEmpty }.map(\.id))
      if next.battery != nil { confirmed = true }
      if filling {
        next.battery = next.battery ?? state.battery
        let new = next.controls
        next.controls = state.controls.map { old in new.first { $0.id == old.id && !$0.values.isEmpty } ?? old }
          + new.filter { n in !state.controls.contains { $0.id == n.id } }
      }
      for i in next.controls.indices {
        if let early = waiting[next.controls[i].id] { next.controls[i].values = early; continue }
        guard let p = pending[next.controls[i].id] else { continue }
        if p.values == next.controls[i].values || p.until < Date() { pending[next.controls[i].id] = nil }
        else { next.controls[i].values = p.values }
      }
      if let keep = next.keep, keep != state.keep { UserDefaults.standard.set(keep.map(Int.init), forKey: keepKey) }
      state = next
      if let data = try? JSONEncoder().encode(next) { UserDefaults.standard.set(data, forKey: lastKey) }
      for (id, values) in waiting where reported.contains(id) {
        waiting[id] = nil
        set(id, values)
      }
    } catch { log?("state error \(error)") }
  }

  func rfcommChannelOpenComplete(_ c: IOBluetoothRFCOMMChannel!, status: IOReturn) {
    guard c === channel else { return }
    guard status == kIOReturnSuccess else { return fail("Could not connect. Close its phone app and try again.") }
    log?("open")
    core = td_new(kind)
    if let keep = UserDefaults.standard.array(forKey: keepKey) as? [Int] {
      td_set(core, "restore", keep.map(Int32.init), keep.count)
    }
    phase = .ready
    filling = true
    reported = []
    let current = session
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
      guard let self, self.session == current else { return }
      self.filling = false
      self.waiting = [:]
      self.refresh() // from here on, only what the device itself reports
    }
    pump()
  }
  func rfcommChannelData(_ c: IOBluetoothRFCOMMChannel!, data p: UnsafeMutableRawPointer!, length n: Int) {
    guard c === channel, let core, let p, n > 0 else { return }
    let bytes = UnsafeRawBufferPointer(start: p, count: n)
    log?("< \(hex(bytes))")
    td_feed(core, bytes.bindMemory(to: UInt8.self).baseAddress, n)
    refresh()
    pump()
  }
  func rfcommChannelClosed(_ c: IOBluetoothRFCOMMChannel!) {
    guard c === channel else { return }
    fail("The device closed the connection.")
  }
}

private func hex<S: Sequence>(_ b: S) -> String where S.Element == UInt8 {
  b.map { String(format: "%02X", $0) }.joined(separator: " ")
}

final class Devices: NSObject, ObservableObject {
  @Published var links: [Link] = []
  /// Sound shaping on the Mac, for any output.
  let effects = Effects()
  let volumes = Volumes()
  let sound = Sound()
  let live = Live()
  let look = Look()
  let access = Access()
  private(set) lazy var mixer = Mixer(effects: effects)
  /// The open tab: "mac" or a device.
  @Published var selected = UserDefaults.standard.string(forKey: "tab") ?? "mac"
  /// The device on show, or nil for the Mac tab.
  var current: Link? { selected == "mac" ? nil : links.first { $0.id == selected } }
  private var closing: DispatchWorkItem?
  private var timer: Timer?
  private var open = false

  /// Looks the devices up ahead of time, because the first Bluetooth lookup takes seconds.
  func begin() {
    volumes.onChange = { [weak self] in self?.rescan() }
    access.onBluetooth = { [weak self] in self?.watch() }
    if access.bluetooth == .allowed { watch() }
  }
  private func watch() {
    scan()
    IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(arrived))
  }
  @objc private func arrived(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) { rescan() }
  @objc private func departed(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
    note.unregister()
    watched.remove(device.addressString ?? "")
    log("bluetooth says \(device.name ?? "?") left")
    rescan()
  }
  /// Bluetooth can take a few seconds to agree that a device came or went, so look more than once.
  private func rescan() {
    for wait in [0.1, 1, 3, 6] { DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.scan() } }
  }
  var log: (String) -> Void = { _ in }
  private var watched: Set<String> = []

  func scan() {
    guard access.bluetooth == .allowed else { return } // looking would make macOS ask before we have said why
    let connected = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).filter { $0.isConnected() }
    var next: [Link] = []
    for device in connected {
      if let id = device.addressString, !watched.contains(id), device.register(forDisconnectNotification: self, selector: #selector(departed)) != nil {
        watched.insert(id)
      }
      if let known = links.first(where: { $0.id == device.addressString }) {
        next.append(known)
        if known.phase == .ready { known.recogniseAgain() }
      } else if td_match(device.name ?? "") >= 0 || device.deviceClassMajor == BluetoothDeviceClassMajor(kBluetoothDeviceClassMajorAudio) {
        next.append(Link(device: device))
      }
    }
    for gone in links where !next.contains(where: { $0 === gone }) { gone.close() }
    if next.map(\.id) != links.map(\.id) {
      links = next
      log("tabs now: " + (["Mac"] + next.map(\.shortName)).joined(separator: ", "))
    }
  }
  func askSound() { live.ask { [weak self] in self?.open == true } }
  func panelOpened() {
    closing?.cancel()
    open = true
    access.refresh()
    sound.visible = true
    live.visible = true
    look.visible = true
    mixer.visible = true
    // Bluetooth calls hold up drawing, so let the panel appear first.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
      guard let self, self.open else { return }
      self.scan()
      self.links.forEach { $0.connect() }
    }
    timer?.invalidate()
    timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
      guard let self else { return }
      self.scan()
      for link in self.links where link.phase == .idle { link.connect() }
    }
  }
  /// Lets go shortly after the panel closes, so the phone apps can connect again.
  func panelClosed() {
    open = false
    sound.visible = false
    live.visible = false
    look.visible = false
    mixer.visible = false
    timer?.invalidate()
    let work = DispatchWorkItem { [weak self] in self?.links.forEach { $0.close() } }
    closing = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
  }
}
