import SwiftUI
import AppKit

// Frozen reference before border preferences.
private struct DotMatrixPill: ViewModifier {
  func body(content: Content) -> some View {
    content
      // As `RecordingHUDView.pill(fits:)`: the capsule follows its ideal size,
      // so a horizontal timer beside the dots never wraps when the pill comes
      // back from a narrow upright one.
      .fixedSize()
      .background(Capsule().fill(Color(red: 0.06, green: 0.06, blue: 0.07).opacity(0.96)))
      .overlay(Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
      .shadow(color: .black.opacity(0.3), radius: 9, y: 3)
      .environment(\.colorScheme, .dark)
  }
}

// Each column is a 100 ms sample. Each row is a treatment, in gallery order.
// Keep the production modifier as the control, including its real shadow.
private enum Edge: Int, CaseIterable {
  case current, solid, outer, inner, recessed
  case diffuseOuter, diffuseInner, insetLip
  case sheen, halo, pool, well
}

// Separate interior light (over a dark surface) from the halo on the desktop.
private struct OpticalFinish: View {
  let edge: Edge
  let tint: Color
  let light: Bool
  let compact: Bool
  let intensity: Double
  private var inside: Double { intensity * (light ? 0.68 : 1) }
  private var outside: Double { intensity * (light ? 0.38 : 1) }
  private let shape = Capsule()
  private let matte = Color(red: 0.055, green: 0.055, blue: 0.065).opacity(0.96)

