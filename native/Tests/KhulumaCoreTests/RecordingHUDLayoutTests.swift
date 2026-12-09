import Foundation
import Testing
@testable import KhulumaCore

/// The indicator's edge choice and its placement math: the four edges, Dock
/// and menu-bar insets on any screen, the shadow margin, and clamping.
@Suite struct RecordingHUDLayoutTests {
  /// A 1440 × 875 screen's visible frame with the Dock at the bottom.
  static let screen = CGRect(x: 0, y: 80, width: 1440, height: 795)
  /// A 30 pt capsule inside the 16 pt shadow margin.
  static let panel = CGSize(width: 77, height: 62)

  /// The capsule the panel draws: the panel inset by the shadow margin.
  static func capsule(_ origin: CGPoint, panel: CGSize = panel,
                      margin: CGFloat = HUDPlacement.margin) -> CGRect {
    CGRect(x: origin.x + margin, y: origin.y + margin,
           width: panel.width - 2 * margin, height: panel.height - 2 * margin)
  }

  @Test func positionCasesTitlesAndOrientation() {
    #expect(HUDPosition.allCases == [.bottom, .top, .left, .right])
    #expect(HUDPosition.allCases.map(\.rawValue) == ["bottom", "top", "left", "right"])
    #expect(HUDPosition.allCases.map(\.title) == ["Bottom", "Top", "Left", "Right"])
    #expect(HUDPosition.bottom.isVertical == false)
    #expect(HUDPosition.top.isVertical == false)
    #expect(HUDPosition.left.isVertical)
    #expect(HUDPosition.right.isVertical)
    #expect(HUDPosition(rawValue: "left") == .left)
    #expect(HUDPosition(rawValue: "Left") == nil)
  }

  @Test func bottomKeepsTheExistingPlacement() {
    let origin = HUDPlacement.origin(panelSize: Self.panel, visibleFrame: Self.screen, position: .bottom)
    // Centred, and 24 pt above the visible frame's bottom edge.
    #expect(origin.x == Self.screen.midX - Self.panel.width / 2)
    #expect(origin.y == Self.screen.minY + 24 - HUDPlacement.margin)
    let capsule = Self.capsule(origin)
    #expect(capsule.minY == Self.screen.minY + 24)
    #expect(capsule.midX == Self.screen.midX)
  }

  @Test func topSitsBelowTheMenuBar() {
    let origin = HUDPlacement.origin(panelSize: Self.panel, visibleFrame: Self.screen, position: .top)
    let capsule = Self.capsule(origin)
    #expect(capsule.maxY == Self.screen.maxY - 24)
    #expect(capsule.midX == Self.screen.midX)
    #expect(origin.y == Self.screen.maxY - 24 - Self.panel.height + HUDPlacement.margin)
  }

  @Test func sidesAreVerticallyCentred() {
    let left = HUDPlacement.origin(panelSize: Self.panel, visibleFrame: Self.screen, position: .left)
    #expect(left.x == Self.screen.minX + 24 - HUDPlacement.margin)
    #expect(left.y == Self.screen.midY - Self.panel.height / 2)
    #expect(Self.capsule(left).minX == Self.screen.minX + 24)

    let right = HUDPlacement.origin(panelSize: Self.panel, visibleFrame: Self.screen, position: .right)
    #expect(right.x == Self.screen.maxX - 24 - Self.panel.width + HUDPlacement.margin)
    #expect(right.y == Self.screen.midY - Self.panel.height / 2)
    #expect(Self.capsule(right).maxX == Self.screen.maxX - 24)
  }

  /// A second display below and right of the main one, with its own Dock inset.
  @Test func everyEdgeFollowsTheScreensOwnVisibleFrame() {
    let frame = CGRect(x: 1440 + 120, y: -900 + 60, width: 1920 - 240, height: 1080 - 120)
    for position in HUDPosition.allCases {
      let origin = HUDPlacement.origin(panelSize: Self.panel, visibleFrame: frame, position: position)
      let capsule = Self.capsule(origin)
      switch position {
      case .bottom:
        #expect(capsule.minY == frame.minY + 24)
        #expect(capsule.midX == frame.midX)
      case .top:
        #expect(capsule.maxY == frame.maxY - 24)
        #expect(capsule.midX == frame.midX)
      case .left:
        #expect(capsule.minX == frame.minX + 24)
        #expect(capsule.midY == frame.midY)
      case .right:
        #expect(capsule.maxX == frame.maxX - 24)
        #expect(capsule.midY == frame.midY)
      }
      // Nothing leaves the screen on any edge.
      #expect(frame.contains(capsule))
    }
  }

  /// The panel origin moves with the margin; the capsule stays put, because
  /// the margin is only the shadow's room.
  @Test func marginOnlyMovesThePanel() {
    for position in HUDPosition.allCases {
      let tight = HUDPlacement.origin(panelSize: Self.panel, visibleFrame: Self.screen, position: position,
                                      margin: 0)
      let roomy = HUDPlacement.origin(panelSize: Self.panel, visibleFrame: Self.screen, position: position,
                                      margin: 20)
      let tightCapsule = Self.capsule(tight, margin: 0)
      let roomyCapsule = Self.capsule(roomy, margin: 20)
      switch position {
      case .bottom:
        #expect(tightCapsule.minY == Self.screen.minY + 24)
        #expect(roomyCapsule.minY == tightCapsule.minY)
      case .top:
        #expect(tightCapsule.maxY == Self.screen.maxY - 24)
        #expect(roomyCapsule.maxY == tightCapsule.maxY)
      case .left:
        #expect(tightCapsule.minX == Self.screen.minX + 24)
        #expect(roomyCapsule.minX == tightCapsule.minX)
      case .right:
        #expect(tightCapsule.maxX == Self.screen.maxX - 24)
        #expect(roomyCapsule.maxX == tightCapsule.maxX)
      }
      // The margin is only the shadow's room: the capsule's anchored edge
      // never moves with it.
      #expect(Self.screen.contains(roomyCapsule))
    }
  }

