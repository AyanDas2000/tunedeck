import AppKit
import CoreAudio

/// Small typed reads of Core Audio properties.
enum HAL {
  static let system = AudioObjectID(kAudioObjectSystemObject)
  static func address(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
  }
  static func number<T: BitwiseCopyable>(_ id: AudioObjectID, _ s: AudioObjectPropertySelector, _ start: T) -> T {
    var a = address(s), v = start, n = UInt32(MemoryLayout<T>.size)
    return AudioObjectGetPropertyData(id, &a, 0, nil, &n, &v) == noErr ? v : start
  }
  static func text(_ id: AudioObjectID, _ s: AudioObjectPropertySelector) -> String {
    var a = address(s), v: Unmanaged<CFString>?, n = UInt32(MemoryLayout<CFString?>.size)
    guard withUnsafeMutablePointer(to: &v, { AudioObjectGetPropertyData(id, &a, 0, nil, &n, $0) }) == noErr else { return "" }
    return v?.takeRetainedValue() as String? ?? ""
  }
  static func ids(_ id: AudioObjectID, _ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
    var a = address(s, scope), n: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &n) == noErr, n > 0 else { return [] }
    var v = [AudioObjectID](repeating: 0, count: Int(n) / 4)
    return AudioObjectGetPropertyData(id, &a, 0, nil, &n, &v) == noErr ? v : []
  }
  static func output(named name: String) -> AudioObjectID? {
    ids(system, kAudioHardwarePropertyDevices).first {
      text($0, kAudioObjectPropertyName) == name && !ids($0, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput).isEmpty
    }
  }
  /// This app as Core Audio sees it, so its own sound is never captured again.
  /// One cheap question that is false whenever nothing at all plays there, before asking every process.
  static func busy(_ output: AudioObjectID) -> Bool { number(output, kAudioDevicePropertyDeviceIsRunningSomewhere, UInt32(0)) != 0 }
  static func ownProcess() -> AudioObjectID {
    var a = address(kAudioHardwarePropertyTranslatePIDToProcessObject), pid = getpid(), v = AudioObjectID(0), n = UInt32(4)
    AudioObjectGetPropertyData(system, &a, UInt32(MemoryLayout<pid_t>.size), &pid, &n, &v)
    return v
  }
}
