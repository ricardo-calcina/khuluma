import KhulumaCore
import SwiftUI

/// The dot-matrix styles (`oscilloscope`, `yarnCat`): one matte-black pill with
/// a grid of dots, drawn by `HUDDotMatrix` at 30 fps.
///
/// The canvas animates itself, so it reads the live level from
/// `RecordingHUD.Model.LiveLevel` and its scene from
/// `RecordingHUD.Model.dotMatrixScene` instead of `@Published` properties or
/// view `@State`: 15 Hz metering updates plain values here without invalidating
/// the SwiftUI view tree, and the app target builds with the Command Line
/// Tools, whose toolchain has no `SwiftUIMacros` plugin for `@State`.
struct RecordingHUDDotMatrixView: View {
  let style: HUDStyle
  let position: HUDPosition
  let level: RecordingHUD.Model.LiveLevel
  let scene: DotMatrixSceneBox

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  /// Dot pitch in points: 9 rows make an 18 pt dot field inside the 30 pt
  /// capsule, and 44 columns a little over 100 pt of pill.
  static let pitch: CGFloat = 2

  var body: some View {
    let grid = HUDDotMatrix.grid(for: style, position: position)
    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
      Canvas { canvas, size in
        let frame = scene.frame(at: context.date, style: style, position: position,
                                level: level.value, reduceMotion: reduceMotion)
        DotMatrixPainter.draw(frame, in: &canvas, size: size, pitch: Self.pitch)
      }
    }
    .frame(width: CGFloat(grid.columns) * Self.pitch, height: CGFloat(grid.rows) * Self.pitch)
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

/// Turns a dot frame into dots: white silver for the oscilloscope and the cat,
/// a soft ember for the yarn, all over the pill's matte black.
enum DotMatrixPainter {
  /// Neutral dots at their intensity read as crisp white crests fading through
  /// silver to the cell's dim charcoal.
  static func color(for dot: HUDDot) -> Color {
    switch dot.tint {
    case .neutral:
      return Color(white: 1).opacity(Double(dot.intensity))
    case .warm:
      return Color(red: 1, green: 0.74, blue: 0.46).opacity(Double(dot.intensity))
    case .accent:
      return Color(red: 0.96, green: 0.42, blue: 0.22).opacity(Double(dot.intensity))
    }
  }

  static func draw(_ frame: HUDDotFrame, in context: inout GraphicsContext,
                   size: CGSize, pitch: CGFloat) {
    let grid = frame.grid
    // Keep the grid's aspect ratio inside whatever room the capsule gives it.
    let pitch = min(pitch, min(size.width / CGFloat(grid.columns),
                              size.height / CGFloat(grid.rows)))
    let radius = max(0.35, pitch * 0.31)
    let originX = (size.width - CGFloat(grid.columns) * pitch) / 2
    let originY = (size.height - CGFloat(grid.rows) * pitch) / 2
    let dotSize = CGSize(width: radius * 2, height: radius * 2)

    for index in frame.dots.indices {
      let dot = frame.dots[index]
      guard dot.intensity > 0.02 else { continue }
      let centre = CGPoint(x: originX + (CGFloat(grid.column(of: index)) + 0.5) * pitch,
                           y: originY + (CGFloat(grid.row(of: index)) + 0.5) * pitch)
      let rect = CGRect(x: centre.x - radius, y: centre.y - radius,
                        width: dotSize.width, height: dotSize.height)
      context.fill(Path(ellipseIn: rect), with: .color(color(for: dot)))
    }
  }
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
