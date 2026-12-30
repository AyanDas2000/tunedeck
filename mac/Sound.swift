import AppKit
import AudioToolbox
import CoreAudio
import Foundation

/// The Mac's own output and microphone: which device, and how loud.
final class Sound: ObservableObject {
  struct Device: Identifiable, Equatable { let id: AudioObjectID; let uid, name: String; let bluetooth: Bool }
  struct Side: Equatable { var devices: [Device] = []; var current = AudioObjectID(0); var level: Double? }
  @Published private(set) var output = Side()
  @Published private(set) var input = Side()
  /// Volume of every output by UID, for the device tabs.
  @Published private(set) var levels: [String: Double] = [:]
  /// Set when another app undid a choice made here.
  @Published private(set) var undone: (input: Bool, text: String)?
  private var timer: Timer?
  var visible = false {
    didSet {
      timer?.invalidate()
      guard visible else { return }
      refresh()
      timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.refresh() }
    }
  }

  func refresh() {
    let a = read(kAudioObjectPropertyScopeOutput), b = read(kAudioObjectPropertyScopeInput)
    if a != output { output = a }
    if b != input { input = b }
    let all = a.devices.reduce(into: [String: Double]()) { $0[$1.uid] = HAL.volume($1.id) }
    if all != levels { levels = all }
  }
  private static func chosen(_ scope: AudioObjectPropertyScope) -> AudioObjectPropertySelector {
    scope == kAudioObjectPropertyScopeInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice
  }
  private func read(_ scope: AudioObjectPropertyScope) -> Side {
    let list = HAL.ids(HAL.system, kAudioHardwarePropertyDevices).filter {
      !HAL.ids($0, kAudioDevicePropertyStreams, scope).isEmpty && HAL.number($0, kAudioDevicePropertyIsHidden, UInt32(0)) == 0
        && HAL.number($0, kAudioDevicePropertyDeviceCanBeDefaultDevice, UInt32(0), scope) == 1
    }.map { id in
      let kind = HAL.number(id, kAudioDevicePropertyTransportType, UInt32(0))
      return Device(id: id, uid: HAL.text(id, kAudioDevicePropertyDeviceUID), name: HAL.text(id, kAudioObjectPropertyName),
                    bluetooth: kind == kAudioDeviceTransportTypeBluetooth || kind == kAudioDeviceTransportTypeBluetoothLE)
    }
    let now = HAL.number(HAL.system, Self.chosen(scope), AudioObjectID(0))
    return Side(devices: list, current: now, level: HAL.volume(now, scope))
  }
  func choose(_ id: AudioObjectID, input: Bool) {
    let scope = input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput
    var a = HAL.address(Self.chosen(scope)), v = id
    AudioObjectSetPropertyData(HAL.system, &a, 0, nil, 4, &v)
    undone = nil
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.refresh() }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
      guard let self else { return }
      self.refresh()
      if (input ? self.input : self.output).current != id {
        // Vorssaint is known to do this while its preferred input is set.
        let vorssaint = input && !NSRunningApplication.runningApplications(withBundleIdentifier: "com.vorssaint.utils").isEmpty
          && UserDefaults(suiteName: "com.vorssaint.utils")?.string(forKey: "preferredInputDevice") != nil
        self.undone = (input, vorssaint ? "Vorssaint switched the microphone back. Clear its preferred input device to choose here."
          : "Another app switched the \(input ? "microphone" : "output") back.")
      }
    }
  }
  func level(_ v: Double, of uid: String) {
    guard let d = output.devices.first(where: { $0.uid == uid }) else { return }
    levels[uid] = v
    if d.id == output.current { output.level = v }
    HAL.setVolume(d.id, v)
  }
  func level(_ v: Double, input: Bool) {
    if input { self.input.level = v } else { output.level = v }
    HAL.setVolume(input ? self.input.current : output.current, v, input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput)
  }
}

extension HAL {
  static func number<T: BitwiseCopyable>(_ id: AudioObjectID, _ s: AudioObjectPropertySelector, _ start: T, _ scope: AudioObjectPropertyScope) -> T {
    var a = address(s, scope), v = start, n = UInt32(MemoryLayout<T>.size)
    return AudioObjectGetPropertyData(id, &a, 0, nil, &n, &v) == noErr ? v : start
  }
  static func device(uid: String) -> AudioObjectID? {
    ids(system, kAudioHardwarePropertyDevices).first { text($0, kAudioDevicePropertyDeviceUID) == uid }
  }
  static func volume(_ id: AudioObjectID, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeOutput) -> Double? {
    var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope), v = Float32(0), n = UInt32(4)
    return AudioObjectGetPropertyData(id, &a, 0, nil, &n, &v) == noErr ? Double(v) : nil
  }
  @discardableResult
  static func setVolume(_ id: AudioObjectID, _ volume: Double, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeOutput) -> OSStatus {
    var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope), v = Float32(volume)
    return AudioObjectSetPropertyData(id, &a, 0, nil, 4, &v)
  }
}
