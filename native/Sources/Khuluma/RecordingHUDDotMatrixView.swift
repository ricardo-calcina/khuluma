import KhulumaCore
import SwiftUI

/// The dot-matrix styles (`oscilloscope`, `sineWave`, `yarnCat`): one
/// matte-black pill with a grid of dots, drawn by `HUDDotMatrix` at 30 fps.
///
/// The canvas animates itself, so it reads the live level from
/// `RecordingHUD.Model.LiveLevel` and its scene from
/// `RecordingHUD.Model.dotMatrixScene` instead of `@Published` properties or
/// view `@State`: 30 Hz metering updates plain values here without invalidating
/// the SwiftUI view tree, and the app target builds with the Command Line
/// Tools, whose toolchain has no `SwiftUIMacros` plugin for `@State`.
struct RecordingHUDDotMatrixView: View {
  let style: HUDStyle
  let position: HUDPosition
  let layout: HUDDotLayout
  let palette: HUDPalette
  let level: RecordingHUD.Model.LiveLevel
  let scene: DotMatrixSceneBox

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let pitch = CGFloat(layout.pitch)
    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
      Canvas { canvas, size in
        let frame = scene.frame(at: context.date, style: style, position: position,
                                level: level.value, reduceMotion: reduceMotion)
        DotMatrixPainter.draw(frame, palette: palette, in: &canvas, size: size, pitch: pitch)
      }
    }
    .frame(width: CGFloat(layout.fieldWidth), height: CGFloat(layout.fieldHeight))
    // The capsule already announces "Recording"; the dots are decoration.
    .accessibilityHidden(true)
  }
}

/// Holds the running scene between frames, owned by `RecordingHUD.Model`. A
/// plain class, never view state: it must not invalidate the view, because the
/// canvas drives itself.
final class DotMatrixSceneBox {
  private var scene = HUDDotMatrixScene()
  private var lastDate: Date?

  /// Starts a fresh take: a new simulation and no stale frame time, so the
  /// first frame of the next take is a still one rather than a jump.
  func reset() {
    scene = HUDDotMatrixScene()
    lastDate = nil
  }

  func frame(at date: Date, style: HUDStyle, position: HUDPosition, level: Float,
             reduceMotion: Bool) -> HUDDotFrame {
    scene.configure(style: style, position: position)
    // A paused canvas (Reduce Motion, or the pill hidden) leaves a stale date:
    // the scene clamps it, and the first frame is a still one either way.
    let dt = lastDate.map { date.timeIntervalSince($0) } ?? 0
    lastDate = date
    return scene.frame(dt: dt, level: level, reduceMotion: reduceMotion)
  }
}

/// Turns a dot frame into dots: the palettes' colours come from
/// `HUDPaletteRamp` in KhulumaCore, so Ember and Monochrome are pure values
/// (and comparable in tests) and this painter only draws them over the pill's
/// matte black.
enum DotMatrixPainter {
  /// The dot radius as a share of the pitch: the 3 pt styles' 0.31, or the
  /// Transcribing pill's bolder 0.40 so its 2 pt micro dots read as solid,
  /// bright strokes at 1x without merging into their neighbours.
  static let standardDotScale: CGFloat = 0.31
  static let microDotScale: CGFloat = 0.40
  /// The padlock's 2 pt matrix reads best a shade bolder than the 3 pt strand
  /// field beside it, without merging its five columns.
  static let lockDotScale: CGFloat = 0.36

  static func draw(_ frame: HUDDotFrame, palette: HUDPalette,
                   in context: inout GraphicsContext, size: CGSize, pitch: CGFloat,
                   dotScale: CGFloat = standardDotScale) {
    let grid = frame.grid
    // Keep the grid's aspect ratio inside whatever room the capsule gives it.
    let pitch = min(pitch, min(size.width / CGFloat(grid.columns),
                              size.height / CGFloat(grid.rows)))
    let radius = max(0.35, pitch * dotScale)
    // The bloom stays proportionate to the pitch, so a bolder core never
    // swallows the white space between the letters.
    let glowRadius = pitch * 0.62
    let originX = (size.width - CGFloat(grid.columns) * pitch) / 2
    let originY = (size.height - CGFloat(grid.rows) * pitch) / 2

    func disc(_ index: Int, _ r: CGFloat) -> Path {
      let x = originX + (CGFloat(grid.column(of: index)) + 0.5) * pitch
      let y = originY + (CGFloat(grid.row(of: index)) + 0.5) * pitch
      return Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }

    var dots: [(index: Int, color: Color)] = []
    var glows: [(index: Int, color: Color)] = []
    dots.reserveCapacity(frame.dots.count)
    for index in frame.dots.indices {
      let dot = frame.dots[index]
      guard dot.intensity > 0.02 else { continue }
      let paint = HUDPaletteRamp.paint(dot, in: palette)
      dots.append((index, paint.color))
      if let glow = paint.glow { glows.append((index, glow.color)) }
    }
    // Blooms first, beneath every dot, so the fire glows without smearing.
    for glow in glows { context.fill(disc(glow.index, glowRadius), with: .color(glow.color)) }
    for dot in dots { context.fill(disc(dot.index, radius), with: .color(dot.color)) }
  }
}

/// The palette ramp's sRGB values as the colours the canvas fills with.
extension HUDDotPaint {
  var color: Color { Color(.sRGB, red: red, green: green, blue: blue).opacity(opacity) }
}

private extension HUDDotGlow {
  var color: Color { Color(.sRGB, red: red, green: green, blue: blue).opacity(opacity) }
}

/// The matte-black pill the dot-matrix styles sit in, with a hairline edge and
/// a soft shadow like the ember capsule's.
struct DotMatrixPill: ViewModifier {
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
