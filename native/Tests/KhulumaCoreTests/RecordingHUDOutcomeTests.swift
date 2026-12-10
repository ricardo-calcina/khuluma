import Foundation
import Testing
@testable import KhulumaCore

/// The indicator's round-3 additions: the Sine Wave recording style, the
/// Cancelled and No Speech transient answers, the hold-to-talk padlock and the
/// error pill's colour rule. Everything here is pure Core logic — the SwiftUI
/// side only draws these values.
@Suite struct RecordingHUDOutcomeTests {
  static let wide = HUDDotMatrix.grid(for: .sineWave, position: .bottom)
  static let tall = HUDDotMatrix.grid(for: .sineWave, position: .left)

  /// A dot bright enough to read as ink rather than the dim backdrop.
  static func ink(_ frame: HUDDotFrame) -> [(row: Int, column: Int, intensity: Float)] {
    frame.grid.indices.compactMap { index in
      let dot = frame[index]
      guard dot.intensity > 0.5 else { return nil }
      return (frame.grid.row(of: index), frame.grid.column(of: index), dot.intensity)
    }
  }

  /// How far from the field's centre line the brightest dots reach, in dots.
  static func spread(_ frame: HUDDotFrame) -> Int {
    let centre = frame.grid.thickness / 2
    return ink(frame).map { dot in
      abs((frame.grid.isWide ? dot.row : dot.column) - centre)
    }.max() ?? 0
  }

  // MARK: Sine Wave style

