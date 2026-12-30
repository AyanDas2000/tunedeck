import SwiftUI

enum Theme {
  static let accent = Paint(kind: .accent), onAccent = Paint(kind: .on)
  static let card = Paint(kind: .card), control = Paint(kind: .control), hover = Paint(kind: .hover)
  static let quiet = Paint(kind: .quiet)

  enum Space { static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16 }
  enum Radius { static let control: CGFloat = 8, card: CGFloat = 12 }
  enum Motion {
    static let fast = Animation.timingCurve(0.2, 0, 0, 1, duration: 0.16)
    static let base = Animation.timingCurve(0.2, 0, 0, 1, duration: 0.24)
  }

  static func pick(_ first: Bool, _ a: some ShapeStyle, _ b: some ShapeStyle) -> AnyShapeStyle { first ? AnyShapeStyle(a) : AnyShapeStyle(b) }
}

/// Stands in for `@State`, whose macro plugin ships only with full Xcode.
final class Box<T>: ObservableObject {
  @Published var value: T
  init(_ value: T) { self.value = value }
}

struct Card<Content: View>: View {
  @ViewBuilder let content: Content
  var body: some View {
    VStack(alignment: .leading, spacing: Theme.Space.m) { content }
      .padding(Theme.Space.m)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
  }
}

/// A button that fills with the accent while its option is the active one.
struct PickStyle: ButtonStyle {
  let on: Bool
  func makeBody(configuration: Configuration) -> some View { Face(on: on, configuration: configuration) }
  private struct Face: View {
    let on: Bool
    let configuration: Configuration
    @StateObject private var hover = Box(false)
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
      configuration.label
        .foregroundStyle(Theme.pick(on, Theme.onAccent, Color.primary))
        .background(Theme.pick(on, Theme.accent, hover.value ? Theme.hover : Theme.control),
                    in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        .contentShape(Rectangle())
        .scaleEffect(configuration.isPressed && !still ? 0.97 : 1)
        .animation(still ? nil : Theme.Motion.fast, value: configuration.isPressed)
        .animation(still ? nil : Theme.Motion.fast, value: on)
        .onHover { hover.value = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
  }
}

/// A switch that keeps the accent even when the panel is not the active window.
struct SwitchStyle: ToggleStyle {
  @Environment(\.accessibilityReduceMotion) private var still
  func makeBody(configuration: Configuration) -> some View {
    Button { configuration.isOn.toggle() } label: {
      Capsule().fill(Theme.pick(configuration.isOn, Theme.accent, Color.primary.opacity(0.18)))
        .frame(width: 34, height: 20)
        .overlay(alignment: configuration.isOn ? .trailing : .leading) {
          Circle().fill(.white).padding(2)
        }
        .animation(still ? nil : Theme.Motion.fast, value: configuration.isOn)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
  }
}
