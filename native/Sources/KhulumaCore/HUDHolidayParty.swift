import Foundation

/// Miniature holiday scenes for the 30 Hz landscape clock. The sky, grass and
/// faces stay upright on a side edge. Only the composition changes.
struct HUDHolidayParty: Sendable {
  private var voice = 0.0
  private var pulse = 0.0
  private var phase = 0.0
  private var bursts: [Burst] = []
  private var launch = 0
  private var charge = 0.0

  mutating func advance(_ style: HUDStyle, grid: HUDDotGrid, level: Double, attack: Double, beat: Int) {
    voice = level
    pulse = max(attack, pulse * 0.82)
    phase += 0.24 * level + 0.17 * pulse
    guard style == .newYear else { return }
    for i in bursts.indices { bursts[i].age += 1 }
    bursts.removeAll { $0.age > 24 }
    // A sustained vowel earns another shell, but every onset launches at once.
    charge += level
    if attack > 0 || charge >= 7 {
      charge = 0
      let site = [19, 7, 31, 13, 25][launch % 5]
      let colour: HUDDotTint = [.marigold, .pink, .mint, .sky, .purple][launch % 5]
      let x = grid.isWide ? site : 3 + launch % 3
      let y = grid.isWide ? 3 + launch % 2 : site - 1
      bursts.append(Burst(x: Double(x), y: Double(y), colour: colour,
                          strength: max(attack, level), rotation: Double(launch) * 0.37))
      launch += 1
    }
  }

  func draw(_ style: HUDStyle, into frame: inout HUDDotFrame) {
    switch style {
    case .newYear: fireworks(&frame)
    case .easter: easter(&frame)
    case .halloween: halloween(&frame)
    default: break
    }
  }

  // MARK: New Year

  private struct Burst: Sendable {
    let x, y: Double
    let colour: HUDDotTint
    let strength, rotation: Double
    var age = 0
  }

  private func fireworks(_ frame: inout HUDDotFrame) {
    let grid = frame.grid
    let floor = grid.rows - 1
    for x in 0..<grid.columns {
      let height = [0, 1, 1, 0, 2, 1, 0, 0, 1, 0][x % 10] * (grid.isWide ? 1 : 2)
      for rise in 0...height {
        let window = (x + 3 * rise) % 5 == 2
        frame.add(window ? 0.78 : 0.53, tint: window ? .gold : .ice, row: floor - rise, column: x)
      }
    }
    for (x, y) in grid.isWide ? [(3, 3), (10, 1), (15, 4), (24, 2), (30, 1), (36, 4)]
                             : [(3, 3), (7, 9), (2, 15), (6, 18), (1, 25), (5, 31)] {
      frame.add(0.65, tint: .cream, row: y, column: x)
    }
    for burst in bursts {
      let age = Double(burst.age)
      if age < 5 {
        let height = min(Double(floor) - burst.y - 1, 8)
        let y = burst.y + height * pow(1 - age / 5, 2)
        for trail in 0..<3 {
          frame.blend(Float(1.4 - Double(trail) * 0.55), tint: trail == 0 ? .cream : burst.colour,
                      heat: 1, at: HUDVector(x: burst.x, y: y + Double(trail)))
        }
        continue
      }
      let t = (age - 5) / 20
      let radius = (0.8 + 4.4 * (1 - pow(1 - t, 3))) * (0.7 + 0.3 * burst.strength)
      let light = Float(1.4 * (1 - t * t))
      if t < 0.28 {
        frame.blend(Float(1 - t / 0.28), tint: .cream, heat: 1, at: HUDVector(x: burst.x, y: burst.y))
      }
      for ray in 0..<10 {
        let a = Double(ray) * .pi / 5 + burst.rotation
        let reach = ray.isMultiple(of: 2) ? radius : radius * 0.75
        for tail in 0...1 {
          let r = reach * (tail == 0 ? 1 : 0.65)
          let point = HUDVector(x: burst.x + cos(a) * r * (grid.isWide ? 1.12 : 0.76),
                                y: burst.y + sin(a) * r * (grid.isWide ? 0.74 : 1.2) + 2 * t * t)
          frame.blend(light * (tail == 0 ? 1 : 0.28), tint: burst.colour,
                      heat: min(1, light), at: point)
        }
      }
    }
  }

  // MARK: Easter

