import SwiftUI

/// The Mac tab: where sound goes, which microphone is used, and how loud each app is.
struct MacView: View {
  @ObservedObject var sound: Sound
  @ObservedObject var mixer: Mixer
  let effects: Effects
  var body: some View {
    side("Output", sound.output, input: false, quiet: "speaker.fill", loud: "speaker.wave.3.fill")
    // Bluetooth devices have a tab of their own for this. With one of those playing, show the Mac's speakers.
    if let d = shaped {
      Card {
        ToneView(effects: effects, uid: d.uid, title: "Equalizer", about: about(d))
      }
      Card { WideView(effects: effects, uid: d.uid, about: about(d)) }
    }
    side("Microphone", sound.input, input: true, quiet: "mic", loud: "mic.fill")
    Card {
      Text("Apps").font(.headline)
      if mixer.blocked {
        Text("FineTune is controlling app volumes. Only one app can do that at a time.")
          .font(.callout).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
        Button { FineTune.app?.terminate() } label: { Text("Quit FineTune and use Tunedeck").frame(maxWidth: .infinity).frame(height: 30) }
          .buttonStyle(PickStyle(on: false))
      } else if mixer.rows.isEmpty {
        Text("No apps are open.").font(.callout).foregroundStyle(Theme.quiet)
      } else {
        ForEach(mixer.rows) { AppRow(row: $0, mixer: mixer, outputs: sound.output.devices) }
      }
      if let problem = mixer.problem, !mixer.blocked { Text(problem).font(.caption).foregroundStyle(.orange) }
    }
  }

  private func about(_ d: Sound.Device) -> String {
    d.id == sound.output.current ? "For \(d.name)." : "For \(d.name). You hear it when they are the output."
  }
  private var shaped: Sound.Device? {
    let wired = sound.output.devices.filter { !$0.bluetooth }
    return wired.first { $0.id == sound.output.current } ?? wired.first { $0.uid == "BuiltInSpeakerDevice" } ?? wired.first
  }
  private func side(_ title: String, _ s: Sound.Side, input: Bool, quiet: String, loud: String) -> some View {
    Card {
      Text(title).font(.headline)
      VStack(spacing: Theme.Space.xs) {
        ForEach(s.devices) { d in
          let on = d.id == s.current
          Button { sound.choose(d.id, input: input) } label: {
            HStack(spacing: Theme.Space.s) {
              Image(systemName: icon(d, input)).frame(width: 20)
              Text(d.name).lineLimit(1)
              Spacer(minLength: 0)
              if on { Image(systemName: "checkmark").font(.callout.weight(.semibold)) }
            }
            .padding(.horizontal, 10).frame(height: 32)
          }
          .buttonStyle(PickStyle(on: on))
        }
      }
      if let undone = sound.undone, undone.input == input {
        Label(undone.text, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
      }
      if let level = s.level {
        LevelSlider(name: "\(title) volume", quiet: quiet, loud: loud, level: level) { sound.level($0, input: input) }
      }
      if input, s.devices.first(where: { $0.id == s.current })?.bluetooth == true {
        Text("Music on this headset drops to call quality while an app uses its microphone.")
          .font(.caption).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
      }
    }
  }
  private func icon(_ d: Sound.Device, _ input: Bool) -> String {
    if d.name.localizedCaseInsensitiveContains("buds") { return "headphones" }
    if d.bluetooth { return "hifispeaker.fill" }
    return input ? "mic.fill" : "laptopcomputer"
  }
}

struct LevelSlider: View {
  let name, quiet, loud: String
  let level: Double
  let set: (Double) -> Void
  var body: some View {
    HStack(spacing: Theme.Space.s) {
      Image(systemName: quiet).foregroundStyle(Theme.quiet).frame(width: 20)
      Slider(value: Binding(get: { level }, set: set), in: 0...1).controlSize(.small).accessibilityLabel(name)
      Image(systemName: loud).foregroundStyle(Theme.quiet).frame(width: 20)
    }
  }
}

struct AppRow: View {
  let row: Mixer.Row
  @ObservedObject var mixer: Mixer
  let outputs: [Sound.Device]
  var body: some View {
    let rule = mixer.rule(row.id)
    VStack(spacing: Theme.Space.xs) {
      HStack(spacing: Theme.Space.s) {
        if let icon = row.icon { Image(nsImage: icon).resizable().frame(width: 20, height: 20) }
        Text(row.name).lineLimit(1)
        Spacer(minLength: Theme.Space.s)
        Menu {
          Button("Same as Mac") { mixer.change(row.id) { $0.output = nil } }
          Divider()
          ForEach(outputs) { d in Button(d.name) { mixer.change(row.id) { $0.output = d.uid } } }
        } label: {
          Text(rule.output.map { uid in outputs.first { $0.uid == uid }?.name ?? "Not connected" } ?? "Same as Mac")
            .font(.callout).lineLimit(1)
        }
        .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Output for \(row.name)")
      }
      HStack(spacing: Theme.Space.s) {
        Slider(value: Binding(get: { rule.level }, set: { v in mixer.change(row.id) { $0.level = v } }), in: 0...1)
          .controlSize(.small).accessibilityLabel("\(row.name) volume")
        Text("\(Int((rule.level * 100).rounded()))%").font(.callout).monospacedDigit().foregroundStyle(Theme.quiet).frame(width: 40, alignment: .trailing)
      }
    }
    .opacity(row.playing ? 1 : 0.7)
  }
}
