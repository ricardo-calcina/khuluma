import Foundation

// The dot-matrix half of the recording indicator: a grid, a voice-level curve
// and self-contained themes that draw themselves into it. Foundation only (no
// AppKit, no SwiftUI), so every frame is deterministic and unit-testable.
//
// A theme works in dot space: `x` counts columns left to right, `y` counts
// rows top to bottom. A bottom or top pill is wide (9 rows across); an upright
// left or right pill is tall (9 columns across), so the strands flow down it
// and the cat still stands upright instead of lying on its side.

/// A point in the pill's dot space: continuous, so a character can move by a
/// fraction of a dot and be splatted smoothly across its neighbours.
public struct HUDVector: Equatable, Sendable {
  public var x: Double
  public var y: Double

  public init(x: Double, y: Double) {
    self.x = x
    self.y = y
  }

  public static let zero = HUDVector(x: 0, y: 0)

  public var length: Double { (x * x + y * y).squareRoot() }

  public static func + (lhs: HUDVector, rhs: HUDVector) -> HUDVector {
    HUDVector(x: lhs.x + rhs.x, y: lhs.y + rhs.y)
  }

  public static func - (lhs: HUDVector, rhs: HUDVector) -> HUDVector {
    HUDVector(x: lhs.x - rhs.x, y: lhs.y - rhs.y)
  }

  public static func * (lhs: HUDVector, rhs: Double) -> HUDVector {
    HUDVector(x: lhs.x * rhs, y: lhs.y * rhs)
  }

  public static func / (lhs: HUDVector, rhs: Double) -> HUDVector {
    HUDVector(x: lhs.x / rhs, y: lhs.y / rhs)
  }
}

/// The dots a style draws into. `rows` run top to bottom, `columns` left to
/// right, so a grid is described exactly as it appears on screen.
public struct HUDDotGrid: Hashable, Sendable {
  public let rows: Int
  public let columns: Int

  public init(rows: Int, columns: Int) {
    self.rows = max(1, rows)
    self.columns = max(1, columns)
  }

  public var count: Int { rows * columns }
  public var indices: Range<Int> { 0..<count }
  /// Wide grids are bottom/top pills; tall ones are left/right pills.
  public var isWide: Bool { columns >= rows }
  /// The long axis: the pill's length.
  public var length: Int { isWide ? columns : rows }
  /// The short axis: the pill's thickness.
  public var thickness: Int { isWide ? rows : columns }

  public func index(row: Int, column: Int) -> Int { row * columns + column }
  public func row(of index: Int) -> Int { index / columns }
  public func column(of index: Int) -> Int { index % columns }

  public func contains(row: Int, column: Int) -> Bool {
    (0..<rows).contains(row) && (0..<columns).contains(column)
  }

  public func contains(_ point: HUDVector) -> Bool {
    point.x >= 0 && point.x <= Double(columns - 1) && point.y >= 0 && point.y <= Double(rows - 1)
  }
}

/// What a lit dot means: crisp white/silver for the cat, a soft ember for the
/// yarn so it pops against the matte-black pill, and Khuluma's ember ramp for
/// the oscilloscope, its intensity running from red embers to amber-gold crests.
public enum HUDDotTint: String, CaseIterable, Hashable, Sendable {
  case neutral, warm, accent, ember
}

/// One dot in a frame. The intensity is always in 0...1.
public struct HUDDot: Equatable, Sendable {
  public var intensity: Float
  public var tint: HUDDotTint

  public init(_ intensity: Float = 0, tint: HUDDotTint = .neutral) {
    self.intensity = min(max(intensity, 0), 1)
    self.tint = tint
  }
}

/// One rendered frame: the grid plus a dot per cell, row-major.
public struct HUDDotFrame: Equatable, Sendable {
  public let grid: HUDDotGrid
  public private(set) var dots: [HUDDot]

  public init(grid: HUDDotGrid) {
    self.grid = grid
    dots = Array(repeating: HUDDot(), count: grid.count)
  }

  public subscript(index: Int) -> HUDDot { dots[index] }

  public var intensities: [Float] { dots.map(\.intensity) }
  public var peak: Float { dots.reduce(0) { max($0, $1.intensity) } }
  /// Dots bright enough to be seen: a still, empty grid stays empty.
  public var litCount: Int { dots.reduce(0) { $1.intensity > 0.04 ? $0 + 1 : $0 } }

