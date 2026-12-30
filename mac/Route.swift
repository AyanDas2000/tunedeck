import AppKit
import CoreAudio

/// Captured sound on its way to one output, through the Rust effect (tone, width and level).
/// While it exists the original is muted; once it is gone macOS plays the original again.
final class Route {
  struct Failure: Error { let step: String; let code: OSStatus }
  /// True once any capture delivered real sound, which proves macOS gave permission.
  static private(set) var allowed = false
  /// With --wide-log: loudest sample going in and coming out since last read.
  static let metering = CommandLine.arguments.contains("--wide-log")
  private let peaks = UnsafeMutablePointer<Float>.allocate(capacity: 2)
  func meter() -> (Float, Float) {
    defer { peaks.update(repeating: 0, count: 2) }
    return (peaks[0], peaks[1])
  }

  let device: AudioObjectID, uid: String, rate: Double, started = Date()
  private let wanted: CATapDescription
  private var tap = AudioObjectID(0), mixer = AudioObjectID(0), proc: AudioDeviceIOProcID?
  private var core: UnsafeMutableRawPointer?
  /// Set by the audio thread. Without permission macOS hands over only silence.
  private let sound = UnsafeMutablePointer<Bool>.allocate(capacity: 1)
  var heard: Bool {
    if sound.pointee { Self.allowed = true }
    return sound.pointee
  }

  init(_ wanted: CATapDescription, to device: AudioObjectID, shape: Shaping, level: Double) throws {
    self.wanted = wanted
    self.device = device
    uid = HAL.text(device, kAudioDevicePropertyDeviceUID)
    rate = HAL.number(device, kAudioDevicePropertyNominalSampleRate, Float64(0))
    sound.initialize(to: false)
    peaks.initialize(repeating: 0, count: 2)
    func check(_ step: String, _ code: OSStatus) throws { if code != noErr { close(); throw Failure(step: step, code: code) } }
    wanted.name = "Tunedeck"
    wanted.isPrivate = true
    wanted.muteBehavior = .mutedWhenTapped
    try check("capture", AudioHardwareCreateProcessTap(wanted, &tap))
    let parts: [String: Any] = [
      kAudioAggregateDeviceNameKey: "Tunedeck", kAudioAggregateDeviceUIDKey: "tunedeck." + UUID().uuidString,
      kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceMainSubDeviceKey: uid,
      kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]],
      kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: wanted.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
    ]
    try check("route", AudioHardwareCreateAggregateDevice(parts as CFDictionary, &mixer))
    guard let dsp = td_wide_new(Float(rate)) else { close(); throw Failure(step: "effect", code: -1) }
    core = dsp
    set(shape, level: level)
    let sound = sound, peaks = peaks, metering = Self.metering
    try check("process", AudioDeviceCreateIOProcIDWithBlock(&proc, mixer, nil) { _, input, _, output, _ in
      let to = UnsafeMutableAudioBufferListPointer(output)
      let from = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
      for b in to { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
      // A device with its own microphone puts that first; the captured sound is the last buffer or pair.
      guard let i = Pair(from, last: true), let o = Pair(to) else { return }
      if !sound.pointee { for k in 0..<i.frames where i.left[k * i.step] != 0 { sound.pointee = true; break } }
      td_wide_run(dsp, min(i.frames, o.frames), i.left, i.right, i.step, o.left, o.right, o.step)
      if metering {
        for k in 0..<min(i.frames, o.frames) {
          peaks[0] = max(peaks[0], abs(i.left[k * i.step]))
          peaks[1] = max(peaks[1], abs(o.left[k * o.step]))
        }
      }
    })
    try check("start", AudioDeviceStart(mixer, proc))
  }
  deinit {
    close()
    sound.deallocate()
    peaks.deallocate()
  }

  func set(_ shape: Shaping, level: Double) {
    guard let core else { return }
    td_wide_set(core, Float(shape.wide ? shape.width / 10 * (shape.worn == true ? 0.45 : 1) : 0))
    td_wide_tone(core, shape.knobs)
    td_wide_level(core, Float(level * level)) // squared, so the slider feels even to the ear
  }
  /// Changes which apps are left out, without interrupting the sound. False if macOS refuses.
  func exclude(_ processes: [AudioObjectID]) -> Bool {
    wanted.processes = processes
    var a = HAL.address(kAudioTapPropertyDescription), v: CATapDescription = wanted
    return withUnsafePointer(to: &v) { AudioObjectSetPropertyData(tap, &a, 0, nil, UInt32(MemoryLayout<CATapDescription>.size), $0) } == noErr
  }
  func close() {
    if mixer != 0 {
      if let proc { AudioDeviceStop(mixer, proc); AudioDeviceDestroyIOProcID(mixer, proc) }
      AudioHardwareDestroyAggregateDevice(mixer)
    }
    if tap != 0 { AudioHardwareDestroyProcessTap(tap) }
    if let core { td_wide_free(core) }
    (tap, mixer, proc, core) = (0, 0, nil, nil)
  }
}

/// Left and right inside a Core Audio buffer list, whether interleaved or separate.
struct Pair {
  let left, right: UnsafeMutablePointer<Float>
  let step, frames: Int
  init?(_ list: UnsafeMutableAudioBufferListPointer, last: Bool = false) {
    guard !list.isEmpty else { return nil }
    var at = last ? list.count - 1 : 0
    if last, list[at].mNumberChannels == 1, at > 0, list[at - 1].mNumberChannels == 1, list[at - 1].mDataByteSize == list[at].mDataByteSize { at -= 1 }
    let a = list[at]
    guard let data = a.mData, a.mNumberChannels > 0 else { return nil }
    let p = data.assumingMemoryBound(to: Float.self), channels = Int(a.mNumberChannels)
    frames = Int(a.mDataByteSize) / 4 / channels
    step = channels
    left = p
    if channels > 1 { right = p + 1 }
    else if list.count > at + 1, let other = list[at + 1].mData { right = other.assumingMemoryBound(to: Float.self) }
    else { right = p }
  }
}

/// FineTune captures and replays every app's sound. Two apps doing that to the same sound mute each other.
enum FineTune {
  static let id = "com.finetuneapp.FineTune"
  static var app: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: id).first }
  static func leavesAlone(_ bundle: String) -> Bool {
    guard app != nil else { return true }
    let file = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/FineTune/settings.json")
    guard let data = try? Data(contentsOf: file), let all = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let ignored = all["ignoredApps"] as? [String] else { return false }
    return ignored.contains(bundle)
  }
}
