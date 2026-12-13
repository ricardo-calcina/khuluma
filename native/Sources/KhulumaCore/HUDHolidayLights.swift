import Foundation

/// A voice pulse travels from the centrepiece to the decorations at either end.
/// Only positions along the capsule turn on a side edge. All the art stays upright.
struct HUDHolidayLights: Sendable {
  private var pulse = [Double](repeating: 0, count: 16)
  private var phase = 0.0
  private var accent = 0.0

  mutating func advance(_ style: HUDStyle, grid: HUDDotGrid, level: Double, attack: Double, beat: Int) {
    accent = max(attack, accent * 0.8)
    for i in (1..<pulse.count).reversed() { pulse[i] = pulse[i - 1] }
    pulse[0] = min(1, 1.35 * level + accent)
    if pulse[0] < 0.01 { pulse[0] = 0 }
    phase += pulse[0] * 0.24
  }

  func draw(_ style: HUDStyle, into frame: inout HUDDotFrame) {
    let wide = frame.grid.isWide
    func centre(_ along: Int, _ across: Int = 4) -> (Int, Int) {
      wide ? (along, across) : (across, along)
    }
    let energy = pulse[0]
    switch style {
    case .valentine:
      // The outline beats, then the little hearts lift in pairs towards the caps.
      let big = energy > 0.48
      stamp(big ? Self.heart : Self.smallHeart, centre(20), into: &frame,
            light: energy, petal: .pink)
      for (i, along) in [4, 11, 29, 36].enumerated() {
        let near = i == 1 || i == 2
        let wave = pulse[near ? 4 : 9]
        let lift = Int((wave * (3.6 + 1.3 * sin(phase + Double(i) * 2))).rounded())
        let (x, y) = centre(along, wide ? 6 : (i.isMultiple(of: 2) ? 3 : 5))
        let rise = wide ? min(near ? 4 : 3, lift) : min(lift, i == 0 || i == 2 ? 1 : 3)
        stamp(near ? Self.littleHeart : Self.tinyHeart, (x, y - rise), into: &frame,
              light: wave, petal: near ? .berry : .pink)
        if wave > 0.2 {
          frame.add(Float(wave), tint: .pink, heat: 0.7, row: y - rise + 3, column: x)
        }
      }
    case .stPatrick:
      // Keep the leaves separate. The gold bounces out of the pots in
      // response to syllables without changing the clover's silhouette.
      stamp(wide ? Self.shamrock : Self.uprightShamrock, centre(20), into: &frame, light: energy)
      for side in [-1, 1] {
        let wave = pulse[4]
        let (x, y) = centre(20 + side * 11)
        stamp(Self.pot, (x, y + 2), into: &frame, light: wave)
        let rise = Int((wave * (2.3 + 0.7 * sin(phase + Double(side)))).rounded())
        stamp(Self.coin, (x, y - 1 - rise), into: &frame, light: wave)
      }
      glints(into: &frame, tint: .gold)
    case .lunarDragon:
      dragon(into: &frame)
    case .lunarNewYear:
      // A string of red silk lanterns. Each one swings a little later.
      for offset in -2...2 {
        let wave = pulse[abs(offset) * 4]
        let (x, y) = centre(20 + offset * 8)
        let swing = Int((wave * sin(phase + Double(offset)) * 1.5).rounded())
        let art = offset == 0 ? Self.lantern : Self.smallLantern
        stamp(art, (x + (wide ? 0 : swing), y + (wide && offset != 0 ? swing : 0)),
              into: &frame, light: wave)
      }
    case .midAutumn:
      stamp(Self.moon, centre(20), into: &frame, light: energy)
      // Clouds part around the rising moon as the voice gets louder.
      for side in [-1, 1] {
        let wave = pulse[3]
        let drift = Int((wave * (3 + sin(phase))).rounded())
        let (x, y) = centre(20 + side * (7 + drift), wide ? 5 + side : 4)
        stamp(Self.cloud, (x, y), into: &frame, light: wave, petal: .sky)
      }
      glints(into: &frame, tint: .cream)
    case .dayOfTheDead:
      // Marigolds open beside a flower-crowned calavera. The two candles
      // flare a little later, following the syllable out to the edges.
      stamp(Self.calavera, centre(20), into: &frame, light: energy)
      for side in [-1, 1] {
        let flower = pulse[4]
        let petal = flower > 0.45 ? Self.bloom : Self.bud
        stamp(petal, centre(20 + side * 9), into: &frame, light: flower, petal: .marigold)
        let (x, y) = centre(20 + side * 16)
        let glow = pulse[9]
        stamp(Self.candle, (x, y + 1), into: &frame, light: glow)
        let tip = y - 2 - Int((glow * (1.3 + 0.65 * sin(phase + Double(side)))).rounded())
        for row in tip...y - 2 {
          frame.add(Float(0.64 + glow * 0.36), tint: row == tip ? .orange : .gold,
                    heat: Float(glow), row: row, column: x)
        }
      }
    default: break
    }
  }

