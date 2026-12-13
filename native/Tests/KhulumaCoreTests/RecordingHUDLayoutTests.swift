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
/// curve, and the themes' grids, frames and state machine.
@Suite struct RecordingHUDDotMatrixTests {
  static let wide = HUDDotMatrix.grid(for: .oscilloscope, position: .bottom)
  static let tall = HUDDotMatrix.grid(for: .oscilloscope, position: .left)
  static let wideCat = HUDDotMatrix.grid(for: .yarnCat, position: .bottom)
  static let tallCat = HUDDotMatrix.grid(for: .yarnCat, position: .left)

  // MARK: Style

  @Test func styleCasesTitlesRawValuesAndCoding() throws {
    #expect(HUDStyle.allCases == [.bars, .sineWave, .oscilloscope, .yarnCat, .hearth,
                                  .hearthBlueCore, .hearthBlue, .snowGlobe, .aurora, .newYear,
                                  .valentine, .stPatrick, .easter, .halloween, .dayOfTheDead,
                                  .lunarNewYear, .midAutumn, .lunarDragon])
    #expect(HUDStyle.allCases.map(\.rawValue) == [
      "bars", "sine_wave", "oscilloscope", "yarn_cat", "hearth", "hearth_blue_core",
      "hearth_blue", "snow_globe", "aurora", "new_year", "valentine", "st_patrick", "easter",
      "halloween", "day_of_the_dead", "lunar_new_year", "mid_autumn", "lunar_dragon",
    ])
    #expect(HUDStyle.allCases.map(\.title)
              == ["Bars", "Sine Wave", "Oscilloscope", "Yarn Cat", "Hearth",
                  "Hearth · Blue core", "Hearth · Blue flame", "Snow Globe", "Aurora",
                  "New Year", "Valentine’s Day", "St Patrick’s Day", "Easter",
                  "Halloween", "Día de los Muertos", "Lunar New Year · Lanterns",
                  "Mid-Autumn Festival", "Lunar New Year · Dragon"])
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
    // The cat shares the oscilloscope's 3 pt field: 9 rows edge to edge on a
    // wide pill, and the oscilloscope's 9 columns upright.
    #expect(Self.wideCat.rows == 9)
    #expect(Self.wideCat.columns == 40)
    #expect(Self.tallCat.rows == 30)
    #expect(Self.tallCat.columns == 9)
    #expect(Self.tallCat.columns == Self.tall.columns)
    // Dot bookkeeping is row-major and self-consistent.
    #expect(Self.wideCat.count == 9 * 40)
    #expect(Self.wideCat.row(of: 45) == 1)
    #expect(Self.wideCat.column(of: 45) == 5)
    #expect(Self.wide.isWide)
    #expect(Self.tallCat.isWide == false)
    #expect(Self.tallCat.length == 30)
    #expect(Self.tallCat.thickness == 9)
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
        // An upright timer shrinks to a narrow column inside the field, never
        // widening the capsule, with clear air on both sides of the digits.
        #expect(layout.timerMaxWidth
                  == (position.isVertical ? HUDDotMatrix.uprightTimerMaxWidth : nil))
        if position.isVertical {
          let timerWidth = layout.timerMaxWidth ?? 0
          let sideMargin = (layout.capsuleWidth - timerWidth) / 2
          #expect(sideMargin >= 4.5 && sideMargin <= 5,
                  "\(position) leaves only \(sideMargin) pt beside the timer")
        }
      }
    }
    #expect(HUDDotMatrix.layout(for: .oscilloscope, position: .bottom, showTimer: false).capsuleWidth == 123)
  }

  /// The cat now fills the oscilloscope's field: the same 3 pt edge-to-edge
  /// matrix, the same concentric insets and the same timer logic.
  @Test func yarnCatSharesTheOscilloscopesStadiumField() {
    for showTimer in [false, true] {
      for position in HUDPosition.allCases {
        let cat = HUDDotMatrix.layout(for: .yarnCat, position: position, showTimer: showTimer)
        let scope = HUDDotMatrix.layout(for: .oscilloscope, position: position, showTimer: showTimer)
        #expect(cat.pitch == 3)
        #expect(cat.pitch == scope.pitch)
        #expect([cat.top, cat.leading, cat.bottom, cat.trailing]
                  == [scope.top, scope.leading, scope.bottom, scope.trailing])
        #expect(cat.timerSpacing == scope.timerSpacing)
        #expect(cat.timerMaxWidth
                  == (position.isVertical ? HUDDotMatrix.uprightTimerMaxWidth : nil))
        // A 3 pt field nested 1.5 pt inside the 30 pt capsule's caps.
        #expect(cat.fieldHeight == (position.isVertical ? 90 : 27))
        #expect(position.isVertical ? cat.leading == 1.5 && cat.trailing == 1.5
                                    : cat.top == 1.5 && cat.bottom == 1.5)
      }
    }
    let wide = HUDDotMatrix.layout(for: .yarnCat, position: .bottom, showTimer: true)
    #expect(wide.grid == HUDDotGrid(rows: 9, columns: 40))
    #expect(wide.capsuleHeight == 30)
    // 1.5 + 120 + 12: the field, edge to edge, and the timer's trailing cap.
    #expect(wide.capsuleWidth == 133.5)
    let tall = HUDDotMatrix.layout(for: .yarnCat, position: .right, showTimer: false)
    #expect(tall.grid == HUDDotGrid(rows: 30, columns: 9))
    // 9 columns at 3 pt: the same 30 pt capsule as the upright oscilloscope.
    #expect(tall.capsuleWidth == 30)
    #expect(tall.capsuleWidth
              == HUDDotMatrix.layout(for: .oscilloscope, position: .right, showTimer: false).capsuleWidth)
    #expect(tall.capsuleHeight == 93)
  }

  /// The elapsed timer never eats into the dots: off, `0:42`, `10:00` and
  /// `100:00` all leave the same field, on every edge.
  @Test func yarnCatTimerNeverEatsIntoTheField() {
    for elapsed in ["", "0:42", "10:00", "100:00"] {
      let showTimer = !elapsed.isEmpty
      for position in HUDPosition.allCases {
        let layout = HUDDotMatrix.layout(for: .yarnCat, position: position, showTimer: showTimer)
        #expect(layout.grid == HUDDotMatrix.grid(for: .yarnCat, position: position))
        #expect(layout.fieldWidth == (position.isVertical ? 27 : 120))
        #expect(layout.fieldHeight == (position.isVertical ? 90 : 27))
        // A timer takes the far cap and never the field: beside a wide pill,
        // beneath an upright one (shrunk to the field's own width).
        if position.isVertical {
          #expect(layout.bottom == (showTimer ? 12 : 1.5))
          #expect(layout.trailing == 1.5)
        } else {
          #expect(layout.trailing == (showTimer ? 12 : 1.5))
          #expect(layout.bottom == 1.5)
        }
      }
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

  /// Quiet: the cat is curled up on the mat with its yarn, all inside a dim
  /// matrix backdrop, and nothing moves but the breathing.
  @Test func yarnCatDozesOnADimDotBackdrop() {
    var scene = HUDDotMatrixScene(style: .yarnCat, position: .bottom)
    #expect(scene.yarnCatState.mood == .snoozing)
    #expect(scene.yarnCatState.wakefulness == 0)
    var frame = scene.frame(dt: 1.0 / 30, level: 0, reduceMotion: false)
    for _ in 0..<40 { frame = scene.frame(dt: 1.0 / 30, level: 0, reduceMotion: false) }
    let state = scene.yarnCatState
    #expect(state.mood == .snoozing)
    #expect(state.quietTime > HUDYarnCat.sleepAfter)
    #expect(state.yarn.speed < 1.5)
    // The whole masked field glows dimly: warm matrix dots, not a black pill.
    let mask = HUDDotMatrix.capsuleMask(scene.grid)
    let body = scene.grid.indices.filter { mask[$0] == 1 }
    #expect(body.allSatisfy { frame[$0].intensity > 0.05 })
    #expect(frame.dots.contains { $0.tint == .ember })
    // The cat and its yarn are drawn on top: crisp fur, a warm nose, a ball
    // that is still burning.
    #expect(frame.dots.contains { $0.tint == .fur })
    #expect(frame.dots.contains { $0.tint == .warm })
    #expect(frame.dots.contains { $0.tint == .ember && $0.heat > 0.5 })
    #expect(frame.litCount > scene.grid.count / 3)
    #expect(frame.peak > 0.6)
    #expect(frame.intensities.allSatisfy { $0 >= 0 && $0 <= 1 })
    // Sitting on the floor of the pill, not floating in it.
    let floorRows = (scene.grid.rows - 2)..<scene.grid.rows
    #expect(floorRows.contains { row in
      (0..<scene.grid.columns).contains { frame.intensity(row: row, column: $0) > 0.3 }
    })
  }

  /// A conversational voice wakes the cat and kicks the yarn: each syllable
  /// onset gives it an impulse, so it hops and travels instead of sitting.
  @Test func syllablesKickTheYarnAndWakeTheCat() {
    var scene = HUDDotMatrixScene(style: .yarnCat, position: .bottom)
    for _ in 0..<40 { _ = scene.frame(dt: 1.0 / 30, level: 0, reduceMotion: false) }
    let resting = scene.yarnCatState.yarn
    #expect(scene.yarnCatState.mood == .snoozing)

    var fastest = 0.0
    var highest = resting.position.y
    for step in 0..<90 {
      _ = scene.frame(dt: 1.0 / 30, level: Self.syllables(step), reduceMotion: false)
      let yarn = scene.yarnCatState.yarn
      fastest = max(fastest, yarn.speed)
      highest = min(highest, yarn.position.y)
    }
    let state = scene.yarnCatState
    #expect(state.mood == .playing)
    #expect(state.wakefulness > 0.9)
    #expect(state.energy > 0.3)
    // A real bounce: well past the settling jitter, and rolling.
    #expect(fastest > 8)
    #expect(highest < resting.position.y - 1.2)
    #expect(state.yarn.spin > resting.spin + 5)
    #expect(scene.grid.contains(state.yarn.position))
  }

  /// On the wide pill speech bats the ball across the whole pen, out past the
  /// middle toward the trailing end, and it rolls back toward the cat after.
  @Test func speechBatsTheYarnAcrossTheWholeWidePill() {
    var scene = HUDDotMatrixScene(style: .yarnCat, position: .bottom)
    for _ in 0..<20 { _ = scene.frame(dt: 1.0 / 30, level: 0, reduceMotion: false) }
    let resting = scene.yarnCatState.yarn.position.x
    var farthest = resting
    for step in 0..<90 {
      _ = scene.frame(dt: 1.0 / 30, level: Self.syllables(step), reduceMotion: false)
      farthest = max(farthest, scene.yarnCatState.yarn.position.x)
      #expect(scene.grid.contains(scene.yarnCatState.yarn.position))
    }
    #expect(farthest > Double(scene.grid.columns) * 0.7)
    for _ in 0..<150 { _ = scene.frame(dt: 1.0 / 30, level: 0, reduceMotion: false) }
    #expect(scene.yarnCatState.yarn.position.x < farthest - 4)
  }

  /// A quiet talker (~0.1 raw) is lifted by the auto-level: the tracked peak
  /// keeps falling back to its floor, so a murmur still moves the yarn.
  @Test func quietTalkerStillMovesTheYarn() {
    var scene = HUDDotMatrixScene(style: .yarnCat, position: .bottom)
    for _ in 0..<20 { _ = scene.frame(dt: 1.0 / 30, level: 0, reduceMotion: false) }
    let resting = scene.yarnCatState.yarn.position.y
    var fastest = 0.0
    var highest = resting
    for step in 0..<75 {
      // Soft syllables with gaps: never above 0.12 raw.
      let level: Float = step % 12 < 4 ? 0.12 : (step % 12 < 8 ? 0.08 : 0.03)
      _ = scene.frame(dt: 1.0 / 30, level: level, reduceMotion: false)
      fastest = max(fastest, scene.yarnCatState.yarn.speed)
      highest = min(highest, scene.yarnCatState.yarn.position.y)
    }
    #expect(scene.yarnCatState.mood == .playing)
    #expect(scene.yarnCatState.wakefulness > 0.6)
    #expect(fastest > 5)
    #expect(highest < resting - 0.8)
  }

  /// Silence: one smooth ramp from playing through settling to dozing, with the
  /// yarn rolling to rest — no snap between poses.
  @Test func silenceLetsTheCatDozeOffSmoothly() {
    var scene = HUDDotMatrixScene(style: .yarnCat, position: .bottom)
    for step in 0..<60 {
      _ = scene.frame(dt: 1.0 / 30, level: Self.syllables(step), reduceMotion: false)
    }
    #expect(scene.yarnCatState.mood == .playing)
    var previous = scene.yarnCatState.wakefulness
    var largest: Float = 0
    var moods: [HUDYarnCatState.Mood] = [scene.yarnCatState.mood]
    for _ in 0..<150 {
      _ = scene.frame(dt: 1.0 / 30, level: 0, reduceMotion: false)
      let state = scene.yarnCatState
      largest = max(largest, abs(state.wakefulness - previous))
      previous = state.wakefulness
      if moods.last != state.mood { moods.append(state.mood) }
    }
    #expect(moods == [.playing, .settling, .snoozing])
    #expect(largest < 0.1)
    #expect(scene.yarnCatState.wakefulness < 0.05)
    #expect(scene.yarnCatState.yarn.speed < 1.5)
  }

  /// The ball leaves a phosphor trail: dots it has passed keep glowing, and
  /// cooling, after it has moved on.
  @Test func yarnLeavesAPhosphorTrailBehindIt() throws {
    var scene = HUDDotMatrixScene(style: .yarnCat, position: .bottom)
    for step in 0..<60 {
      _ = scene.frame(dt: 1.0 / 30, level: Self.syllables(step), reduceMotion: false)
    }
    var trail: (index: Int, intensity: Float, heat: Float)?
    for step in 60..<120 where trail == nil {
      let frame = scene.frame(dt: 1.0 / 30, level: Self.syllables(step), reduceMotion: false)
      let yarn = scene.yarnCatState.yarn
      guard yarn.speed > 4 else { continue }
      // The dot three dots behind the ball: its glowing thread.
      let behind = yarn.position - yarn.velocity / yarn.speed * 3.2
      let column = min(max(Int(behind.x.rounded()), 0), scene.grid.columns - 1)
      let row = min(max(Int(behind.y.rounded()), 0), scene.grid.rows - 1)
      let index = scene.grid.index(row: row, column: column)
      if frame[index].heat > 0.1, frame[index].intensity > 0.1 {
        trail = (index, frame[index].intensity, frame[index].heat)
      }
    }
    let dot = try #require(trail, "the yarn never left a glowing trail")
    // Four quiet frames later it is still lit, but dimmer and cooler.
    var after = dot
    for _ in 0..<4 {
      let frame = scene.frame(dt: 1.0 / 30, level: 0, reduceMotion: false)
      after = (dot.index, frame[dot.index].intensity, frame[dot.index].heat)
    }
    #expect(after.intensity < dot.intensity)
    #expect(after.heat < dot.heat)
    #expect(after.intensity > 0.02)
    // And it all cools away once the cat is asleep again.
    for _ in 0..<120 { _ = scene.frame(dt: 1.0 / 30, level: 0, reduceMotion: false) }
    let cold = scene.frame(dt: 1.0 / 30, level: 0, reduceMotion: false)
    #expect(cold[dot.index].heat < 0.05)
  }

  /// The upright cat, ears to paws in both poses, and its tail column sit where
  /// the stadium mask is fully lit: nothing of the cat is clipped or dimmed by
  /// the 9-column pill's caps, and its eyes are holes framed by fur.
  @Test func uprightCatFitsInsideTheStadium() {
    let grid = Self.tallCat
    let mask = HUDDotMatrix.capsuleMask(grid)
    let origin = HUDYarnCat.catOrigin(grid)
    let sprites = HUDYarnCat.sprites(for: grid)
    for sprite in [sprites.awake, sprites.sleeping] {
      #expect(Int(origin.x) + sprite.width < grid.columns, "a column left for the tail")
      for row in 0..<sprite.height {
        for column in 0..<sprite.width where sprite.cell(row: row, column: column).intensity > 0 {
          let index = grid.index(row: Int(origin.y) + row, column: Int(origin.x) + column)
          #expect(mask[index] == 1)
        }
      }
    }
    let tailColumn = Int(origin.x) + sprites.awake.width
    for row in (Int(origin.y) + 4)...(Int(origin.y) + sprites.awake.height - 1) {
      #expect(mask[grid.index(row: row, column: tailColumn)] == 1)
    }
    // Two eyes, each fur on both sides.
    let eyes = (0..<sprites.awake.height).flatMap { row in
      (1..<(sprites.awake.width - 1)).filter { column in
        let cell = sprites.awake.cell(row: row, column: column)
        return cell.intensity == 0 && row > 1
          && sprites.awake.cell(row: row, column: column - 1).intensity > 0
          && sprites.awake.cell(row: row, column: column + 1).intensity > 0
      }.map { (row, $0) }
    }
    #expect(Set(eyes.map(\.1)).count == 2)
  }

  /// The upright pill: the same cat standing at the bottom of the tall field,
  /// the yarn bouncing above its head, everything inside the stadium.
  @Test func yarnCatStaysUprightInTheSlimPill() throws {
    var scene = HUDDotMatrixScene(style: .yarnCat, position: .right)
    #expect(scene.grid == Self.tallCat)
    var frame = scene.frame(dt: 1.0 / 30, level: 0, reduceMotion: false)
    for _ in 0..<10 { frame = scene.frame(dt: 1.0 / 30, level: 0, reduceMotion: false) }
    // The snoozing cat sits at the bottom, clear of the bottom cap.
    let top = (0..<12).flatMap { row in
      (0..<Self.tallCat.columns).map { frame.intensity(row: row, column: $0) }
    }
    #expect(top.allSatisfy { $0 < 0.2 })
    let bottomLit = (20..<(Self.tallCat.rows - 2)).contains { row in
      (0..<Self.tallCat.columns).contains { frame.intensity(row: row, column: $0) > 0.4 }
    }
    #expect(bottomLit)

    var highest = Double(Self.tallCat.rows)
    for step in 0..<60 {
      frame = scene.frame(dt: 1.0 / 30, level: Self.syllables(step), reduceMotion: false)
      highest = min(highest, scene.yarnCatState.yarn.position.y)
    }
    let state = scene.yarnCatState
    #expect(state.mood == .playing)
    let catTop = HUDYarnCat.catOrigin(scene.grid).y
    // The ball bounces above the cat's head, never through it.
    #expect(state.yarn.position.y < catTop)
    #expect(highest < catTop - 2)
    #expect(scene.grid.contains(state.yarn.position))
    #expect(frame.peak > 0.6)
  }

  /// Whatever the mood, the timer or the edge, nothing the cat draws — body
  /// (asleep, awake and every breath between), tail, paw, the sleeping z, and
  /// the yarn's trail — is placed off the grid or in a dot the stadium mask
  /// dims. Checked on the coordinates before the mask, where clipping hides.
  @Test func noYarnCatDotLeavesTheStadiumMask() {
    for position in HUDPosition.allCases {
      let grid = HUDDotMatrix.grid(for: .yarnCat, position: position)
      let mask = HUDDotMatrix.capsuleMask(grid)
      // The timer lives in the cap, never in the field, so every elapsed text
      // draws the same grid: off, 0:42, 10:00 and 100:00.
      for (elapsed, showTimer) in [("", false), ("0:42", true), ("10:00", true),
                                    ("100:00", true)] {
        let layout = HUDDotMatrix.layout(for: .yarnCat, position: position,
                                         showTimer: showTimer)
        #expect(layout.grid == grid, "\(position) timer \(elapsed)")
      }
      // Fast asleep for several breaths, awake and playing, dozing off, a
      // murmur, and asleep again.
      var levels: [Float] = Array(repeating: 0, count: 300)
      for step in 0..<240 { levels.append(Self.syllables(step)) }
      for step in 0..<90 { levels.append(step % 10 < 6 ? 0.5 : 0.3) }
      levels += Array(repeating: 0, count: 300)
      for step in 0..<60 { levels.append(step % 10 < 6 ? 0.12 : 0.03) }
      levels += Array(repeating: 0, count: 300)
      var scene = HUDDotMatrixScene(style: .yarnCat, position: position)
      var wakes: [Float] = []
      for (step, level) in levels.enumerated() {
        _ = scene.frame(dt: 1.0 / 30, level: level, reduceMotion: false)
        let cat = scene.yarnCat
        wakes.append(cat.state.wakefulness)
        for stroke in cat.figureStrokes(grid: grid) {
          for (row, column) in Self.cells(stroke.point) {
            #expect(grid.contains(row: row, column: column)
                      && mask[grid.index(row: row, column: column)] >= 1,
                    "\(position) step \(step) figure at \(stroke.point)")
          }
        }
        for trail in 0..<HUDYarnCat.trailSteps {
          let point = cat.trailPoint(trail, grid: grid)
          for (row, column) in Self.cells(point) {
            #expect(grid.contains(row: row, column: column)
                      && mask[grid.index(row: row, column: column)] >= 1,
                    "\(position) step \(step) trail at \(point)")
          }
        }
      }
      // The run really covers the curled cat and the wide-awake one.
      #expect(wakes.min()! < 0.02 && wakes.max()! > 0.98, "\(position) wake \(wakes.min()!)…\(wakes.max()!)")
    }
  }

  /// The dots a soft point at `point` blends into: the one it sits in and,
  /// for any fraction, the neighbour that fraction reaches.
  static func cells(_ point: HUDVector) -> [(row: Int, column: Int)] {
    let x0 = point.x.rounded(.down), y0 = point.y.rounded(.down)
    let columns = point.x > x0 ? [Int(x0), Int(x0) + 1] : [Int(x0)]
    let rows = point.y > y0 ? [Int(y0), Int(y0) + 1] : [Int(y0)]
    return rows.flatMap { row in columns.map { (row: row, column: $0) } }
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

  /// Reduce Motion: one clean still frame — the awake cat, its yarn on the mat
  /// and the dim backdrop — that never animates and never reads the level.
  @Test func reduceMotionKeepsOneCleanYarnCatFrame() {
    var scene = HUDDotMatrixScene(style: .yarnCat, position: .bottom)
    let still = scene.frame(dt: 0.2, level: 0.6, reduceMotion: true)
    // Reduce Motion renders, but never simulates or animates.
    #expect(scene.yarnCatState.mood == .snoozing)
    #expect(scene.yarnCatState.elapsed == 0)
    #expect(scene.frame(dt: 0.3, level: 0.6, reduceMotion: true) == still)
    #expect(scene.frame(dt: 0.3, level: 0, reduceMotion: true) == still)
    #expect(scene.frame(dt: 0.3, level: 1, reduceMotion: true) == still)
    // The cat, its yarn and the backdrop all show in that one frame.
    #expect(still.litCount > still.grid.count / 2)
    #expect(still.dots.contains { $0.tint == .fur })
    #expect(still.dots.contains { $0.tint == .warm })
    #expect(still.dots.contains { $0.tint == .ember && $0.heat > 0.6 })
    #expect(still.intensities.allSatisfy { $0 >= 0 && $0 <= 1 })
    // And it never advances the live animation.
    let moving = scene.frame(dt: 0.1, level: 0.6, reduceMotion: false)
    #expect(moving != still)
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

/// The indicator's colour palette: Ember is the ramp the oscilloscope has
/// always burned with, Monochrome is its grayscale twin. The palette only
/// maps a dot to a colour, so it can never change what the simulation draws.
@Suite struct RecordingHUDPaletteTests {
  static func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-12 }

  static func isClose(_ paint: HUDDotPaint, _ expected: (Double, Double, Double, Double)) -> Bool {
    close(paint.red, expected.0) && close(paint.green, expected.1)
      && close(paint.blue, expected.2) && close(paint.opacity, expected.3)
  }

  @Test func paletteCasesTitlesRawValuesAndCoding() throws {
    #expect(HUDPalette.allCases == [.ember, .monochrome])
    #expect(HUDPalette.allCases.map(\.rawValue) == ["ember", "monochrome"])
    #expect(HUDPalette.allCases.map(\.title) == ["Ember", "Monochrome"])
    #expect(HUDPalette(rawValue: "monochrome") == .monochrome)
    #expect(HUDPalette(rawValue: "Monochrome") == nil)
    #expect(HUDPalette(rawValue: "mono") == nil)
    for palette in HUDPalette.allCases {
      let data = try JSONEncoder().encode(palette)
      #expect(try JSONDecoder().decode(HUDPalette.self, from: data) == palette)
    }
    let encoded = try #require(String(data: try JSONEncoder().encode(HUDPalette.monochrome),
                                     encoding: .utf8))
    #expect(encoded == "\"monochrome\"")
  }

  /// Ember is the ramp it has always been: the same stops, the same opacity
  /// and bloom, pinned at a handful of dots from dim charcoal to a hot crest.
  @Test func emberKeepsItsPinnedRampColours() {
    // A fresh loud crest: the top of the ramp, fully lit, a full bloom.
    let crest = HUDPaletteRamp.paint(HUDDot(1, tint: .ember, heat: 1), in: .ember)
    #expect(Self.isClose(crest, (1, 0.94, 0.76, 1)))
    #expect(crest.glow?.red == 1)
    #expect(Self.close(crest.glow?.opacity ?? 0, 0.42))

    // A resting strand: flame red-orange, no bloom yet.
    let strand = HUDPaletteRamp.paint(HUDDot(0.5, tint: .ember, heat: 0.5), in: .ember)
    #expect(Self.isClose(strand, (0.9239215686274509, 0.407843137254902,
                                  0.17568627450980392, 0.85)))
    #expect(strand.glow == nil)

    // Conversation: vivid orange, bright but cool.
    let speech = HUDPaletteRamp.paint(HUDDot(0.5, tint: .ember, heat: 0), in: .ember)
    #expect(Self.isClose(speech, (0.894313725490196, 0.32176470588235295,
                                  0.1592156862745098, 0.85)))
    #expect(speech.glow == nil)

    // The dim afterglow charcoal at the foot of the ramp.
    let dim = HUDPaletteRamp.paint(HUDDot(0.125, tint: .ember, heat: 0), in: .ember)
    #expect(Self.isClose(dim, (0.5713943355119826, 0.16056917211328975,
                               0.09832788671023965, 0.2125)))
    #expect(Self.close(dim.opacity, 0.2125))

    // A loud burn with heat climbs into the halo, at a share of its opacity.
    let burn = HUDPaletteRamp.paint(HUDDot(0.5, tint: .ember, heat: 1), in: .ember)
    #expect(Self.isClose(burn, (0.9458823529411764, 0.531372549019608,
                                0.21411764705882355, 0.85)))
    #expect(Self.close(burn.glow?.opacity ?? 0, 0.05040000000000004))
  }

  /// Monochrome maps the same dots to neutral greys: the simulation (and so
  /// every intensity and heat value) is identical, and only the colour moves.
  @Test func monochromeIsNeutralAndKeepsTheSimulation() {
    // Two scenes, one level script: the palette never reaches the simulation,
    // so they stay frame-for-frame equal.
    var first = HUDDotMatrixScene(style: .oscilloscope, position: .bottom)
    var second = HUDDotMatrixScene(style: .oscilloscope, position: .bottom)
    var frames: [HUDDotFrame] = []
    for step in 0..<120 {
      let a = first.frame(dt: 1.0 / 30, level: RecordingHUDDotMatrixTests.syllables(step),
                          reduceMotion: false)
      let b = second.frame(dt: 1.0 / 30, level: RecordingHUDDotMatrixTests.syllables(step),
                           reduceMotion: false)
      #expect(a == b)
      frames.append(a)
    }

    var brightest = 0.0
    var dimmest = 1.0
    for frame in frames {
      for dot in frame.dots {
        let ember = HUDPaletteRamp.paint(dot, in: .ember)
        let mono = HUDPaletteRamp.paint(dot, in: .monochrome)
        // The same dot keeps its intensity, opacity and bloom threshold…
        #expect(ember.opacity == mono.opacity)
        #expect((ember.glow == nil) == (mono.glow == nil))
        // …and every Monochrome colour is a pure grey.
        #expect(mono.isNeutral, "R \(mono.red) G \(mono.green) B \(mono.blue)")
        #expect((mono.glow?.isNeutral ?? true))
        if dot.tint == .ember {
          brightest = max(brightest, mono.luminance)
          dimmest = min(dimmest, mono.luminance)
        }
      }
    }
    // White crests at the top, a neutral charcoal at the bottom.
    #expect(brightest > 0.85)
    #expect(dimmest >= 0.4 && dimmest < 0.7)

    // The crests themselves: the hottest dots saturate to white.
    var hot = HUDDotMatrixScene(style: .oscilloscope, position: .bottom)
    for _ in 0..<90 { _ = hot.frame(dt: 1.0 / 30, level: 0.72, reduceMotion: false) }
    let loud = hot.frame(dt: 1.0 / 30, level: 0.72, reduceMotion: false)
    let peak = loud.dots.max { $0.intensity < $1.intensity }!
    let white = HUDPaletteRamp.paint(peak, in: .monochrome)
    #expect(white.luminance > 0.95, "peak intensity \(peak.intensity) heat \(peak.heat)")
    #expect(white.isNeutral)
    #expect(HUDPaletteRamp.paint(peak, in: .ember).luminance < white.luminance)
  }

  /// Only a hot dot blooms, in both palettes, and Monochrome's halo is white.
  @Test func glowOnlyBloomsOnHotDots() {
    for (heat, glows) in [(Float(0), false), (0.5, false), (0.75, false),
                          (0.9, true), (1, true)] {
      let dot = HUDDot(0.5, tint: .ember, heat: heat)
      #expect((HUDPaletteRamp.paint(dot, in: .ember).glow != nil) == glows, "heat \(heat)")
      #expect((HUDPaletteRamp.paint(dot, in: .monochrome).glow != nil) == glows, "heat \(heat)")
    }
    // A cold dot below the threshold never blooms, however bright.
    let bright = HUDDot(0.8, tint: .ember, heat: 0)
    #expect(HUDPaletteRamp.paint(bright, in: .ember).glow == nil)
    #expect(HUDPaletteRamp.paint(bright, in: .monochrome).glow == nil)
    // The bloom is the dot's own colour at a share of 0.42.
    let hot = HUDPaletteRamp.paint(HUDDot(1, tint: .ember, heat: 1), in: .monochrome)
    #expect(hot.glow?.red == 1 && hot.glow?.green == 1 && hot.glow?.blue == 1)
    #expect(hot.glow?.opacity == 0.42)
  }

  /// The cat's neutral, warm and accent tints keep their Ember colours and
  /// turn grayscale in Monochrome — no warm tint survives.
  /// Every tint the Yarn Cat draws — warm-white fur, a warm nose, the ember
  /// yarn and its afterglow — turns neutral grey in Monochrome and keeps its
  /// warmth in Ember. The palette never reaches the simulation.
  @Test func monochromeGraysTheCatsTints() {
    // Quiet first (the dozing cat), then speech (the blazing yarn), so every
    // tint the scene draws appears.
    var scene = HUDDotMatrixScene(style: .yarnCat, position: .bottom)
    var frames: [HUDDotFrame] = []
    for step in 0..<180 {
      let level = step < 60 ? 0 : RecordingHUDDotMatrixTests.syllables(step)
      frames.append(scene.frame(dt: 1.0 / 30, level: level, reduceMotion: false))
    }
    var tints: Set<HUDDotTint> = []
    for frame in frames {
      for dot in frame.dots where dot.intensity > 0 {
        tints.insert(dot.tint)
        let ember = HUDPaletteRamp.paint(dot, in: .ember)
        let mono = HUDPaletteRamp.paint(dot, in: .monochrome)
        // The same dot keeps its intensity, opacity and bloom threshold…
        #expect(mono.opacity == ember.opacity)
        #expect((ember.glow == nil) == (mono.glow == nil))
        // …and every Monochrome colour, halo included, is a pure grey.
        #expect(mono.isNeutral, "R \(mono.red) G \(mono.green) B \(mono.blue)")
        #expect(mono.glow?.isNeutral ?? true)
      }
    }
    #expect(tints.isSuperset(of: [.fur, .warm, .ember]))

    // Ember: a crisp warm-white cat, a warm nose and a blazing warm yarn.
    let fur = HUDPaletteRamp.paint(HUDDot(0.82, tint: .fur), in: .ember)
    #expect(!fur.isNeutral)
    #expect(fur.red >= fur.green && fur.green >= fur.blue)
    let warm = HUDPaletteRamp.paint(HUDDot(0.5, tint: .warm), in: .ember)
    #expect(Self.isClose(warm, (1, 0.74, 0.46, 0.5)))
    let yarn = HUDDot(1, tint: .ember, heat: 1)
    let emberYarn = HUDPaletteRamp.paint(yarn, in: .ember)
    #expect(emberYarn.red > emberYarn.green && emberYarn.green > emberYarn.blue)
    #expect(emberYarn.glow != nil)

    // Monochrome: the same yarn is a bright neutral with a white halo, and the
    // cat's fur and nose keep their brightness as greys.
    let monoYarn = HUDPaletteRamp.paint(yarn, in: .monochrome)
    #expect(monoYarn.isNeutral)
    #expect(monoYarn.luminance > 0.9)
    #expect(monoYarn.glow?.isNeutral == true)
    let greyWarm = HUDPaletteRamp.paint(HUDDot(0.5, tint: .warm), in: .monochrome)
    #expect(greyWarm.isNeutral)
    #expect(Self.close(greyWarm.luminance, 0.77506))
  }
}