  /// A display left of and below the main one (negative origin), with its own
  /// Dock inset: the maths follows the visible frame, never the main screen.
  @Test func aDisplayLeftOfTheMainOneKeepsItsOwnEdges() {
    let frame = CGRect(x: -1512, y: -120, width: 1512, height: 900)
    for position in HUDPosition.allCases {
      let origin = HUDPlacement.origin(panelSize: Self.panel, visibleFrame: frame, position: position)
      let capsule = Self.capsule(origin)
      switch position {
      case .bottom: #expect(capsule.minY == frame.minY + 24)
      case .top: #expect(capsule.maxY == frame.maxY - 24)
      case .left: #expect(capsule.minX == frame.minX + 24)
      case .right: #expect(capsule.maxX == frame.maxX - 24)
      }
      #expect(frame.contains(capsule), "\(position) put the capsule at \(capsule)")
    }
  }

  /// A capsule bigger than the room the inset leaves is pulled back inside.
  @Test func anOversizedInsetClampsInsideTheScreen() {
    let frame = CGRect(x: 0, y: 0, width: 1440, height: 100)
    for position in HUDPosition.allCases {
      let origin = HUDPlacement.origin(panelSize: Self.panel, visibleFrame: frame, position: position,
                                       edgeInset: 90)
      let capsule = Self.capsule(origin)
      #expect(frame.contains(capsule), "\(position) put the capsule at \(capsule)")
    }
  }

  /// A screen smaller than the capsule: it is centred, never pushed off one
  /// side by the clamp.
  @Test func aTinyScreenCentresTheCapsule() {
    let frame = CGRect(x: 0, y: 0, width: 40, height: 20)
    for position in HUDPosition.allCases {
      let origin = HUDPlacement.origin(panelSize: Self.panel, visibleFrame: frame, position: position)
      let capsule = Self.capsule(origin)
      #expect(capsule.midX == frame.midX, "\(position)")
      #expect(capsule.midY == frame.midY, "\(position)")
    }
  }

  /// A narrower capsule (no timer) stays anchored where the wider one was.
  @Test func repointingAfterAResizeKeepsTheEdge() {
    let wide = CGSize(width: 97, height: 62)
    let narrow = CGSize(width: 54, height: 62)
    let wideOrigin = HUDPlacement.origin(panelSize: wide, visibleFrame: Self.screen, position: .right)
    let narrowOrigin = HUDPlacement.origin(panelSize: narrow, visibleFrame: Self.screen, position: .right)
    #expect(Self.capsule(wideOrigin, panel: wide).maxX == Self.capsule(narrowOrigin, panel: narrow).maxX)
    // A tall upright capsule stays centred against a short one.
    let tall = CGSize(width: 55, height: 140)
    let short = CGSize(width: 54, height: 92)
    let tallOrigin = HUDPlacement.origin(panelSize: tall, visibleFrame: Self.screen, position: .left)
    let shortOrigin = HUDPlacement.origin(panelSize: short, visibleFrame: Self.screen, position: .left)
    #expect(Self.capsule(tallOrigin, panel: tall).minX == Self.capsule(shortOrigin, panel: short).minX)
    #expect(Self.capsule(tallOrigin, panel: tall).midY == Self.capsule(shortOrigin, panel: short).midY)
  }
}

/// The indicator's dot-matrix styles: the style choices, the responsive level
/// curve, and the two themes' grids, frames and state machine.
@Suite struct RecordingHUDDotMatrixTests {
  static let wide = HUDDotMatrix.grid(for: .oscilloscope, position: .bottom)
  static let tall = HUDDotMatrix.grid(for: .oscilloscope, position: .left)
  static let wideCat = HUDDotMatrix.grid(for: .yarnCat, position: .bottom)
  static let tallCat = HUDDotMatrix.grid(for: .yarnCat, position: .left)

  // MARK: Style

