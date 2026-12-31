import CoreAudio
import IOBluetooth
import SwiftUI

struct Panel: View {
  @ObservedObject var devices: Devices
  @StateObject private var settings: Box<Bool>
  @StateObject private var height = Box(CGFloat(UserDefaults.standard.object(forKey: "panel.height") as? Double ?? 420))
  init(devices: Devices, settings: Bool = false) {
    self.devices = devices
    _settings = StateObject(wrappedValue: Box(settings))
  }
  var body: some View {
    VStack(spacing: 0) {
      ScrollView(showsIndicators: false) {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
          HStack(spacing: Theme.Space.s) {
            Tab(icon: "laptopcomputer", name: "Mac", on: !settings.value && devices.current == nil) { pick("mac") }
            ForEach(devices.links) { link in
              Tab(icon: link.icon, name: link.shortName, on: !settings.value && link === devices.current) { pick(link.id) }
            }
          }
          LiveView(live: devices.live, mixer: devices.mixer)
          BluetoothNote(access: devices.access)
          if settings.value {
            SettingsView(look: devices.look, live: devices.live, access: devices.access)
          } else if let link = devices.current {
            DeviceView(link: link, effects: devices.effects, sound: devices.sound).id(link.id)
          } else {
            MacView(sound: devices.sound, mixer: devices.mixer, effects: devices.effects)
          }
        }
        .background(GeometryReader { g in
          Color.clear.onAppear { height.value = g.size.height }
            .onChange(of: g.size.height) { _, h in
              height.value = h
              UserDefaults.standard.set(Double(h), forKey: "panel.height")
            }
        })
      }
      .scrollBounceBehavior(.basedOnSize)
      .defaultScrollAnchor(CommandLine.arguments.contains("--scrolled") ? .bottom : .top)
      .frame(height: min(height.value, (NSScreen.main?.visibleFrame.height ?? 800) - 88))
      // Shaped like the tabs on top and the cards below, so whatever scrolls past the edge keeps round corners.
      .clipShape(UnevenRoundedRectangle(topLeadingRadius: Theme.Radius.control, bottomLeadingRadius: Theme.Radius.card,
                                        bottomTrailingRadius: Theme.Radius.card, topTrailingRadius: Theme.Radius.control, style: .continuous))
      .padding([.horizontal, .top], Theme.Space.m)
      // Same width, height and spacing as the tabs at the top, so the panel closes the way it opens.
      HStack(spacing: Theme.Space.s) {
        footer(settings.value ? "Done" : "Settings", settings.value ? "checkmark" : "gearshape") { settings.value.toggle() }
        footer("Quit", "power") { NSApp.terminate(nil) }
      }
      .padding(Theme.Space.m)
    }
    .frame(width: 360)
    .modifier(Themed(look: devices.look))
    .onAppear { devices.panelOpened() }
    .onDisappear { devices.panelClosed(); settings.value = false }
  }
  private func footer(_ name: String, _ icon: String, _ act: @escaping () -> Void) -> some View {
    Button(action: act) {
      HStack(spacing: Theme.Space.s) { Image(systemName: icon); Text(name).fontWeight(.medium) }.frame(maxWidth: .infinity).frame(height: 34)
    }
    .buttonStyle(PickStyle(on: false))
  }
  private func pick(_ tab: String) {
    settings.value = false
    devices.selected = tab
    UserDefaults.standard.set(tab, forKey: "tab")
  }
}

/// Icon and short name for a device: headphones and speakers look different at a glance.
extension Link {
  var icon: String {
    let worn = [kBluetoothDeviceClassMinorAudioHeadset, kBluetoothDeviceClassMinorAudioHandsFree, kBluetoothDeviceClassMinorAudioHeadphones]
      .contains { Int($0) == Int(device.deviceClassMinor) }
    return state.controls.contains { $0.id == "noise" } || name.localizedCaseInsensitiveContains("buds") || (!tested && worn) ? "headphones" : "hifispeaker.fill"
  }
  var shortName: String { name.components(separatedBy: " ").first ?? name }
}