  private static let bunny = [
    ".ww...ww.", ".wp...pw.", ".wp...pw.", "..wwwww..", ".wwwwwww.",
    ".w.www.w.", "wwwwpwwww", ".wwwwwww.", "..ww.ww..",
  ]

  private func easter(_ frame: inout HUDDotFrame) {
    let wide = frame.grid.isWide
    let hop = Int((pulse * 1.6).rounded())
    let base = wide ? 0 : 28 - hop
    let left = wide ? 15 : 0
    for (row, line) in Self.bunny.enumerated() {
      for (column, mark) in line.enumerated() where mark != "." {
        let twitch = row < 2 && pulse > 0.32 ? (column < 4 ? -1 : 1) : 0
        frame.add(1, tint: mark == "p" ? .pink : .cream, heat: Float(pulse * 0.36),
                  row: base + row, column: left + column + twitch)
      }
    }
    let colours: [HUDDotTint] = [.pink, .sky, .mint, .purple]
    for i in 0..<4 {
      let angle = phase + Double(i) * 1.7
      let roll = sin(angle) * min(1, voice + pulse)
      let x = wide ? [4, 11, 28, 35][i] + Int(roll.rounded()) : 4 + Int((roll * 1.9).rounded())
      let y = wide ? 5 - Int((max(0, cos(angle)) * voice * 2.8).rounded())
                   : 4 + i * 6 - Int((pulse * 1.4).rounded())
      // A diagonal band turns around each egg as it rolls.
      for dy in -2...2 {
        let width = dy == -2 ? 0 : dy == 0 || dy == 1 ? 2 : 1
        for dx in -width...width {
          let stripe = abs(Double(dx) * sin(roll) + Double(dy) * cos(roll)) < 0.55
          frame.add(Float(0.7 + 0.3 * voice), tint: stripe ? .marigold : colours[i],
                    heat: Float(pulse * 0.6), row: y + dy, column: x + dx)
        }
      }
    }
    for x in 0..<frame.grid.columns where !wide || x < 15 || x > 23 {
      frame.add(x.isMultiple(of: 2) ? 0.85 : 0.55, tint: .pine,
                row: frame.grid.rows - (wide ? 1 : 3), column: x)
    }
  }

  // MARK: Halloween

  private static let lantern = [
    "....gg...", "..ooaoo..", ".ooooooo.", "ooLoooLoo", "oLLLoLLLo",
    "ooooaoooo", ".oLoooLo.", ".ooLLLoo.", "...ooo...",
  ]
  private static let smallLantern = [
    "...g...", ".ooooo.", "ooLoLoo", "ooooooo", ".oLLLo.", "..ooo..",
  ]

  private func halloween(_ frame: inout HUDDotFrame) {
    let wide = frame.grid.isWide
    let flicker = min(1, pulse + voice * (1.22 + 0.42 * sin(phase * 3)))
    func pumpkin(_ lines: [String], x: Int, y: Int) {
      for (row, line) in lines.enumerated() {
        for (column, mark) in line.enumerated() where mark != "." {
          let tint: HUDDotTint
          switch mark {
          case "g": tint = .pine
          case "L": tint = .gold
          case "a": tint = .marigold
          default: tint = .orange
          }
          let lit = mark == "L"
          let strength = lit ? 0.18 + 0.82 * flicker : 0.68 + 0.16 * voice
          frame.add(Float(strength), tint: tint, heat: lit ? Float(flicker) : 0,
                    row: y + row, column: x + column)
        }
      }
    }
    pumpkin(Self.lantern, x: wide ? 15 : 0, y: wide ? 0 : 28)
    for side in 0...1 {
      let motion = sin(phase * 2.4 + Double(side) * .pi) * min(1, voice + pulse)
      pumpkin(Self.smallLantern, x: wide ? 7 + 18 * side : 1,
              y: wide ? 3 - Int(max(0, motion).rounded()) : 8 + side * 12)
      let x = wide ? 3 + 33 * side : 4 + Int((motion * 1.7).rounded())
      let y = (wide ? 4 : 4 + side * 12) - Int(motion.rounded())
      for dx in -2...2 {
        let wing = abs(dx) == 2 ? Int((motion * 1.5).rounded()) : 0
        frame.add(0.9, tint: .purple, heat: Float(pulse), row: y + wing, column: x + dx)
      }
      frame.add(1, tint: .purple, row: y + 1, column: x)
    }
  }
}