  @Test func styleCasesTitlesRawValuesAndCoding() throws {
    #expect(HUDStyle.allCases == [.bars, .oscilloscope, .yarnCat])
    #expect(HUDStyle.allCases.map(\.rawValue) == ["bars", "oscilloscope", "yarn_cat"])
    #expect(HUDStyle.allCases.map(\.title) == ["Bars", "Oscilloscope", "Yarn Cat"])
    #expect(HUDStyle(rawValue: "yarn_cat") == .yarnCat)
    #expect(HUDStyle(rawValue: "yarnCat") == nil)
    #expect(HUDStyle.bars.isDotMatrix == false)
    #expect(HUDStyle.oscilloscope.isDotMatrix)
    #expect(HUDStyle.yarnCat.isDotMatrix)

    for style in HUDStyle.allCases {
      let data = try JSONEncoder().encode(style)
      #expect(try JSONDecoder().decode(HUDStyle.self, from: data) == style)
    }
    let encoded = try #require(String(data: try JSONEncoder().encode(HUDStyle.yarnCat),
                                     encoding: .utf8))
    #expect(encoded == "\"yarn_cat\"")
  }

  @Test func gridIsWideOnBottomAndTallOnTheSides() {
    // A sleek wide pill, and the same strands flowing down an upright one.
    #expect(Self.wide.rows == 9)
    #expect(Self.wide.columns == 40)
    #expect(HUDDotMatrix.grid(for: .oscilloscope, position: .top) == Self.wide)
    #expect(Self.tall.rows == 40)
    #expect(Self.tall.columns == 9)
    #expect(HUDDotMatrix.grid(for: .oscilloscope, position: .right) == Self.tall)
    // The cat keeps its 9-dot width upright; the upright grid is simply taller.
    #expect(Self.wideCat.rows == 9)
    #expect(Self.wideCat.columns == 44)
    #expect(Self.tallCat.rows == 28)
    #expect(Self.tallCat.columns == 11)
    #expect(Self.tallCat.columns >= 9)
    // Dot bookkeeping is row-major and self-consistent.
    #expect(Self.wideCat.count == 9 * 44)
    #expect(Self.wideCat.row(of: 45) == 1)
    #expect(Self.wideCat.column(of: 45) == 1)
    #expect(Self.wide.isWide)
    #expect(Self.tallCat.isWide == false)
    #expect(Self.tallCat.length == 28)
    #expect(Self.tallCat.thickness == 11)
  }

  @Test func oscilloscopeFillsItsCapsuleOnEveryEdge() {
    for position in [HUDPosition.bottom, .top, .left, .right] {
      for showTimer in [false, true] {
        let layout = HUDDotMatrix.layout(for: .oscilloscope, position: position, showTimer: showTimer)
        #expect(layout.pitch == 3)
        #expect(layout.grid == HUDDotMatrix.grid(for: .oscilloscope, position: position))
        // 27 pt of dots across a 30 pt capsule, the rounded ends nested
        // concentrically in its caps.
        let across = position.isVertical ? layout.fieldWidth : layout.fieldHeight
        let thickness = position.isVertical ? layout.capsuleWidth : layout.capsuleHeight
        #expect(across == 27)
        #expect(thickness == 30)
        let along = position.isVertical ? layout.fieldHeight : layout.fieldWidth
        #expect(along == 120)
        let leadingEnd = position.isVertical ? layout.top : layout.leading
        let trailingEnd = position.isVertical ? layout.bottom : layout.trailing
        #expect(leadingEnd == (thickness - across) / 2)
        #expect(trailingEnd == (showTimer ? 12 : leadingEnd))
        // An upright timer shrinks to the field, never widening the capsule.
        #expect(layout.timerMaxWidth == (position.isVertical ? 27 : nil))
      }
    }
    #expect(HUDDotMatrix.layout(for: .oscilloscope, position: .bottom, showTimer: false).capsuleWidth == 123)
  }

  @Test func yarnCatLayoutIsUnchanged() {
    for showTimer in [false, true] {
      let wide = HUDDotMatrix.layout(for: .yarnCat, position: .bottom, showTimer: showTimer)
      #expect(wide.grid == HUDDotGrid(rows: 9, columns: 44))
      #expect(wide.pitch == 2)
      #expect([wide.top, wide.leading, wide.bottom, wide.trailing] == [6, 12, 6, 12])
      #expect(wide.capsuleHeight == 30)
      #expect(wide.timerSpacing == 8)
      #expect(wide.timerMaxWidth == nil)
      let tall = HUDDotMatrix.layout(for: .yarnCat, position: .right, showTimer: showTimer)
      #expect(tall.grid == HUDDotGrid(rows: 28, columns: 11))
      #expect(tall.pitch == 2)
      #expect([tall.top, tall.leading, tall.bottom, tall.trailing] == [12, 8, 12, 8])
      #expect(tall.timerSpacing == 6)
      #expect(tall.timerMaxWidth == nil)
    }
  }

  @Test func capsuleMaskDarkensTheFieldsCorners() {
    for grid in [Self.wide, Self.tall] {
      let mask = HUDDotMatrix.capsuleMask(grid)
      #expect(mask.count == grid.count)
      let last = (rows: grid.rows - 1, columns: grid.columns - 1)
      for (row, column) in [(0, 0), (0, last.columns), (last.rows, 0), (last.rows, last.columns),
                            (1, 0), (0, 1)] {
        #expect(mask[grid.index(row: row, column: column)] == 0)
      }
      // The body and the tip of each rounded end stay fully lit.
      let middle = grid.index(row: grid.rows / 2, column: grid.columns / 2)
      #expect(mask[middle] == 1)
      #expect(mask[grid.isWide ? grid.index(row: 4, column: 0) : grid.index(row: 0, column: 4)] == 1)
      #expect(mask[grid.isWide ? grid.index(row: 0, column: 20) : grid.index(row: 20, column: 0)] == 1)
    }
    // Even at full voice no lit dot sits in a corner of the field.
    var scene = HUDDotMatrixScene(style: .oscilloscope, position: .bottom)
    for step in 0..<90 {
      let frame = scene.frame(dt: 1.0 / 30, level: Self.syllables(step), reduceMotion: false)
      for (row, column) in [(0, 0), (0, 39), (8, 0), (8, 39), (0, 1), (1, 0), (7, 39)] {
        #expect(frame.intensity(row: row, column: column) == 0)
      }
    }
  }

  // MARK: Level

  @Test func levelCurveKeepsSilenceCalmAndLiftsSpeech() {
    #expect(HUDLevelCurve.responsive(0) == 0)
    #expect(HUDLevelCurve.responsive(0.02) == 0)
    #expect(HUDLevelCurve.responsive(HUDLevelCurve.gate) == 0)
    #expect(HUDLevelCurve.responsive(-0.5) == 0)
    // Normal speaking volume (0.15–0.55) now moves visibly.
    #expect(HUDLevelCurve.responsive(0.25) > 0.25)
    #expect(HUDLevelCurve.responsive(0.45) > HUDLevelCurve.responsive(0.25))
    #expect(HUDLevelCurve.responsive(0.45) > 0.45)
    #expect(HUDLevelCurve.responsive(1) == 1)
    #expect(HUDLevelCurve.responsive(2) == 1)
    // Monotonic across the whole range, never above full scale.
    var previous: Float = 0
    for raw in stride(from: Float(0), through: 1, by: 0.02) {
      let value = HUDLevelCurve.responsive(raw)
      #expect(value >= previous, "\(raw) fell back to \(value) from \(previous)")
      #expect(value >= 0 && value <= 1)
      previous = value
    }
    #expect(HUDDotMatrix.responsiveLevel(0.45) == HUDLevelCurve.responsive(0.45))
  }

  @Test func levelSmootherRisesFastAndFallsSlowly() {
    var smoother = HUDLevelSmoother(attack: 0.05, release: 0.3)
    #expect(smoother.value == 0)
    #expect(smoother.update(1, dt: 0) == 0)
    let attacked = smoother.update(1, dt: 0.05)
    #expect(attacked > 0.5)
    let released = smoother.update(0, dt: 0.05)
    // A word lands in one attack, then glides back.
    #expect(released > attacked * 0.8)
    #expect(released < attacked)
    for _ in 0..<40 { smoother.update(0, dt: 1.0 / 30) }
    #expect(smoother.value < 0.01)
    smoother.update(4, dt: 1)
    #expect(smoother.value <= 1)
    smoother.update(-2, dt: 1)
    #expect(smoother.value >= 0)
  }

  // MARK: Oscilloscope

  /// Conversational speech at 30 Hz: syllables of raw 0.22–0.35 about every
  /// 0.2 s, each a fast rise and a ~0.1 s fall, with short gaps between words.
  static func syllables(_ step: Int) -> Float {
    let peaks: [Float] = [0.3, 0.24, 0.35, 0.27, 0.32, 0.22]
    let phase = step % 6
    let peak = peaks[(step / 6) % peaks.count]
    return [peak * 0.6, peak, peak * 0.7, peak * 0.4, 0.05, 0.02][phase]
  }

  /// Runs the oscilloscope at 30 fps through \`levels\` and returns the frames.
  static func run(_ scene: inout HUDDotMatrixScene, _ levels: [Float],
                  dt: Double = 1.0 / 30) -> [HUDDotFrame] {
    levels.map { scene.frame(dt: dt, level: $0, reduceMotion: false) }
  }

  /// How far from the centre line a lit strand reaches in one column (or one
  /// row of an upright pill), in dots.
  static func spread(_ frame: HUDDotFrame, at along: Int, threshold: Float = 0.35) -> Double {
    let grid = frame.grid
    let centre = Double(grid.thickness - 1) / 2
    return (0..<grid.thickness).reduce(0) { best, across in
      let intensity = grid.isWide
        ? frame.intensity(row: across, column: along) : frame.intensity(row: along, column: across)
      return intensity > threshold ? max(best, abs(Double(across) - centre)) : best
    }
  }

  @Test func oscilloscopeRestsOnAVisibleBreathingCentreLine() {
    var scene = HUDDotMatrixScene(style: .oscilloscope, position: .bottom)
    let frames = Self.run(&scene, Array(repeating: 0, count: 120))
    let centre = Self.wide.rows / 2
    let middle = Self.wide.columns / 2
    for frame in frames.suffix(60) {
      // A clearly visible, warm resting line (old build: ≈ 0.3, too dim)…
      #expect(frame.intensity(row: centre, column: middle) > 0.45)
      #expect(frame[Self.wide.index(row: centre, column: middle)].heat > 0.2)
      // …over subtle ember-charcoal dots…
      #expect(frame.intensity(row: 0, column: middle) >= 0.07)
      #expect(frame.intensity(row: 0, column: middle) < 0.12)
      // …calmer than talking: no hot crest, nothing strays off the line.
      #expect(frame.peak < 0.65)
      #expect(frame.dots.allSatisfy { $0.heat < 0.6 })
      let strays = Self.wide.indices.contains { index in
        abs(Self.wide.row(of: index) - centre) > 1 && frame[index].intensity > 0.2
      }
      #expect(!strays)
      #expect(frame.dots.allSatisfy { $0.intensity == 0 || $0.tint == .ember })
    }
    // It breathes: gently, never off.
    let line = frames.suffix(120).map { $0.intensity(row: centre, column: middle) }
    #expect(line.max()! - line.min()! > 0.02)
    #expect(line.max()! - line.min()! < 0.15)
  }

  @Test func oscilloscopeSpeechEruptsAtTheCentreAndTravelsOut() {
    for position in [HUDPosition.bottom, .left] {
      var scene = HUDDotMatrixScene(style: .oscilloscope, position: position)
      _ = Self.run(&scene, Array(repeating: 0, count: 30))
      // Three frames into a syllable the centre has risen, the ends not yet.
      let onset = Self.run(&scene, [0.35, 0.35, 0.35]).last!
      let length = scene.grid.length
      let centre = scene.oscilloscope.amplitude(atDistance: 0)
      let end = scene.oscilloscope.amplitude(atDistance: Double(length) / 2 - 2)
      #expect(centre > 0.3, "\(position)")
      #expect(end < 0.02, "\(position)")
      let middleSpread = (length / 2 - 2...length / 2 + 1).map { Self.spread(onset, at: $0) }.max()!
      let endSpread = [5, 6, length - 7, length - 6].map { Self.spread(onset, at: $0) }.max()!
      #expect(middleSpread >= 1, "\(position)")
      #expect(endSpread == 0, "\(position)")
      // The same syllable reaches the ends about 0.75 s later.
      _ = Self.run(&scene, Array(repeating: 0.35, count: 24))
      #expect(scene.oscilloscope.amplitude(atDistance: Double(length) / 2 - 2) > 0.3, "\(position)")
    }
  }

  @Test func oscilloscopeShapesFollowTheCadenceNotALoop() {
    var scene = HUDDotMatrixScene(style: .oscilloscope, position: .bottom)
    let frames = Self.run(&scene, (0..<240).map(Self.syllables))
    // The voice's own history sits along the pill: different syllables at
    // different distances, not one scalar scaling the whole field.
    let profile = (0..<20).map { scene.oscilloscope.amplitude(atDistance: Double($0)) }
    #expect(profile.max()! - profile.min()! > 0.15)
    // No frame repeats, even with the speech pattern looping every 1.2 s.
    let late = frames.suffix(120)
    #expect(Set(late.map { $0.intensities.map { Int($0 * 1000) } }).count == late.count)
    #expect(frames[120] != frames[156])
  }

  @Test func oscilloscopeAutoLevelFillsTheRangeAndKeepsSilenceCalm() {
    var scene = HUDDotMatrixScene(style: .oscilloscope, position: .bottom)
    var springs: [Double] = []
    for step in 0..<90 {
      _ = scene.frame(dt: 1.0 / 30, level: Self.syllables(step), reduceMotion: false)
      springs.append(scene.oscilloscope.spring)
    }
    // Normal conversational levels (raw ≈ 0.3) swing the voice to full range,
    // and it falls between syllables instead of sitting high.
    #expect(springs.suffix(60).max()! > 0.85)
    #expect(springs.suffix(60).min()! < 0.5)
    #expect(springs.allSatisfy { $0 >= 0 && $0 <= 1.3 })
    // Bold sweeps across the middle of the pill at that level.
    let frame = scene.frame(dt: 1.0 / 30, level: 0.3, reduceMotion: false)
    #expect((14..<26).map { Self.spread(frame, at: $0) }.max()! >= 2.5)

    // A room's noise floor (raw ≈ 0.02–0.05) stays calm.
    var quiet = HUDDotMatrixScene(style: .oscilloscope, position: .bottom)
    let noise: [Float] = (0..<90).map { $0 % 3 == 0 ? 0.05 : 0.02 }
    let calm = Self.run(&quiet, noise).last!
    #expect(quiet.oscilloscope.spring < 0.05)
    #expect((0..<40).map { Self.spread(calm, at: $0) }.max()! < 1)
  }

  @Test func oscilloscopeBridgesEmptyMeteringPolls() {
    // A tap buffer longer than the poll reads exactly 0 in between: the pill
    // must not flicker down on those.
    var steady = HUDDotMatrixScene(style: .oscilloscope, position: .bottom)
    var gappy = HUDDotMatrixScene(style: .oscilloscope, position: .bottom)
    _ = Self.run(&steady, Array(repeating: 0.3, count: 45))
    _ = Self.run(&gappy, (0..<45).map { $0 % 3 == 0 ? 0.3 : 0 })
    #expect(abs(steady.oscilloscope.spring - gappy.oscilloscope.spring) < 0.1)
    // A real silence still lets go.
    _ = Self.run(&gappy, Array(repeating: 0, count: 30))
    #expect(gappy.oscilloscope.spring < 0.1)
  }

  @Test func oscilloscopeLeavesCoolingEmberTrails() {
    var scene = HUDDotMatrixScene(style: .oscilloscope, position: .bottom)
    let talking = Self.run(&scene, (0..<90).map { Self.syllables($0) * 2 })
    // Speaking: hot cores on the live beam.
    #expect(talking.contains { $0.dots.contains { $0.heat > 0.9 && $0.intensity > 0.85 } })
    // Where a strand has just whipped away, its dots glow on, off the live
    // beam (no heat, so they burn deep ember), and only ever fade.
    var trailing = 0
    for (now, next) in zip(talking, talking.dropFirst()) {
      for index in Self.wide.indices where now[index].heat == 0 && now[index].intensity > 0.3 {
        trailing += 1
        if next[index].heat == 0 { #expect(next[index].intensity < now[index].intensity) }
      }
    }
    #expect(trailing > 20)
    // Within about a second and a half of silence the field is calm again.
    let centre = Self.wide.rows / 2
    func trails(_ frame: HUDDotFrame) -> [HUDDot] {
      Self.wide.indices.filter { abs(Self.wide.row(of: $0) - centre) > 1 }.map { frame[$0] }
    }
    let settled = Self.run(&scene, Array(repeating: 0, count: 45)).last!
    #expect(trails(settled).allSatisfy { $0.intensity < 0.2 })
  }

  @Test func oscilloscopeAfterglowIsFrameRateIndependent() {
    let levels: (Double) -> Float = { time in time < 0.5 ? 0.4 : 0 }
    var at30 = HUDDotMatrixScene(style: .oscilloscope, position: .bottom)
    var at60 = HUDDotMatrixScene(style: .oscilloscope, position: .bottom)
    var lit30: [Float] = [], lit60: [Float] = []
    for step in 1...27 {
      let frame = at30.frame(dt: 1.0 / 30, level: levels(Double(step) / 30), reduceMotion: false)
      lit30.append(frame.intensities.reduce(0, +))
    }
    for step in 1...54 {
      let frame = at60.frame(dt: 1.0 / 60, level: levels(Double(step) / 60), reduceMotion: false)
      if step % 2 == 0 { lit60.append(frame.intensities.reduce(0, +)) }
    }
    #expect(abs(at30.oscilloscope.spring - at60.oscilloscope.spring) < 0.05)
    for (a, b) in zip(lit30, lit60) {
      #expect(abs(a - b) / max(a, b) < 0.12, "\(a) vs \(b)")
    }
  }

  @Test func oscilloscopeLoudSpeechBurnsHotterThanConversation() {
    /// Total heat-weighted light and the widest sweep over a window of frames.
    func fire(_ frames: ArraySlice<HUDDotFrame>) -> (burn: Float, reach: Double) {
      let burn = frames.reduce(Float(0)) { total, frame in
        total + frame.dots.reduce(0) { $0 + $1.heat * $1.intensity }
      }
      let reach = frames.map { frame in (0..<40).map { Self.spread(frame, at: $0) }.max()! }.max()!
      return (burn, reach)
    }
    let phrase = (0..<60).map(Self.syllables)
    // The same calm phrase, then either more of it or an emphatic word whose
    // raw level outruns the auto-level: compare only that final window.
    var calmScene = HUDDotMatrixScene(style: .oscilloscope, position: .bottom)
    var loudScene = HUDDotMatrixScene(style: .oscilloscope, position: .bottom)
    let calm = Self.run(&calmScene, phrase + (60..<72).map(Self.syllables))
    let loud = Self.run(&loudScene, phrase + [0.8, 0.8, 0.78, 0.75, 0.7, 0.65, 0.6, 0.55, 0.5, 0.45, 0.4, 0.35])
    let speech = fire(calm.suffix(12)), emphatic = fire(loud.suffix(12))
    #expect(emphatic.burn > speech.burn * 1.15, "\(emphatic.burn) vs \(speech.burn)")
    #expect(emphatic.reach >= speech.reach)
    #expect(loud.suffix(12).contains { $0.dots.contains { $0.heat > 0.9 && $0.intensity > 0.9 } })
    // Silence burns cool and stays on the line.
    var quietScene = HUDDotMatrixScene(style: .oscilloscope, position: .bottom)
    let quiet = Self.run(&quietScene, Array(repeating: 0, count: 12))
    #expect(fire(quiet[...]).burn < speech.burn * 0.5)
    #expect(fire(quiet[...]).reach < 1)
  }

  @Test func oscilloscopeSurvivesBogusFrameSteps() {
    for bogus in [Double.nan, .infinity, -.infinity, -1, 1e9] {
      var scene = HUDDotMatrixScene(style: .oscilloscope, position: .bottom)
      _ = Self.run(&scene, (0..<10).map(Self.syllables))
      let odd = scene.frame(dt: bogus, level: 0.3, reduceMotion: false)
      #expect(odd.intensities.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 }, "\(bogus)")
      // The simulation carries on normally afterwards.
      let next = Self.run(&scene, (10..<20).map(Self.syllables))
      #expect(next.allSatisfy { $0.intensities.allSatisfy { $0.isFinite } }, "\(bogus)")
      #expect(scene.oscilloscope.spring.isFinite, "\(bogus)")
      #expect(next.first != next.last, "\(bogus)")
      // The raw simulation is just as safe on its own.
      var oscilloscope = HUDOscilloscope()
      let raw = oscilloscope.frame(dt: bogus, level: 0.3, grid: Self.wide)
      #expect(raw.intensities.allSatisfy { $0.isFinite }, "\(bogus)")
      #expect(oscilloscope.amplitude(atDistance: bogus).isFinite, "\(bogus)")
    }
    #expect(HUDOscilloscope().amplitude(atDistance: .nan) == 0)
  }

  @Test func oscilloscopeFlipsOrientationWithoutCarryingItsGlow() {
    // 9 × 40 and 40 × 9 have the same dot count: the afterglow must not be
    // carried across a flip into the wrong dots.
    var oscilloscope = HUDOscilloscope()
    for step in 0..<60 {
      _ = oscilloscope.frame(dt: 1.0 / 30, level: Self.syllables(step) * 2, grid: Self.wide)
    }
    let flipped = oscilloscope.frame(dt: 0, level: 0.6, grid: Self.tall)
    #expect(flipped.dots.count == Self.tall.count)
    // Fresh phosphor: every glowing dot is on the live beam (some heat).
    #expect(flipped.dots.allSatisfy { $0.heat > 0 || $0.intensity < 0.09 })
    #expect(flipped.intensity(row: 0, column: 0) == 0)
  }

  @Test func oscilloscopeTapersOnlyNearItsEnds() {
    var scene = HUDDotMatrixScene(style: .oscilloscope, position: .bottom)
    var middle = 0.0, ends = 0.0
    for frame in Self.run(&scene, (0..<150).map(Self.syllables)) {
      for column in 14..<26 { middle = max(middle, Self.spread(frame, at: column)) }
      for column in [1, 2, 37, 38] { ends = max(ends, Self.spread(frame, at: column)) }
    }
    #expect(middle >= 3)
    #expect(ends <= 1)
  }

  @Test func oscilloscopeFlowsDownTheUprightPill() {
    #expect(Self.tall.rows == 40)
    var scene = HUDDotMatrixScene(style: .oscilloscope, position: .left)
    let quiet = Self.run(&scene, Array(repeating: 0, count: 30)).last!
    #expect(quiet.dots.count == Self.tall.count)
    // The resting line runs down the pill's centre column.
    #expect(quiet.intensity(row: 20, column: Self.tall.columns / 2) > 0.45)
    #expect(quiet.intensity(row: 20, column: 0) < 0.12)
    let talking = Self.run(&scene, (0..<60).map(Self.syllables))
    #expect(talking.map(\.peak).max()! > 0.9)
    let reach = talking.map { frame in (14..<26).map { Self.spread(frame, at: $0) }.max()! }.max()!
    #expect(reach >= 3)
    #expect(talking.allSatisfy { $0.intensities.allSatisfy { $0 >= 0 && $0 <= 1 } })
  }

  @Test func reduceMotionHoldsOneStillOscilloscopeFrame() {
    for position in [HUDPosition.bottom, .left] {
      var scene = HUDDotMatrixScene(style: .oscilloscope, position: position)
      let first = scene.frame(dt: 0.1, level: 0.6, reduceMotion: true)
      let second = scene.frame(dt: 0.5, level: 0.1, reduceMotion: true)
      #expect(first == second)
      // Clearly visible: a calm braid off the centre line, warm but not hot.
      #expect(first.litCount > 20)
      #expect(first.peak > 0.5)
      #expect(scene.grid.indices.contains { Self.spread(first, at: $0 % scene.grid.length) >= 1 })
      // And it never advances the live animation under Reduce Motion.
      let moving = scene.frame(dt: 0.1, level: 0.6, reduceMotion: false)
      #expect(moving != first)
      #expect(scene.frame(dt: 0, level: 0.6, reduceMotion: false) == moving)
    }
  }

  // MARK: Yarn cat

  @Test func yarnCatSnoozesQuietly() {
    var scene = HUDDotMatrixScene(style: .yarnCat, position: .bottom)
    #expect(scene.yarnCatState.mood == .snoozing)
    #expect(scene.yarnCatState.wakefulness == 0)
    var frame = scene.frame(dt: 0, level: 0, reduceMotion: false)
    for _ in 0..<30 { frame = scene.frame(dt: 1.0 / 30, level: 0, reduceMotion: false) }
    #expect(scene.yarnCatState.mood == .snoozing)
    #expect(scene.yarnCatState.yarn == nil)
    // The curled cat is still drawn: ears, body, a floating sleeping z.
    #expect(frame.litCount > 10)
    #expect(frame.peak > 0.3)
    // The oscilloscope's heat channel never reaches the cat.
    #expect(frame.dots.allSatisfy { $0.heat == 0 })
    #expect(frame.intensities.allSatisfy { $0 >= 0 && $0 <= 1 })
    // Sitting on the floor of the pill, not floating in it.
    let floorRows = (Self.wideCat.rows - 2)..<Self.wideCat.rows
    let litOnTheFloor = floorRows.contains { row in
      (0..<Self.wideCat.columns).contains { frame.intensity(row: row, column: $0) > 0.2 }
    }
    #expect(litOnTheFloor)
  }

  @Test func yarnCatWakesAndBattsTheYarn() throws {
    var scene = HUDDotMatrixScene(style: .yarnCat, position: .bottom)
    _ = scene.frame(dt: 0, level: 0, reduceMotion: false)
    var positions: [HUDVector] = []
    var frame = HUDDotFrame(grid: scene.grid)
    for _ in 0..<45 {
      frame = scene.frame(dt: 1.0 / 30, level: 0.6, reduceMotion: false)
      if let yarn = scene.yarnCatState.yarn { positions.append(yarn.position) }
    }
    let state = scene.yarnCatState
    #expect(state.mood == .playing)
    #expect(state.wakefulness > 0.8)
    #expect(state.energy > 0.5)
    let yarn = try #require(state.yarn)
    #expect(scene.grid.contains(yarn.position))
    // A ball of yarn is drawn, warm, and bright against the pill.
    #expect(frame.peak > 0.6)
    #expect(frame.dots.contains { $0.tint == .warm && $0.intensity > 0.5 })
    // It travels across the pill and leaves a thread.
    #expect(positions.count > 30)
    let xs = positions.map(\.x)
    #expect((xs.max() ?? 0) - (xs.min() ?? 0) > 3)
    #expect(state.trail.isEmpty == false)
  }

  @Test func yarnCatCurtsBackToSleepAfterSilence() {
    var scene = HUDDotMatrixScene(style: .yarnCat, position: .bottom)
    for _ in 0..<45 { _ = scene.frame(dt: 1.0 / 30, level: 0.6, reduceMotion: false) }
    #expect(scene.yarnCatState.mood == .playing)
    #expect(scene.yarnCatState.yarn != nil)
    // ~0.5 s of quiet: still settling, the yarn rolling to rest.
    for _ in 0..<15 { _ = scene.frame(dt: 1.0 / 30, level: 0, reduceMotion: false) }
    #expect(scene.yarnCatState.mood == .settling)
    // Long enough quiet and the cat curls back down, yarn gone.
    for _ in 0..<60 { _ = scene.frame(dt: 1.0 / 30, level: 0, reduceMotion: false) }
    #expect(scene.yarnCatState.mood == .snoozing)
    #expect(scene.yarnCatState.yarn == nil)
    #expect(scene.yarnCatState.wakefulness < 0.2)
  }

  @Test func yarnCatStaysUprightInTheSlimPill() throws {
    var scene = HUDDotMatrixScene(style: .yarnCat, position: .right)
    #expect(scene.grid == Self.tallCat)
    var frame = scene.frame(dt: 0, level: 0, reduceMotion: false)
    for _ in 0..<10 { frame = scene.frame(dt: 1.0 / 30, level: 0, reduceMotion: false) }
    #expect(frame.litCount > 10)
    // The snoozing cat sits at the bottom; the top of the pill is clear.
    let upperHalf = (0..<12).flatMap { row in
      (0..<Self.tallCat.columns).map { frame.intensity(row: row, column: $0) }
    }
    #expect(upperHalf.allSatisfy { $0 < 0.05 })
    let bottomLit = (22..<Self.tallCat.rows).contains { row in
      (0..<Self.tallCat.columns).contains { frame.intensity(row: row, column: $0) > 0.2 }
    }
    #expect(bottomLit)

    for _ in 0..<45 { frame = scene.frame(dt: 1.0 / 30, level: 0.6, reduceMotion: false) }
    #expect(scene.yarnCatState.mood == .playing)
    let yarn = try #require(scene.yarnCatState.yarn)
    #expect(scene.grid.contains(yarn.position))
    // The ball bounces above the cat's head, never through it.
    #expect(yarn.position.y < Double(Self.tallCat.rows - 6))
    #expect(frame.peak > 0.6)
    #expect(frame.dots.contains { $0.tint == .warm && $0.intensity > 0.5 })
  }

  /// The sleeping z drifts up and right but stays inside the 11-column upright
  /// pill: its right bar reaches the last column instead of clipping off the
  /// edge, and it never strays into the cat's left margin.
  @Test func uprightSleepingZStaysInsideThePill() {
    var scene = HUDDotMatrixScene(style: .yarnCat, position: .right)
    #expect(scene.grid.columns == 11)
    // Above the cat (rows 0..<rows-6) only the z is ever drawn while quiet.
    var rightEdge: Float = 0
    var leftEdge: Float = 0
    for _ in 0..<45 {
      let frame = scene.frame(dt: 1.0 / 30, level: 0, reduceMotion: false)
      for row in 0..<(scene.grid.rows - 6) {
        rightEdge = max(rightEdge, frame.intensity(row: row, column: scene.grid.columns - 1))
        leftEdge = max(leftEdge, frame.intensity(row: row, column: 0))
      }
    }
    #expect(rightEdge > 0.05)
    #expect(leftEdge < 0.02)
  }

  /// Sprites are shared at file scope, so another dot-matrix character drops in
  /// by writing its rows and nothing else.
  @Test func spritesAreSharedByDotMatrixCharacters() {
    let sprite = HUDSprite(rows: ["#.", ".#"])
    #expect(sprite.width == 2 && sprite.height == 2)
    #expect(sprite.cell(row: 0, column: 0).intensity > 0)
    #expect(sprite.cell(row: 0, column: 1).intensity == 0)
    // Outside the sprite is blank, never a crash.
    #expect(sprite.cell(row: 9, column: 9).intensity == 0)
  }

  @Test func reduceMotionKeepsOneCozyYarnCatFrame() {
    var scene = HUDDotMatrixScene(style: .yarnCat, position: .bottom)
    let awake = scene.frame(dt: 0.2, level: 0.6, reduceMotion: true)
    // Reduce Motion renders, but never simulates or animates.
    #expect(scene.yarnCatState.mood == .snoozing)
    #expect(scene.yarnCatState.elapsed == 0)
    #expect(scene.frame(dt: 0.3, level: 0.6, reduceMotion: true) == awake)
    #expect(awake.litCount > 20)
    #expect(awake.dots.contains { $0.tint == .warm })
    let calm = scene.frame(dt: 0.2, level: 0, reduceMotion: true)
    #expect(calm != awake)
    #expect(calm.litCount > 10)
    // Only the cat's warm nose; the yarn belongs to the awake frame.
    let warm: (HUDDotFrame) -> Int = { frame in
      frame.dots.reduce(0) { $1.tint == .warm ? $0 + 1 : $0 }
    }
    #expect(warm(calm) < warm(awake))
    #expect(calm.intensities.allSatisfy { $0 >= 0 && $0 <= 1 })
  }

  @Test func barsSceneDrawsNothing() {
    var scene = HUDDotMatrixScene(style: .bars, position: .bottom)
    for _ in 0..<5 { _ = scene.frame(dt: 0.1, level: 0.8, reduceMotion: false) }
    let frame = scene.frame(dt: 0.1, level: 0.8, reduceMotion: false)
    // Bars keep their own ember view; the dot grid stays dark.
    #expect(frame.litCount == 0)
    #expect(frame.peak == 0)
  }
}