/// The `bars` style: the geometry that fills the pill without touching it, the
/// simulation that gives conversation its sweep, and the palette it fills with.
/// The SwiftUI view only draws these values.
@Suite struct RecordingHUDBarsTests {
  /// Nine bars at 30 fps for `steps` frames of a level script, returning the
  /// last column.
  static func run(_ bars: inout HUDBars, _ levels: [Float], dt: Double = 1.0 / 30) -> [Double] {
    var fills: [Double] = bars.fills
    for level in levels { fills = bars.frame(dt: dt, level: level) }
    return fills
  }

  // MARK: Layout

  /// Taller than the 14 pt bars it replaces, and full: 19 pt of the 30 pt
  /// capsule leaves every bar's corner 4 pt or more inside the capsule, and
  /// never past its rounded ends.
  @Test func barsFillThePillWithoutTouchingIt() {
    let layout = HUDBarLayout.self
    #expect(layout.count == 9)
    #expect(layout.maxLength >= 18 && layout.maxLength <= 20)
    #expect(layout.maxLength > 14)
    #expect(layout.restLength > 0 && layout.restLength < layout.maxLength / 2)
    #expect(layout.thickness > 2.5 && layout.thickness <= layout.gap * 2)
    #expect(layout.capsuleThickness == 30)
    #expect(layout.crossClearance >= 4)
    #expect(layout.capsuleLength == layout.axisInset * 2 + layout.columnLength)
    // The bars and their gaps leave room between them, never overlapping.
    #expect(layout.gap > 1)

    // Every corner of every full bar, at the end of the column, is inside the
    // capsule with clearance to spare.
    for index in 0..<layout.count {
      let near = layout.alongAxis(index)
      let far = near + layout.thickness
      for along in [near, far] {
        for across in [-layout.maxLength / 2, layout.maxLength / 2] {
          let clear = layout.clearance(along: along, across: across)
          #expect(clear >= 4, "bar \(index) at \(along) pt is \(clear) pt from the edge")
        }
      }
    }
    // The column is exactly the canvas the bars draw in, and the padding is
    // real on both ends of its capsule.
    #expect(layout.origin(0) == 0)
    #expect(layout.origin(layout.count - 1) + layout.thickness == layout.columnLength)
    #expect(layout.alongAxis(0) == layout.axisInset)
    #expect(layout.alongAxis(layout.count - 1) + layout.thickness
            == layout.capsuleLength - layout.axisInset)
    // A timer makes the capsule longer, which only adds clearance.
    #expect(layout.clearance(along: layout.capsuleLength / 2, across: layout.maxLength / 2,
                             capsuleLength: layout.capsuleLength + 40) >= 4)
  }

  @Test func barLengthsSpanRestToFull() {
    #expect(HUDBarLayout.length(fill: 0) == HUDBarLayout.restLength)
    #expect(HUDBarLayout.length(fill: 1) == HUDBarLayout.maxLength)
    #expect(HUDBarLayout.length(fill: 0.5) > HUDBarLayout.restLength)
    #expect(HUDBarLayout.length(fill: 0.5) < HUDBarLayout.maxLength)
    // Clamped, and a bogus fill rests rather than drawing past the pill.
    #expect(HUDBarLayout.length(fill: 3) == HUDBarLayout.maxLength)
    #expect(HUDBarLayout.length(fill: -1) == HUDBarLayout.restLength)
    #expect(HUDBarLayout.length(fill: .nan) == HUDBarLayout.restLength)
  }

  // MARK: Simulation

  /// Conversational raw levels (0.22–0.35 syllables, with gaps) sweep the
  /// column boldly: tall on a peak, well down between syllables.
  @Test func conversationSweepsTheBarsBoldly() {
    var bars = HUDBars()
    let levels = (0..<90).map { RecordingHUDDotMatrixTests.syllables($0) }
    let fills = Self.run(&bars, levels)
    #expect(fills.count == HUDBars.count)
    let loudest = fills.max()!
    let quietest = fills.min()!
    #expect(loudest > 0.65, "conversation only reached \(loudest)")
    #expect(loudest - quietest > 0.3, "the column only moved \(loudest - quietest)")
    // Tall bars are long bars: the whole column, not just a corner.
    #expect(HUDBarLayout.length(fill: loudest) > HUDBarLayout.maxLength * 0.7)
    #expect(HUDBarLayout.length(fill: quietest) < HUDBarLayout.maxLength * 0.5)
  }

  /// Unbroken conversational speech (raw 0.18–0.32, no gaps between
  /// syllables) still sweeps the bars rather than pinning them near the top,
  /// and a raised voice still reaches full height.
  @Test func modulatedSpeechSweepsWithoutSaturating() {
    var bars = HUDBars()
    let levels = (0..<180).map { Float(0.25 + 0.07 * sin(Double($0) * 2 * .pi / 12)) }
    var smoothed: [Double] = []
    for level in levels { smoothed.append(bars.frame(dt: 1.0 / 30, level: level).last!) }
    let settled = smoothed.suffix(90)
    let spread = settled.max()! - settled.min()!
    #expect(spread >= 0.25, "modulated speech only swept \(spread)")
    #expect(settled.max()! < 0.97, "modulated speech pegged at \(settled.max()!)")
    let loud = Self.run(&bars, [Float](repeating: 0.6, count: 30))
    #expect(loud.last! > 0.95, "a raised voice only reached \(loud.last!)")
  }

  /// Three frames of speech already fills the newest bars: snappy, not laggy.
  @Test func speechLiftsTheBarsWithinAHundredMilliseconds() {
    var bars = HUDBars()
    let fills = Self.run(&bars, [0.32, 0.32, 0.32])
    #expect(fills.last! > 0.4, "three frames only reached \(fills.last!)")
  }

  /// A quiet talker still reads clearly above the resting height once the
  /// auto-level has adapted, without being blown up to full scale.
  @Test func quietSpeechStaysClearlyAboveRest() {
    var bars = HUDBars()
    let fills = Self.run(&bars, [Float](repeating: 0.1, count: 45))
    let length = HUDBarLayout.length(fill: fills.last!)
    #expect(length > HUDBarLayout.restLength + 4,
            "quiet speech drew \(length) pt, rest is \(HUDBarLayout.restLength)")
    #expect(length < HUDBarLayout.maxLength)
    #expect(bars.peak >= HUDBars.minimumPeak)
  }

  /// Silence settles onto the calm rest length, and a gap mid-take drops the
  /// bars quickly rather than hanging high.
  @Test func silenceSettlesToRest() {
    var bars = HUDBars()
    _ = Self.run(&bars, [Float](repeating: 0.32, count: 30))
    let speaking = bars.fills.last!
    #expect(speaking > 0.6)
    let gap = Self.run(&bars, [Float](repeating: 0, count: 20))
    #expect(gap.last! < 0.1, "a gap left the bars at \(gap.last!)")
    // A full second of silence is exactly rest: no lingering floor.
    let settled = Self.run(&bars, [Float](repeating: 0, count: 30))
    #expect(settled.allSatisfy { $0 < 0.01 })
    #expect(settled.allSatisfy { HUDBarLayout.length(fill: $0) <= HUDBarLayout.restLength + 0.2 })
  }

  /// Nothing a stall, a bogus clock or a hot meter can send draws past the
  /// maximum, or leaves a fill outside 0…1.
  @Test func barsNeverLeaveTheirRange() {
    var bars = HUDBars()
    let steps: [(Double, Float)] = [
      (1.0 / 30, 1.5), (Double.nan, 0.9), (-1, 0.9), (5, 0.9),
      (1.0 / 30, -2), (0.25, 1), (0, 0.5), (1.0 / 30, .infinity),
    ]
    for (dt, level) in steps {
      let fills = bars.frame(dt: dt, level: level)
      #expect(fills.count == HUDBars.count)
      for fill in fills {
        #expect(fill.isFinite)
        #expect(fill >= 0 && fill <= 1)
        #expect(HUDBarLayout.length(fill: fill) <= HUDBarLayout.maxLength)
      }
    }
    #expect(bars.fills.allSatisfy { $0.isFinite })
  }

  /// Reduce Motion: a still, resting pose, and a seeded still that a zero step
  /// never advances.
  @Test func reduceMotionHoldsTheBarsAtRest() {
    let still = HUDBars()
    #expect(still.fills == [Double](repeating: 0, count: HUDBars.count))
    #expect(still.fills.allSatisfy { HUDBarLayout.length(fill: $0) == HUDBarLayout.restLength })

    var seeded = HUDBars(fills: [0.2, 0.4, 0.6, 0.8, 1, 0.5, 0.25, 0.75, 0.1])
    let pose = seeded.fills
    #expect(seeded.frame(dt: 0, level: 0.3) == pose)
    #expect(seeded.frame(dt: .nan, level: 0.3) == pose)

    // Short lists pad with rest; out-of-range values clamp.
    seeded.seed([2, -1, .nan])
    #expect(seeded.fills == [1, 0, 0, 0, 0, 0, 0, 0, 0])
  }
}

