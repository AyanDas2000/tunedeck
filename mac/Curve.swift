import SwiftUI

/// Lets a whole list of points animate at once.
struct Points: VectorArithmetic {
  var v: [Double]
  static var zero: Points { Points(v: []) }
  static func + (a: Points, b: Points) -> Points { mix(a, b, +) }
  static func - (a: Points, b: Points) -> Points { mix(a, b, -) }
  mutating func scale(by k: Double) { v = v.map { $0 * k } }
  var magnitudeSquared: Double { v.reduce(0) { $0 + $1 * $1 } }
  private static func mix(_ a: Points, _ b: Points, _ f: (Double, Double) -> Double) -> Points {
    Points(v: (0..<max(a.v.count, b.v.count)).map { f($0 < a.v.count ? a.v[$0] : 0, $0 < b.v.count ? b.v[$0] : 0) })
  }
}

/// Smooth line through every band. Heights are 0 (bottom) to 1 (top).
struct CurveShape: Shape {
  var points: Points
  var filled = false
  var animatableData: Points { get { points } set { points = newValue } }

  static func place(_ i: Int, _ h: Double, _ count: Int, _ r: CGRect) -> CGPoint {
    CGPoint(x: r.minX + r.width * (CGFloat(i) + 0.5) / CGFloat(max(count, 1)), y: r.maxY - r.height * h)
  }
  func path(in r: CGRect) -> Path {
    let p = points.v.enumerated().map { Self.place($0.offset, $0.element, points.v.count, r) }
    guard let first = p.first, let last = p.last else { return Path() }
    var path = Path()
    path.move(to: CGPoint(x: r.minX, y: first.y))
    path.addLine(to: first)
    for i in 1..<p.count {
      let mid = (p[i - 1].x + p[i].x) / 2 // level tangents, so the line never overshoots a band
      path.addCurve(to: p[i], control1: CGPoint(x: mid, y: p[i - 1].y), control2: CGPoint(x: mid, y: p[i].y))
    }
    path.addLine(to: CGPoint(x: r.maxX, y: last.y))
    if filled {
      path.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
      path.addLine(to: CGPoint(x: r.minX, y: r.maxY))
      path.closeSubpath()
    }
    return path
  }
}

/// Drag anywhere in a band's column to shape the sound. Sends once, on release.
struct CurveView: View {
  let control: Control
  let send: ([Int32]) -> Void
  @StateObject private var draft = Box<[Int32]?>(nil)
  @StateObject private var active = Box<Int?>(nil)
  @Environment(\.accessibilityReduceMotion) private var still

  private var low: Int32 { control.min ?? -5 }
  private var high: Int32 { control.max ?? 5 }
  private var values: [Int32] { draft.value ?? control.values }
  private func height(_ v: Int32) -> Double { Double(v - low) / Double(high - low) }
  private func signed(_ v: Int32) -> String { v > 0 ? "+\(v)" : "\(v)" }

  var body: some View {
    let bands = control.bands ?? []
    let unknown = control.note != nil && draft.value == nil
    VStack(spacing: Theme.Space.s) {
      GeometryReader { g in
        let area = CGRect(origin: .zero, size: g.size).insetBy(dx: 0, dy: 8)
        let points = Points(v: values.map(height))
        ZStack {
          Path { p in p.move(to: CGPoint(x: 0, y: area.midY)); p.addLine(to: CGPoint(x: g.size.width, y: area.midY)) }
            .stroke(Color.primary.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
          CurveShape(points: points, filled: true).fill(Theme.accent.opacity(unknown ? 0 : 0.14)).padding(.vertical, 8)
          CurveShape(points: points)
            .stroke(Theme.pick(unknown, Color.primary.opacity(0.25), Theme.accent), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            .padding(.vertical, 8)
          if !unknown {
            ForEach(Array(values.enumerated()), id: \.offset) { i, v in
              Circle().fill(Theme.accent)
                .frame(width: active.value == i ? 14 : 9, height: active.value == i ? 14 : 9)
                .position(CurveShape.place(i, height(v), values.count, area))
            }
          }
        }
        .animation(still || draft.value != nil ? nil : Theme.Motion.base, value: values)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
          .onChanged { d in
            let count = values.count
            guard count > 0 else { return }
            let i = active.value ?? min(max(Int(d.startLocation.x / g.size.width * CGFloat(count)), 0), count - 1)
            active.value = i
            // A plain click selects nothing, so it cannot change the sound by accident.
            guard draft.value != nil || abs(d.translation.height) > 3 else { return }
            var next = values
            let share = Double((area.maxY - d.location.y) / area.height)
            next[i] = min(max(low + Int32((share * Double(high - low)).rounded()), low), high)
            draft.value = next
          }
          .onEnded { _ in
            if let final = draft.value { send(final) }
            draft.value = nil
            active.value = nil
          })
      }
      .frame(height: 84)
      HStack(spacing: 0) {
        ForEach(Array(bands.enumerated()), id: \.offset) { i, band in
          VStack(spacing: 1) {
            Text(i < values.count && !unknown ? signed(values[i]) : " ")
              .font(.caption.weight(.medium)).foregroundStyle(Theme.pick(active.value == i, Theme.accent, .primary))
            Text(band).font(.caption2).foregroundStyle(Theme.quiet)
          }
          .monospacedDigit().frame(maxWidth: .infinity)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(band)
          .accessibilityValue(i < values.count ? signed(values[i]) : "")
          .accessibilityAdjustableAction { direction in
            guard i < values.count else { return }
            var next = values
            next[i] = min(max(next[i] + (direction == .increment ? 1 : -1), low), high)
            send(next)
          }
        }
      }
      if unknown, let note = control.note {
        Text("\(note) Drag to draw your own.").font(.caption).foregroundStyle(Theme.quiet)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }
}