  @Test func sineWaveIsTheFourthStyleAndDecodesFromSettings() throws {
    #expect(HUDStyle(rawValue: "sine_wave") == .sineWave)
    #expect(HUDStyle.sineWave.title == "Sine Wave")
    #expect(HUDStyle.sineWave.isDotMatrix)
    #expect(HUDStyle(rawValue: "sineWave") == nil)
    let encoded = try #require(String(data: try JSONEncoder().encode(HUDStyle.sineWave),
                                     encoding: .utf8))
    #expect(encoded == "\"sine_wave\"")

    // settings.json: an existing file keeps its style, a new one selects it.
    let existing = try SettingsStore.decode(Data(#"{"schema_version":1,"hud":{"style":"bars"}}"#.utf8))
    #expect(existing.hud.style == .bars)
    let chosen = try SettingsStore.decode(Data(#"{"schema_version":1,"hud":{"style":"sine_wave"}}"#.utf8))
    #expect(chosen.hud.style == .sineWave)
  }

  @Test func sineWaveSharesTheRecordingCapsuleOnEveryEdge() {
    for position in HUDPosition.allCases {
      let layout = HUDDotMatrix.layout(for: .sineWave, position: position, showTimer: false)
      #expect(layout.grid == HUDDotMatrix.grid(for: .oscilloscope, position: position))
      #expect(layout.pitch == 3)
      #expect((position.isVertical ? layout.capsuleWidth : layout.capsuleHeight) == 30)
      #expect((position.isVertical ? layout.capsuleHeight : layout.capsuleWidth) == 123)
      // The timer sits exactly where the other styles put it.
      let timed = HUDDotMatrix.layout(for: .sineWave, position: position, showTimer: true)
      let scope = HUDDotMatrix.layout(for: .oscilloscope, position: position, showTimer: true)
      #expect(timed.leading == scope.leading && timed.trailing == scope.trailing)
      #expect(timed.timerSpacing == scope.timerSpacing)
    }
  }

  @Test func sineFramesAreDeterministicForTheSameInputs() {
    var one = HUDSineWave()
    var two = HUDSineWave()
    for step in 0..<40 {
      let level: Float = step % 10 < 5 ? 0.42 : 0.0
      let first = one.frame(dt: 1.0 / 30, level: level, grid: Self.wide)
      let second = two.frame(dt: 1.0 / 30, level: level, grid: Self.wide)
      #expect(first == second, "frame \(step) diverged")
    }
  }

  @Test func sineRestsLowAndLiftsWithTheVoice() {
    let quiet = Self.sineFrame(level: 0)
    let loud = Self.sineFrame(level: 1)
    // Silence leaves one low strand near the centre line; a full voice swings
    // it across the pill's rows.
    #expect(Self.spread(quiet) <= 2)
    #expect(Self.spread(loud) >= Self.spread(quiet) + 2)
    #expect(Self.ink(quiet).count > 10)
    // The strand eases onto the centre line in the capsule's caps, so it never
    // reaches their corners.
    let caps = Self.ink(loud).filter { $0.column <= 2 || $0.column >= Self.wide.columns - 3 }
    #expect(caps.isEmpty == false)
    #expect(caps.allSatisfy { $0.row >= 3 && $0.row <= 5 })
  }

  @Test func sineFlowsDownTheUprightPill() {
    let tall = Self.sineFrame(level: 1, grid: Self.tall)
    let dots = Self.ink(tall)
    #expect(dots.count > 10)
    // Upright the strand travels down the rows and stays near the middle
    // columns, so the wave reads along the tall pill rather than across it.
    let columns = Set(dots.map(\.column))
    let rows = Set(dots.map(\.row))
    #expect(columns.count <= 7)
    #expect(rows.count > 15)
  }

  @Test func reduceMotionHoldsOneStillSineFrame() {
    let still = HUDSineWave.stillFrame(grid: Self.wide)
    #expect(still == HUDSineWave.stillFrame(grid: Self.wide))
    #expect(Self.ink(still).count > 10)

    var scene = HUDDotMatrixScene(style: .sineWave, position: .bottom)
    let first = scene.frame(dt: 1.0 / 30, level: 0.6, reduceMotion: true)
    let second = scene.frame(dt: 1.0 / 30, level: 0.9, reduceMotion: true)
    #expect(first == second)
    #expect(first == HUDSineWave.stillFrame(grid: scene.grid))
  }

  @Test func sinePhaseIsMonotonicAndContinuousAcrossAnAmplitudeStep() {
    var scene = HUDSineWave()
    for _ in 0..<1800 { _ = scene.frame(dt: 1.0 / 30, level: 0, grid: Self.wide) }
    var previous = scene.phase
    let longRun = previous
    #expect(longRun > 0)
    // A syllable onset, then its release, a minute into the take.
    for step in 0..<90 {
      let level: Float = step < 45 ? 0.9 : 0
      _ = scene.frame(dt: 1.0 / 30, level: level, grid: Self.wide)
      let advance = scene.phase - previous
      #expect(advance >= 0, "phase ran backwards at step \(step)")
      // One frame never moves further than the fastest pace allows.
      #expect(advance <= (HUDSineWave.restingPace + HUDSineWave.paceGain) / 30 + 1e-9,
              "phase jumped at step \(step)")
      previous = scene.phase
    }
  }

  /// A scene fed `level` until its smoother settles, then the frame it draws.
  static func sineFrame(level: Float, grid: HUDDotGrid = wide) -> HUDDotFrame {
    var scene = HUDSineWave()
    var frame = scene.frame(dt: 0, level: level, grid: grid)
    for _ in 0..<60 { frame = scene.frame(dt: 1.0 / 30, level: level, grid: grid) }
    return frame
  }

  // MARK: The transient style choices

  @Test func cancelAndNoSpeechStylesCarryTheirSettingsKeys() throws {
    #expect(HUDCancelStyle.allCases.map(\.rawValue) == ["pulse_x", "wipe", "cross_strike", "word"])
    #expect(HUDCancelStyle.allCases.map(\.title)
              == ["Pulse X", "Wipe", "Cross strike", "Word"])
    #expect(HUDNoSpeechStyle.allCases.map(\.rawValue) == ["flatline", "ellipsis", "word"])
    #expect(HUDNoSpeechStyle.allCases.map(\.title) == ["Flatline", "Ellipsis", "Word"])

    for style in HUDCancelStyle.allCases {
      let data = try JSONEncoder().encode(style)
      #expect(try JSONDecoder().decode(HUDCancelStyle.self, from: data) == style)
    }
    for style in HUDNoSpeechStyle.allCases {
      let data = try JSONEncoder().encode(style)
      #expect(try JSONDecoder().decode(HUDNoSpeechStyle.self, from: data) == style)
    }

    // The defaults, and the keys the file writes.
    let defaults = AppSettings.HUD()
    #expect(defaults.cancelStyle == .pulseX)
    #expect(defaults.noSpeechStyle == .flatline)
    let encoded = try JSONEncoder().encode(AppSettings.HUD(cancelStyle: .crossStrike,
                                                           noSpeechStyle: .ellipsis))
    let object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    #expect(object["cancel_style"] as? String == "cross_strike")
    #expect(object["no_speech_style"] as? String == "ellipsis")
  }

  @Test func transientStylesDecodeLeniently() throws {
    // A settings.json written before this change has neither key.
    let old = try SettingsStore.decode(Data(#"{"schema_version":1,"hud":{"style":"bars"}}"#.utf8))
    #expect(old.hud.cancelStyle == .pulseX)
    #expect(old.hud.noSpeechStyle == .flatline)

    let chosen = try SettingsStore.decode(Data(
      #"{"schema_version":1,"hud":{"cancel_style":"wipe","no_speech_style":"word"}}"#.utf8))
    #expect(chosen.hud.cancelStyle == .wipe)
    #expect(chosen.hud.noSpeechStyle == .word)

    // Unknown, wrongly typed and wrongly shaped values fall back on their own,
    // and never disturb the key beside them.
    for json in [#""cancel_style":"explode""#, #""cancel_style":3"#,
                 #""cancel_style":[]"#, #""cancel_style":null"#,
                 #""no_speech_style":"dots""#, #""no_speech_style":true"#] {
      let decoded = try SettingsStore.decode(Data("{\"schema_version\":1,\"hud\":{\(json)}}".utf8))
      #expect(decoded.hud == AppSettings.HUD(), "\(json)")
    }
    let mixed = try SettingsStore.decode(Data(
      #"{"schema_version":1,"hud":{"cancel_style":"nope","no_speech_style":"ellipsis"}}"#.utf8))
    #expect(mixed.hud.cancelStyle == .pulseX)
    #expect(mixed.hud.noSpeechStyle == .ellipsis)
  }

  // MARK: The hold

  @Test func transientStateHoldsForOneSecondThenGoes() {
    var hold = HUDOutcomeHold(kind: .cancelled)
    #expect(hold.isShowing)
    #expect(hold.progress == 0)
    #expect(HUDOutcomeHold.duration == 1.0)

    let threeQuarters = hold.advance(by: 0.25) && hold.advance(by: 0.25)
      && hold.advance(by: 0.25)
    #expect(threeQuarters)
    #expect(hold.isShowing, "still on screen at 0.75 s")
    #expect(abs(hold.progress - 0.75) < 0.0001)
    let expired = hold.advance(by: 0.25)
    #expect(expired == false)
    #expect(hold.isShowing == false, "gone at 1.0 s")

    // A backwards or bogus clock can neither rewind nor skip the hold.
    var steady = HUDOutcomeHold(kind: .noSpeech)
    let backwards = steady.advance(by: -3)
    let bogus = steady.advance(by: .nan)
    #expect(backwards)
    #expect(bogus)
    #expect(steady.elapsed == 0)
    let jumped = steady.advance(by: 10)
    #expect(jumped == false)
    #expect(steady.progress == 1)
  }

  @Test func transientFramesFillTheRecordingCapsule() {
    for position in HUDPosition.allCases {
      for style in HUDCancelStyle.allCases {
        let glyph = HUDOutcomeGlyph(kind: .cancelled, position: position, cancelStyle: style)
        #expect((position.isVertical ? glyph.capsuleWidth : glyph.capsuleHeight) == 30)
        #expect((position.isVertical ? glyph.capsuleHeight : glyph.capsuleWidth) == 123)
        #expect(glyph.pitch == (style == .word ? 2 : 3))
      }
      for style in HUDNoSpeechStyle.allCases {
        let glyph = HUDOutcomeGlyph(kind: .noSpeech, position: position, noSpeechStyle: style)
        #expect((position.isVertical ? glyph.capsuleWidth : glyph.capsuleHeight) == 30)
        #expect((position.isVertical ? glyph.capsuleHeight : glyph.capsuleWidth) == 123)
        #expect(glyph.pitch == (style == .word ? 2 : 3))
      }
    }
    #expect(HUDOutcomeGlyph(kind: .cancelled, position: .bottom).grid
              == HUDDotGrid(rows: 9, columns: 40))
    #expect(HUDOutcomeGlyph(kind: .cancelled, position: .left).grid
              == HUDDotGrid(rows: 40, columns: 9))
    #expect(HUDOutcomeGlyph(kind: .noSpeech, position: .bottom, noSpeechStyle: .word).grid
              == HUDDotGrid(rows: 13, columns: 60))
  }

  // MARK: Cancelled

  @Test func cancelledPulseXCrossesThePillAndRipplesOut() {
    let glyph = HUDOutcomeGlyph(kind: .cancelled, position: .bottom, cancelStyle: .pulseX)
    let start = glyph.frame(at: 0)
    // The bright centred X: both arms light the middle of the field.
    #expect(start.intensity(row: 4, column: 20) > 0.9)
    #expect(start.intensity(row: 2, column: 18) > 0.9, "rising arm")
    #expect(start.intensity(row: 6, column: 18) > 0.9, "falling arm")
    // …and a visible ripple already sits just off the arms.
    #expect(start.intensity(row: 4, column: 22) > 0.5)

    // The ripple travels outward: a dot far from the cross lights later.
    let later = glyph.frame(at: 0.75)
    #expect(start.intensity(row: 4, column: 26) < 0.2)
    #expect(later.intensity(row: 4, column: 26) > 0.2)
    #expect(start != later)

    // The same glyph transposed for a side edge.
    let upright = HUDOutcomeGlyph(kind: .cancelled, position: .left, cancelStyle: .pulseX)
    let tall = upright.frame(at: 0)
    #expect(tall.intensity(row: 20, column: 4) > 0.9)
    #expect(tall.intensity(row: 18, column: 2) > 0.9)
    #expect(tall.intensity(row: 18, column: 6) > 0.9)
  }

  @Test func cancelledWipeSweepsTheWaveBack() {
    let glyph = HUDOutcomeGlyph(kind: .cancelled, position: .bottom, cancelStyle: .wipe)
    // The wave is still whole near the leading end at the start…
    #expect(glyph.frame(at: 0).intensity(row: 4, column: 8) > 0.5)
    // …and the head is at its brightest as it passes a column.
    #expect(glyph.frame(at: 0.4545 / 0.85).intensity(row: 4, column: 20) > 0.9)
    // By 0.9 s it has swept past the near end: nothing but backdrop remains.
    let swept = glyph.frame(at: 0.9)
    #expect(swept.intensity(row: 4, column: 8) < 0.2)

    let upright = HUDOutcomeGlyph(kind: .cancelled, position: .left, cancelStyle: .wipe)
    #expect(upright.frame(at: 0).intensity(row: 8, column: 4) > 0.5)
  }

  @Test func cancelledCrossStrikeLandsItsSecondStroke() {
    let glyph = HUDOutcomeGlyph(kind: .cancelled, position: .bottom, cancelStyle: .crossStrike)
    let early = glyph.frame(at: 0.1)
    let late = glyph.frame(at: 0.6)
    // The first stroke leads…
    #expect(early.intensity(row: 6, column: 17) > 0.9)
    // …the counter-stroke only lands after it.
    #expect(early.intensity(row: 1, column: 17) < 0.3)
    #expect(late.intensity(row: 1, column: 17) > 0.9)
    // The wave underneath is dimmed, not gone.
    #expect(early.intensity(row: 6, column: 17) > early.intensity(row: 5, column: 8))
  }

  // MARK: No Speech

  @Test func noSpeechFlatlineSettlesOntoTheHorizon() {
    let glyph = HUDOutcomeGlyph(kind: .noSpeech, position: .bottom, noSpeechStyle: .flatline)
    let settling = glyph.frame(at: 0)
    let settled = glyph.frame(at: 0.8)
    // The live wave still swings at the first frame, above and below the line…
    #expect(Self.ink(settling).count > Self.ink(settled).count)
    // …and by the end of the hold every lit dot is on the horizon row.
    #expect(Self.ink(settled).allSatisfy { $0.row == 4 })
    #expect(Self.ink(settled).count > 10)

    // Upright it is a calm, dead-still dash across the pill's waist.
    let upright = HUDOutcomeGlyph(kind: .noSpeech, position: .left, noSpeechStyle: .flatline)
    let dash = upright.frame(at: 0)
    #expect(Self.ink(dash).count == 10)
    #expect(dash == upright.frame(at: 0.6))
    #expect(Self.ink(dash).allSatisfy { $0.column >= 2 && $0.column <= 6 })
  }

  @Test func noSpeechEllipsisLightsItsClustersInTurn() {
    let glyph = HUDOutcomeGlyph(kind: .noSpeech, position: .bottom, noSpeechStyle: .ellipsis)
    let first = glyph.frame(at: 0)
    // Three 2 × 2 clusters: twelve bold dots, one cluster hot at a time.
    #expect(Self.ink(first).count == 12)
    #expect(first.intensity(row: 3, column: 13) > 0.9)
    #expect(first.intensity(row: 3, column: 19) < 0.6)
    let second = glyph.frame(at: 0.5)
    #expect(second.intensity(row: 3, column: 19) > 0.9)
    #expect(second.intensity(row: 3, column: 13) < 0.6)
    let third = glyph.frame(at: 1.0)
    #expect(third.intensity(row: 3, column: 25) > 0.9)

    // The pause reads down the upright pill too.
    let upright = HUDOutcomeGlyph(kind: .noSpeech, position: .left, noSpeechStyle: .ellipsis)
    #expect(Self.ink(upright.frame(at: 0)).count == 12)
  }

  @Test func wordsSpellTheAnswersInTheMicroDotFont() {
    let cancelled = HUDOutcomeGlyph(kind: .cancelled, position: .bottom, cancelStyle: .word)
    #expect(cancelled.word == "Cancelled")
    #expect(HUDWordFont.width(of: "Cancelled") == 31)
    let frame = cancelled.frame(at: 0)
    let left = (cancelled.grid.columns - HUDWordFont.width(of: "Cancelled")) / 2
    #expect(frame.intensity(row: 3, column: left) > 0.9, "the C's top stroke")
    // Title case: the S of "No Speech" is a capital, so it starts at the top
    // row of the band rather than the x-height.
    let noSpeech = HUDOutcomeGlyph(kind: .noSpeech, position: .bottom, noSpeechStyle: .word)
    #expect(noSpeech.word == "No Speech")
    #expect(HUDWordFont.width(of: "No ") == 11)
    #expect(HUDWordFont.isLit(row: 0, column: 12, word: "No Speech") == false,
            "the S's own first column is blank")
    #expect(HUDWordFont.isLit(row: 0, column: 13, word: "No Speech"),
            "the S's top stroke")
    #expect(HUDWordFont.isLit(row: 0, column: 6, word: "No Speech") == false,
            "a lowercase o has no cap height")
    #expect(HUDWordFont.width(of: "No Speech") == 35)

    // Upright the same word runs down the pill: the transpose lights the same
    // number of dots on the tall field.
    let tall = HUDOutcomeGlyph(kind: .noSpeech, position: .left, noSpeechStyle: .word)
    #expect(Self.ink(tall.frame(at: 0)).count == Self.ink(noSpeech.frame(at: 0)).count)
  }

  @Test func uprightWordsAreRotatedClockwiseNotMirrored() {
    let wide = HUDOutcomeGlyph(kind: .cancelled, position: .bottom, cancelStyle: .word)
    let tall = HUDOutcomeGlyph(kind: .cancelled, position: .left, cancelStyle: .word)
    let lit = Set(Self.ink(wide.frame(at: 0)).map { "\($0.row),\($0.column)" })
    // 90° clockwise: wide (row, column) lands on tall (column, thickness − 1 − row).
    let rotated = Set(Self.ink(tall.frame(at: 0)).map { "\($0.column),\($0.row)" })
    let expected = Set(Self.ink(wide.frame(at: 0)).map {
      "\(wide.grid.rows - 1 - $0.row),\($0.column)"
    })
    #expect(rotated == expected)
    #expect(lit.count == rotated.count)
  }

  @Test func reduceMotionFreezesEveryTransientGlyph() {
    for style in HUDCancelStyle.allCases {
      let glyph = HUDOutcomeGlyph(kind: .cancelled, position: .bottom, cancelStyle: style)
      let still = glyph.frame(at: 0, reduceMotion: true)
      #expect(still == glyph.frame(at: 0.7, reduceMotion: true), "\(style)")
      #expect(Self.ink(still).count > 4, "\(style) draws nothing")
    }
    for style in HUDNoSpeechStyle.allCases {
      let glyph = HUDOutcomeGlyph(kind: .noSpeech, position: .bottom, noSpeechStyle: style)
      let still = glyph.frame(at: 0, reduceMotion: true)
      #expect(still == glyph.frame(at: 0.7, reduceMotion: true), "\(style)")
      #expect(Self.ink(still).count > 4, "\(style) draws nothing")
    }
  }

  // MARK: The hold-to-talk padlock

  @Test func padlockIsAFiveBySevenMatrixAtTwoPoints() {
    #expect(HUDLockBadge.columns == 5)
    #expect(HUDLockBadge.rows == 7)
    #expect(HUDLockBadge.grid == HUDDotGrid(rows: 7, columns: 5))
    #expect(HUDLockBadge.pitch == 2)
    #expect(HUDLockBadge.fieldWidth == 10)
    #expect(HUDLockBadge.fieldHeight == 14)
    // 10 + 8 along a wide pill, 14 + 4 up an upright one: 18 pt either way.
    #expect(HUDLockBadge.spacing(for: .bottom) == 8)
    #expect(HUDLockBadge.spacing(for: .left) == 4)
    #expect(HUDLockBadge.capsuleExtra == 18)

    let frame = HUDLockBadge.frame()
    #expect(frame.litCount == 26)
    #expect(frame.intensity(row: 0, column: 1) > 0.9)
    #expect(frame.intensity(row: 0, column: 0) == 0)
    // Every lit dot burns hot in the palette's own ramp.
    for index in frame.grid.indices where frame[index].intensity > 0 {
      #expect(frame[index].tint == .ember)
      #expect(frame[index].heat == 0.72)
    }
  }

  @Test func padlockLengthensTheCapsuleByEighteenPointsOnEveryEdge() {
    for style in HUDStyle.allCases {
      for position in HUDPosition.allCases {
        let plain = HUDDotMatrix.layout(for: style, position: position, showTimer: false)
        let locked = HUDDotMatrix.layout(for: style, position: position, showTimer: false,
                                         locked: true)
        #expect(locked.isLocked)
        #expect(plain.isLocked == false)
        let length = { (layout: HUDDotLayout) in
          position.isVertical ? layout.capsuleHeight : layout.capsuleWidth
        }
        let thickness = { (layout: HUDDotLayout) in
          position.isVertical ? layout.capsuleWidth : layout.capsuleHeight
        }
        #expect(length(locked) == length(plain) + 18, "\(style)/\(position)")
        #expect(thickness(locked) == thickness(plain), "\(style)/\(position)")
        // The field itself is untouched: only the padlock's strip is added.
        #expect(locked.fieldWidth == plain.fieldWidth)
        #expect(locked.fieldHeight == plain.fieldHeight)
      }
    }
    let wide = HUDDotMatrix.layout(for: .oscilloscope, position: .bottom, showTimer: false,
                                   locked: true)
    #expect(wide.capsuleWidth == 141 && wide.capsuleHeight == 30)
    let tall = HUDDotMatrix.layout(for: .sineWave, position: .right, showTimer: false, locked: true)
    #expect(tall.capsuleWidth == 30 && tall.capsuleHeight == 141)
    // Without a lock the recording capsule is exactly as it always was.
    #expect(HUDDotMatrix.layout(for: .bars, position: .bottom, showTimer: false).capsuleWidth == 123)
    #expect(HUDDotMatrix.layout(for: .bars, position: .left, showTimer: false).capsuleHeight == 123)
    // With the timer the padlock and the digits sit on the same line.
    let timed = HUDDotMatrix.layout(for: .bars, position: .bottom, showTimer: true, locked: true)
    #expect(timed.capsuleWidth == 151.5)
  }

  // MARK: The error pill

  @Test func errorTriangleFollowsThePaletteAndTheSavedMarker() {
    // A plain problem keeps Khuluma's ember accent.
    #expect(HUDErrorPill.icon(message: "Microphone permission needed", palette: .ember) == .ember)
    let ember = HUDErrorPill.iconPaint(message: "Microphone permission needed", palette: .ember)
    #expect(ember.red > ember.blue)
    #expect(ember.isNeutral == false)

    // Monochrome never carries a tint, on the one surface that isn't dots.
    #expect(HUDErrorPill.icon(message: "Microphone permission needed",
                              palette: .monochrome) == .monochrome)
    let mono = HUDErrorPill.iconPaint(message: "Microphone permission needed",
                                      palette: .monochrome)
    #expect(mono.isNeutral)
    #expect(mono.luminance > 0.8)

    // A kept recording is good news: warm amber, whatever the palette.
    let saved = "ElevenLabs Scribe failed (recording saved)"
    #expect(HUDErrorPill.icon(message: saved, palette: .ember) == .saved)
    #expect(HUDErrorPill.icon(message: saved, palette: .monochrome) == .saved)
    let amber = HUDErrorPill.iconPaint(message: saved, palette: .ember)
    #expect(amber.red > amber.green && amber.green > amber.blue)
    #expect(amber.isNeutral == false)
    #expect(HUDErrorPill.iconPaint(message: saved, palette: .monochrome) == amber)
    // The marker is matched however the message cases it.
    #expect(HUDErrorPill.icon(message: "Timed out (Recording Saved)", palette: .ember) == .saved)
  }
}
