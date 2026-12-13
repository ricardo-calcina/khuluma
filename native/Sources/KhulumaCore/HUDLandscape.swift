import Foundation

/// The small scenes share a clock, voice envelope and dot field. Advance at the
/// meter's 30 Hz even when the canvas draws late. No wall clock or system RNG.
struct HUDLandscape: Sendable {
  private let grid: HUDDotGrid
  private let mask: [Float]
  private var remainder = 0.0
  private var tick = 0
  private var previous = 0.0
  private var emptyPolls = 0
  private var level = 0.0
  private var sustained = 0.0
  private var phase = 0.0
  private var beat = 0
  private var lastBeat = -4
  private var history = Array(repeating: 0.0, count: 16)
  private var seed: UInt32 = 849
  private var flames: [Flame] = []
  private var sparks: [Particle] = []
  private var flakes: [Particle] = []
  private var flash = 0.0
  private var wind = 0.0
  private var flurry = 0.0
  private var nextFlake = 0
  private lazy var party = HUDHolidayParty()
  private lazy var lights = HUDHolidayLights()

  init(grid: HUDDotGrid) {
    self.grid = grid
    mask = HUDDotMatrix.capsuleMask(grid)
  }

  private mutating func random() -> Double {
    seed = seed &* 1_664_525 &+ 1_013_904_223
    return Double(seed) / 4_294_967_296
  }

  private func unit(_ x: Double) -> Double { min(1, max(0, x)) }

  /// Let a representative syllable reach the edges without mutating the
  /// live simulation or reading the mic under Reduce Motion.
  static func stillFrame(style: HUDStyle, grid: HUDDotGrid) -> HUDDotFrame {
    var pose = HUDLandscape(grid: grid)
    for _ in 0..<16 { pose.advance(style, voice: 0.72) }
    return pose.draw(style)
  }

  mutating func frame(style: HUDStyle, dt: Double, level: Float) -> HUDDotFrame {
    remainder += dt * 30
    let voice = level.isFinite ? Double(HUDLevelCurve.responsive(level)) : 0
    while remainder >= 1 {
      // A meter poll between buffers reads exactly zero. Bridge a single
      // missed buffer so a held vowel cannot create a second onset.
      emptyPolls = level == 0 ? emptyPolls + 1 : 0
      advance(style, voice: emptyPolls == 1 ? previous : voice)
      remainder -= 1
    }
    return draw(style)
  }

  private mutating func advance(_ style: HUDStyle, voice: Double) {
    tick += 1
    level += (voice - level) * (voice > level ? 0.81 : 0.24)
    sustained += (level - sustained) * 0.12
    // Only a rising edge gets a kick. A long vowel sustains the animation
    // without repeatedly throwing sparks or shaking all the snow loose.
    var attack = unit((voice - previous) * 1.8 + (voice - sustained) * 0.65 - 0.13)
    if attack > 0.23 && tick - lastBeat >= 4 {
      beat += 1
      lastBeat = tick
    } else {
      attack = 0
    }
    previous = voice
    phase += 0.009 + 0.21 * level
    history[tick % history.count] = level
    switch style {
    case .newYear, .easter, .halloween:
      party.advance(style, grid: grid, level: level, attack: attack, beat: beat)
    case .valentine, .stPatrick, .dayOfTheDead, .lunarNewYear, .lunarDragon, .midAutumn:
      lights.advance(style, grid: grid, level: level, attack: attack, beat: beat)
    case .snowGlobe: shake(attack)
    case .hearth, .hearthBlueCore, .hearthBlue: stoke(attack)
    default: break
    }
  }

  private func delayed(_ steps: Int) -> Double {
    history[(tick + history.count - steps) % history.count]
  }

