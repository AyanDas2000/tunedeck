import AppKit
import ImageIO
import SwiftUI

/// The colours in use: accent, text on it, background top and bottom, buttons; light then dark, three numbers each.
struct Palette: Equatable {
  var v: [Float]
  static let teal: Palette = { var px: [UInt8] = [0, 140, 125, 255]; return Palette(pixels: &px) }()
  enum Part: Int { case accent = 0, on = 6, top = 12, bottom = 18, control = 24, hover = 30 }
  func color(_ part: Part, dark: Bool) -> Color {
    let i = part.rawValue + (dark ? 3 : 0)
    return Color(.sRGB, red: Double(v[i]), green: Double(v[i + 1]), blue: Double(v[i + 2]), opacity: 1)
  }
  func mixed(_ to: Palette, _ t: Float) -> Palette { Palette(v: zip(v, to.v).map { $0 + ($1 - $0) * t }) }
  init(v: [Float]) { self.v = v }
  init(pixels: inout [UInt8]) {
    v = [Float](repeating: 0, count: 36)
    td_palette(&pixels, pixels.count, &v)
  }
  /// Reads a picture small; the colours do not need detail.
  init?(picture: CGImageSource) {
    let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 96] as CFDictionary
    var px = [UInt8](repeating: 0, count: 64 * 64 * 4)
    guard let small = CGImageSourceCreateThumbnailAtIndex(picture, 0, options), let space = CGColorSpace(name: CGColorSpace.sRGB),
          let c = CGContext(data: &px, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    c.draw(small, in: CGRect(x: 0, y: 0, width: 64, height: 64))
    self.init(pixels: &px)
  }
}

private struct PaletteKey: EnvironmentKey { static let defaultValue = Palette.teal }
extension EnvironmentValues {
  var palette: Palette {
    get { self[PaletteKey.self] }
    set { self[PaletteKey.self] = newValue }
  }
}
/// A colour of the palette in use, looked up when drawn, so every view follows a change.
/// The strengths of card and quiet text match `palette.rs`, which checks that text on them is readable.
struct Paint: ShapeStyle {
  enum Kind { case accent, on, card, control, hover, quiet }
  let kind: Kind
  func resolve(in e: EnvironmentValues) -> Color {
    let dark = e.colorScheme == .dark, accent = e.palette.color(.accent, dark: dark)
    switch kind {
    case .accent: return accent
    case .on: return e.palette.color(.on, dark: dark)
    case .card: return .white.opacity(dark ? 0.07 : 0.5)
    case .control: return e.palette.color(.control, dark: dark)
    case .hover: return e.palette.color(.hover, dark: dark)
    case .quiet: return (dark ? Color.white : .black).opacity(0.77)
    }
  }
}

/// Chooses the palette: the app's teal, the desktop picture, or the cover of the song that plays.
/// Looks only while the panel is open.
final class Look: ObservableObject {
  enum Mode: String, CaseIterable, Identifiable {
    case teal = "Teal", wallpaper = "Wallpaper", music = "Music"
    var id: String { rawValue }
    var icon: String { self == .teal ? "circle.lefthalf.filled" : self == .wallpaper ? "photo" : "music.note" }
  }
  @Published private(set) var palette = Palette.teal
  @Published private(set) var mode = Mode(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .teal
  @Published private(set) var note: String?
  /// The desktop picture sits in a folder macOS keeps from us until it is picked by hand.
  @Published private(set) var locked: URL?
  var log: (String) -> Void = { _ in }
  private var target = Palette.teal, seen = "", busy = false, fixed = false
  private var fade: Timer?, timer: Timer?
  private let work = DispatchQueue(label: "tunedeck.look")
  private static let covers = ["scdn.co", "spotifycdn.com", "ytimg.com", "googleusercontent.com", "ggpht.com"]

  init() {
    if mode != .teal, let old = UserDefaults.standard.array(forKey: "theme.last") as? [Double], old.count == 36 {
      palette = Palette(v: old.map(Float.init))
      target = palette
    }
    DistributedNotificationCenter.default().addObserver(forName: .init("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main) { [weak self] _ in
      if self?.visible == true { self?.check() }
    }
  }
  var visible = false {
    didSet {
      timer?.invalidate()
      guard visible else { return }
      check()
      timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.check() }
    }
  }
  func choose(_ m: Mode, save: Bool = true) {
    if save { UserDefaults.standard.set(m.rawValue, forKey: "theme") }
    (mode, note, seen, locked) = (m, nil, "", nil)
    check()
  }
  /// Picking the folder in the system's own window is what gives access to it.
  func allow() {
    guard let url = locked else { return }
    let ask = NSOpenPanel()
    (ask.canChooseDirectories, ask.canChooseFiles) = (true, false)
    ask.directoryURL = url.deletingLastPathComponent()
    ask.prompt = "Allow"
    ask.message = "Allow Tunedeck to read the folder with your desktop picture."
    NSApp.activate(ignoringOtherApps: true)
    ask.begin { [weak self] _ in self?.check() }
  }
  /// For pictures of the panel.
  func show(_ p: Palette) { (palette, target, fixed) = (p, p, true) }

  private func check() {
    guard !fixed else { return }
    guard mode != .teal else { return go(.teal) }
    guard !busy else { return }
    busy = true
    let mode = mode, seen = seen
    let wall = NSScreen.main.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }
    let open = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    work.async { [weak self] in
      let found = mode == .wallpaper ? Self.wallpaper(wall, seen) : Self.cover(open, seen)
      DispatchQueue.main.async {
        guard let self else { return }
        self.busy = false
        self.log("\(mode.rawValue) looked: \(found.palette == nil ? "no colour" : "ok") \(found.note ?? "")")
        guard self.mode == mode else { return self.check() }
        if self.note != found.note { self.note = found.note }
        if self.locked != found.locked { self.locked = found.locked }
        guard let p = found.palette else { return }
        self.seen = found.key
        self.log("\(mode.rawValue): " + p.v.prefix(6).map { String(Int($0 * 255)) }.joined(separator: ","))
        UserDefaults.standard.set(p.v.map(Double.init), forKey: "theme.last")
        self.go(p)
      }
    }
  }
  private struct Found { var palette: Palette?, key = "", note: String?, locked: URL? }