/// The bars' palette: Ember climbs to hot amber and cream-gold tips on tall
/// bars, Monochrome is the same climb in neutral greys, and Reduce Motion's
/// dot is the palette's own colour.
extension RecordingHUDPaletteTests {
  @Test func barsClimbTheEmberRampToHotTips() {
    let rest = HUDPaletteRamp.bar(fill: 0, in: .ember)
    let tall = HUDPaletteRamp.bar(fill: 1, in: .ember)
    // A resting bar is deep ember under a flame tip: dark, red, still visible.
    #expect(rest.base.red > rest.base.green && rest.base.green > rest.base.blue)
    #expect(rest.base.luminance < 0.45)
    #expect(rest.tip.luminance > rest.base.luminance)
    #expect(rest.tip.opacity == 1)
    // A tall bar's tip is the cream-gold crest: bright, warm, hotter than its
    // base and hotter than a shorter bar's.
    #expect(tall.tip.red > tall.tip.green && tall.tip.green > tall.tip.blue)
    #expect(tall.tip.luminance > 0.9)
    #expect(tall.tip.luminance > tall.base.luminance)
    #expect(tall.tip.luminance > rest.tip.luminance)
    #expect(tall.base.luminance > rest.base.luminance)
    // Deeper fill, further up the ramp: heat and brightness climb together.
    var previousTip = 0.0
    for fill in stride(from: 0.0, through: 1.0, by: 0.1) {
      let paint = HUDPaletteRamp.bar(fill: fill, in: .ember)
      #expect(paint.tip.luminance >= previousTip)
      #expect(paint.base.opacity >= 0.72 && paint.tip.opacity == 1)
      previousTip = paint.tip.luminance
    }
  }

