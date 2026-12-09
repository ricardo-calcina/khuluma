import KhulumaCore
import SwiftUI

/// The transcribing pill: a matte-black stadium capsule with the word
/// TRANSCRIBING breathing across it (bottom/top), or a breathing dot column
/// (left/right).
///
/// The pill draws itself from the clock alone — `HUDTranscribing` is a pure
/// function of time — so nothing here is published state, and nothing ticks
/// unless the capsule is actually in `.processing`. The capsule is the
/// painter's own `DotMatrixPill`, so it matches the dot-matrix recording
/// styles.
struct RecordingHUDTranscribingView: View {
  let position: HUDPosition
  let palette: HUDPalette

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let layout = HUDTranscribing.layout(position: position)
    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
      Canvas { canvas, size in
        // Reduce Motion: one crisp, bright pose that never changes.
        let frame = reduceMotion
          ? HUDTranscribing.stillFrame(position: position)
          : HUDTranscribing.frame(at: context.date.timeIntervalSinceReferenceDate,
                                  position: position)
        DotMatrixPainter.draw(frame, palette: palette, in: &canvas, size: size,
                              pitch: CGFloat(layout.pitch))
      }
    }
    .frame(width: CGFloat(layout.fieldWidth), height: CGFloat(layout.fieldHeight))
    // The capsule already announces "Transcribing"; the dots are decoration.
    .accessibilityHidden(true)
    .padding(EdgeInsets(top: layout.top, leading: layout.leading,
                        bottom: layout.bottom, trailing: layout.trailing))
    .modifier(DotMatrixPill())
  }
}
