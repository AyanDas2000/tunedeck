import AppKit
import CoreAudio

/// Sound shaping that runs on the Mac, so it works with any headphones or speaker. Kept per output.
struct Shaping: Codable, Equatable {
  static let bands = ["60", "150", "300", "600", "1.2k", "2.5k", "5k", "9k", "13k"]
  var curve = [Int32](repeating: 0, count: 9)
  var bass = 0.0, treble = 0.0
  var wide = false
  var width = 6.0
  /// In or on the ears, where the same widening sounds far stronger, so it is scaled down.
  var worn: Bool?
  /// The curve drawn by hand last, kept while a profile is in use.
  var mine: [Int32]?
  /// Set by judgement, not measured. Small speakers barely play the 60 Hz band, and boosting it only makes everything else quieter.
  static let profiles: [(name: String, icon: String, curve: [Int32])] = [
    ("Off", "minus.circle", [0, 0, 0, 0, 0, 0, 0, 0, 0]),
    ("Balanced", "circle.lefthalf.filled", [0, 2, -1, 0, 0, -1, 1, 1, 1]),
    ("Dance", "figure.dance", [2, 5, -1, -2, 0, 1, 2, 3, 2]),
    ("Concert", "music.quarternote.3", [1, 2, -1, -1, 0, -2, 1, 3, 4]),
    ("Warm", "flame", [1, 4, 2, 0, 0, -2, -2, -2, -1]),
    ("Punch", "bolt", [1, 5, -2, -2, 1, 2, 2, 1, 0]),
    ("Vocals", "music.mic", [-4, -2, -1, 1, 3, 3, 2, 0, 0]),
    ("Low volume", "moon", [3, 5, 1, 0, 0, 1, 2, 4, 3]),
    ("Loud and clean", "speaker.wave.3", [-6, -1, -1, 0, 1, 0, 1, 0, 0]),
  ]
  var profile: String { Self.profiles.first { $0.curve == curve }?.name ?? "My sound" }
  var flat: Bool { curve.allSatisfy { $0 == 0 } && bass == 0 && treble == 0 }
  var neutral: Bool { flat && !wide }
  var knobs: [Float] { curve.map(Float.init) + [Float(bass), Float(treble)] }
}

/// Takes the sound on its way to the Mac's current output, shapes it, and plays it there instead.
/// It runs only while something is playing and that output has a shape, so everything else plays untouched.
final class Effects: ObservableObject {
  @Published private(set) var shapes: [String: Shaping]
  @Published private(set) var problem: String?
  private static let clash = "Paused, because FineTune is also handling this Mac's sound. Set FineTune to ignore Tunedeck, or quit FineTune."
  static let permission = "No sound arrives yet. If music is playing, allow Tunedeck under System Settings, Privacy & Security, Screen & System Audio Recording."
  var log: (String) -> Void = { _ in }

  private var route: Route?
  private var left: Set<AudioObjectID> = []
  private var timer: Timer?
  private var retryAt = Date.distantPast, playedAt = Date.distantPast, askedAt = Date.distantPast