struct Tab: View {
  let icon, name: String
  let on: Bool
  let pick: () -> Void
  var body: some View {
    Button(action: pick) {
      HStack(spacing: Theme.Space.s) {
        Image(systemName: icon)
        Text(name).fontWeight(.medium).lineLimit(1)
      }
      .frame(maxWidth: .infinity).frame(height: 34)
      .foregroundStyle(Theme.pick(on, Color.primary, Theme.quiet))
      .background(Theme.pick(on, Theme.hover, Color.clear), in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}

struct DeviceView: View {
  @ObservedObject var link: Link
  let effects: Effects
  @ObservedObject var sound: Sound
  private func controls(_ kinds: String...) -> [Control] { link.state.controls.filter { kinds.contains($0.kind) } }
  /// The buds' three tone sliders belong to Dynamic sound, so they sit under its switch when there is a real equaliser too.
  private var mainCurves: [Control] {
    let all = controls("curve")
    return all.count > 1 ? all.filter { $0.id != "tone" } : all
  }
  private func value(_ id: String) -> Int32? { link.state.controls.first { $0.id == id }?.values.first }

  var body: some View {
    HStack(alignment: .firstTextBaseline) {
      VStack(alignment: .leading, spacing: 2) {
        Text(link.name).font(.title3.weight(.semibold)).lineLimit(1)
        Text(status).font(.callout).foregroundStyle(Theme.quiet)
      }
      Spacer()
      if let battery = link.state.battery { Battery(level: battery, charging: link.state.charging) }
    }
    .padding(.horizontal, Theme.Space.xs)

    if let level = sound.levels[link.output] {
      Card {
        LevelSlider(name: "\(link.name) volume", quiet: "speaker.fill", loud: "speaker.wave.3.fill", level: level) { sound.level($0, of: link.output) }
      }
    }

    if link.tested, case .failed(let message) = link.phase {
      Card {
        Text(message)
        Button { link.connect() } label: { Text("Reconnect").frame(maxWidth: .infinity).frame(height: 30) }
          .buttonStyle(PickStyle(on: true))
      }
    } else if link.tested, link.state.controls.isEmpty {
      ForEach([84, 180, 120], id: \.self) { h in
        RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.card).frame(height: h)
      }
    } else {
      ready
    }
  }

  private var status: String {
    if !link.tested {
      if !link.state.controls.isEmpty { return "New model, detected settings" }
      return link.phase == .connecting ? "New model, checking" : "New model, basic controls"
    }
    return switch link.phase {
    case .ready: link.state.controls.isEmpty ? "Reading its settings" : "Connected"
    case .failed: "Not connected"
    default: link.state.controls.isEmpty ? "Connecting" : "Updating"
    }
  }

  @ViewBuilder private var ready: some View {
    if let error = link.state.error {
      Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
        .padding(.horizontal, Theme.Space.xs)
    }
    ForEach(controls("modes")) { c in Card { Modes(control: c) { link.set(c.id, [$0]) } } }
    let shaped = !controls("curve").isEmpty
    if shaped || !controls("profiles").isEmpty { Card {
      ForEach(controls("profiles")) { c in
        HStack {
          Text(c.label).font(.headline)
          Spacer()
          Text(c.options?.first { $0.value == c.values.first }?.label ?? "").foregroundStyle(Theme.quiet)
        }
      }
      if controls("profiles").isEmpty { Text("Sound").font(.headline) }
      ForEach(mainCurves) { c in CurveView(control: c) { link.set(c.id, $0) } }
      ForEach(controls("profiles")) { c in Profiles(control: c) { link.set(c.id, [$0]) } }
    } }
    if !shaped { Card { ToneView(effects: effects, uid: link.output) } }
    Card { WideView(effects: effects, uid: link.output, worn: link.icon == "headphones", clash: value("spatial") == 1) }
    let toggles = controls("toggle"), menus = controls("menu")
    let voice = toggles.filter { $0.id.hasPrefix("say_") }
    if !menus.isEmpty || !toggles.isEmpty { Card {
      ForEach(menus) { c in
        HStack {
          Label(c.label, systemImage: "timer")
          Spacer()
          Picker(c.label, selection: Binding(get: { c.values.first ?? 0 }, set: { link.set(c.id, [$0]) })) {
            ForEach(c.options ?? [], id: \.self) { Text($0.label).tag($0.value) }
            if let v = c.values.first, !(c.options ?? []).contains(where: { $0.value == v }) { Text("\(v) min").tag(v) }
          }
          .labelsHidden().fixedSize()
        }
      }
      ForEach(toggles.filter { !$0.id.hasPrefix("say_") }) { c in
        row(c)
        if c.id == "dynamic", c.values.first == 1, controls("curve").count > 1 {
          ForEach(controls("curve").filter { $0.id == "tone" }) { t in CurveView(control: t) { link.set(t.id, $0) } }
        }
      }
      if !voice.isEmpty {
        DisclosureGroup {
          VStack(spacing: Theme.Space.s) { ForEach(voice) { row($0) } }.padding(.top, Theme.Space.s)
        } label: { Text("Voice prompts") }
      }
    } }
  }

  private func row(_ c: Control) -> some View {
    HStack {
      if let icon = c.icon, !icon.isEmpty { Label(c.label, systemImage: icon) } else { Text(c.label) }
      Spacer()
      Toggle(c.label, isOn: Binding(get: { c.values.first == 1 }, set: { link.set(c.id, [$0 ? 1 : 0]) }))
        .labelsHidden().toggleStyle(SwitchStyle())
    }
  }
}

/// Equaliser, bass and treble run by the Mac, for outputs that have none of their own.
struct ToneView: View {
  @ObservedObject var effects: Effects
  let uid: String
  var title = "Sound"
  var about = "For music playing from this Mac."
  var body: some View {
    let shape = effects.shape(uid)
    HStack {
      Text(title).font(.headline).lineLimit(1)
      Spacer()
      Text(shape.profile).foregroundStyle(Theme.quiet)
    }
    CurveView(control: Control(kind: "curve", id: "mac", label: "Sound curve", values: shape.curve, bands: Shaping.bands, min: -8, max: 8)) { v in
      effects.change(uid) { ($0.curve, $0.mine) = (v, v) }
    }
    LazyVGrid(columns: [GridItem(spacing: Theme.Space.s), GridItem()], spacing: Theme.Space.s) {
      ForEach(Shaping.profiles, id: \.name) { p in tile(p.name, p.icon, on: shape.profile == p.name) { effects.change(uid) { $0.curve = p.curve } } }
      tile("My sound", "hand.draw", on: shape.profile == "My sound") { effects.change(uid) { s in s.mine.map { s.curve = $0 } } }
        .disabled(shape.mine == nil && shape.profile != "My sound").help("Drag the curve to make your own")
    }
    knob("Bass", shape.bass) { v in effects.change(uid) { $0.bass = v } }
    knob("Treble", shape.treble) { v in effects.change(uid) { $0.treble = v } }
    EffectNote(effects: effects, uid: uid, about: about)
  }
  private func tile(_ name: String, _ icon: String, on: Bool, _ pick: @escaping () -> Void) -> some View {
    Button(action: pick) {
      HStack(spacing: Theme.Space.s) {
        Image(systemName: icon).frame(width: 20)
        Text(name).lineLimit(1)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 10).frame(height: 34)
    }
    .buttonStyle(PickStyle(on: on))
  }
  private func knob(_ name: String, _ value: Double, _ set: @escaping (Double) -> Void) -> some View {
    HStack(spacing: Theme.Space.s) {
      Text(name).frame(width: 48, alignment: .leading)
      Slider(value: Binding(get: { value }, set: { set($0.rounded()) }), in: -10...10).controlSize(.small).accessibilityLabel(name)
      Text(value > 0 ? "+\(Int(value))" : "\(Int(value))").font(.callout).monospacedDigit().foregroundStyle(Theme.quiet).frame(width: 28, alignment: .trailing)
    }
  }
}

struct WideView: View {
  @ObservedObject var effects: Effects
  let uid: String
  var worn = false
  var about = "For music playing from this Mac."
  /// The device's own 3D effect is on as well.
  var clash = false
  var body: some View {
    let shape = effects.shape(uid)
    HStack {
      Label("Wide stereo", systemImage: "arrow.left.and.right")
      Spacer()
      Toggle("Wide stereo", isOn: Binding(get: { shape.wide }, set: { on in effects.change(uid) { ($0.wide, $0.worn) = (on, worn) } }))
        .labelsHidden().toggleStyle(SwitchStyle())
    }
    if shape.wide {
      HStack(spacing: Theme.Space.s) {
        Text("Subtle").font(.callout).foregroundStyle(Theme.quiet)
        Slider(value: Binding(get: { shape.width }, set: { v in effects.change(uid) { $0.width = v } }), in: 1...10)
          .controlSize(.small).accessibilityLabel("Width")
        Text("Wide").font(.callout).foregroundStyle(Theme.quiet)
      }
      if clash {
        Text("3D audio is on too. The two together can sound hollow; try one at a time.")
          .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
      }
    }
    EffectNote(effects: effects, uid: uid, about: about)
  }
}

struct EffectNote: View {
  @ObservedObject var effects: Effects
  let uid: String
  var about = "For music playing from this Mac."
  var body: some View {
    if let problem = effects.problem, !effects.shape(uid).neutral {
      Text(problem).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
    } else {
      Text(about).font(.caption).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
    }
  }
}

struct Battery: View {
  let level: Int
  let charging: Bool
  var body: some View {
    HStack(spacing: Theme.Space.s) {
      if charging { Image(systemName: "bolt.fill").font(.caption).foregroundStyle(Theme.accent) }
      Text("\(level)%").font(.title3.weight(.semibold)).monospacedDigit()
      Capsule().fill(Theme.hover).frame(width: 36, height: 6).overlay(alignment: .leading) {
        Capsule().fill(Theme.pick(level <= 20, Color.red, Theme.accent)).frame(width: max(6, 36 * CGFloat(level) / 100))
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Battery \(level) percent\(charging ? ", charging" : "")")
  }
}

/// Big tiles. Options sharing a group are one tile, with its levels below while it is active.
struct Modes: View {
  let control: Control
  let pick: (Int32) -> Void
  var body: some View {
    let all = control.options ?? []
    let now = all.first { $0.value == control.values.first }
    let tiles = all.enumerated().filter { i, o in o.group.isEmpty || all.firstIndex { $0.group == o.group } == i }.map(\.element)
    Text(control.label).font(.headline)
    HStack(spacing: Theme.Space.s) {
      ForEach(tiles, id: \.self) { o in
        let on = o.group.isEmpty ? now == o : now?.group == o.group
        Button { if !on { pick(o.value) } } label: {
          VStack(spacing: 6) {
            Image(systemName: o.icon).font(.title3).frame(height: 22)
            Text(o.group.isEmpty ? o.label : o.group).font(.callout.weight(.medium)).lineLimit(1).minimumScaleFactor(0.85)
          }
          .frame(maxWidth: .infinity).frame(height: 62)
        }
        .buttonStyle(PickStyle(on: on))
      }
    }
    if let group = now?.group, !group.isEmpty {
      Picker("Strength", selection: Binding(get: { control.values.first ?? 0 }, set: pick)) {
        ForEach(all.filter { $0.group == group }, id: \.self) { Text($0.label).tag($0.value) }
      }
      .pickerStyle(.segmented).labelsHidden()
    }
  }
}

struct Profiles: View {
  let control: Control
  let pick: (Int32) -> Void
  var body: some View {
    let all = control.options ?? []
    let shown = all.filter(\.group.isEmpty), grouped = all.filter { !$0.group.isEmpty }
    let now = control.values.first
    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
      ForEach(shown, id: \.self) { o in
        Button { pick(o.value) } label: {
          HStack(spacing: Theme.Space.s) {
            Image(systemName: o.icon).frame(width: 18)
            Text(o.label).lineLimit(1)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 10).frame(height: 34)
        }
        .buttonStyle(PickStyle(on: o.value == now))
      }
      if let title = grouped.first?.group {
        let active = grouped.first { $0.value == now }
        Menu {
          ForEach(grouped, id: \.self) { o in Button(o.label) { pick(o.value) } }
        } label: {
          HStack(spacing: Theme.Space.s) {
            Image(systemName: "ellipsis").frame(width: 18)
            Text(active?.label ?? title).lineLimit(1)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 10).frame(height: 34)
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(PickStyle(on: active != nil))
      }
    }
  }
}
