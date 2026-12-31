import SwiftUI

/// How the panel looks: where its colour comes from, and how the sound is drawn.
struct SettingsView: View {
  @ObservedObject var look: Look
  @ObservedObject var live: Live
  let access: Access
  var body: some View {
    Card {
      Text("Theme").fontWeight(.semibold)
      HStack(spacing: Theme.Space.s) {
        ForEach(Look.Mode.allCases) { m in
          Button { look.choose(m) } label: {
            VStack(spacing: Theme.Space.s) {
              Image(systemName: m.icon).font(.title3).frame(height: 20)
              Text(m.rawValue).font(.callout.weight(.medium))
            }
            .frame(maxWidth: .infinity).frame(height: 62)
          }
          .buttonStyle(PickStyle(on: look.mode == m))
        }
      }
      Text(look.note ?? about).font(.caption).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
      if look.locked != nil {
        Button { look.allow() } label: { Text("Allow the folder").fontWeight(.medium).padding(.horizontal, Theme.Space.m).frame(height: 30) }
          .buttonStyle(PickStyle(on: false))
      }
    }
    Card {
      Text("Sound visualization").fontWeight(.semibold)
      LazyVGrid(columns: [GridItem(spacing: Theme.Space.s), GridItem()], spacing: Theme.Space.s) {
        ForEach(Visual.allCases) { v in
          Button { live.choose(v) } label: {
            VStack(spacing: Theme.Space.s) {
              if v == .off { Image(systemName: "waveform.slash").font(.title3).frame(height: 30) } else {
                Canvas { g, size in v.draw(g, size, LiveView.sample(11)) }.frame(height: 30).padding(.horizontal, Theme.Space.m)
              }
              Text(v.rawValue).font(.callout.weight(.medium))
            }
            .frame(maxWidth: .infinity).frame(height: 72)
          }
          .buttonStyle(FrameStyle(on: live.style == v))
        }
      }
    }
    Card {
      HStack {
        Label("Open at login", systemImage: "power")
        Spacer()
        LoginSwitch(access: access)
      }
      LoginNote(access: access)
    }
  }
  private var about: String {
    switch look.mode {
    case .teal: return "Tunedeck's own colour."
    case .wallpaper: return "Follows your desktop picture."
    case .music: return "Follows the cover of the song that plays."
    }
  }
}

/// Marks the choice with an outline, so the preview inside keeps its own colour.
struct FrameStyle: ButtonStyle {
  let on: Bool
  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
    configuration.label
      .background(Theme.pick(on, Theme.hover, Theme.control), in: shape)
      .overlay { if on { shape.strokeBorder(Theme.accent, lineWidth: 2) } }
      .contentShape(Rectangle())
      .accessibilityAddTraits(on ? .isSelected : [])
  }
}