  public func intensity(row: Int, column: Int) -> Float {
    guard grid.contains(row: row, column: column) else { return 0 }
    return dots[grid.index(row: row, column: column)].intensity
  }

  /// Adds light to one dot (screen-style accumulation, clamped), keeping the
  /// tint of whichever contribution is brighter.
  public mutating func add(_ intensity: Float, tint: HUDDotTint = .neutral, row: Int, column: Int) {
    guard intensity > 0, grid.contains(row: row, column: column) else { return }
    let index = grid.index(row: row, column: column)
    let previous = dots[index]
    let tint = intensity >= previous.intensity ? tint : previous.tint
    dots[index] = HUDDot(previous.intensity + intensity, tint: tint)
  }

  public mutating func fill(_ intensity: Float, tint: HUDDotTint = .neutral) {
    dots = Array(repeating: HUDDot(intensity, tint: tint), count: grid.count)
  }

  /// Splats a dot at a continuous point into the four dots around it, so a
  /// character can bob by a fraction of a dot without snapping a whole row.
  public mutating func blend(_ intensity: Float, tint: HUDDotTint = .neutral, at point: HUDVector) {
    guard intensity > 0 else { return }
    let x0 = point.x.rounded(.down)
    let y0 = point.y.rounded(.down)
    let fx = point.x - x0
    let fy = point.y - y0
    let corners: [(dx: Int, dy: Int, weight: Double)] = [
      (0, 0, (1 - fx) * (1 - fy)),
      (1, 0, fx * (1 - fy)),
      (0, 1, (1 - fx) * fy),
      (1, 1, fx * fy),
    ]
    for corner in corners where corner.weight > 0 {
      add(Float(corner.weight) * intensity, tint: tint,
          row: Int(y0) + corner.dy, column: Int(x0) + corner.dx)
    }
  }
}

/// The responsive perceptual curve every dot-matrix theme feeds from.
///
/// `InputLevel.normalized(rms:)` puts normal speaking volume around 0.15–0.55,
/// where a linear height barely moves. A smooth noise gate keeps silence flat,
/// and the power curve lifts conversation into lively motion without shouting.
public enum HUDLevelCurve {
  /// Below this the curve is flat zero: a quiet room stays calm.
  public static let gate: Float = 0.04
  /// < 1 lifts quiet speech; the gate's remainder is normalised away first.
  public static let exponent: Float = 0.55

  public static func responsive(_ raw: Float) -> Float {
    let level = min(max(raw, 0), 1)
    guard level > gate else { return 0 }
    let gated = (level - gate) / (1 - gate)
    return min(max(Float(pow(Double(gated), Double(exponent))), 0), 1)
  }
}

/// Attack/release smoothing for the voice level: fast to rise so a word lands
/// at once, slow to fall so the strands glide back instead of collapsing.
public struct HUDLevelSmoother: Equatable, Sendable {
  public private(set) var value: Float
  public let attack: Double
  public let release: Double

  public init(attack: Double = 0.05, release: Double = 0.28) {
    self.value = 0
    self.attack = attack
    self.release = release
  }

  @discardableResult
  public mutating func update(_ target: Float, dt: Double) -> Float {
    let goal = min(max(target, 0), 1)
    let tau = max(goal > value ? attack : release, 0.001)
    let coefficient = Float(1 - exp(-max(dt, 0) / tau))
    value = min(max(value + (goal - value) * coefficient, 0), 1)
    return value
  }

  public mutating func reset() { value = 0 }
}

/// Where a dot-matrix style's grid sits in its capsule: the grid, the dot pitch
/// and the padding around the dot field, in points. The timer, when shown, sits
/// `timerSpacing` beyond the field's trailing end (beside a wide field, beneath
/// a tall one) and the far padding then clears it from the capsule's curve.
public struct HUDDotLayout: Equatable, Sendable {
  public let grid: HUDDotGrid
  public let pitch: Double
  public let top: Double
  public let leading: Double
  public let bottom: Double
  public let trailing: Double
  public let timerSpacing: Double
  /// The widest the timer may draw, shrinking a long one (10:00, 100:00) to
  /// fit, so it never widens the capsule; nil lets the timer size the pill.
  public let timerMaxWidth: Double?

  public var fieldWidth: Double { Double(grid.columns) * pitch }
  public var fieldHeight: Double { Double(grid.rows) * pitch }
  /// The capsule's size from the field and padding alone; a timer adds its
  /// own length and `timerSpacing` along the pill.
  public var capsuleWidth: Double { leading + fieldWidth + trailing }
  public var capsuleHeight: Double { top + fieldHeight + bottom }
}

