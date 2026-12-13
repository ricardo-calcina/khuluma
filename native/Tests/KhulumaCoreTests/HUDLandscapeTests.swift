import Testing
@testable import KhulumaCore

@Suite struct HUDLandscapeTests {
  static let styles = HUDStyle.flames + HUDStyle.holidays + [.aurora]

  @Test func allStylesReachableInSettings() {
    #expect(Set(HUDStyle.allCases.map(\.family)) == Set(HUDStyle.families))
    #expect(HUDStyle.holidays.allSatisfy { $0.familyTitle == "Holidays" })
    #expect(HUDStyle.flames.allSatisfy { $0.familyTitle == "Hearth" })
    for word in ["Christmas", "fireworks", "holiday", "blue core", "dragon", "lanterns", "Easter", "Day of the Dead"] {
      #expect(SettingTopic.find(word).contains { $0.key == "hud.style" })
    }
  }

  @Test(arguments: styles)
  func voiceAndMotion(_ style: HUDStyle) {
    for position in [HUDPosition.bottom, .left] {
      var scene = HUDDotMatrixScene(style: style, position: position)
      let still = scene.frame(dt: 0, level: 0, reduceMotion: true)
      let rest = scene.frame(dt: 0, level: 0, reduceMotion: false)
      let onset = scene.frame(dt: 1.0 / 30, level: 0.5, reduceMotion: false)
      #expect(onset != rest)
      #expect(still.peak > 0.5)
      let held = scene.frame(dt: 0.25, level: 0.5, reduceMotion: false)
      #expect(held != onset)
      #expect(held.intensities.reduce(0, +) > rest.intensities.reduce(0, +))
      #expect(scene.frame(dt: 0.25, level: 1, reduceMotion: true) == still)
      #expect(scene.frame(dt: .nan, level: .nan, reduceMotion: false) == held)
      let mask = HUDDotMatrix.capsuleMask(scene.grid)
      for index in scene.grid.indices {
        let dot = held[index]
        #expect((0...mask[index]).contains(dot.intensity))
        let mono = HUDPaletteRamp.paint(dot, in: .monochrome)
        #expect(mono.isNeutral && (mono.glow?.isNeutral ?? true))
      }
      for _ in 0..<12 { _ = scene.frame(dt: 0.25, level: 0, reduceMotion: false) }
      let quiet = scene.frame(dt: 0, level: 0, reduceMotion: false)
      #expect(quiet.intensities.reduce(0, +) < held.intensities.reduce(0, +))
      scene.configure(style: style, position: position.isVertical ? .bottom : .left)
      scene.configure(style: style, position: position)
      #expect(scene.frame(dt: 0, level: 0, reduceMotion: false) == rest)
    }
  }

  @Test(arguments: styles)
  func oneEmptyMeterPollDoesNotRetriggerTheScene(_ style: HUDStyle) {
    var steady = HUDDotMatrixScene(style: style)
    var gappy = HUDDotMatrixScene(style: style)
    for i in 0..<15 {
      let expected = steady.frame(dt: 1.0 / 30, level: 0.5, reduceMotion: false)
      let actual = gappy.frame(dt: 1.0 / 30, level: i == 8 ? 0 : 0.5, reduceMotion: false)
      #expect(actual == expected)
    }
  }

  @Test func dragonKeepsItsFaceAsSpeechTravelsDownTheBody() {
    for position in [HUDPosition.bottom, .left] {
      var scene = HUDDotMatrixScene(style: .lunarDragon, position: position)
      let grid = scene.grid
      let idle = scene.frame(dt: 0, level: 0, reduceMotion: false)
      let face = grid.indices.filter { (grid.isWide ? grid.column(of: $0) : grid.row(of: $0)) < 10 }
      let tail = grid.indices.filter { (grid.isWide ? grid.column(of: $0) : grid.row(of: $0)) >= 30 }
      #expect(face.contains { idle[$0].tint == .cream && idle[$0].intensity > 0.8 })
      #expect(face.contains { idle[$0].tint == .gold && idle[$0].intensity > 0.6 })
      let start = scene.frame(dt: 1.0 / 30, level: 0.65, reduceMotion: false)
      #expect(tail.allSatisfy { start[$0] == idle[$0] })
      var moved = false
      for _ in 0..<24 {
        let frame = scene.frame(dt: 1.0 / 30, level: 0.65, reduceMotion: false)
        #expect(face.allSatisfy { frame[$0].tint == idle[$0].tint })
        if tail.contains(where: { idle[$0].tint == .coal && frame[$0].intensity > 0.6 }) {
          moved = true
        }
      }
      #expect(moved)
      for _ in 0..<60 { _ = scene.frame(dt: 1.0 / 30, level: 0, reduceMotion: false) }
      #expect(scene.frame(dt: 0, level: 0, reduceMotion: false) == idle)
    }
  }

  @Test func mixedFlameHasBlueCoalsAndWarmOuterEdges() {
    for position in [HUDPosition.bottom, .right] {
      var warm = HUDDotMatrixScene(style: .hearth, position: position)
      var mixed = HUDDotMatrixScene(style: .hearthBlueCore, position: position)
      var blue = HUDDotMatrixScene(style: .hearthBlue, position: position)
      var blueCount = 0
      for _ in 0..<30 {
        let a = warm.frame(dt: 1.0 / 30, level: 0.6, reduceMotion: false)
        let b = mixed.frame(dt: 1.0 / 30, level: 0.6, reduceMotion: false)
        let c = blue.frame(dt: 1.0 / 30, level: 0.6, reduceMotion: false)
        #expect(a.intensities == b.intensities && b.intensities == c.intensities)
        #expect(!a.dots.contains { $0.tint == .blueFire })
        #expect(!c.dots.contains { $0.tint == .fire })
        let base = b.dots.suffix(b.grid.columns)
        #expect(base.contains { $0.tint == .blueFire && $0.intensity > 0.4 })
        #expect(!base.contains { $0.tint == .fire })
        #expect(!b.dots.contains { $0.tint == .blueSpark })
        for index in b.grid.indices where b[index].tint == .blueFire {
          if b.grid.row(of: index) < b.grid.rows - 1 {
            #expect(b.dots.contains { $0.tint == .fire })
          }
          let paint = HUDPaletteRamp.paint(b[index], in: .ember)
          #expect(paint.blue > paint.red)
          blueCount += 1
        }
      }
      #expect(blueCount > 0)
    }
  }

  @Test(arguments: styles)
  func drawsTheSameSyllableAtDifferentFrameRates(_ style: HUDStyle) {
    var regular = HUDDotMatrixScene(style: style)
    var batched = HUDDotMatrixScene(style: style)
    for level: Float in [0.4, 0.1, 0.8, 0] {
      for _ in 0..<3 { _ = regular.frame(dt: 1.0 / 30, level: level, reduceMotion: false) }
      let frame = batched.frame(dt: 0.1, level: level, reduceMotion: false)
      #expect(regular.frame(dt: 0, level: level, reduceMotion: false) == frame)
    }
  }
}
