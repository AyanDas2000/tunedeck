import AppKit
import CoreAudio

/// A volume and an output for each app. Only apps the user changed are captured; the rest play untouched.
final class Mixer: ObservableObject {
  struct Rule: Codable, Equatable {
    var level = 1.0
    var output: String? // device UID; nil follows the Mac
    var neutral: Bool { level > 0.995 && output == nil }
  }
  struct Row: Identifiable, Equatable {
    let id, name: String
    let icon: NSImage?
    var playing: Bool
  }
  @Published private(set) var rows: [Row] = []
  @Published private(set) var rules: [String: Rule]
  @Published private(set) var blocked = false
  @Published private(set) var problem: String?
  var visible = false { didSet { if visible { tick() } } }
  var log: (String) -> Void = { _ in }

  private let effects: Effects
  private let live: Bool
  private var timer: Timer?
  private var seen: Set<String> = []
  private var routes: [String: (route: Route, processes: Set<AudioObjectID>)] = [:]
  private var playedAt: [String: Date] = [:]
  private var retryAt: [String: Date] = [:]

  init(effects: Effects) {
    self.effects = effects
    rules = UserDefaults.standard.data(forKey: "apps").flatMap { try? JSONDecoder().decode([String: Rule].self, from: $0) } ?? [:]
    live = !CommandLine.arguments.contains { ["--report", "--snapshot", "--switch-check", "--live-check", "--theme-check"].contains($0) } // checks must not capture alongside the real one
    timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
      guard let self, self.visible || !self.rules.isEmpty else { return }
      self.tick()
    }
  }

  func rule(_ id: String) -> Rule { rules[id] ?? Rule() }
  func change(_ id: String, _ edit: (inout Rule) -> Void) {
    var r = rule(id)
    edit(&r)
    rules[id] = r.neutral ? nil : r
    UserDefaults.standard.set(try? JSONEncoder().encode(rules), forKey: "apps")
    if let now = routes[id] { now.route.set(effects.shape(now.route.uid), level: r.level) }
    if routes[id] == nil || r.output != nil || r.neutral { tick() }
  }

  func meters() -> [String] {
    routes.map { id, r in
      let (a, b) = r.route.meter()
      return String(format: "meter %@ to %@ in %.6f out %.6f ratio %.3f", id, HAL.text(r.route.device, kAudioObjectPropertyName), a, b, a > 0 ? b / a : 0)
    }
  }

  private func tick() {
    // Which app each sound-making process belongs to. Browsers play through helpers.
    var apps: [String: (app: NSRunningApplication, processes: Set<AudioObjectID>, playing: Bool)] = [:]
    for p in HAL.ids(HAL.system, kAudioHardwarePropertyProcessObjectList) {
      let pid = HAL.number(p, kAudioProcessPropertyPID, pid_t(0))
      guard pid > 0, let app = Self.owner(pid), let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier, id != FineTune.id else { continue }
      let playing = HAL.number(p, kAudioProcessPropertyIsRunningOutput, UInt32(0)) != 0
      apps[id, default: (app, [], false)].processes.insert(p)
      if playing {
        apps[id]!.playing = true
        seen.insert(id)
      }
    }
    if visible {
      // Every open app with a window, so its level can be set before it plays. Finder only if it makes a sound.
      let open = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != "com.apple.finder" }
      for app in open { if let id = app.bundleIdentifier, apps[id] == nil, id != Bundle.main.bundleIdentifier, id != FineTune.id { apps[id] = (app, [], false) } }
      let shown = Set(open.compactMap(\.bundleIdentifier)).union(seen).union(rules.keys)
      let next = apps.filter { shown.contains($0.key) }.map { id, a in
        Row(id: id, name: a.app.localizedName ?? id, icon: rows.first { $0.id == id }?.icon ?? a.app.icon, playing: a.playing)
      }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
      if next != rows { rows = next }
      let stopped = FineTune.app != nil && !next.allSatisfy { FineTune.leavesAlone($0.id) }
      if stopped != blocked { blocked = stopped }
    }
    guard live else { return }

    let fallback = HAL.number(HAL.system, kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0))
    for (id, now) in routes where rules[id] == nil || apps[id] == nil {
      now.route.close()
      routes[id] = nil
      log("\(id) released")
    }
    for (id, rule) in rules {
      guard let a = apps[id] else { continue }
      if a.playing { playedAt[id] = Date() }
      let device = rule.output.flatMap(HAL.device(uid:)) ?? fallback
      let recent = Date().timeIntervalSince(playedAt[id] ?? .distantPast) < 15
      let rate = HAL.number(device, kAudioDevicePropertyNominalSampleRate, Float64(0))
      let wanted = recent && device != 0 && rate >= 32000 && FineTune.leavesAlone(id)
      if let now = routes[id] {
        let silent = a.playing && !now.route.heard && !Route.allowed && Date().timeIntervalSince(now.route.started) > 4
        if silent {
          problem = Effects.permission
          retryAt[id] = Date().addingTimeInterval(8)
        }
        if wanted, !silent, now.route.device == device, now.route.rate == rate, now.processes == a.processes {
          now.route.set(effects.shape(now.route.uid), level: rule.level)
          continue
        }
        now.route.close()
        routes[id] = nil
        log("\(id) released")
      }
      guard wanted, a.playing, Date() > retryAt[id] ?? .distantPast else { continue }
      do {
        let tap = CATapDescription(stereoMixdownOfProcesses: Array(a.processes))
        routes[id] = (try Route(tap, to: device, shape: effects.shape(HAL.text(device, kAudioDevicePropertyDeviceUID)), level: rule.level), a.processes)
        log("\(id) at \(rule.level) to \(HAL.text(device, kAudioObjectPropertyName))")
      } catch {
        log("\(id) failed: \(error)")
        problem = Effects.permission
        retryAt[id] = Date().addingTimeInterval(10)
      }
    }
    if Route.allowed, problem != nil { problem = nil }
    effects.leave(routes.values.reduce(into: Set()) { $0.formUnion($1.processes) })
  }

  /// The app a helper process works for, as macOS itself tracks it.
  private static func owner(_ pid: pid_t) -> NSRunningApplication? {
    let main = responsible?(pid) ?? pid
    return NSRunningApplication(processIdentifier: main > 0 ? main : pid) ?? NSRunningApplication(processIdentifier: pid)
  }
  private static let responsible: (@convention(c) (pid_t) -> pid_t)? = {
    guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
    return unsafeBitCast(f, to: (@convention(c) (pid_t) -> pid_t).self)
  }()
}