/// The dot-matrix styles' grids and shared maths. Adding a character means one
/// new theme struct in this file and one case in `HUDDotMatrixScene`; the
/// SwiftUI canvas never changes.
public enum HUDDotMatrix {
  /// The cat's wide pill: 9 rows × 44 columns, a sleek Hex homage.
  public static let wideGrid = HUDDotGrid(rows: 9, columns: 44)
  /// An upright cat grid: tall enough for the yarn to bounce above the cat
  /// without stretching the sprite, and 11 dots wide for the 9-dot cat.
  public static let tallYarnCatGrid = HUDDotGrid(rows: 28, columns: 11)
  /// The oscilloscope's wide pill: 9 rows at a 3 pt pitch fill 27 pt of the
  /// 30 pt capsule, 40 columns make 120 pt of strands.
  public static let wideOscilloscopeGrid = HUDDotGrid(rows: 9, columns: 40)
  /// The same field upright, its strands running down the pill.
  public static let tallOscilloscopeGrid = HUDDotGrid(rows: 40, columns: 9)

  /// The oscilloscope's pitch, and the padding that nests the field's rounded
  /// ends concentrically in the 30 pt capsule's caps: (30 − 27) / 2.
  static let oscilloscopePitch: Double = 3
  static let oscilloscopeInset: Double = 1.5

  public static func grid(for style: HUDStyle, position: HUDPosition) -> HUDDotGrid {
    switch style {
    case .bars, .oscilloscope:
      // The bars keep their own layout; give them the oscilloscope's grid.
      return position.isVertical ? tallOscilloscopeGrid : wideOscilloscopeGrid
    case .yarnCat:
      return position.isVertical ? tallYarnCatGrid : wideGrid
    }
  }

  /// The grid, pitch and padding the HUD draws a style with on an edge.
  public static func layout(for style: HUDStyle, position: HUDPosition,
                            showTimer: Bool) -> HUDDotLayout {
    let grid = grid(for: style, position: position)
    switch (style, position.isVertical) {
    case (.yarnCat, false), (.bars, false):
      // 18 pt of dots centred in the 30 pt capsule, 12 pt clear of its caps.
      return HUDDotLayout(grid: grid, pitch: 2, top: 6, leading: 12, bottom: 6, trailing: 12,
                          timerSpacing: 8, timerMaxWidth: nil)
    case (.yarnCat, true), (.bars, true):
      return HUDDotLayout(grid: grid, pitch: 2, top: 12, leading: 8, bottom: 12, trailing: 8,
                          timerSpacing: 6, timerMaxWidth: nil)
    case (.oscilloscope, false):
      // Edge to edge; a timer takes the trailing cap, clear of its curve.
      let inset = oscilloscopeInset
      return HUDDotLayout(grid: grid, pitch: oscilloscopePitch, top: inset, leading: inset,
                          bottom: inset, trailing: showTimer ? 12 : inset,
                          timerSpacing: 8, timerMaxWidth: nil)
    case (.oscilloscope, true):
      // The timer beneath shrinks to the field's width, so the capsule stays
      // 30 pt wide and its caps concentric with the field's ends.
      let inset = oscilloscopeInset
      return HUDDotLayout(grid: grid, pitch: oscilloscopePitch, top: inset, leading: inset,
                          bottom: showTimer ? 12 : inset, trailing: inset,
                          timerSpacing: 6,
                          timerMaxWidth: Double(grid.columns) * oscilloscopePitch)
    }
  }

  /// How much of each dot lies inside the stadium inscribed in the grid: 1 in
  /// the body, fading to 0 just past the rounded ends, so the field's corners
  /// stay dark and its ends share the capsule's caps. Row-major, like a frame.
  public static func capsuleMask(_ grid: HUDDotGrid) -> [Float] {
    let length = Double(grid.length)
    let radius = Double(grid.thickness) / 2
    return grid.indices.map { index in
      let along = Double(grid.isWide ? grid.column(of: index) : grid.row(of: index)) + 0.5
      let across = Double(grid.isWide ? grid.row(of: index) : grid.column(of: index)) + 0.5
      let dx = max(0, radius - along, along - (length - radius))
      let distance = (dx * dx + (across - radius) * (across - radius)).squareRoot()
      return Float(min(max((radius + 0.2 - distance) / 0.6, 0), 1))
    }
  }