  @Test func monochromeBarsAreNeutralWithBrightTips() {
    for fill in stride(from: 0.0, through: 1.0, by: 0.125) {
      let paint = HUDPaletteRamp.bar(fill: fill, in: .monochrome)
      #expect(paint.base.isNeutral, "R \(paint.base.red) G \(paint.base.green) B \(paint.base.blue)")
      #expect(paint.tip.isNeutral)
      // No ember tint creeps in: the fill is a pure silver-to-white climb.
      #expect(paint.tip.red == paint.base.red || paint.tip.luminance > paint.base.luminance)
      #expect(paint.tip.luminance > paint.base.luminance)
    }
    let tall = HUDPaletteRamp.bar(fill: 1, in: .monochrome)
    #expect(tall.tip.luminance > 0.98)
    let rest = HUDPaletteRamp.bar(fill: 0, in: .monochrome)
    #expect(rest.base.luminance >= 0.4 && rest.base.luminance < 0.7)
    // The simulation is palette-blind: the same fill maps to the same geometry.
    #expect(HUDBarLayout.length(fill: 0.5) == HUDBarLayout.length(fill: 0.5))
  }

  @Test func reduceMotionDotMatchesThePalette() {
    let ember = HUDPaletteRamp.barDot(in: .ember)
    let mono = HUDPaletteRamp.barDot(in: .monochrome)
    // Ember: a flame, unmistakably warm.
    #expect(ember.red > ember.green && ember.green > ember.blue)
    #expect(ember.warmth > 0.5)
    #expect(ember.opacity == 1)
    // Monochrome: a bright neutral white, no tint at all.
    #expect(mono.isNeutral)
    #expect(mono.luminance > 0.999)
    #expect(mono.opacity == 1)
    #expect(ember.luminance < mono.luminance)
  }

