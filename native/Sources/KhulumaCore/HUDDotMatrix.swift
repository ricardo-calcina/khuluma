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
/// the oscilloscope, its intensity and heat running from deep ember trails to
/// cream-gold crests.
public enum HUDDotTint: String, CaseIterable, Hashable, Sendable {
  case neutral, warm, accent, ember
}

/// One dot in a frame. The intensity is always in 0...1. `heat` (0...1) is how
/// hot an ember dot burns: fresh crests and syllable onsets run hot towards
/// cream-gold, afterglow trails cool to deep ember. Other tints leave it 0.
public struct HUDDot: Equatable, Sendable {
  public var intensity: Float
  public var tint: HUDDotTint
  public var heat: Float

  public init(_ intensity: Float = 0, tint: HUDDotTint = .neutral, heat: Float = 0) {
    self.intensity = min(max(intensity, 0), 1)
    self.tint = tint
    self.heat = min(max(heat, 0), 1)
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

  public mutating func set(_ dot: HUDDot, at index: Int) {
    guard dots.indices.contains(index) else { return }
    dots[index] = dot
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

/// The oscilloscope: three braided ember strands whose height travels outward
/// from the pill's centre with the voice, burning hot on fresh crests and
/// leaving phosphor trails as they whip about.
///
/// It is a small simulation, not a function of the current level: a spring
/// follows an auto-levelled voice envelope, its recent history is replayed
/// along the pill by distance from the centre (each syllable erupts in the
/// middle and ripples out to both ends), and every dot keeps a two-layer
/// afterglow. Everything is advanced by `dt`, so it looks the same at any
/// frame rate.
public struct HUDOscilloscope: Sendable {
  // MARK: Voice tuning

  /// Responsive level (after `HUDLevelCurve`) treated as room tone.
  static let noiseFloor: Double = 0.06
  /// The auto-level never amplifies beyond this peak, so a quiet room or a
  /// murmur is not blown up to a shout.
  static let minimumPeak: Double = 0.45
  /// How fast the tracked peak relaxes back towards `minimumPeak` (s).
  static let peakRelease: Double = 2.5
  /// The envelope holds a syllable briefly before letting go (s).
  static let envelopeRelease: Double = 0.11
  /// A fresh onset (envelope above its slow average) kicks the spring harder.
  static let onsetGain: Double = 0.7
  static let onsetAverage: Double = 0.22
  /// A snappy, slightly lively spring: 5.5 Hz, damping ratio 0.5.
  static let springFrequency: Double = 5.5
  static let springDamping: Double = 0.5
  /// A metering poll with no audio since the last one reads exactly 0: hold
  /// the last reading this long so tap-buffer timing never flickers the pill.
  static let pollHold: Double = 0.12
  /// Raw loudness past ordinary conversation (responsive level above this)
  /// is overdrive: the auto-level can't hide a raised voice, which burns
  /// thicker and hotter. It falls away over `overdriveRelease` (s).
  static let overdriveFrom: Double = 0.55
  static let overdriveRelease: Double = 0.25
  /// The pace of the braid follows this slow voice energy (s).
  static let energyAverage: Double = 0.35

  // MARK: History tuning

  /// Spring samples per second in the history ring.
  static let historyRate: Double = 120
  static let historyCount = 128
  /// How fast a syllable travels from the centre to the ends, in dots/s: a
  /// 40-dot pill's half-length takes ≈ 0.75 s.
  static let historySpeed: Double = 26

  // MARK: Phosphor tuning

  /// The hot core of a lit dot fades in this long (s)…
  static let coreDecay: Double = 0.07
  /// …and its ember tail glows on much longer at a share of the beam.
  static let tailDecay: Double = 0.3
  static let tailShare: Float = 0.55
  /// Loud speech trims the tail's share by up to this much, so fast strands
  /// leave legible fire trails instead of washing the pill red…
  static let loudTailTrim: Float = 0.2
  /// …and a tail below this floor goes dark rather than lingering as dust.
  static let tailFloor: Float = 0.08

  // MARK: Look

  /// Spatial frequency, pace and phase offset per strand. The harmonics in
  /// `wave` run at incommensurate ratios, so the braid never visibly repeats.
  static let strands: [(frequency: Double, speed: Double, phase: Double)] = [
    (0.95, 0.46, 0.0),
    (1.35, -0.38, 0.33),
    (1.8, 0.55, 0.71),
  ]
  /// Unlit dots: a subtle warm ember charcoal on the matte-black pill.
  static let baseline: Float = 0.085
  /// The resting centre line's glow, breathing gently around this.
  static let quietGain: Double = 0.5
  static let breathDepth: Double = 0.06
  static let breathPeriod: Double = 3.4
  /// How far a dot reaches for a strand, in dots.
  static let falloff: Double = 1.25
  /// The share of the pill at each end over which the braid tapers in.
  static let taperLength: Double = 0.2
  /// A whisper of sway even in silence, so the line is never dead.
  static let idleTravel: Double = 0.03
  /// The Reduce Motion pose: a calm, clearly visible braid.
  static let stillAmplitude: Double = 0.5

  // MARK: State

  /// The spring's position: the voice amplitude now, about 0…1.
  public private(set) var spring: Double = 0
  /// The slow voice energy driving the braid's pace, 0…1.
  public private(set) var energy: Double = 0
  /// The auto-level's tracked peak, in responsive units.
  public private(set) var peak: Double = 0.6
  private var velocity: Double = 0
  private var envelope: Double = 0
  private var average: Double = 0
  private var held: Double = 0
  private var heldFor: Double = .infinity
  private var history = [Float](repeating: 0, count: HUDOscilloscope.historyCount)
  /// Overdrive, replayed along the pill beside the spring.
  private var overdriveHistory = [Float](repeating: 0, count: HUDOscilloscope.historyCount)
  private var overdrive: Double = 0
  private var head = 0
  private var pending: Double = 0
  private var phases: [Double] = HUDOscilloscope.strands.map(\.phase)
  private var elapsed: Double = 0
  private var core: [Float] = []
  private var tail: [Float] = []
  /// The grid the afterglow and the cached mask belong to: a flip between a
  /// wide and an upright pill (same dot count) starts them afresh.
  private var phosphorGrid: HUDDotGrid?
  private var mask: [Float] = []

  public init() {}

  /// The spring amplitude a dot `distance` dots from the centre shows now:
  /// what the voice did `distance / historySpeed` seconds ago, softly saturated.
  public func amplitude(atDistance distance: Double) -> Double {
    guard distance.isFinite else { return 0 }
    return Self.saturate(historyValue(delay: max(distance, 0) / Self.historySpeed))
  }

  // MARK: Simulation

  /// Advances by `dt` seconds with a raw `InputLevel.normalized` reading and
  /// renders the frame, fading each dot's afterglow by the same `dt`.
  public mutating func frame(dt: Double, level: Float, grid: HUDDotGrid) -> HUDDotFrame {
    let dt = Self.clamped(dt)
    advance(dt: dt, level: level)
    if phosphorGrid != grid {
      phosphorGrid = grid
      mask = HUDDotMatrix.capsuleMask(grid)
      core = Array(repeating: 0, count: grid.count)
      tail = Array(repeating: 0, count: grid.count)
    }
    let beam = render(grid: grid, amplitude: { amplitude(atDistance: $0) },
                      overdrive: { overdrive(atDistance: $0) }, phases: phases, gain: breathingGain)
    let coreFade = Float(exp(-dt / Self.coreDecay))
    let tailFade = Float(exp(-dt / Self.tailDecay))
    let share = Self.tailShare - Self.loudTailTrim * Float(min(energy, 1))
    var frame = HUDDotFrame(grid: grid)
    for index in grid.indices {
      let lit = beam.light[index]
      core[index] = max(lit, core[index] * coreFade)
      let faded = tail[index] * tailFade
      tail[index] = max(lit * share, faded >= Self.tailFloor ? faded : 0)
      let glow = max(core[index], tail[index])
      // Freshness: how much of the dot's light is the live beam, not afterglow.
      let fresh = glow > 0.001 ? min(lit / glow, 1) : 0
      frame.set(Self.dot(glow, heat: beam.heat[index] * fresh, mask: mask[index]), at: index)
    }
    return frame
  }

  /// A frame step a simulation can take: finite, never backwards, and at most
  /// a quarter second, so a stalled or bogus clock can't freeze or hang it.
  static func clamped(_ dt: Double) -> Double {
    dt.isFinite ? min(max(dt, 0), 0.25) : 0
  }

  /// Reduce Motion: one calm braided pose, no history, no afterglow, no time.
  public static func stillFrame(grid: HUDDotGrid) -> HUDDotFrame {
    let beam = HUDOscilloscope().render(grid: grid, amplitude: { _ in stillAmplitude },
                                        overdrive: { _ in 0 }, phases: strands.map(\.phase), gain: quietGain)
    let mask = HUDDotMatrix.capsuleMask(grid)
    var frame = HUDDotFrame(grid: grid)
    for index in grid.indices {
      frame.set(dot(beam.light[index], heat: beam.heat[index], mask: mask[index]), at: index)
    }
    return frame
  }

  private static func dot(_ light: Float, heat: Float, mask: Float) -> HUDDot {
    HUDDot((baseline + (1 - baseline) * light) * mask, tint: .ember, heat: heat)
  }

  private var breathingGain: Double {
    Self.quietGain + Self.breathDepth * sin(2 * .pi * elapsed / Self.breathPeriod)
  }

  private mutating func advance(dt: Double, level: Float) {
    elapsed += dt
    var responsive = Double(HUDLevelCurve.responsive(level))
    if level > 0 {
      held = responsive
      heldFor = 0
    } else {
      heldFor += dt
      if heldFor < Self.pollHold { responsive = held }
    }

    // Auto-level: track the speaker's recent peak, never below the minimum.
    let peakFade = exp(-dt / Self.peakRelease)
    peak = max(responsive, Self.minimumPeak + (peak - Self.minimumPeak) * peakFade)
    let normalized = min(max((responsive - Self.noiseFloor) / (peak - Self.noiseFloor), 0), 1)
    // Fast attack, a short hold on release, and a kick on each onset.
    envelope = normalized > envelope
      ? normalized : normalized + (envelope - normalized) * exp(-dt / Self.envelopeRelease)
    average += (envelope - average) * (1 - exp(-dt / Self.onsetAverage))
    let target = min(envelope + Self.onsetGain * max(0, envelope - average), 1.25)
    let drive = min(max((responsive - Self.overdriveFrom) / (1 - Self.overdriveFrom), 0), 1)
    overdrive = drive > overdrive
      ? drive : drive + (overdrive - drive) * exp(-dt / Self.overdriveRelease)

    // Fixed sub-steps: a stable spring and one history sample per step.
    let h = 1 / Self.historyRate
    let omega = 2 * .pi * Self.springFrequency
    let energyStep = 1 - exp(-h / Self.energyAverage)
    pending += dt
    while pending >= h {
      pending -= h
      velocity += (omega * omega * (target - spring) - 2 * Self.springDamping * omega * velocity) * h
      spring = min(max(spring + velocity * h, 0), 1.3)
      energy += (min(spring, 1) - energy) * energyStep
      head = (head + 1) % Self.historyCount
      history[head] = Float(spring)
      overdriveHistory[head] = Float(overdrive)
      // Calm drift when quiet, livelier as the voice carries.
      let pace = 0.1 + 0.65 * energy
      for strand in phases.indices {
        phases[strand] += Self.strands[strand].speed * pace * h
      }
    }
  }

  /// How far past conversation the voice was `distance / historySpeed` ago.
  func overdrive(atDistance distance: Double) -> Double {
    guard distance.isFinite else { return 0 }
    return historyValue(delay: max(distance, 0) / Self.historySpeed, in: overdriveHistory)
  }

  private func historyValue(delay: Double) -> Double {
    historyValue(delay: delay, in: history)
  }

  private func historyValue(delay: Double, in history: [Float]) -> Double {
    let position = min(max(delay * Self.historyRate, 0), Double(Self.historyCount - 2))
    let step = Int(position)
    let fraction = position - Double(step)
    func sample(_ back: Int) -> Double {
      Double(history[(head - back + Self.historyCount * 2) % Self.historyCount])
    }
    return sample(step) + (sample(step + 1) - sample(step)) * fraction
  }

  // MARK: Rendering

  /// The live beam: each dot's light (0…1) and heat (how hot its colour runs,
  /// 0…1), before the stadium mask.
  private func render(grid: HUDDotGrid, amplitude: (Double) -> Double,
                      overdrive: (Double) -> Double, phases: [Double], gain quiet: Double) -> (light: [Float], heat: [Float]) {
    var light = [Float](repeating: 0, count: grid.count)
    var heat = [Float](repeating: 0, count: grid.count)
    let length = grid.length
    let thickness = grid.thickness
    guard length > 1, thickness > 1 else { return (light, heat) }
    var offsets = [Double](repeating: 0, count: Self.strands.count)
    let centre = Double(thickness - 1) / 2
    // At full sweep a crest grazes the outermost row.
    let span = max(0.5, centre - 0.35)
    let middle = Double(length) / 2

    for along in 0..<length {
      let u = (Double(along) + 0.5) / Double(length)
      let distance = abs(Double(along) + 0.5 - middle)
      let voice = amplitude(distance)
      // A rising front (newer louder than just older) burns hottest.
      let rise = max(0, voice - amplitude(distance + 2))
      // Flat through the middle, easing to the centre line in the end caps,
      // whose glow dims without vanishing.
      let envelope = Self.smoothstep(u / Self.taperLength) * Self.smoothstep((1 - u) / Self.taperLength)
      let taper = 0.35 + 0.65 * envelope.squareRoot()
      let travel = Self.idleTravel + (1 - Self.idleTravel) * voice
      // A raised voice burns thicker, brighter strands and hotter colour.
      let drive = overdrive(distance)
      let gain = (quiet + (1 - quiet) * min(voice, 1)) * (1 + 0.25 * drive)
      for strand in offsets.indices {
        offsets[strand] = span * travel * envelope
          * Self.wave(u: u, strand: strand, phase: phases[strand])
      }
      let falloff = Self.falloff + 0.6 * drive
      let baseHeat = 0.3 + 0.55 * min(voice, 1) + 2.5 * rise + 0.7 * drive

      for across in 0..<thickness {
        var lit = 0.0, sum = 0.0
        for offset in offsets {
          let reach = max(0, 1 - abs(centre + offset - Double(across)) / falloff)
          let brightness = reach * reach
          // Screen-blend the strands so a crest or a crossing stays crisp.
          lit = 1 - (1 - lit) * (1 - brightness)
          sum += brightness
        }
        guard lit > 0 else { continue }
        let crossing = max(0, sum - lit)
        let index = grid.isWide
          ? grid.index(row: across, column: along) : grid.index(row: along, column: across)
        light[index] = Float(min(gain * taper * lit, 1))
        heat[index] = Float(min(max(baseHeat + 1.2 * crossing * voice, 0), 1) * lit)
      }
    }
    return (light, heat)
  }

  /// One strand's shape along the pill: a dominant sweep and two
  /// incommensurate harmonics, softly saturated so crests stay round.
  private static func wave(u: Double, strand: Int, phase: Double) -> Double {
    let f = strands[strand].frequency
    let mixed = 0.75 * sin(2 * .pi * (f * u + phase))
      + 0.3 * sin(2 * .pi * (f * 1.618 * u - 1.37 * phase + 0.21 * Double(strand)))
      + 0.15 * sin(2 * .pi * (f * 2.718 * u + 0.61 * phase))
    return tanh(1.4 * mixed) / tanh(1.4)
  }

  /// Soft saturation of the spring: loud speech still reads as louder, but
  /// overshoot rounds off instead of clipping.
  static func saturate(_ x: Double) -> Double {
    tanh(1.3 * max(x, 0)) / tanh(1.3)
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
  public private(set) var oscilloscope: HUDOscilloscope

  public init(style: HUDStyle = .bars, position: HUDPosition = .bottom) {
    self.style = style
    self.position = position
    self.yarnCat = HUDYarnCat()
    self.oscilloscope = HUDOscilloscope()
  }

  public var grid: HUDDotGrid { HUDDotMatrix.grid(for: style, position: position) }
  public var yarnCatState: HUDYarnCatState { yarnCat.state }

  /// Switching style or edge while the pill is on screen starts a fresh scene.
  public mutating func configure(style: HUDStyle, position: HUDPosition) {
    guard style != self.style || position != self.position else { return }
    self.style = style
    self.position = position
    yarnCat = HUDYarnCat()
    oscilloscope = HUDOscilloscope()
  }

  /// Advances the simulation by `dt` seconds and renders the grid. `level` is
  /// the raw `InputLevel.normalized(rms:)` reading, 0…1.
  public mutating func frame(dt: Double, level: Float, reduceMotion: Bool) -> HUDDotFrame {
    let step = HUDOscilloscope.clamped(dt)
    let grid = self.grid
    switch style {
    case .bars:
      return HUDDotFrame(grid: grid)
    case .oscilloscope:
      // One clean braided pose under Reduce Motion: no time, no afterglow.
      guard !reduceMotion else { return HUDOscilloscope.stillFrame(grid: grid) }
      return oscilloscope.frame(dt: step, level: level, grid: grid)
    case .yarnCat:
      if !reduceMotion { yarnCat.advance(dt: step, level: level, grid: grid) }
      return yarnCat.frame(grid: grid, level: level, reduceMotion: reduceMotion)
    }
  }
}