  /// The curve, reachable from the theme layer and from tests.
  public static func responsiveLevel(_ raw: Float) -> Float {
    HUDLevelCurve.responsive(raw)
  }
}

// MARK: - Oscilloscope

/// Three phase-shifted braided strands in Khuluma's ember, swept boldly across
/// the pill by the voice and tapered to the centre line only near its ends.
public struct HUDOscilloscopeTheme: Sendable {
  public init() {}

  /// Spatial frequency, phase speed and phase offset per strand, so the three
  /// drift in and out of one another like a braid instead of marching in step.
  /// Low frequencies keep each sweep long and legible across the pill.
  static let strands: [(frequency: Double, speed: Double, phase: Double)] = [
    (0.95, 0.46, 0.0),
    (1.35, -0.38, 0.33),
    (1.8, 0.55, 0.71),
  ]

  /// Unlit dots stay a subtle warm ember, never black-on-black.
  static let baseline: Float = 0.11
  /// A quiet centre line still glows, so the pill never looks off.
  static let quietGain: Float = 0.3
  /// How far a dot reaches for a strand, in dots.
  static let falloff: Double = 1.25
  /// Lifts the responsive level so normal speech (≈0.5) nearly fills the
  /// field and a raised voice reaches its edge.
  static let reach: Double = 1.8
  /// The share of the pill at each end over which the braid tapers in; the
  /// middle stays flat at full sweep.
  static let taperLength: Double = 0.2

  public func frame(grid: HUDDotGrid, level: Float, time: Double) -> HUDDotFrame {
    var frame = HUDDotFrame(grid: grid)
    let mask = HUDDotMatrix.capsuleMask(grid)
    let length = grid.length
    let thickness = grid.thickness
    guard length > 1, thickness > 1 else { return frame }

    let amplitude = Double(min(max(level, 0), 1))
    let gain = Self.quietGain + (1 - Self.quietGain) * Float(amplitude)
    let centre = Double(thickness - 1) / 2
    // At full sweep a crest grazes the outermost row.
    let span = max(0.5, centre - 0.35)
    // A whisper of idle life: full silence is almost flat, never dead.
    let travel = min(1, max(amplitude, 0.02) * Self.reach)

    for index in grid.indices {
      let row = grid.row(of: index)
      let column = grid.column(of: index)
      let along = grid.isWide ? column : row
      let across = grid.isWide ? row : column
      let u = (Double(along) + 0.5) / Double(length)
      // Flat through the middle, easing to the centre line in the end caps.
      let envelope = Self.smoothstep(u / Self.taperLength)
        * Self.smoothstep((1 - u) / Self.taperLength)
      // And its glow dims toward the ends without vanishing.
      let taper = Float(0.35 + 0.65 * envelope.squareRoot())

      var lit: Float = 0
      for strand in Self.strands {
        // One dominant sweep with a light ripple, so strands never cancel flat.
        let wave = sin(2 * .pi * (strand.frequency * u + strand.speed * time + strand.phase)) * 0.82
          + sin(2 * .pi * (strand.frequency * 2.1 * u - strand.speed * 1.5 * time
            + strand.phase * 1.7)) * 0.18
        let y = centre + span * travel * envelope * wave
        let distance = abs(y - Double(across))
        let brightness = max(0, 1 - distance / Self.falloff)
        // Screen-blend the strands so a crest or a crossing stays crisp.
        lit = 1 - (1 - lit) * (1 - Float(brightness * brightness))
      }
      let intensity = Self.baseline + gain * taper * lit * (1 - Self.baseline)
      frame.add(intensity * mask[index], tint: .ember, row: row, column: column)
    }
    return frame
  }

  private static func smoothstep(_ x: Double) -> Double {
    let t = min(max(x, 0), 1)
    return t * t * (3 - 2 * t)
  }
}

// MARK: - Yarn cat

/// A ball of yarn: dot-space position, velocity and how far it has rolled.
public struct HUDYarn: Equatable, Sendable {
  public var position: HUDVector
  public var velocity: HUDVector
  public var spin: Double

  public init(position: HUDVector, velocity: HUDVector = .zero, spin: Double = 0) {
    self.position = position
    self.velocity = velocity
    self.spin = spin
  }
}

/// A dot-matrix sprite: characters in, intensity and tint out. Shared by every
/// dot-matrix character, so a new one (a gardener, say) only needs its rows.
struct HUDSprite: Sendable {
  struct Cell: Sendable {
    var intensity: Float
    var tint: HUDDotTint
  }

