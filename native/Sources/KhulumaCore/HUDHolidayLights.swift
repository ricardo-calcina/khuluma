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
      // A rainbow unfurls on both sides of the shamrock, one column per tick.
      let colours: [HUDDotTint] = [.berry, .gold, .mint, .sky, .purple]
      for distance in 6...15 {
        let u = Double(distance - 6) / 9
        let wave = pulse[distance - 6]
        let bow = 5.8 - sin(.pi * u) * (1.2 + 3.3 * wave)
        for (i, tint) in colours.enumerated() {
          let strength = 0.2 + wave * (0.7 + 0.1 * cos(phase - 6 * u))
          for along in [19 - distance, 20 + distance] {
            let cross = bow + Double(i) * 0.87 - 1.5
            let point = wide ? HUDVector(x: Double(along), y: cross)
                             : HUDVector(x: cross, y: Double(along))
            frame.blend(Float(strength), tint: tint, heat: Float(wave * 0.55), at: point)
          }
        }
      }
      for along in [3, 36] {
        let (x, y) = centre(along)
        let gold = pulse[11]
        let jump = Int((2 * gold).rounded())
        let position = wide ? (x, y - jump) : (x - jump, y)
        stamp(Self.coin, position, into: &frame, light: gold)
      }
      stamp(Self.shamrock, centre(20), into: &frame, light: energy)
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

  private static let heart = [
    ".ppp.ppp.", "pwrrprrrp", "pwrrrrrrp", "prrrrrrrp", ".prrrrrp.",
    "..prrrp..", "...prp...", "....p....",
  ]
  private static let smallHeart = [".pp.pp.", "pwrrrrp", "prrrrrp", ".prrrp.", "..prp..", "...p..."]
  private static let littleHeart = [".p.p.", "ppppp", ".ppp.", "..p.."]
  private static let tinyHeart = ["p.p", "ppp", ".p."]
  private static let shamrock = [
    "...m.m...", "..mgmgm..", "..ggggg..", ".m.ggg.m.", "mgggmgggm",
    ".ggggggg.", "mgg.g.ggm", ".g..g..g.", ".....g...",
  ]
  private static let coin = [".y.", "ywy", ".y."]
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