  @ViewBuilder var body: some View {
    switch edge {
    case .sheen:
      let weight = intensity * (light ? 0.65 : 1)
      shape.fill(matte)
        .shadow(color: .black.opacity(light ? 0.22 : 0.30), radius: 8, y: 3)
        .overlay(shape.strokeBorder(LinearGradient(colors: [tint.opacity(0.62 * weight), tint.opacity(0.38 * weight)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
    case .halo:
      ZStack {
        shape.fill(tint.opacity(0.20 * outside)).blur(radius: compact ? 7.5 : 9)
        shape.fill(tint.opacity(0.30 * outside)).blur(radius: compact ? 3.6 : 4)
        shape.fill(matte).shadow(color: .black.opacity(light ? 0.16 : 0.24), radius: 5, y: 2)
        shape.strokeBorder(tint.opacity(0.30 * outside), lineWidth: 0.6)
      }
    case .pool:
      shape.fill(matte
        .shadow(.inner(color: tint.opacity(0.28 * inside), radius: compact ? 6.8 : 7.5))
        .shadow(.inner(color: tint.opacity(0.30 * inside), radius: compact ? 2.6 : 2.8)))
        .overlay(shape.strokeBorder(tint.opacity(0.22 * inside), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.24), radius: 6, y: 2)
    case .well:
      well
    default: EmptyView()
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

private struct Lighting: ViewModifier {
  let compact: Bool
  let intensity: Double
  let edge: Edge
  let tint: Color
  let light: Bool

  @ViewBuilder func body(content: Content) -> some View {
    if edge == .current {
      content.modifier(DotMatrixPill())
    } else if edge.rawValue >= Edge.sheen.rawValue {
      content.fixedSize()
        .background(OpticalFinish(edge: edge, tint: tint, light: light, compact: compact, intensity: intensity))
        .environment(\.colorScheme, .dark)
    } else {
      content.fixedSize()
        .background {
          let strength = light ? 0.42 : 1.0
          let shape = Capsule()
          shape.fill(Color(red: 0.06, green: 0.06, blue: 0.07).opacity(0.96))
            .shadow(color: .black.opacity(edge == .recessed || edge == .insetLip ? 0.15 : 0.3),
                    radius: edge == .recessed || edge == .insetLip ? 2 : 9, y: edge == .recessed || edge == .insetLip ? -1 : 3)
          switch edge {
          case .solid:
            shape.strokeBorder(tint.opacity(0.66 * strength), lineWidth: 1)
          case .outer:
            shape.stroke(tint.opacity(0.58 * strength), lineWidth: 0.8)
              .blur(radius: 0.35)
              .shadow(color: tint.opacity(0.85 * strength), radius: 1.6)
              .shadow(color: tint.opacity(0.48 * strength), radius: 3.2)
          case .inner:
            ZStack {
              shape.stroke(tint.opacity(0.88 * strength), lineWidth: 1.4).blur(radius: 0.7)
              shape.stroke(tint.opacity(0.46 * strength), lineWidth: 3.2).blur(radius: 2.4)
            }.clipShape(shape)
          case .recessed:
            shape.stroke(.white.opacity(light ? 0.05 : 0.19), lineWidth: 0.7)
              .offset(y: 0.7).mask(LinearGradient(colors: [.clear, .white], startPoint: .center, endPoint: .bottom))
            ZStack {
              shape.stroke(tint.opacity(0.58 * strength), lineWidth: 3).blur(radius: 2)
              shape.stroke(tint.opacity(0.88 * strength), lineWidth: 1.6)
                .offset(y: -0.5).blur(radius: 0.7)
              shape.stroke(.black.opacity(0.9), lineWidth: 3).offset(y: 1).blur(radius: 1.2)
                .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .center))
            }.clipShape(shape)
          case .diffuseOuter:
            // Three independent passes prevent each blur from amplifying the others.
            ZStack {
              shape.stroke(tint.opacity(0.33 * strength), lineWidth: 4.5).blur(radius: 5.5)
              shape.stroke(tint.opacity(0.46 * strength), lineWidth: 2).blur(radius: 1.9)
              shape.stroke(tint.opacity(0.48 * strength), lineWidth: 0.75).blur(radius: 0.45)
            }
            .mask(Rectangle().padding(-18).overlay(shape.fill(.black).blendMode(.destinationOut)).compositingGroup())
          case .diffuseInner:
            ZStack {
              shape.stroke(tint.opacity(0.19 * strength), lineWidth: 6).blur(radius: 4.2)
              shape.stroke(tint.opacity(0.41 * strength), lineWidth: 3).blur(radius: 1.9)
              shape.stroke(tint.opacity(0.55 * strength), lineWidth: 1.1).blur(radius: 0.65)
            }.clipShape(shape)
          case .insetLip:
            // Top occlusion, a reflected lower edge and a narrow desktop highlight.
            shape.stroke(.white.opacity(light ? 0.32 : 0.25), lineWidth: 0.8)
              .offset(y: 0.85).blur(radius: 0.35)
              .mask(LinearGradient(colors: [.clear, .white], startPoint: .center, endPoint: .bottom))
            ZStack {
              shape.stroke(.black.opacity(0.95), lineWidth: 4).offset(y: 1.5).blur(radius: 1.8)
              shape.stroke(tint.opacity(0.4 * strength), lineWidth: 3.5).blur(radius: 2.6)
              shape.stroke(tint.opacity(0.76 * strength), lineWidth: 1.5).blur(radius: 0.65)
                .mask(LinearGradient(colors: [.clear, .white.opacity(0.35), .white], startPoint: .top, endPoint: .bottom))
              shape.stroke(.black.opacity(0.94), lineWidth: 3).offset(y: 1).blur(radius: 1.5)
                .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .center))
            }.clipShape(shape)
          case .current, .sheen, .halo, .pool, .well:
            EmptyView()
          }
        }
        .environment(\.colorScheme, .dark)
    }
  }
}

private struct Sample {
  let frame: HUDDotFrame
  let pitch: Double
  let insets: EdgeInsets
  let micro: Bool

  init(_ frame: HUDDotFrame, _ layout: HUDDotLayout, micro: Bool = false) {
    self.frame = frame
    self.micro = micro
    pitch = layout.pitch
    insets = EdgeInsets(top: layout.top, leading: layout.leading, bottom: layout.bottom, trailing: layout.trailing)
  }

  init(_ glyph: HUDOutcomeGlyph, _ time: Double) {
    frame = glyph.frame(at: time)
    micro = glyph.pitch < HUDOutcomeGlyph.glyphPitch
    pitch = glyph.pitch
    insets = EdgeInsets(top: glyph.top, leading: glyph.leading, bottom: glyph.bottom, trailing: glyph.trailing)
  }

  @MainActor func view(_ palette: HUDPalette) -> some View {
    Canvas { ctx, size in
      DotMatrixPainter.draw(frame, palette: palette, in: &ctx, size: size, pitch: pitch,
                            dotScale: micro ? DotMatrixPainter.microDotScale : DotMatrixPainter.standardDotScale)
    }
    .frame(width: Double(frame.grid.columns) * pitch, height: Double(frame.grid.rows) * pitch)
    .padding(insets)
  }
}

@main private enum LightingStudy {
  static func samples(_ scene: String) -> [Sample] {
    let style: HUDStyle = scene == "snow" ? .snowGlobe : .oscilloscope
    var source = HUDDotMatrixScene(style: style, position: .bottom)
    let layout = HUDDotMatrix.layout(for: style, position: .bottom, showTimer: false, locked: false)
    let sent = HUDOutcomeGlyph(kind: .sent, position: .bottom, cancelStyle: .pulseX, noSpeechStyle: .flatline)
    var result: [Sample] = []
    for tick in -30..<30 {
      let level = Float(0.42 + 0.33 * sin(Double(tick) * .pi / 5))
      let frame = source.frame(dt: 1.0 / 30, level: level, reduceMotion: false)
      guard tick >= 0 && tick.isMultiple(of: 3) else { continue }
      let time = Double(tick) / 30
      switch scene {
      case "speech":
        result.append(Sample(HUDTranscribingStyle.roundFace.frame(at: time, position: .bottom),
                             HUDTranscribing.layout(position: .bottom), micro: true))
      case "sent": result.append(Sample(sent, time))
      default: result.append(Sample(frame, layout))
      }
    }
    return result
  }

  @MainActor static func capture(_ scene: String, _ frames: [Sample], _ palette: HUDPalette, _ light: Bool) throws {
    let tint: Color
    if palette == .monochrome { tint = Color(red: 0.79, green: 0.84, blue: 0.9) }
    else if scene == "sent" { tint = Color(red: 0.37, green: 0.85, blue: 0.57) }
    else { tint = Color(red: 1, green: scene == "snow" ? 0.73 : 0.56, blue: scene == "snow" ? 0.45 : 0.3) }
    let intensity = palette == .monochrome ? 0.78 : scene == "sent" ? 0.88 : 1.0
    // Rows 12–15 use the tighter spread. Colour scenes also get terracotta
    // and two neutral reference renders for the Settings hex preview.
    var rows = Edge.allCases.map { ($0, tint, false) }
    let fixed = palette == .monochrome || scene == "sent"
    let ember = Color(red: 1, green: 143/255, blue: 77/255)
    let clay = Color(red: 232/255, green: 100/255, blue: 62/255)
    for colour in fixed ? [tint] : [ember, clay, Color.black, Color.white] {
      for edge in [Edge.sheen, .halo, .pool, .well] { rows.append((edge, colour, true)) }
    }
    // Holiday artwork stays in colour even with a silver border.
    if scene == "snow" {
      for edge in [Edge.sheen, .halo, .pool, .well] {
        rows.append((edge, Color(red: 0.79, green: 0.84, blue: 0.9), true))
      }
    }
    let w = 326, h = 140
    let sheet = CGContext(data: nil, width: w * frames.count, height: h * rows.count,
                          bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for (column, sample) in frames.enumerated() {
      for (row, (edge, colour, compact)) in rows.enumerated() {
        autoreleasepool {
          let pill = sample.view(palette).modifier(Lighting(compact: compact, intensity: row >= 28 ? 0.78 : intensity, edge: edge, tint: colour, light: light)).padding(20)
          let renderer = ImageRenderer(content: pill)
          renderer.scale = 2
          guard let image = renderer.cgImage, image.width == w, image.height == h else {
            fatalError("Unexpected native dimensions for \(scene): \(String(describing: renderer.cgImage?.width))")
          }
          sheet.draw(image, in: CGRect(x: column * w, y: (rows.count - 1 - row) * h, width: w, height: h))
        }
      }
    }
    let name = "\(scene)-\(palette.rawValue)-\(light ? "light" : "dark").png"
    let file = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name)
    let png = NSBitmapImageRep(cgImage: sheet.makeImage()!).representation(using: .png, properties: [:])!
    try png.write(to: file, options: .atomic)
    print(name, png.count)
  }

  @MainActor static func main() throws {
    _ = NSApplication.shared
    for scene in ["snow", "osc", "speech", "sent"] {
      let frames = samples(scene)
      for palette in HUDPalette.allCases where scene != "snow" || palette == .ember {
        for light in [false, true] { try capture(scene, frames, palette, light) }
      }
    }
  }
}