  let width: Int
  let height: Int
  let cells: [Cell]

  init(rows: [String]) {
    width = rows.map(\.count).max() ?? 0
    height = rows.count
    var cells: [Cell] = []
    cells.reserveCapacity(width * height)
    for row in rows {
      let characters = Array(row)
      for column in 0..<width {
        cells.append(Self.cell(column < characters.count ? characters[column] : "."))
      }
    }
    self.cells = cells
  }

  private static func cell(_ character: Character) -> Cell {
    switch character {
    case "#": return Cell(intensity: 0.82, tint: .neutral)
    case "o": return Cell(intensity: 1, tint: .neutral)
    case "w": return Cell(intensity: 0.95, tint: .warm)
    case "-": return Cell(intensity: 0.5, tint: .neutral)
    default: return Cell(intensity: 0, tint: .neutral)
    }
  }

  func cell(row: Int, column: Int) -> Cell {
    guard (0..<height).contains(row), (0..<width).contains(column) else {
      return Cell(intensity: 0, tint: .neutral)
    }
    return cells[row * width + column]
  }
}

/// The cat's simulation state. Everything the renderer needs is a value here,
/// which is what makes the character deterministic and unit-testable.
public struct HUDYarnCatState: Equatable, Sendable {
  public enum Mood: String, CaseIterable, Equatable, Sendable {
    /// Curled up, breathing, the odd sleeping `z` floating off.
    case snoozing
    /// The voice stopped: the yarn rolls to rest before the cat curls down.
    case settling
    /// Ears up, eyes bright, batting the ball back.
    case playing

    public var title: String {
      switch self {
      case .snoozing: return "Snoozing"
      case .settling: return "Settling"
      case .playing: return "Playing"
      }
    }
  }

  public var mood: Mood = .snoozing
  /// 0 curled up … 1 fully awake; eased, so ears and head lift smoothly.
  public var wakefulness: Float = 0
  public var elapsed: Double = 0
  /// Seconds since the voice was last above the speaking threshold. It starts
  /// already past the sleep threshold, so a fresh cat is genuinely asleep.
  public var quietTime: Double = HUDYarnCat.sleepAfter
  /// The smoothed, responsive voice energy that drives the bounce.
  public var energy: Float = 0
  public var yarn: HUDYarn?
  /// Recent yarn positions, oldest first, drawn as a faint thread.
  public var trail: [HUDVector] = []

  public init() {}
}

/// The yarn cat: snoozing when the room is quiet, then perked up and batting a
/// ball of yarn as soon as someone speaks.
public struct HUDYarnCat: Sendable, Equatable {
  /// Above this raw normalised level the cat wakes and the yarn comes out.
  public static let speakThreshold: Float = 0.16
  /// Quiet seconds before the cat curls back down.
  public static let sleepAfter: Double = 1.0
  /// Quiet seconds before the resting yarn is gone.
  public static let yarnLifetime: Double = 1.5

  static let catWidth = 9
  static let catHeight = 6
  static let yarnRadius = 1.6
  /// The sprite sits one dot in from the pill's edge.
  static let catOriginX: Double = 1

  public private(set) var state: HUDYarnCatState
  private var smoother = HUDLevelSmoother(attack: 0.08, release: 0.35)

  public init() {
    state = HUDYarnCatState()
  }

  // MARK: Simulation

  public mutating func advance(dt: Double, level: Float, grid: HUDDotGrid) {
    let step = min(max(dt, 0), 0.25)
    state.elapsed += step
    state.energy = smoother.update(HUDLevelCurve.responsive(level), dt: step)

    let speaking = level > Self.speakThreshold
    state.quietTime = speaking ? 0 : state.quietTime + step

    // Ease toward the mood so a snore becomes a perk-up, not a cut.
    let target: Float = speaking ? 1 : (state.quietTime < Self.sleepAfter ? 0.6 : 0)
    let coefficient = Float(1 - exp(-step / 0.18))
    state.wakefulness = min(max(state.wakefulness + (target - state.wakefulness) * coefficient, 0), 1)
    state.mood = speaking ? .playing : (state.quietTime < Self.sleepAfter ? .settling : .snoozing)

    if speaking, state.yarn == nil {
      state.yarn = spawnYarn(grid: grid)
      state.trail = []
    }
    if state.yarn != nil {
      stepYarn(grid: grid, dt: step)
    }
    if state.quietTime > Self.yarnLifetime {
      state.yarn = nil
      state.trail = []
    }
  }