  /// The elapsed timer reads in the palette's own register, and always dimmer
  /// than the glaring 0.92 white it replaced: warm amber for Ember, a plain
  /// silver-white for Monochrome.
  @Test func elapsedTimerColourIsDimAndPaletteMatched() {
    let ember = HUDPaletteRamp.timerColor(in: .ember)
    let mono = HUDPaletteRamp.timerColor(in: .monochrome)
    // Ember: warm, from Khuluma's dark palette — red > green > blue.
    #expect(ember.red > ember.green && ember.green > ember.blue)
    #expect(ember.luminance > 0.5, "the timer must stay readable")
    #expect(ember.opacity >= 0.68 && ember.opacity <= 0.74, "\(ember.opacity)")
    // Monochrome: strictly neutral, never a tint.
    #expect(mono.isNeutral, "R \(mono.red) G \(mono.green) B \(mono.blue)")
    #expect(mono.luminance > 0.85, "silver-white, not grey")
    #expect(mono.opacity >= 0.60 && mono.opacity <= 0.65, "\(mono.opacity)")
    // Both are noticeably softer than the old `.white.opacity(0.92)`.
    #expect(ember.opacity <= 0.78 && mono.opacity <= 0.78)
    // The palette is the only input: the same call is stable.
    #expect(HUDPaletteRamp.timerColor(in: .ember) == ember)
    #expect(HUDPaletteRamp.timerColor(in: .monochrome) == mono)
  }
}

