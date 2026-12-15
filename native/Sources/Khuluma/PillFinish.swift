import KhulumaCore
import SwiftUI

struct PillFinish: Equatable, Sendable, EnvironmentKey {
  static let defaultValue = PillFinish()
  let edge: HUDBorder
  let colour: String
  let mono: Bool

  init(_ hud: AppSettings.HUD = .init()) {
    edge = hud.border
    colour = hud.borderColour
    mono = hud.palette == .monochrome
  }

  static func tint(_ hex: String) -> Color {
    let rgb = UInt32(hex.dropFirst(), radix: 16) ?? 0xE8643E
    return Color(.sRGB, red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                 blue: Double(rgb & 255) / 255)
  }
}

extension EnvironmentValues {
  var pillFinish: PillFinish {
    get { self[PillFinish.self] }
    set { self[PillFinish.self] = newValue }
  }
}

struct DotMatrixPill: ViewModifier {
  var sent = false
  var fixed = true
  @Environment(\.pillFinish) private var finish
  @Environment(\.colorScheme) private var scheme

  func body(content: Content) -> some View {
    let tint = finish.mono ? Color(red: 0.79, green: 0.84, blue: 0.9)
      : sent ? Color(red: 0.37, green: 0.85, blue: 0.57) : PillFinish.tint(finish.colour)
    content.fixedSize(horizontal: fixed, vertical: fixed)
      .environment(\.colorScheme, .dark)
      .background(PillLighting(edge: finish.edge, tint: tint, light: scheme == .light,
                               intensity: finish.mono ? 0.78 : sent ? 0.88 : 1))
  }
}

// Separate interior light (over a dark surface) from the halo on the desktop.
private struct PillLighting: View {
  let edge: HUDBorder
  let tint: Color
  let light: Bool
  let intensity: Double
  private var inside: Double { intensity * (light ? 0.68 : 1) }
  private var outside: Double { intensity * (light ? 0.38 : 1) }
  private let shape = Capsule()
  private let matte = Color(red: 0.055, green: 0.055, blue: 0.065).opacity(0.96)

  @ViewBuilder var body: some View {
    switch edge {
    case .solid:
      let weight = intensity * (light ? 0.65 : 1)
      shape.fill(matte)
        .shadow(color: .black.opacity(light ? 0.22 : 0.30), radius: 8, y: 3)
        .overlay(shape.strokeBorder(LinearGradient(colors: [tint.opacity(0.62 * weight), tint.opacity(0.38 * weight)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
    case .outer:
      ZStack {
        shape.fill(tint.opacity(0.20 * outside)).blur(radius: 7.5)
        shape.fill(tint.opacity(0.30 * outside)).blur(radius: 3.6)
        shape.fill(matte).shadow(color: .black.opacity(light ? 0.16 : 0.24), radius: 5, y: 2)
        shape.strokeBorder(tint.opacity(0.30 * outside), lineWidth: 0.6)
      }
    case .inner:
      shape.fill(matte
        .shadow(.inner(color: tint.opacity(0.28 * inside), radius: 6.8))
        .shadow(.inner(color: tint.opacity(0.30 * inside), radius: 2.6)))
        .overlay(shape.strokeBorder(tint.opacity(0.22 * inside), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.24), radius: 6, y: 2)
    case .recessed:
      well
    }
  }

  private var well: some View {
    let floor = LinearGradient(colors: [Color(white: 0.025), Color(white: 0.075)], startPoint: .top, endPoint: .bottom)
    let bevel = LinearGradient(colors: [.black.opacity(light ? 0.32 : 0.72), .white.opacity(0.05),
                                         .white.opacity(light ? 0.65 : 0.22)], startPoint: .top, endPoint: .bottom)
    return ZStack {
      shape.fill(floor
        .shadow(.inner(color: .black.opacity(0.88), radius: 3.2, y: 2.2))
        .shadow(.inner(color: .black.opacity(0.95), radius: 0.8, y: 0.8)))
        .shadow(color: .black.opacity(light ? 0.14 : 0.42), radius: light ? 1.5 : 2.5, y: light ? -0.5 : 1)
      ZStack {
        shape.stroke(tint.opacity(0.26 * inside), lineWidth: 3.5).blur(radius: 2.8)
        shape.stroke(tint.opacity(0.32 * inside), lineWidth: 0.8).offset(y: -0.4).blur(radius: 0.35)
      }.clipShape(shape)
        .mask(LinearGradient(colors: [.clear, .white], startPoint: .center, endPoint: .bottom))
      shape.inset(by: -0.4).stroke(bevel, lineWidth: 0.75)
    }
  }
}