  /// The ball enters from the far side: across a wide pill, or dropped from
  /// above the cat in an upright one where there is no room beside it.
  private func spawnYarn(grid: HUDDotGrid) -> HUDYarn {
    let energy = Double(min(max(state.energy, 0), 1))
    if grid.isWide {
      return HUDYarn(position: HUDVector(x: Double(grid.columns - 3), y: Double(grid.rows - 3)),
                     velocity: HUDVector(x: -(10 + 16 * energy), y: -(3 + 4 * energy)))
    }
    return HUDYarn(position: HUDVector(x: Double(grid.columns) / 2 - 1, y: 2),
                   velocity: HUDVector(x: 2 + 4 * energy, y: 6 + 6 * energy))
  }

  /// Gravity, wall bounces and the cat's paw. Sub-stepped so a fast ball can't
  /// tunnel through the cat between two frames.
  private mutating func stepYarn(grid: HUDDotGrid, dt: Double) {
    guard var yarn = state.yarn else { return }
    let energy = Double(min(max(state.energy, 0), 1))
    let radius = HUDYarnCat.yarnRadius
    let minX = radius, maxX = Double(grid.columns - 1) - radius
    let minY = radius, maxY = Double(grid.rows - 1) - radius
    let cat = Self.catBox(grid: grid)
    let gravity = 30 * (0.7 + 0.6 * energy)
    let restitution = 0.55 + 0.3 * energy
    // Once the voice stops, the ball rolls gently to rest instead of dying.
    let quiet = state.quietTime > 0.4
    let steps = max(1, Int((dt / 0.02).rounded(.up)))
    let h = dt / Double(steps)

    for _ in 0..<steps {
      yarn.velocity.y += gravity * h
      if quiet {
        let damping = exp(-4 * h)
        yarn.velocity = yarn.velocity * damping
      }
      yarn.position = yarn.position + yarn.velocity * h

      // Pill walls.
      if yarn.position.x < minX {
        yarn.position.x = minX
        yarn.velocity.x = abs(yarn.velocity.x) * restitution
      } else if yarn.position.x > maxX {
        yarn.position.x = maxX
        yarn.velocity.x = -abs(yarn.velocity.x) * restitution
      }
      if yarn.position.y < minY {
        yarn.position.y = minY
        yarn.velocity.y = abs(yarn.velocity.y) * restitution
      } else if yarn.position.y > maxY {
        yarn.position.y = maxY
        yarn.velocity.y = -abs(yarn.velocity.y) * restitution
      }

      // The cat: bat the ball away through the face it came in by. The energy
      // sets how hard the paw swats, so louder speech is livelier play.
      let overlaps = yarn.position.x + radius > cat.minX && yarn.position.x - radius < cat.maxX
        && yarn.position.y + radius > cat.minY && yarn.position.y - radius < cat.maxY
      if overlaps {
        let top = (yarn.position.y + radius) - cat.minY
        let left = (yarn.position.x + radius) - cat.minX
        let right = cat.maxX - (yarn.position.x - radius)
        let bottom = cat.maxY - (yarn.position.y - radius)
        let smallest = min(min(top, left), min(right, bottom))
        if smallest == top {
          yarn.position.y = cat.minY - radius
          yarn.velocity.y = -max(abs(yarn.velocity.y) * restitution, 6 + 8 * energy)
          if abs(yarn.velocity.x) < 3 {
            yarn.velocity.x = (yarn.position.x < (cat.minX + cat.maxX) / 2 ? -1 : 1) * (5 + 8 * energy)
          }
        } else if smallest == right {
          yarn.position.x = cat.maxX + radius
          yarn.velocity.x = max(abs(yarn.velocity.x) * restitution, 10 + 14 * energy)
          yarn.velocity.y = min(yarn.velocity.y, -(3 + 4 * energy))
        } else if smallest == left {
          yarn.position.x = cat.minX - radius
          yarn.velocity.x = -max(abs(yarn.velocity.x) * restitution, 10 + 14 * energy)
        } else {
          yarn.position.y = cat.maxY + radius
          yarn.velocity.y = abs(yarn.velocity.y) * restitution
        }
      }

      yarn.spin += yarn.velocity.length * h
      if yarn.velocity.length > 4 || !quiet {
        state.trail.append(yarn.position)
        if state.trail.count > 10 { state.trail.removeFirst() }
      }
    }

    state.yarn = yarn
  }