  private mutating func draw(_ style: HUDStyle) -> HUDDotFrame {
    var frame = HUDDotFrame(grid: grid)
    switch style {
    case .newYear, .easter, .halloween: party.draw(style, into: &frame)
    case .valentine, .stPatrick, .dayOfTheDead, .lunarNewYear, .lunarDragon, .midAutumn: lights.draw(style, into: &frame)
    case .snowGlobe: snow(&frame)
    case .aurora: aurora(&frame)
    default: fire(&frame, style: style)
    }
    for index in grid.indices {
      var dot = frame[index]
      if dot.intensity < 0.04 { dot = HUDDot(0.16, tint: .coal) }
      dot.intensity *= mask[index]
      frame.set(dot, at: index)
    }
    return frame
  }

  private struct Particle: Sendable {
    var x, y: Double
    var vx = 0.0, vy = 0.0
    var brightness = 1.0
  }

  // MARK: Hearth

  private struct Flame: Sendable {
    let x: Double
    var height = 0.0, boost = 0.0, tilt = 0.0
  }

  private mutating func stoke(_ attack: Double) {
    if flames.isEmpty {
      flames = grid.isWide ? (0..<9).map { Flame(x: 3.6 + 4.05 * Double($0)) }
                           : [Flame(x: 1.5), Flame(x: 4), Flame(x: 6.5)]
    }
    if attack > 0 {
      let order = grid.isWide ? [4, 2, 6, 3, 7, 1, 5] : [1, 2, 0]
      let centre = order[beat % order.count]
      flames[centre].boost = 1
      if grid.isWide { flames[(centre + 3) % 8].boost = 0.65 }
      for _ in 0..<Int(ceil(1 + 3 * attack)) {
        let x = flames[centre].x + random() * 5 - 2.5
        let speed = (10 + random() * 11) * (grid.isWide ? 1 : 3.2)
        let vx = (random() - 0.5) * (grid.isWide ? 11 : 4)
        sparks.append(Particle(x: x, y: Double(grid.rows - 3), vx: vx, vy: -speed))
      }
    }
    for i in sparks.indices {
      sparks[i].x += sparks[i].vx / 30
      sparks[i].y += sparks[i].vy / 30
      sparks[i].vy *= 0.95
    }
    sparks.removeAll { $0.y < -0.6 || $0.vy > -3 }
    for i in flames.indices {
      let j = Double(i)
      let voice = delayed(Int((abs(j - Double(flames.count / 2)) * 1.4).rounded()))
      flames[i].boost *= 0.83
      let fuel = unit(0.485 + 0.285 * sin(phase * 1.67 + 4 * j)
                      + 0.23 * sin(phase * 2.4 + j * 9) + flames[i].boost)
      let height = 0.25 + (0.9 + 0.13 * sin(3 * j)) * (voice * (1.35 + 8.9 * fuel) + 1.9 * flames[i].boost)
      let delta = height - flames[i].height
      flames[i].height += delta * (delta > 0 ? 0.64 : 0.23)
      flames[i].tilt = sin(phase * 1.43 + 3 * j) * 1.35
    }
  }

  private func fire(_ frame: inout HUDDotFrame, style: HUDStyle) {
    // The upright pill is a narrow chimney. Gravity still points down.
    let scale = grid.isWide ? 1.0 : 4.5
    for y in 0..<grid.rows {
      let z = Double(grid.rows - 1 - y) / scale
      for x in 0..<grid.columns {
        let edge = grid.isWide ? unit(Double(min(x, grid.columns - 1 - x)) / 5) : 1
        var heat = (0.44 + 0.13 * sin(Double(x) * 1.4 + phase) + 0.32 * level) * exp(-z * 0.87)
        var inside = z == 0
        for flame in flames {
          let q = z / (flame.height + 0.4)
          guard q < 1.3, abs(Double(x) - flame.x) < 6 else { continue }
          let curl = flame.tilt + 1.22 * sin(0.87 * z + phase * 1.45 + flame.x)
          let distance = abs(Double(x) - flame.x - q * curl)
          let width = 0.59 + 2.95 * pow(unit(1 - q), 1.29)
          let core = 0.55 + 0.59 * unit(flame.height / 4) + 0.12 * sin(flame.x + phase + z)
          let brightness = core * (1 - 0.6 * q) * unit(1.6 - q) * exp(-1.28 * pow(distance / width, 1.65))
          if brightness > heat {
            heat = brightness
            // Blue tracks the cone inside each tongue, leaving a warm
            // perimeter and a red-orange tip even as the flame bends.
            inside = z == 0 || (q < 0.51 && distance < width * (0.66 - 0.48 * q))
          }
        }
        let blue = style == .hearthBlue || (style == .hearthBlueCore && inside)
        let value = unit(heat * edge)
        guard value > 0.05 else { continue }
        let temperature: Double
        if blue {
          temperature = 0.16 + 0.77 * value
        } else if style == .hearthBlueCore {
          temperature = 0.19 + 0.49 * value
        } else {
          temperature = value
        }
        frame.add(Float(value * 1.85), tint: blue ? .blueFire : .fire,
                  heat: Float(temperature), row: y, column: x)
      }
    }
    for spark in sparks {
      frame.blend(Float(unit((spark.y + 0.8) / 2)), tint: style == .hearthBlue ? .blueSpark : .spark,
                  at: HUDVector(x: spark.x, y: spark.y))
    }
  }