  private static func wallpaper(_ url: URL?, _ seen: String) -> Found {
    guard let url else { return Found(note: "No desktop picture to read.") }
    let changed = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0
    let key = "\(url.path) \(changed)"
    if key == seen { return Found() }
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let p = Palette(picture: source) else {
      return Found(note: "macOS keeps this desktop picture private. Allow its folder once to use its colours.", locked: url)
    }
    return Found(palette: p, key: key)
  }

  private static func cover(_ open: Set<String>, _ seen: String) -> Found {
    var denied: String?
    for (app, id, script) in [
      ("Spotify", "com.spotify.client", "if player state is playing then return artwork url of current track"),
      ("Kaset", "", "return get player info"),
    ] where id.isEmpty ? NSWorkspace.shared.runningApplications.contains(where: { $0.localizedName == app }) : open.contains(id) {
      let (text, refused) = ask(app, script)
      if refused { denied = "Allow Tunedeck to ask \(app) for the cover: System Settings, Privacy & Security, Automation." }
      guard let address = app == "Kaset" ? kaset(text) : text, let url = URL(string: address), url.scheme == "https",
            let host = url.host, covers.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { continue }
      if address == seen { return Found() }
      guard let data = fetch(url), let source = CGImageSourceCreateWithData(data as CFData, nil), let p = Palette(picture: source) else {
        return Found(note: "The cover did not load.")
      }
      return Found(palette: p, key: address)
    }
    return Found(note: denied ?? "Follows the cover when Spotify or Kaset plays.")
  }
  private static func kaset(_ text: String) -> String? {
    var art: String?, playing = false
    func walk(_ o: Any) {
      if let d = o as? [String: Any] {
        for (k, v) in d {
          if k.lowercased() == "isplaying", v as? Bool == true { playing = true }
          if let s = v as? String, s.hasPrefix("https"), ["art", "thumb", "cover"].contains(where: k.lowercased().contains) { art = art ?? s } else { walk(v) }
        }
      }
    }
    if let o = try? JSONSerialization.jsonObject(with: Data(text.utf8)) { walk(o) }
    return playing ? art : nil
  }
  /// In a helper process, so a permission question or a stuck player cannot freeze the panel.
  private static func ask(_ app: String, _ script: String) -> (String, refused: Bool) {
    let p = Process(), out = Pipe(), err = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    p.arguments = ["-e", "with timeout of 60 seconds", "-e", "tell application \"\(app)\"", "-e", script, "-e", "end tell", "-e", "end timeout"]
    (p.standardOutput, p.standardError) = (out, err)
    guard (try? p.run()) != nil else { return ("", false) }
    let text = out.fileHandleForReading.readDataToEndOfFile(), wrong = err.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (String(decoding: text, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), String(decoding: wrong, as: UTF8.self).contains("-1743"))
  }
  private static func fetch(_ url: URL) -> Data? {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForResource = 6
    let done = DispatchSemaphore(value: 0)
    var data: Data?
    let session = URLSession(configuration: config)
    session.dataTask(with: url) { d, r, _ in
      if (r as? HTTPURLResponse)?.statusCode == 200, let d, d.count < 8_000_000 { data = d }
      done.signal()
    }.resume()
    done.wait()
    session.finishTasksAndInvalidate()
    return data
  }

  /// Fades over most of a second, or at once with Reduce Motion or a closed panel.
  private func go(_ to: Palette) {
    guard to != target else { return }
    target = to
    fade?.invalidate()
    guard visible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return palette = to }
    let from = palette, start = Date()
    fade = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] t in
      let x = min(Float(Date().timeIntervalSince(start) / 0.8), 1)
      self?.palette = x >= 1 ? to : from.mixed(to, x * x * (3 - 2 * x))
      if x >= 1 { t.invalidate() }
    }
  }
}

/// Gives a view and everything in it the palette, on a background of its colour.
struct Themed: ViewModifier {
  @ObservedObject var look: Look
  @Environment(\.colorScheme) private var scheme
  func body(content: Content) -> some View {
    let dark = scheme == .dark, p = look.palette
    content
      .background(LinearGradient(colors: [p.color(.top, dark: dark), p.color(.bottom, dark: dark)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
      .tint(p.color(.accent, dark: dark))
      .environment(\.palette, p)
  }
}