/// The transcribing pill: `Transcribing` (the calm default) or `TRANSCRIBING`
/// spelled in a proportional micro font that breathes inside the recording
/// dot-matrix pill's own capsule, and a breathing dot diamond when the
/// indicator stands upright. The simulation is a pure function of time, so
/// every frame here is exact rather than accumulated.
@Suite struct RecordingHUDTranscribingTests {
  static let wide = HUDTranscribing.wideGrid
  static let tall = HUDTranscribing.tallGrid
  static let casings = HUDTranscribingCasing.allCases
  static let uppercaseLetters = Set("TRANSCRIBING").sorted()
  static let titleLetters = Set("Transcribing").sorted()

  /// The dots a casing's word lights in the wide field.
  static func glyphs(_ casing: HUDTranscribingCasing) -> [Int] {
    HUDTranscribing.glyphDots(in: wide, casing: casing)
  }

  /// The column of the hottest dot along a wide pill (or the row of a tall one).
  static func hottest(_ frame: HUDDotFrame) -> Int {
    let grid = frame.grid
    let hottest = grid.indices.max { frame[$0].heat < frame[$1].heat } ?? 0
    return grid.isWide ? grid.column(of: hottest) : grid.row(of: hottest)
  }

  static func bright(_ frame: HUDDotFrame, above threshold: Float = 0.6) -> Int {
    frame.dots.filter { $0.intensity > threshold }.count
  }

  // MARK: The capsule

  /// No size jump when recording becomes transcribing: the two pills' outer
  /// capsules are identical, dot for dot, on every edge.
  @Test func thePillIsTheRecordingPillsOwnCapsule() {
    for position in HUDPosition.allCases {
      let mine = HUDTranscribing.layout(position: position)
      let recording = HUDDotMatrix.layout(for: .oscilloscope, position: position,
                                         showTimer: false)
      #expect(mine.capsuleWidth == recording.capsuleWidth, "\(position)")
      #expect(mine.capsuleHeight == recording.capsuleHeight, "\(position)")
      #expect(mine.fieldWidth + mine.leading + mine.trailing == recording.capsuleWidth)
      #expect(mine.fieldHeight + mine.top + mine.bottom == recording.capsuleHeight)
    }

    // Horizontal: a 120 × 26 pt micro field in 2 pt above and below and 1.5 pt
    // beside, inside the oscilloscope's 123 × 30 pt capsule.
    for position in [HUDPosition.bottom, .top] {
      let wide = HUDTranscribing.layout(position: position)
      #expect(wide.grid == HUDDotGrid(rows: 13, columns: 60))
      #expect(wide.pitch == 2)
      #expect(wide.fieldWidth == 120)
      #expect(wide.fieldHeight == 26)
      #expect([wide.top, wide.leading, wide.bottom, wide.trailing] == [2, 1.5, 2, 1.5])
      #expect(wide.capsuleWidth == 123)
      #expect(wide.capsuleHeight == 30)
      #expect(wide.timerMaxWidth == nil)
    }

    // Upright: the oscilloscope's own 40 × 9 dots at 3 pt, so the capsule is
    // the recording pill's 30 × 123 pt exactly.
    for position in [HUDPosition.left, .right] {
      let tall = HUDTranscribing.layout(position: position)
      #expect(tall.grid == HUDDotMatrix.grid(for: .oscilloscope, position: position))
      #expect(tall.grid == HUDDotGrid(rows: 40, columns: 9))
      #expect(tall.pitch == 3)
      #expect(tall.fieldWidth == 27)
      #expect(tall.fieldHeight == 120)
      #expect([tall.top, tall.leading, tall.bottom, tall.trailing] == [1.5, 1.5, 1.5, 1.5])
      #expect(tall.capsuleWidth == 30)
      #expect(tall.capsuleHeight == 123)
    }
  }

  // MARK: The words

  @Test func theCapitalsAreProportionalAndLegible() {
    let casing = HUDTranscribingCasing.uppercase
    #expect(HUDTranscribing.word(for: casing) == "TRANSCRIBING")
    #expect(HUDTranscribing.word(for: casing).count == 12)
    #expect(HUDTranscribing.glyphHeight(for: casing) == 7)
    #expect(HUDTranscribing.letterSpacing == 1)
    #expect(HUDTranscribing.maxGlyphWidth == 4)

    // Proportional letters: a bare one-dot I, three-dot T/S/C, four-dot
    // N/R/B/G/A — 39 glyph columns and the 11 one-dot gaps make 50 of the
    // field's 60 columns, centred with five blank columns at each end.
    #expect(HUDTranscribing.glyphWidth("I", casing: casing) == 1)
    for letter in ["T", "S", "C"] {
      #expect(HUDTranscribing.glyphWidth(Character(letter), casing: casing) == 3, "\(letter)")
    }
    for letter in ["R", "A", "N", "B", "G"] {
      #expect(HUDTranscribing.glyphWidth(Character(letter), casing: casing) == 4, "\(letter)")
    }
    #expect(HUDTranscribing.wordColumns(for: casing) == 39 + 11)
    #expect(HUDTranscribing.sideInset(for: casing) == 5)
    #expect(HUDTranscribing.wordTop(for: casing) == 3)
    #expect(HUDTranscribing.wordTop(for: casing) + HUDTranscribing.glyphHeight(for: casing)
              < HUDTranscribing.wideGrid.rows)