  // MARK: Snow Globe

  private mutating func shake(_ attack: Double) {
    let floor = Double(grid.rows) - 1.55
    let right = Double(grid.columns - 2)
    if flakes.isEmpty {
      for _ in 0..<43 {
        let x = 1 + random() * (right - 1)
        let brightness = 0.45 + 0.55 * random()
        flakes.append(Particle(x: x, y: floor, brightness: brightness))
      }
    }
    flash = max(attack, flash * 0.82)
    wind = wind * 0.89 + attack * 11 * (beat.isMultiple(of: 2) ? 1 : -1)
    flurry += level * 1.12
    let toss = Int(flurry)
    flurry -= Double(toss)
    for i in flakes.indices {
      var flake = flakes[i]
      // During a vowel, lift just a few flakes in turn. Scale vertical
      // distances to keep flight time the same in the tall scene.
      let offset = (i + flakes.count - nextFlake) % flakes.count
      if (attack > 0 && random() < 0.34 + attack * 0.29) || (offset < toss && level > 0.25) {
        flake.vy = -(9 + random() * 11 + 3 * attack) * (0.54 + 0.46 * flake.y / floor)
        flake.vx = wind + random() * 20 - 10
      }
      let gust = wind + level * 14 * cos(Double(tick) * 4 / 30 + Double(i))
      flake.vx += 0.078 * (gust - flake.vx)
      flake.vy += (21 - 3.8 * level - 1.5 * flake.vy) / 30
      flake.x += flake.vx / 30
      flake.y += flake.vy / 30 * floor / 7.45
      if flake.x < 1 || flake.x > right { flake.vx *= -1 }
      flake.x = min(right, max(1, flake.x))
      if flake.y < 0 { flake.y = 0; flake.vy *= -0.42 }
      if flake.y >= floor { flake.y = floor; flake.vy = 0 }
      flakes[i] = flake
    }
    nextFlake = (nextFlake + toss) % flakes.count
  }

  private static let tree = [
    "....*....", "....g....", "...g0g...", "..pgpg2..", "...1gg...",
    "..gggp0..", ".2gpg1gg.", "pg0gggpg2", "....b....",
  ]
  private static let cottage = [".....b.", "...w.b.", "..www..", ".wwbww.", "wwbbbww", ".bo.ob.", ".bbbbb."]
  private static let fir = ["..s..", ".spp.", "..p..", ".spp.", "ppppp", "..b.."]