  /// The cat's sprite box in dot space: bottom-left of a wide pill, bottom of
  /// an upright one, always 9 dots wide and 6 tall.
  static func catBox(grid: HUDDotGrid) -> (minX: Double, maxX: Double, minY: Double, maxY: Double) {
    let minY = Double(grid.rows - catHeight)
    return (catOriginX, catOriginX + Double(catWidth - 1), minY, minY + Double(catHeight - 1))
  }

  // MARK: Rendering

  /// Reduce Motion: one cozy still frame, no simulation.
  public func stillFrame(grid: HUDDotGrid, level: Float) -> HUDDotFrame {
    let awake = level > Self.speakThreshold
    var still = HUDYarnCatState()
    still.wakefulness = awake ? 1 : 0
    still.mood = awake ? .playing : .snoozing
    still.energy = HUDLevelCurve.responsive(level)
    if awake {
      // The yarn is mid-play, not resting: no fade-out in a still frame.
      still.quietTime = 0
      still.yarn = HUDYarn(position: HUDVector(
        x: Double(grid.columns) * (grid.isWide ? 0.55 : 0.5),
        y: Double(grid.rows - Self.catHeight - 2)))
    }
    return render(grid: grid, state: still)
  }

  public func frame(grid: HUDDotGrid, level: Float, reduceMotion: Bool) -> HUDDotFrame {
    reduceMotion ? stillFrame(grid: grid, level: level) : render(grid: grid, state: state)
  }

  private func render(grid: HUDDotGrid, state: HUDYarnCatState) -> HUDDotFrame {
    var frame = HUDDotFrame(grid: grid)
    let wake = Double(min(max(state.wakefulness, 0), 1))
    // Breathing: a slow rise and fall, deeper asleep than awake.
    let breath = sin(state.elapsed * 2 * .pi / 2.6)
    let bob = -breath * (0.3 * (1 - wake) + 0.05)
    let origin = HUDVector(
      x: Self.catOriginX,
      y: Double(grid.rows - Self.catHeight) + (1 - wake) * 0.45 + bob)

    for row in 0..<Self.catHeight {
      for column in 0..<Self.catWidth {
        let sleeping = Self.sleepingCat.cell(row: row, column: column)
        let awake = Self.awakeCat.cell(row: row, column: column)
        let intensity = sleeping.intensity + (awake.intensity - sleeping.intensity) * Float(wake)
        guard intensity > 0.02 else { continue }
        let tint = awake.intensity >= sleeping.intensity ? awake.tint : sleeping.tint
        frame.blend(intensity, tint: tint,
                    at: HUDVector(x: origin.x + Double(column), y: origin.y + Double(row)))
      }
    }

    if let yarn = state.yarn {
      // Fade the resting ball out rather than popping it off.
      let fade = Float(min(max(1 - (state.quietTime - 1.0) / 0.5, 0), 1))
      draw(yarn, fade: fade, trail: state.trail, grid: grid, into: &frame)
    }
    if state.wakefulness < 0.5 {
      drawSleepZ(grid: grid, state: state, into: &frame)
    }
    if state.wakefulness > 0.4 {
      drawPaw(grid: grid, state: state, into: &frame)
    }
    return frame
  }

  private func draw(_ yarn: HUDYarn, fade: Float, trail: [HUDVector],
                    grid: HUDDotGrid, into frame: inout HUDDotFrame) {
    guard fade > 0 else { return }
    for (index, point) in trail.enumerated() {
      let along = Float(index + 1) / Float(trail.count + 1)
      frame.blend(0.3 * along * fade, tint: .warm, at: point)
    }
    let radius = Self.yarnRadius
    for row in 0..<grid.rows {
      for column in 0..<grid.columns {
        let dx = Double(column) - yarn.position.x
        let dy = Double(row) - yarn.position.y
        let distance = (dx * dx + dy * dy).squareRoot()
        guard distance < radius else { continue }
        frame.add(Float(1 - distance / radius) * 0.95 * fade, tint: .warm,
                  row: row, column: column)
      }
    }
  }

