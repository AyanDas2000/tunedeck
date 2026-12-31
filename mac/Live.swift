import CoreAudio
import SwiftUI

/// Listens to whatever this Mac plays, only while the panel is open. The sound itself is not touched, stored or sent.
final class Live: ObservableObject {
  @Published private(set) var running = false
  @Published private(set) var style = Visual(rawValue: UserDefaults.standard.string(forKey: "visual") ?? "") ?? .bars
  private var tap = AudioObjectID(0), mixer = AudioObjectID(0), proc: AudioDeviceIOProcID?
  private var view: UnsafeMutableRawPointer?
  private var output = AudioObjectID(0), rate = 0.0
  private var quietSince: Date?
  private var retryAt = Date.distantPast
  private var timer: Timer?
  var visible = false {
    didSet {
      timer?.invalidate()
      guard visible else { return close() }
      check()
      timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in self?.check() }
    }
  }

  private var asking = false
  /// Listens for a moment even if nothing plays, which is what makes macOS ask for permission.
  func ask(unlessOpen open: @escaping () -> Bool) {
    asking = true
    visible = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
      self?.asking = false
      if !open() { self?.visible = false }
    }
  }
  func choose(_ s: Visual) {
    style = s
    UserDefaults.standard.set(s.rawValue, forKey: "visual")
    if visible { check() }
  }
  func bars(_ n: Int, dt: Double) -> [Float] {
    var out = [Float](repeating: 0, count: n)
    if let view { td_view_read(view, &out, n, Float(min(max(dt, 0), 0.2))) }
    return out
  }

  private func check() {
    guard style != .off else { return close() }
    let me = HAL.ownProcess()
    let device = HAL.number(HAL.system, kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0))
    let playing = HAL.ids(HAL.system, kAudioHardwarePropertyProcessObjectList).contains {
      $0 != me && HAL.number($0, kAudioProcessPropertyIsRunningOutput, UInt32(0)) != 0
    }
    let now = HAL.number(device, kAudioDevicePropertyNominalSampleRate, Float64(0))
    if view != nil, device != output || now != rate { close() }
    if playing || asking {
      quietSince = nil
      if view == nil, device != 0, me != 0, now > 0, Date() > retryAt { open(device, now, me) }
    } else if view != nil {
      // Let the bars fall before letting go, and let the speaker sleep again.
      if quietSince == nil { quietSince = Date() }
      if Date().timeIntervalSince(quietSince!) > 1.5 { close() }
    }
  }

  private func open(_ device: AudioObjectID, _ rate: Double, _ me: AudioObjectID) {
    let wanted = CATapDescription(stereoGlobalTapButExcludeProcesses: [me])
    wanted.name = "Tunedeck live view"
    wanted.isPrivate = true
    wanted.muteBehavior = .unmuted
    let uid = HAL.text(device, kAudioDevicePropertyDeviceUID)
    (output, self.rate) = (device, rate)
    let parts: [String: Any] = [
      kAudioAggregateDeviceNameKey: "Tunedeck live view", kAudioAggregateDeviceUIDKey: "tunedeck.live." + UUID().uuidString,
      kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceMainSubDeviceKey: uid,
      kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]],
      kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: wanted.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
    ]
    guard AudioHardwareCreateProcessTap(wanted, &tap) == noErr,
          AudioHardwareCreateAggregateDevice(parts as CFDictionary, &mixer) == noErr, let v = td_view_new(Float(rate)) else { return failed() }
    view = v
    let code = AudioDeviceCreateIOProcIDWithBlock(&proc, mixer, nil) { _, input, _, output, _ in
      for b in UnsafeMutableAudioBufferListPointer(output) { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
      guard let i = Pair(UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)), last: true) else { return }
      td_view_push(v, i.frames, i.left, i.right, i.step)
    }
    guard code == noErr, AudioDeviceStart(mixer, proc) == noErr else { return failed() }
    running = true
  }
  private func failed() {
    close()
    retryAt = Date().addingTimeInterval(5)
  }
  private func close() {
    if mixer != 0 {
      if let proc { AudioDeviceStop(mixer, proc); AudioDeviceDestroyIOProcID(mixer, proc) }
      AudioHardwareDestroyAggregateDevice(mixer)
    }
    if tap != 0 { AudioHardwareDestroyProcessTap(tap) }
    if let view { td_view_free(view) }
    (tap, mixer, proc, view, quietSince) = (0, 0, nil, nil, nil)
    if running { running = false }
  }
}