  // Keep the face in the same cells through pauses. A side profile has
  // room for whiskers, while the nine-column upright pill gets a front view.
  private static let profile = [
    "......y...y..y",
    ".......y.yyyy.",
    ".....gmmgm.rrr",
    "..mmggwwggrro.",
    ".m.gmg.wgmgrrr",
    ".mmmmgggggrro.",
    "..w..w.ymggrrr",
    "...yyyyy.grr..",
    ".....y..y..r..",
  ]
  private static let front = [
    "..y...y..", ".yy...yy.", "..yrrry..", "rggmmmggr",
    ".mwwgwwm.", "rg.wgw.gr", ".ggmmmgg.", "ym.ggg.my",
    ".ymmmmmy.", "..w...w..", "...yyy...",
  ]

  private func dragon(into frame: inout HUDDotFrame) {
    let wide = frame.grid.isWide
    let neck = wide ? 11 : 10
    // Each successive pair of scales follows the previous meter sample.
    // Blend the wave into a shallow, stationary curl as the sound dies away.
    for along in neck..<frame.grid.length {
      let i = along - neck
      // Interpolate between meter ticks so a hard consonant never splits
      // adjacent scales, even as the crest passes the previous trough.
      let delay = min(i / 2, pulse.count - 2)
      let a = pulse[delay]
      let b = pulse[delay + 1]
      let wave = i.isMultiple(of: 2) ? (pulse[max(0, delay - 1)] + 2 * a + b) / 4 : (a + b) / 2
      let anchor = min(1, Double(i) / 4)
      let bend = Double(i) * 0.45
      let rest = 1.05 * sin(bend)
      let swing = 2.55 * sin(bend - phase * 1.55)
      let cross = 4 + anchor * (rest + wave * (swing - rest))
      let remaining = frame.grid.length - along
      let intensity = Float(0.44 + wave * 0.56)
      func point(_ offset: Double) -> HUDVector {
        wide ? HUDVector(x: Double(along), y: cross + offset)
             : HUDVector(x: cross + offset, y: Double(along))
      }
      if remaining > 3 {
        frame.blend(intensity, tint: .gold, heat: Float(wave * 0.35), at: point(1))
        frame.blend(intensity, tint: .pine, at: point(-1))
        if i.isMultiple(of: 3) {
          frame.blend(intensity, tint: .berry, heat: Float(wave), at: point(-2))
        }
      }
      let scale: HUDDotTint = i.isMultiple(of: 3) ? .mint : .pine
      let tint: HUDDotTint = remaining <= 3 ? .marigold : scale
      frame.blend(intensity, tint: tint, heat: Float(wave * 0.6), at: point(0))
    }
    stamp(wide ? Self.profile : Self.front, wide ? (7, 4) : (4, 5), into: &frame,
          light: 0.35 + 0.65 * pulse[0])
  }