  init() {
    shapes = UserDefaults.standard.data(forKey: "shapes").flatMap { try? JSONDecoder().decode([String: Shaping].self, from: $0) } ?? [:]
    // Copies started for checks must not capture alongside the real one.
    guard CommandLine.arguments.contains("--with-effects") || !CommandLine.arguments.contains(where: { ["--report", "--snapshot", "--switch-check", "--live-check", "--theme-check"].contains($0) }) else { return }
    migrate()
    timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.check() }
  }
  /// Wide stereo used to be one setting for the Tribit alone.
  private func migrate() {
    let d = UserDefaults.standard
    guard d.object(forKey: "wide.on") != nil, let device = HAL.output(named: "Tribit XSound Go") else { return }
    let old = (d.bool(forKey: "wide.on"), d.object(forKey: "wide.strength") as? Double ?? 6)
    change(HAL.text(device, kAudioDevicePropertyDeviceUID)) { ($0.wide, $0.width) = old }
    d.removeObject(forKey: "wide.on")
    d.removeObject(forKey: "wide.strength")
  }

  func shape(_ uid: String) -> Shaping { shapes[uid] ?? Shaping() }
  func change(_ uid: String, _ edit: (inout Shaping) -> Void) {
    var s = shape(uid)
    edit(&s)
    shapes[uid] = s
    UserDefaults.standard.set(try? JSONEncoder().encode(shapes), forKey: "shapes")
    if let route, route.uid == uid { route.set(s, level: 1) }
    check()
  }

  /// Processes the mixer already handles, shape included.
  func leave(_ processes: Set<AudioObjectID>) {
    guard processes != left else { return }
    left = processes
    if let route, !route.exclude([HAL.ownProcess()] + left) {
      log("restarting for a new app list")
      stop()
    }
  }

  /// Starts, stops or restarts to match what is happening now.
  private func check() {
    guard timer != nil else { return }
    if UserDefaults.standard.object(forKey: "wide.on") != nil { migrate() }
    let device = HAL.number(HAL.system, kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0))
    let uid = device == 0 ? "" : HAL.text(device, kAudioDevicePropertyDeviceUID)
    let shape = shape(uid)
    guard device != 0, !shape.neutral else {
      if problem != nil { problem = nil }
      return stop()
    }
    guard FineTune.leavesAlone(Bundle.main.bundleIdentifier ?? "") else {
      stop()
      if problem != Self.clash { problem = Self.clash }
      return
    }
    if problem == Self.clash { problem = nil }
    let rate = HAL.number(device, kAudioDevicePropertyNominalSampleRate, Float64(0))
    if let route, route.device != device || route.rate != rate { stop() }
    // Asking every process is slow. Not needed while the output is idle, and once running only now and then,
    // because stopping waits 15 seconds anyway.
    if route == nil, !HAL.busy(device) { return }
    if let route, route.heard, Date().timeIntervalSince(askedAt) < 3 { return }
    askedAt = Date()
    let me = HAL.ownProcess()
    let playing = HAL.ids(HAL.system, kAudioHardwarePropertyProcessObjectList).contains { p in
      p != me && !left.contains(p) && HAL.number(p, kAudioProcessPropertyIsRunningOutput, UInt32(0)) != 0
        && HAL.ids(p, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput).contains(device)
    }
    if let route, playing, !route.heard, !Route.allowed, Date().timeIntervalSince(route.started) > 4 {
      log("only silence arrived")
      stop() // the original sound comes back at once
      retryAt = Date().addingTimeInterval(8)
      problem = Self.permission
      return
    }
    if route?.heard == true, problem != nil { problem = nil }
    // Short pauses between songs keep it running, because starting it interrupts the sound for a moment.
    if playing { playedAt = Date() }
    if !playing { if Date().timeIntervalSince(playedAt) > 15 { stop() } } else if route == nil, Date() > retryAt { start(device, uid, rate, me) }
  }

  private func start(_ device: AudioObjectID, _ uid: String, _ rate: Double, _ me: AudioObjectID) {
    // Call quality (16 kHz) means a call is using this device's microphone; leave that alone.
    guard rate >= 32000, me != 0 else { return }
    do {
      let tap = CATapDescription(excludingProcesses: [me] + left, deviceUID: uid, stream: 0)
      route = try Route(tap, to: device, shape: shape(uid), level: 1)
      log("running at \(rate) to \(HAL.text(device, kAudioObjectPropertyName))")
    } catch {
      log("failed: \(error)")
      retryAt = Date().addingTimeInterval(10)
      problem = Self.permission
    }
  }

  private func stop() {
    guard let old = route else { return }
    old.close()
    route = nil
    log("stopped")
  }
  func meter() -> String? {
    route.map { let (a, b) = $0.meter(); return String(format: "meter all in %.6f out %.6f ratio %.3f", a, b, a > 0 ? b / a : 0) }
  }
}