  private func snow(_ frame: inout HUDDotFrame) {
    for x in 0..<grid.columns {
      let drift = 0.55 * sin(Double(x) * 0.41 + 0.5) + 0.48 * sin(Double(x) * 0.22)
      let top = grid.isWide ? 7 + Int(drift.rounded()) : grid.rows - 4
      for y in top..<grid.rows {
        frame.add(y == top ? 0.84 : 0.6, tint: y == top ? .snow : .ice, row: y, column: x)
      }
    }
    for flake in flakes where flake.y < Double(grid.rows) - 1.6 {
      frame.blend(Float(flake.brightness * (1.05 + flash * 0.35)), tint: .snow, heat: 1,
                  at: HUDVector(x: flake.x, y: flake.y))
    }
    let light = Float(unit(level + 1.6 * flash))
    func stamp(_ rows: [String], x: Int, y: Int) {
      for (row, line) in rows.enumerated() {
        for (column, mark) in line.enumerated() where mark != "." {
          let dot: HUDDot
          switch mark {
          case "*": dot = HUDDot(0.8 + 0.2 * light, tint: .gold, heat: 0.3 + 0.7 * light)
          case "g": dot = HUDDot(0.64 + 0.36 * light, tint: .pine)
          case "p": dot = HUDDot(1, tint: .spruce)
          case "s": dot = HUDDot(0.86, tint: .ice)
          case "w": dot = HUDDot(1, tint: .snow)
          case "b": dot = HUDDot(1, tint: .wood)
          case "o": dot = HUDDot(0.36 + 0.64 * light, tint: .gold, heat: 0.5 * light)
          default:
            let tint: HUDDotTint = mark == "0" ? .berry : mark == "1" ? .gold : .snow
            dot = HUDDot(0.23 + 0.77 * light, tint: tint, heat: light)
          }
          frame.set(dot, at: grid.index(row: y + row, column: x + column))
        }
      }
    }
    if grid.isWide {
      stamp(Self.fir, x: 5, y: 3)
      stamp(Self.fir, x: 32, y: 3)
      stamp(Self.cottage, x: 10, y: 2)
      stamp(Self.tree, x: 18, y: 0)
    } else {
      stamp(Self.tree, x: 0, y: grid.rows - 12)
    }
    if flash > 0.08 {
      for (x, y) in grid.isWide ? [(5, 1), (34, 1)] : [(3, 6), (6, 19)] {
        frame.add(Float(flash * 1.8), tint: .snow, heat: 1, row: y, column: x)
        for (dx, dy) in [(0, 1), (0, -1), (-1, 0), (1, 0)] {
          frame.add(Float(0.85 * flash), tint: .ice, row: y + dy, column: x + dx)
        }
      }
    }
  }

  // MARK: Aurora

  private func aurora(_ frame: inout HUDDotFrame) {
    for x in 0..<grid.length {
      let u = Double(x) / Double(grid.length - 1)
      let voice = delayed(Int(abs(Double(x) - 19.5) * 0.75))
      let taper = unit(sin(u * .pi) * 2.5)
      let wave = sin(8 * u + phase * 0.69) + 0.34 * sin(17 * u - phase * 0.44)
      let base = 4.2 + taper * (0.18 + 2.26 * voice) * wave + 1.65 * voice
      let length = (3.65 + 2.42 * cos(12 * u - phase * 0.61) + 0.8 * sin(24 * u + phase * 0.86))
        * taper * unit(1.6 * sustained)
      let gain = (0.48 + 0.61 * voice) * (0.64 + 0.36 * taper) * (0.9 + 0.1 * cos(1.7 * Double(x) + phase * 0.65))
      let silk = 0.35 + 0.19 * sin(2.4 * Double(x) + phase * 0.31) + 0.15 * cos(1.19 * Double(x))
      for y in 0..<grid.thickness {
        let distance = base - Double(y)
        let beam = exp(-distance * distance / 0.83)
        let veil = distance > 0 && distance < length ? silk * voice : 0
        let offset = distance - length
        let hem = exp(-offset * offset / 1.15) * unit(length / 2) * voice
        let value = gain * (beam + (veil + 0.68 * hem) * (1 - beam))
        guard value > 0.045 else { continue }
        frame.add(Float(1.57 * value), tint: distance > 2 ? .violet : .aurora,
                  heat: Float(gain * (0.64 + 0.36 * beam)),
                  row: grid.isWide ? y : x, column: grid.isWide ? x : y)
      }
    }
  }
}