/// Ways to draw the sound. Bass sits in the middle and swells outwards, except in Columns, which runs from bass to treble.
enum Visual: String, CaseIterable, Identifiable {
  case bars = "Bars", wave = "Wave", dots = "Dots", columns = "Columns", strings = "Strings", off = "Off"
  var id: String { rawValue }
  /// `bands` runs from bass to treble.
  func draw(_ g: GraphicsContext, _ size: CGSize, _ bands: [Float]) {
    let half = bands.count, count = half * 2, gap = size.width / CGFloat(count)
    func level(_ i: Int) -> CGFloat { CGFloat(bands[i < half ? half - 1 - i : i - half]) }
    switch self {
    case .bars:
      let width = gap * 0.58
      for i in 0..<count {
        let v = level(i), h = max(width, v * size.height)
        let box = CGRect(x: gap * CGFloat(i) + (gap - width) / 2, y: (size.height - h) / 2, width: width, height: h)
        g.fill(Path(roundedRect: box, cornerRadius: width / 2), with: .style(Theme.accent.opacity(0.3 + 0.7 * Double(v))))
      }
    case .wave:
      let mid = size.height / 2
      // Two mirrored ribbons, the outer one softer and smoother.
      for (reach, spread, alpha) in [(1.0, 3, 0.28), (0.62, 1, 0.9)] as [(CGFloat, Int, Double)] {
        let heights = (0..<count).map { i -> CGFloat in
          let near = (max(0, i - spread)...min(count - 1, i + spread)).map(level)
          return max(1, near.reduce(0, +) / CGFloat(near.count) * mid * reach * 1.25).clamped(to: mid)
        }
        func side(_ sign: CGFloat) -> [CGPoint] {
          [CGPoint(x: 0, y: mid)] + heights.enumerated().map { CGPoint(x: gap * (CGFloat($0.offset) + 0.5), y: mid + sign * $0.element) } + [CGPoint(x: size.width, y: mid)]
        }
        var p = Path()
        p.move(to: CGPoint(x: 0, y: mid))
        for line in [side(-1), side(1).reversed()] {
          for i in 1..<line.count {
            let x = (line[i - 1].x + line[i].x) / 2
            p.addCurve(to: line[i], control1: CGPoint(x: x, y: line[i - 1].y), control2: CGPoint(x: x, y: line[i].y))
          }
        }
        g.fill(p, with: .style(Theme.accent.opacity(alpha)))
      }
    case .dots:
      let rows = 7, step = size.height / CGFloat(rows), dot = min(gap, step) * 0.56
      for i in 0..<count {
        for r in 0..<rows {
          let need = CGFloat(abs(r - rows / 2)) / CGFloat(rows / 2 + 1)
          let on = min(max((level(i) - need) * 4 + (need == 0 ? 0.35 : 0), 0), 1)
          let box = CGRect(x: gap * (CGFloat(i) + 0.5) - dot / 2, y: step * (CGFloat(r) + 0.5) - dot / 2, width: dot, height: dot)
          g.fill(Path(ellipseIn: box), with: .style(Theme.accent.opacity(0.12 + 0.88 * Double(on))))
        }
      }
    case .columns:
      // The classic equaliser: stacked blocks rising from the floor, brighter towards the top.
      let rows = 9, wide = size.width / CGFloat(half), step = size.height / CGFloat(rows)
      for i in 0..<half {
        let lit = CGFloat(bands[i]) * CGFloat(rows)
        for r in 0..<rows {
          let on = min(max(lit - CGFloat(r), r == 0 ? 0.5 : 0), 1)
          let box = CGRect(x: wide * CGFloat(i) + wide * 0.12, y: size.height - step * CGFloat(r + 1) + step * 0.15, width: wide * 0.76, height: step * 0.7)
          g.fill(Path(roundedRect: box, cornerRadius: min(1.5, step * 0.3)), with: .style(Theme.accent.opacity(0.1 + Double(on) * (0.45 + 0.45 * Double(r) / Double(rows - 1)))))
        }
      }
    case .strings:
      // Five strings held at both ends, each bent by the sound a little less than the one before.
      let mid = size.height / 2, soft = (0..<count).map { i -> CGFloat in
        let near = (max(0, i - 1)...min(count - 1, i + 1)).map(level)
        return near.reduce(0, +) / CGFloat(near.count)
      }
      for n in 0..<5 {
        let reach = mid * (1 - CGFloat(n) * 0.4)
        var points = [CGPoint(x: 0, y: mid)]
        for i in 0..<count {
          let side: CGFloat = i % 4 < 2 ? 1 : -1
          points.append(CGPoint(x: gap * (CGFloat(i) + 0.5), y: mid - side * soft[i] * reach * 0.94))
        }
        points.append(CGPoint(x: size.width, y: mid))
        var p = Path()
        p.move(to: points[0])
        for i in 1..<points.count {
          let x = (points[i - 1].x + points[i].x) / 2
          p.addCurve(to: points[i], control1: CGPoint(x: x, y: points[i - 1].y), control2: CGPoint(x: x, y: points[i].y))
        }
        g.stroke(p, with: .style(Theme.accent.opacity(n == 0 ? 1 : 0.55 - Double(n) * 0.08)), style: StrokeStyle(lineWidth: n == 0 ? 1.6 : 1, lineCap: .round, lineJoin: .round))
      }
    case .off: break
    }
  }
}
extension CGFloat { func clamped(to top: CGFloat) -> CGFloat { Swift.min(self, top) } }

struct LiveView: View {
  @ObservedObject var live: Live
  @ObservedObject var mixer: Mixer
  @StateObject private var last = Clock()
  @Environment(\.accessibilityReduceMotion) private var still
  final class Clock: ObservableObject { var at = Date() }
  static let half = 28
  /// A still example, for the settings and for pictures of the panel.
  static func sample(_ n: Int) -> [Float] {
    (0..<n).map { let x = Float($0) * 28 / Float(n); return max(0.06, (0.95 - x * 0.026) * abs(cos(x * 0.9) * 0.55 + 0.45)) }
  }
  private static let posed = CommandLine.arguments.contains("--snapshot")

  var body: some View {
    let names = mixer.rows.filter(\.playing).map(\.name)
    if live.style != .off {
      VStack(spacing: Theme.Space.xs) {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !live.running || still)) { time in
          Canvas { g, size in live.style.draw(g, size, Self.posed ? Self.sample(Self.half) : read(time.date)) }
        }
        .frame(height: 46)
        Text(names.isEmpty ? "Nothing playing" : "Playing: " + names.joined(separator: ", "))
          .font(.caption).foregroundStyle(Theme.quiet).lineLimit(1)
      }
      .frame(maxWidth: .infinity)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(names.isEmpty ? "Nothing playing" : "Playing: " + names.joined(separator: ", "))
    }
  }
  private func read(_ now: Date) -> [Float] {
    guard live.running, !still else { return [Float](repeating: 0, count: Self.half) }
    defer { last.at = now }
    return live.bars(Self.half, dt: now.timeIntervalSince(last.at))
  }
}