  private static let heart = [
    ".ppp.ppp.", "pwrrprrrp", "pwrrrrrrp", "prrrrrrrp", ".prrrrrp.",
    "..prrrp..", "...prp...", "....p....",
  ]
  private static let smallHeart = [".pp.pp.", "pwrrrrp", "prrrrrp", ".prrrp.", "..prp..", "...p..."]
  private static let littleHeart = [".p.p.", "ppppp", ".ppp.", "..p.."]
  private static let tinyHeart = ["p.p", "ppp", ".p."]
  private func glints(into frame: inout HUDDotFrame, tint: HUDDotTint) {
    for (i, along) in [3, 14, 26, 36].enumerated() {
      let outer = i == 0 || i == 3
      let wave = pulse[outer ? 10 : 2]
      let across = outer ? 4 : (i == 1 ? 1 : 7)
      let (x, y) = frame.grid.isWide ? (along, across) : (across, along)
      let flash = wave * (0.7 + 0.3 * sin(phase * 2 + Double(i)))
      frame.add(Float(0.38 + 0.62 * flash), tint: tint, heat: Float(wave), row: y, column: x)
      if flash > 0.4 {
        for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
          frame.add(Float(flash * 0.85), tint: tint, row: y + dy, column: x + dx)
        }
      }
    }
  }

  private static let shamrock = [
    ".....m.m.....",
    "....mmggg....",
    ".mm..ggg..mm.",
    "mmgg..g..gggm",
    ".ggggggggggg.",
    "gggg..g..gggg",
    ".gg...g...gg.",
    ".......g.....",
    "........gg...",
  ]
  private static let uprightShamrock = [
    "...m.m...", "..mmggg..", "...ggg...", "mm..g..mm", "mgg.g.ggg",
    ".ggggggg.", "ggg.g.ggg", ".g..g..g.", ".....gg..",
  ]
  private static let pot = [".yoyoy.", "yyyyyyy", "gs...ss", "sg...ss", ".sssss."]
  private static let coin = [".y.", "ywy", ".y."]
  private static let lantern = [
    "....y....", "..yyyyy..", ".orororo.", "roroyoror", "rorwyoror",
    ".oroyoro.", "..yyyyy..", "....r....", "...oyo...",
  ]
  private static let smallLantern = [".yyy.", "roror", "royor", "roror", ".yyy.", "..r..", "..y.."]
  private static let moon = [
    "...yyy...", ".yywwwyy.", ".ywwwwyo.", "ywwwwyyyo", "ywwywyyyo",
    "ywwyyyoyo", ".yyyyyyo.", ".oyyyyo..", "...ooo...",
  ]
  private static let cloud = ["..ppp....", ".pwwwpp..", "wppppwwpp", "...vvv..."]
  private static let calavera = [
    "..oyryo..", ".rwvmvwr.", "wwwwwwwww", "w..wmw..w", "w..www..w",
    ".rww.wwr.", "..wwwww..", "..w.w.w..", "...www...",
  ]
  private static let bloom = ["..p.p..", ".ppopp.", "ppoyopp", ".oywyo.", "ppoyopp", ".ppopp.", "..p.p.."]
  private static let bud = ["..p..", ".pop.", "poyop", ".pop.", "..p.."]
  private static let candle = [".y.", "www", "wwo", "wwy", "ovo"]

  private func stamp(_ art: [String], _ centre: (Int, Int), into frame: inout HUDDotFrame,
                     light: Double, petal: HUDDotTint = .pink) {
    for (row, line) in art.enumerated() {
      let y = centre.1 + row - art.count / 2
      let left = centre.0 - line.count / 2
      for (column, mark) in line.enumerated() where mark != "." {
        let tint: HUDDotTint
        switch mark {
        case "p": tint = petal
        case "r": tint = .berry
        case "w": tint = .cream
        case "o": tint = .orange
        case "y": tint = .gold
        case "v": tint = .purple
        case "g": tint = .pine
        case "s": tint = .spruce
        case "m": tint = .mint
        default: continue
        }
        let x = left + column
        guard frame.grid.contains(row: y, column: x) else { continue }
        let quiet = mark == "w" ? 0.84 : 0.62
        let dot = HUDDot(Float(quiet + (1 - quiet) * light), tint: tint, heat: Float(0.65 * light))
        frame.set(dot, at: frame.grid.index(row: y, column: x))
      }
    }
  }
}