  /// A drifting `z` while the cat is down: up and to the right, fading.
  private func drawSleepZ(grid: HUDDotGrid, state: HUDYarnCatState, into frame: inout HUDDotFrame) {
    let cycle = state.elapsed.truncatingRemainder(dividingBy: 2.8) / 2.8
    let fade = Float(min(max(1 - Double(state.wakefulness) * 2, 0), 1) * (1 - cycle))
    guard fade > 0.02 else { return }
    let origin = HUDVector(
      x: min(Double(grid.columns - 2),
             Self.catOriginX + Double(Self.catWidth) - 1 + cycle * 1.5),
      y: Double(grid.rows - Self.catHeight) - 1 - cycle * 2.4)
    for row in 0..<Self.sleepZ.height {
      for column in 0..<Self.sleepZ.width {
        let cell = Self.sleepZ.cell(row: row, column: column)
        guard cell.intensity > 0 else { continue }
        frame.blend(cell.intensity * fade, at: HUDVector(x: origin.x + Double(column),
                                                        y: origin.y + Double(row)))
      }
    }
  }

  /// A paw batting in time with the yarn: out to the side on a wide pill, up
  /// above the head on an upright one.
  private func drawPaw(grid: HUDDotGrid, state: HUDYarnCatState, into frame: inout HUDDotFrame) {
    guard state.energy > 0.15 else { return }
    let swing = sin(state.elapsed * 8)
    let point: HUDVector
    if grid.isWide {
      point = HUDVector(x: Self.catOriginX + Double(Self.catWidth) + 0.2 + swing * 0.5,
                        y: Double(grid.rows - 3) - swing * 1.2)
    } else {
      point = HUDVector(x: Double(grid.columns) / 2 + swing * 0.6,
                        y: Double(grid.rows - Self.catHeight) - 1 + swing * 0.4)
    }
    frame.blend(0.9, at: point)
  }

  // MARK: Sprites

  /// A sitting cat, ears up, eyes bright, warm nose: 9 × 6 dots.
  static let awakeCat = HUDSprite(rows: [
    "..#...#..",
    ".#######.",
    ".#o###o#.",
    ".###w###.",
    "-########",
    "--#####--",
  ])

  /// The same cat curled down, ears lowered and eyes closed.
  static let sleepingCat = HUDSprite(rows: [
    ".........",
    "..#...#..",
    ".#######.",
    ".#-###-#.",
    "-########",
    "--#####--",
  ])

  static let sleepZ = HUDSprite(rows: [
    "##",
    ".#",
    "##",
  ])
}

// MARK: - Scene

/// The running scene for one style and edge. Add a theme by writing one
/// self-contained struct above, one case here, and one grid in `HUDDotMatrix`:
/// the HUD and its SwiftUI canvas stay untouched.
public struct HUDDotMatrixScene: Sendable {
  public private(set) var style: HUDStyle
  public private(set) var position: HUDPosition
  public private(set) var yarnCat: HUDYarnCat

  private var smoother: HUDLevelSmoother
  private var time: Double

  public init(style: HUDStyle = .bars, position: HUDPosition = .bottom) {
    self.style = style
    self.position = position
    self.yarnCat = HUDYarnCat()
    self.smoother = HUDLevelSmoother()
    self.time = 0
  }

  public var grid: HUDDotGrid { HUDDotMatrix.grid(for: style, position: position) }
  public var yarnCatState: HUDYarnCatState { yarnCat.state }

  /// Switching style or edge while the pill is on screen starts a fresh scene.
  public mutating func configure(style: HUDStyle, position: HUDPosition) {
    guard style != self.style || position != self.position else { return }
    self.style = style
    self.position = position
    yarnCat = HUDYarnCat()
    smoother = HUDLevelSmoother()
    time = 0
  }

  /// Advances the simulation by `dt` seconds and renders the grid. `level` is
  /// the raw `InputLevel.normalized(rms:)` reading, 0…1.
  public mutating func frame(dt: Double, level: Float, reduceMotion: Bool) -> HUDDotFrame {
    let step = min(max(dt, 0), 0.25)
    let grid = self.grid
    switch style {
    case .bars:
      return HUDDotFrame(grid: grid)
    case .oscilloscope:
      let responsive = HUDLevelCurve.responsive(level)
      guard !reduceMotion else {
        // One clean braided snapshot, no timer, no state.
        return HUDOscilloscopeTheme().frame(grid: grid, level: responsive, time: 0)
      }
      time += step
      let smoothed = smoother.update(responsive, dt: step)
      return HUDOscilloscopeTheme().frame(grid: grid, level: smoothed, time: time)
    case .yarnCat:
      if !reduceMotion { yarnCat.advance(dt: step, level: level, grid: grid) }
      return yarnCat.frame(grid: grid, level: level, reduceMotion: reduceMotion)
    }
  }
}
