import AudioToolbox
import CoreAudio
import Foundation

/// Remembers the volume of every Bluetooth output and sets it again as soon as that device reconnects.
final class Volumes {
  var log: (String) -> Void = { _ in }
  /// Called when Bluetooth sound devices come or go.
  var onChange: () -> Void = {}
  /// Device UID to volume, 0 to 1.
  private(set) var saved = UserDefaults.standard.dictionary(forKey: "volumes") as? [String: Double] ?? [:]
  private var known: [AudioObjectID: Entry] = [:]
  private final class Entry {
    let uid: String
    var settled = Date.distantPast
    var pending: DispatchWorkItem?
    init(uid: String) { self.uid = uid }
  }
  /// Bluetooth devices may announce a volume of their own just after connecting. Hold ours for this long.
  private static let settle = 2.0

  func begin() {
    var a = HAL.address(kAudioHardwarePropertyDevices)
    AudioObjectAddPropertyListenerBlock(HAL.system, &a, .main) { [weak self] _, _ in self?.refresh(arrivals: true) }
    refresh(arrivals: false) // already connected: learn the level, change nothing
  }

  func remember(_ uid: String, _ volume: Double) {
    saved[uid] = volume
    UserDefaults.standard.set(saved, forKey: "volumes")
  }

  /// Sets a connected device to this level and remembers it.
  func restore(_ uid: String, _ volume: Double) {
    remember(uid, volume)
    if let id = known.first(where: { $0.value.uid == uid })?.key { HAL.setVolume(id, volume) }
  }

  private func refresh(arrivals: Bool) {
    let now = HAL.ids(HAL.system, kAudioHardwarePropertyDevices).filter {
      [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE]
        .contains(HAL.number($0, kAudioDevicePropertyTransportType, UInt32(0)))
        && !HAL.ids($0, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput).isEmpty
    }
    if Set(known.keys) != Set(now) { onChange() }
    for (id, entry) in known where !now.contains(id) {
      entry.pending?.cancel() // a level seen while disconnecting is not the user's choice
      known[id] = nil
      log("\(entry.uid) left")
    }
    for id in now where known[id] == nil {
      let entry = Entry(uid: HAL.text(id, kAudioDevicePropertyDeviceUID))
      known[id] = entry
      var a = HAL.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
      AudioObjectAddPropertyListenerBlock(id, &a, .main) { [weak self] _, _ in self?.changed(id) }
      let level = HAL.volume(id)
      log("\(entry.uid) here at \(level ?? -1), saved \(saved[entry.uid] ?? -1)")
      if arrivals, saved[entry.uid] != nil {
        entry.settled = Date().addingTimeInterval(Self.settle)
        hold(id, entry)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settle) { [weak self] in self?.changed(id) }
      } else if let level { remember(entry.uid, level) }
    }
  }

  private func hold(_ id: AudioObjectID, _ entry: Entry) {
    guard let want = saved[entry.uid], let level = HAL.volume(id), abs(level - want) > 0.01 else { return }
    log("\(entry.uid) at \(level), setting \(want)")
    let code = HAL.setVolume(id, want)
    if code != noErr { log("could not set volume: \(code)") }
  }

  private func changed(_ id: AudioObjectID) {
    guard let entry = known[id] else { return }
    if Date() < entry.settled { return hold(id, entry) }
    entry.pending?.cancel()
    let work = DispatchWorkItem { [weak self] in
      guard let self, self.known[id] === entry, let level = HAL.volume(id) else { return }
      self.remember(entry.uid, level)
    }
    entry.pending = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
  }
}