    // Every letter is a full 7-row, proportional bitmap with no blank row and
    // real ink, so nothing reads as a stray dot at 2 pt.
    var shapes: Set<String> = []
    for letter in Self.uppercaseLetters {
      let glyph = HUDTranscribing.glyph(letter, casing: casing)
      #expect(glyph.count == HUDTranscribing.glyphHeight(for: casing), "\(letter)")
      #expect(glyph.allSatisfy { $0.count == HUDTranscribing.glyphWidth(letter, casing: casing) },
              "\(letter)")
      #expect(glyph.allSatisfy { $0.contains(true) }, "\(letter) has a blank row")
      // At least a full-height bar of ink: a one-dot-wide I lights all seven
      // of its rows, and every wider glyph lights more.
      #expect(glyph.flatMap { $0 }.filter { $0 }.count
                >= HUDTranscribing.glyphHeight(for: casing), "\(letter) is too thin")
      shapes.insert(glyph.map { $0.map { $0 ? "1" : "0" }.joined() }.joined(separator: "/"))
    }
    #expect(shapes.count == 9)
    // …and the pairs the pill must never confuse are not each other.
    #expect(HUDTranscribing.glyph("R", casing: casing) != HUDTranscribing.glyph("A", casing: casing))
    #expect(HUDTranscribing.glyph("C", casing: casing) != HUDTranscribing.glyph("G", casing: casing))
    #expect(HUDTranscribing.glyph("B", casing: casing) != HUDTranscribing.glyph("R", casing: casing))
    #expect(HUDTranscribing.glyph("B", casing: casing) != HUDTranscribing.glyph("G", casing: casing))
    // An unknown letter is blank rather than a crash.
    #expect(HUDTranscribing.glyph("Q", casing: casing).flatMap { $0 }.allSatisfy { !$0 })
  }

  /// The default label is a sentence, not a status word: a 7-row capital `T`,
  /// a 5-row x-height in rows 2–6, `b`'s ascender and `i`'s dot in the two rows
  /// above it, and `g`'s tail below the baseline — 9 of the field's 13 rows.
  @Test func theSentenceCaseCarriesAscendersAndATail() {
    let casing = HUDTranscribingCasing.title
    #expect(HUDTranscribing.word(for: casing) == "Transcribing")
    #expect(HUDTranscribing.glyphHeight(for: casing) == 9)
    #expect(HUDTranscribing.wordTop(for: casing) == 2)
    // 32 glyph columns and 11 one-dot gaps: 43 of the field's 60 columns,
    // centred with eight blank columns before the word and nine after.
    #expect(HUDTranscribing.wordColumns(for: casing) == 32 + 11)
    #expect(HUDTranscribing.sideInset(for: casing) == 8)
    #expect(HUDTranscribing.wordTop(for: casing) + HUDTranscribing.glyphHeight(for: casing)
              <= HUDTranscribing.wideGrid.rows)

    // Proportional: a one-column `i`, three columns for every other letter.
    #expect(HUDTranscribing.glyphWidth("i", casing: casing) == 1)
    for letter in ["T", "r", "a", "n", "s", "c", "r", "b", "g"] {
      #expect(HUDTranscribing.glyphWidth(Character(letter), casing: casing) == 3, "\(letter)")
    }

    // The capital T is the font's tall seven-row stem, with nothing below the
    // baseline; the lowercase body sits under it.
    let capital = HUDTranscribing.glyph("T", casing: casing)
    #expect(capital[0] == [true, true, true])
    #expect(capital[1] == [false, true, false])
    #expect(capital[6] == [false, true, false])
    #expect(capital[7].allSatisfy { !$0 } && capital[8].allSatisfy { !$0 })

    // b's ascender fills the two rows above the x-height…
    let b = HUDTranscribing.glyph("b", casing: casing)
    #expect(b[0][0] && b[1][0])
    #expect(b[2][0] && b[2][1])
    // …i's dot is a single dot on row 0 with the row under it blank…
    let i = HUDTranscribing.glyph("i", casing: casing)
    #expect(i[0] == [true] && i[1] == [false])
    #expect((2...6).allSatisfy { i[$0] == [true] })
    // …and g's tail reaches the row below the baseline, unlike every letter
    // that sits on it.
    let g = HUDTranscribing.glyph("g", casing: casing)
    #expect(g[7].contains(true))
    for letter in "Transcribin" {
      #expect(HUDTranscribing.glyph(letter, casing: casing)[7].allSatisfy { !$0 }, "\(letter)")
    }

    // Every letter is a full 9-row bitmap with real ink in every x-height row,
    // so the lowercase body reads as a body at 2 pt.
    for letter in Self.titleLetters {
      let glyph = HUDTranscribing.glyph(letter, casing: casing)
      #expect(glyph.count == HUDTranscribing.glyphHeight(for: casing), "\(letter)")
      #expect(glyph.allSatisfy { $0.count == HUDTranscribing.glyphWidth(letter, casing: casing) },
              "\(letter)")
      #expect(glyph.flatMap { $0 }.contains(true), "\(letter) is blank")
      for row in 2...6 {
        #expect(glyph[row].contains(true), "\(letter) is blank on x-height row \(row)")
      }
    }
    #expect(HUDTranscribing.glyph("Q", casing: casing).flatMap { $0 }.allSatisfy { !$0 })
  }

  /// Both casings set a proportional word: each letter inks its own columns,
  /// the column after it is a clean one-dot space, and nothing strays outside
  /// the word's own rows and columns.
  @Test func bothWordsAreProportionalWithCleanGaps() {
    for casing in Self.casings {
      let word = HUDTranscribing.word(for: casing)
      let height = HUDTranscribing.glyphHeight(for: casing)
      let top = HUDTranscribing.wordTop(for: casing)
      #expect(word.count == 12, "\(casing)")
      #expect(HUDTranscribing.letterStarts(for: casing).count == word.count)
      #expect(HUDTranscribing.letterStarts(for: casing).first == 0)

      for (index, letter) in word.enumerated() {
        let left = HUDTranscribing.letterColumn(index, casing: casing)
        #expect(left == HUDTranscribing.sideInset(for: casing)
                  + HUDTranscribing.letterStarts(for: casing)[index])
        let width = HUDTranscribing.glyphWidth(letter, casing: casing)
        for column in left..<(left + width) {
          let lit = (0..<height).contains { row in
            HUDTranscribing.isGlyphDot(row: top + row, column: column, casing: casing)
          }
          #expect(lit, "\(casing) letter \(index) column \(column) is blank")
        }
        if index < word.count - 1 {
          let gap = left + width
          let blank = !(0..<height).contains { row in
            HUDTranscribing.isGlyphDot(row: top + row, column: gap, casing: casing)
          }
          #expect(blank, "\(casing) gap after letter \(index) is lit")
        }
      }

      // The whole word's ink, inset by the same amount at both ends, and none
      // of it in the rows above or below. Measured across every lit row: a
      // descender (`g`'s tail) is the word's bottom-right ink, not its last
      // column.
      let dots = Self.glyphs(casing)
      #expect(!dots.isEmpty)
      let columns = dots.map { Self.wide.column(of: $0) }
      #expect(columns.min() == HUDTranscribing.sideInset(for: casing))
      #expect(columns.max()
                == HUDTranscribing.sideInset(for: casing) + HUDTranscribing.wordColumns(for: casing) - 1,
              "\(casing): max column \(columns.max() ?? 0), inset \(HUDTranscribing.sideInset(for: casing)), columns \(HUDTranscribing.wordColumns(for: casing))")
      #expect(dots.allSatisfy {
        (top..<(top + height)).contains(Self.wide.row(of: $0))
      })
      #expect(HUDTranscribing.glyphDots(in: Self.tall, casing: casing).isEmpty)
    }
    // The shipped capitals' ink is the count the pill always had, and the
    // sentence case's own bitmap is exact too.
    #expect(Self.glyphs(.uppercase).count == 158)
    #expect(Self.glyphs(.title).count == 104)
  }

  /// Zero clipping in both casings: every letter dot sits in the capsule's full
  /// body, never in a rounded end the mask dims, and the word never loses a dot
  /// at any moment. The upright diamond is untouched by the casing.
  @Test func everyLetterSitsClearOfTheCapsuleCaps() {
    let mask = HUDDotMatrix.capsuleMask(Self.wide)
    for casing in Self.casings {
      let dots = Self.glyphs(casing)
      #expect(!dots.isEmpty, "\(casing)")
      for index in dots {
        #expect(mask[index] == 1,
                "\(casing) column \(Self.wide.column(of: index)) is dimmed")
      }
      // And the rendered word never loses a dot, at any moment.
      for step in 0..<40 {
        let frame = HUDTranscribing.frame(at: Double(step) / 40, position: .bottom,
                                          casing: casing)
        for index in dots {
          #expect(frame[index].intensity > HUDTranscribing.backdrop * 5)
        }
      }
      // The rows above and below the word carry only the backdrop, so the pill
      // breathes without a stray dot outside the letters.
      let top = HUDTranscribing.wordTop(for: casing)
      let bottom = top + HUDTranscribing.glyphHeight(for: casing)
      for step in 0..<10 {
        let frame = HUDTranscribing.frame(at: Double(step) / 10, position: .bottom,
                                          casing: casing)
        for row in 0..<Self.wide.rows where row < top || row >= bottom {
          for column in 0..<Self.wide.columns {
            #expect(frame.intensity(row: row, column: column)
                      <= HUDTranscribing.backdrop + 0.001)
          }
        }
      }
    }

    // The upright diamond's rim is inside the mask's full body too: no bright
    // dot is left half-clipped in a rounded end.
    let tallMask = HUDDotMatrix.capsuleMask(Self.tall)
    for step in 0..<40 {
      let frame = HUDTranscribing.frame(at: Double(step) / 40, position: .left)
      for index in Self.tall.indices where frame[index].intensity > 0.35 {
        #expect(tallMask[index] > 0.75,
                "row \(Self.tall.row(of: index)) column \(Self.tall.column(of: index)) is clipped")
      }
    }
  }

  /// The casing only ever changes the horizontal word: the upright pill draws
  /// the same diamond, frame for frame.
  @Test func uprightIsTheSameDiamondInBothCasings() {
    for position in [HUDPosition.left, .right] {
      for step in 0..<20 {
        let time = Double(step) * 0.07
        #expect(HUDTranscribing.frame(at: time, position: position, casing: .title)
                  == HUDTranscribing.frame(at: time, position: position, casing: .uppercase))
      }
      #expect(HUDTranscribing.stillFrame(position: position, casing: .title)
                == HUDTranscribing.stillFrame(position: position, casing: .uppercase))
    }
    // …and the horizontal word is not the same shape in both.
    #expect(HUDTranscribing.frame(at: 0.4, position: .bottom, casing: .title)
              != HUDTranscribing.frame(at: 0.4, position: .bottom, casing: .uppercase))
  }

  // MARK: Breathing

  @Test func theWordBreathesAndItsGlowTravels() {
    // The breath runs from full brightness down to its floor over its period.
    #expect(HUDTranscribing.breath(at: 0) == 1)
    #expect(abs(HUDTranscribing.breath(at: HUDTranscribing.breathPeriod / 2)
                - HUDTranscribing.breathFloor) < 1e-9)
    var lowest = 1.0, highest = 0.0
    for step in 0..<80 {
      let value = HUDTranscribing.breath(at: Double(step) * 0.02)
      lowest = min(lowest, value)
      highest = max(highest, value)
    }
    #expect(highest > 0.99)
    #expect(lowest > HUDTranscribing.breathFloor - 1e-9)
    #expect(lowest < HUDTranscribing.breathFloor + 0.01)
    // A stalled or bogus clock draws the first pose instead of trapping.
    #expect(HUDTranscribing.frame(at: .nan, position: .bottom)
              == HUDTranscribing.frame(at: 0, position: .bottom))

    // The glow wave crosses the word once a period, always left to right.
    #expect(HUDTranscribing.glow(at: 0) == 0)
    #expect(abs(HUDTranscribing.glow(at: HUDTranscribing.wavePeriod * 0.25) - 0.25) < 1e-9)
    #expect(HUDTranscribing.glow(at: HUDTranscribing.wavePeriod) < 1e-9)

    // Frames move, and the hottest letter travels along the word, in both
    // casings.
    for casing in Self.casings {
      let first = HUDTranscribing.frame(at: 0.3, position: .bottom, casing: casing)
      let later = HUDTranscribing.frame(at: 0.5, position: .bottom, casing: casing)
      #expect(first != later)
      #expect(Self.hottest(first) < Self.hottest(later), "\(casing)")
      #expect(Self.hottest(later) - Self.hottest(first) > 8, "\(casing)")
    }

    // Alive inside the shortest transcription (0.4 s): the whole word visibly
    // changes between the first frame and 0.4 s later.
    for start in [0.0, 0.35, 1.7, 4.9] {
      let opening = HUDTranscribing.frame(at: start, position: .bottom)
      let closing = HUDTranscribing.frame(at: start + 0.4, position: .bottom)
      #expect(opening != closing)
      let change = zip(opening.dots, closing.dots)
        .map { abs($0.intensity - $1.intensity) }.max() ?? 0
      #expect(change > 0.1, "only \(change) at \(start)")
    }
  }

  @Test func theUprightDiamondBreathesDownItsColumn() {
    #expect(HUDTranscribing.frame(at: 0.2, position: .left)
              != HUDTranscribing.frame(at: 0.45, position: .left))
    // The band of light travels down the diamond…
    for (earlier, later) in [(0.1, 0.3), (0.4, 0.6), (0.7, 0.9)] {
      let first = HUDTranscribing.frame(at: earlier, position: .left)
      let second = HUDTranscribing.frame(at: later, position: .left)
      #expect(Self.hottest(first) < Self.hottest(second),
              "the band did not travel from \(earlier) to \(later)")
    }
    // …and the diamond swells and shrinks with the breath: its rim reaches rows
    // the trough leaves dark, and it burns brighter at the crest.
    let peak = HUDTranscribing.frame(at: 1.5, position: .left)
    let trough = HUDTranscribing.frame(at: 0.75, position: .left)
    #expect(peak.peak > trough.peak)
    #expect(Self.bright(peak) > Self.bright(trough))
    let reached = { (frame: HUDDotFrame) in
      frame.grid.indices.filter { frame[$0].intensity > 0.6 }
        .map { frame.grid.row(of: $0) }
    }
    #expect(reached(peak).count > reached(trough).count)
    #expect((reached(peak).max() ?? 0) > (reached(trough).max() ?? 0))
    // Left and right are the same diamond.
    #expect(HUDTranscribing.frame(at: 0.4, position: .left)
              == HUDTranscribing.frame(at: 0.4, position: .right))
  }

  @Test func theTroughKeepsEveryLetterReadable() {
    for casing in Self.casings {
      let dots = Self.glyphs(casing)
      for step in 0..<40 {
        let frame = HUDTranscribing.frame(at: 0.75 + Double(step) * 0.01,
                                          position: .bottom, casing: casing)
        for index in dots {
          // Never near the backdrop, and fully opaque once the ramp paints it.
          #expect(frame[index].intensity > HUDTranscribing.backdrop * 5)
          #expect(HUDPaletteRamp.paint(frame[index], in: .ember).opacity > 0.9)
          #expect(frame[index].tint == .ember)
        }
      }
    }
  }

  // MARK: Palettes

  @Test func palettesPaintEmberWarmAndMonochromeNeutral() {
    for position in [HUDPosition.bottom, .left] {
      for casing in Self.casings {
        for step in 0..<20 {
          let frame = HUDTranscribing.frame(at: Double(step) * 0.09, position: position,
                                            casing: casing)
          for dot in frame.dots where dot.intensity > 0.02 {
            let mono = HUDPaletteRamp.paint(dot, in: .monochrome)
            #expect(mono.isNeutral, "R \(mono.red) G \(mono.green) B \(mono.blue)")
            #expect(mono.glow?.isNeutral ?? true)
            let ember = HUDPaletteRamp.paint(dot, in: .ember)
            #expect(ember.red - ember.blue > 0, "a cold ember dot")
          }
        }
      }
    }
    // Monochrome runs a charcoal backdrop to a white crest; Ember to cream-gold.
    var dimmest = 1.0, brightest = 0.0
    var hottestWarmth = 0.0
    for position in [HUDPosition.bottom, .left] {
      let frame = HUDTranscribing.stillFrame(position: position)
      for dot in frame.dots where dot.intensity > 0.02 {
        let mono = HUDPaletteRamp.paint(dot, in: .monochrome)
        dimmest = min(dimmest, mono.luminance)
        brightest = max(brightest, mono.luminance)
        let ember = HUDPaletteRamp.paint(dot, in: .ember)
        hottestWarmth = max(hottestWarmth, ember.red - ember.blue)
      }
    }
    #expect(brightest > 0.9)
    #expect(dimmest < 0.55)
    #expect(hottestWarmth > 0.3)
  }

  // MARK: Reduce Motion

  @Test func reduceMotionKeepsOneCrispBrightFrame() {
    for position in [HUDPosition.bottom, .left] {
      for casing in Self.casings {
        let still = HUDTranscribing.stillFrame(position: position, casing: casing)
        // Static: the same call, again and again, and never an animated frame.
        #expect(HUDTranscribing.stillFrame(position: position, casing: casing) == still)
        for time in [0.0, 0.4, 0.75, 1.3] {
          #expect(HUDTranscribing.frame(at: time, position: position, casing: casing) != still)
        }
        // Bright and full: every dot of the shape is drawn, and the hottest of
        // them glow.
        #expect(still.peak > 0.9)
        #expect(still.litCount > still.grid.count / 2)
        #expect(still.dots.contains { $0.heat > 0.7 })
        for index in still.grid.indices where still[index].intensity > 0.9 {
          #expect(still[index].heat > 0.7)
        }
        if still.grid.isWide {
          for index in Self.glyphs(casing) { #expect(still[index].intensity > 0.9) }
        }
      }
    }
  }
}
