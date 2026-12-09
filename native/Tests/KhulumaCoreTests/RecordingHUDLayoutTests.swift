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
    for time in stride(from: 0.0, through: 3, by: 0.25) {
      let frame = HUDOscilloscopeTheme().frame(grid: Self.wide, level: 1, time: time)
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

  @Test func oscilloscopeRestsOnADimCentreLine() {
    let frame = HUDOscilloscopeTheme().frame(grid: Self.wide, level: 0, time: 0)
    #expect(frame.dots.count == Self.wide.count)
    let centre = Self.wide.rows / 2
    let middle = Self.wide.columns / 2
    // A calm, dim ember line at the centre…
    #expect(frame.intensity(row: centre, column: middle) > 0.2)
    // …and faint warm baseline dots either side of it.
    #expect(frame.intensity(row: 0, column: middle) < 0.15)
    #expect(frame.intensity(row: Self.wide.rows - 1, column: middle) < 0.15)
    #expect(frame.intensity(row: 0, column: middle) >= 0.1)
    #expect(frame.peak < 0.5)
    // Silence stays a still centre line: nothing strays a row off it.
    let strays = (0..<Self.wide.count).contains { index in
      abs(Self.wide.row(of: index) - centre) > 1 && frame[index].intensity > 0.2
    }
    #expect(!strays)
    #expect(frame.dots.allSatisfy { $0.intensity == 0 || $0.tint == .ember })
    #expect(frame.intensities.allSatisfy { $0 >= 0 && $0 <= 1 })
  }

  @Test func oscilloscopeBraidsBrightlyWithTaperedEnds() {
    let frame = HUDOscilloscopeTheme().frame(grid: Self.wide, level: 1, time: 1.7)
    #expect(frame.peak > 0.7)
    // Edges taper to the centre line, the middle carries the braid.
    func columnTotal(_ column: Int) -> Float {
      (0..<Self.wide.rows).reduce(0) { $0 + frame.intensity(row: $1, column: column) }
    }
    let middle = columnTotal(Self.wide.columns / 2)
    #expect(columnTotal(0) < middle * 0.75)
    #expect(columnTotal(Self.wide.columns - 1) < middle * 0.75)
    // The strands reach off the centre line across the middle of the pill.
    let centre = Self.wide.rows / 2
    let spread = (0..<Self.wide.count).contains { index in
      let row = Self.wide.row(of: index)
      let column = Self.wide.column(of: index)
      return abs(row - centre) > 1 && column > 12 && column < Self.wide.columns - 12
        && frame.intensity(row: row, column: column) > 0.4
    }
    #expect(spread)
    #expect(frame.intensities.allSatisfy { $0 >= 0 && $0 <= 1 })
    // The braid moves over time.
    let later = HUDOscilloscopeTheme().frame(grid: Self.wide, level: 1, time: 1.9)
    #expect(later != frame)
  }

  @Test func oscilloscopeSweepsBoldlyAtConversationalLevel() {
    // A raw 0.3, normal speech, through the curve and settled by the smoother.
    var smoother = HUDLevelSmoother()
    for _ in 0..<30 { smoother.update(HUDLevelCurve.responsive(0.3), dt: 1.0 / 30) }
    let level = smoother.value
    let centre = Double(Self.wide.rows - 1) / 2
    func reach(_ frame: HUDDotFrame) -> Double {
      Self.wide.indices.reduce(0) { best, index in
        frame[index].intensity > 0.4 ? max(best, abs(Double(Self.wide.row(of: index)) - centre)) : best
      }
    }
    for time in stride(from: 0.0, through: 2, by: 0.4) {
      let frame = HUDOscilloscopeTheme().frame(grid: Self.wide, level: level, time: time)
      // Some strand reaches ≥ 75 % of the half-thickness somewhere along it.
      #expect(reach(frame) >= 0.75 * centre, "time \(time)")
      let quiet = HUDOscilloscopeTheme().frame(grid: Self.wide, level: 0, time: time)
      #expect(reach(quiet) < 1)
    }
  }

  @Test func oscilloscopeTapersOnlyNearItsEnds() {
    let centre = Double(Self.wide.rows - 1) / 2
    func spread(_ column: Int, _ frame: HUDDotFrame) -> Double {
      (0..<Self.wide.rows).reduce(0) { best, row in
        frame.intensity(row: row, column: column) > 0.4 ? max(best, abs(Double(row) - centre)) : best
      }
    }
    // Over time the middle third sweeps the full field; the end columns stay
    // on the centre line.
    var middle = 0.0, ends = 0.0
    for time in stride(from: 0.0, through: 4, by: 0.1) {
      let frame = HUDOscilloscopeTheme().frame(grid: Self.wide, level: 1, time: time)
      for column in 14..<26 { middle = max(middle, spread(column, frame)) }
      for column in [1, 2, 37, 38] { ends = max(ends, spread(column, frame)) }
    }
    #expect(middle >= 3)
    #expect(ends <= 1)
  }

  @Test func oscilloscopeFlowsDownTheUprightPill() {
    #expect(Self.tall.rows == 40)
    let frame = HUDOscilloscopeTheme().frame(grid: Self.tall, level: 0.9, time: 0.4)
    #expect(frame.dots.count == Self.tall.count)
    #expect(frame.peak > 0.6)
    #expect(frame.intensities.allSatisfy { $0 >= 0 && $0 <= 1 })
    // The quiet line still runs down the pill's centre column.
    let quiet = HUDOscilloscopeTheme().frame(grid: Self.tall, level: 0, time: 0)
    #expect(quiet.intensity(row: 20, column: Self.tall.columns / 2) > 0.2)
    #expect(quiet.intensity(row: 20, column: 0) < 0.15)
  }

  @Test func reduceMotionHoldsOneStillOscilloscopeFrame() {
    var scene = HUDDotMatrixScene(style: .oscilloscope, position: .bottom)
    let first = scene.frame(dt: 0.1, level: 0.6, reduceMotion: true)
    let second = scene.frame(dt: 0.5, level: 0.6, reduceMotion: true)
    #expect(first == second)
    #expect(first.litCount > 20)
    // And it never advances the live animation under Reduce Motion.
    let moving = scene.frame(dt: 0.1, level: 0.6, reduceMotion: false)
    #expect(moving != first)
    #expect(scene.frame(dt: 0, level: 0.6, reduceMotion: false) == moving)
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
