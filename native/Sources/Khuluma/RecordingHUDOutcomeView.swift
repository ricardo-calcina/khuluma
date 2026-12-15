import KhulumaCore
import SwiftUI

/// The transient answers — Cancelled, No Speech — in the same matte-black
/// capsule as the recording styles, drawn by the pure glyph frames in
/// `HUDOutcomeGlyph` at 30 fps for about a second.
///
/// The canvas animates itself, so it reads the frame time and the hold from
/// `OutcomeSceneBox` instead of `@Published` state: the view tree never
/// invalidates per frame, and the Command Line Tools build has no
/// `SwiftUIMacros` plugin for `@State`.
struct RecordingHUDOutcomeView: View {
  let kind: HUDTransientKind
  let position: HUDPosition
  let cancelStyle: HUDCancelStyle
  let noSpeechStyle: HUDNoSpeechStyle
  let palette: HUDPalette
  let hold: OutcomeSceneBox

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var glyph: HUDOutcomeGlyph {
    HUDOutcomeGlyph(kind: kind, position: position, cancelStyle: cancelStyle,
                    noSpeechStyle: noSpeechStyle)
  }

  var body: some View {
    let glyph = self.glyph
    // The micro-dot word field is a 2 pt pitch, so its dots draw as boldly as
    // the Transcribing pill's letters; a glyph fills the 3 pt field as the
    // recording styles do.
    let dotScale = glyph.pitch < HUDOutcomeGlyph.glyphPitch
      ? DotMatrixPainter.microDotScale : DotMatrixPainter.standardDotScale
    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
      Canvas { canvas, size in
        let frame = glyph.frame(at: hold.elapsed(at: context.date),
                                reduceMotion: reduceMotion)
        DotMatrixPainter.draw(frame, palette: palette, in: &canvas, size: size,
                              pitch: CGFloat(glyph.pitch), dotScale: dotScale)
      }
    }
    .frame(width: CGFloat(glyph.fieldWidth), height: CGFloat(glyph.fieldHeight))
    .padding(EdgeInsets(top: glyph.top, leading: glyph.leading,
                        bottom: glyph.bottom, trailing: glyph.trailing))
    .modifier(DotMatrixPill(sent: kind == .sent))
    // The capsule already announces "Cancelled" / "No Speech".
    .accessibilityHidden(true)
  }
}

/// Holds the transient answer and how long it has been on screen, owned by
/// `RecordingHUD.Model`: a plain class, never view state, because the canvas
/// drives itself.
final class OutcomeSceneBox {
  private var hold: HUDOutcomeHold?
  private var lastDate: Date?

  /// Starts a fresh answer: its kind and a first frame at time zero.
  func start(_ kind: HUDTransientKind) {
    hold = HUDOutcomeHold(kind: kind)
    lastDate = nil
  }

  func reset() {
    hold = nil
    lastDate = nil
  }

  /// Seconds into the hold at `date`. A paused canvas (Reduce Motion, or the
  /// capsule already faded) leaves a stale date: the hold advances by what it
  /// is given and never runs past its own duration.
  func elapsed(at date: Date) -> Double {
    guard var hold else { return 0 }
    let dt = lastDate.map { date.timeIntervalSince($0) } ?? 0
    lastDate = date
    hold.advance(by: dt)
    self.hold = hold
    return min(hold.elapsed, HUDOutcomeHold.duration)
  }
}

/// The hold-to-talk padlock: the 5 × 7 dot matrix from `HUDLockBadge`, drawn in
/// the palette's own dots beside whichever style is live.
struct RecordingHUDLockBadge: View {
  let palette: HUDPalette

  var body: some View {
    Canvas { context, size in
      DotMatrixPainter.draw(HUDLockBadge.frame(), palette: palette, in: &context,
                            size: size, pitch: CGFloat(HUDLockBadge.pitch),
                            dotScale: DotMatrixPainter.lockDotScale)
    }
    .frame(width: CGFloat(HUDLockBadge.fieldWidth),
           height: CGFloat(HUDLockBadge.fieldHeight))
    .accessibilityHidden(true)
  }
}
