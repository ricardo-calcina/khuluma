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

/// What a lit dot means: the cat's warm white for its fur and eyes, `.warm`
/// for its nose, a soft ember for the yarn so it pops against the matte-black
/// pill, and Khuluma's ember ramp for the oscilloscope, its intensity and heat
/// running from deep ember trails to cream-gold crests.
public enum HUDDotTint: String, CaseIterable, Hashable, Sendable {
  case neutral, fur, warm, ember
  case coal, fire, blueFire, spark, blueSpark, aurora, violet
  case snow, ice, gold, pine, spruce, wood, berry
  case pink, purple, orange, mint, sky, cream, marigold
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
  /// tint of whichever contribution is brighter and the hottest heat it has
  /// seen.
  public mutating func add(_ intensity: Float, tint: HUDDotTint = .neutral, heat: Float = 0,
                           row: Int, column: Int) {
    guard intensity > 0, grid.contains(row: row, column: column) else { return }
    let index = grid.index(row: row, column: column)
    let previous = dots[index]
    let tint = intensity >= previous.intensity ? tint : previous.tint
    dots[index] = HUDDot(previous.intensity + intensity, tint: tint,
                         heat: max(previous.heat, heat))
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
  public mutating func blend(_ intensity: Float, tint: HUDDotTint = .neutral, heat: Float = 0,
                             at point: HUDVector) {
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
      add(Float(corner.weight) * intensity, tint: tint, heat: heat,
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
  /// The padlock's own field along the pill, and the clear air after it: both
  /// zero unless the take is locked (see `HUDLockBadge`).
  public var lockPad: Double = 0
  public var lockSpace: Double = 0
  /// Whether a padlock leads the field.
  public var isLocked: Bool { lockPad > 0 }
  /// The capsule's size from the field, the padlock and the padding alone; a
  /// timer adds its own length and `timerSpacing` along the pill.
  public var capsuleWidth: Double {
    leading + fieldWidth + trailing + (grid.isWide ? lockPad + lockSpace : 0)
  }
  public var capsuleHeight: Double {
    top + fieldHeight + bottom + (grid.isWide ? 0 : lockPad + lockSpace)
  }
}

/// The dot-matrix styles' grids and shared maths. Adding a character means one
/// new theme (`HUDOscilloscope`, `HUDYarnCat` and `HUDSineWave` each own theirs)
/// and one case in `HUDDotMatrixScene`; the SwiftUI canvas never changes.
public enum HUDDotMatrix {
  /// The cat's wide pill: the oscilloscope's edge-to-edge 9-row field, long
  /// enough for a 12-dot cat and the yarn's play pen beside it.
  public static let wideYarnCatGrid = HUDDotGrid(rows: 9, columns: 40)
  /// The same field upright: the oscilloscope's 9 columns, so the capsule is
  /// 30 pt like every other upright pill; a 7-dot cat with its tail beside it.
  public static let tallYarnCatGrid = HUDDotGrid(rows: 30, columns: 9)
  /// The oscilloscope's wide pill: 9 rows at a 3 pt pitch fill 27 pt of the
  /// 30 pt capsule, 40 columns make 120 pt of strands.
  public static let wideOscilloscopeGrid = HUDDotGrid(rows: 9, columns: 40)
  /// The same field upright, its strands running down the pill.
  public static let tallOscilloscopeGrid = HUDDotGrid(rows: 40, columns: 9)

  /// The dot-matrix pitch, and the padding that nests the field's rounded ends
  /// concentrically in the 30 pt capsule's caps: (30 − 27) / 2.
  static let fieldPitch: Double = 3
  static let fieldInset: Double = 1.5

  public static func grid(for style: HUDStyle, position: HUDPosition) -> HUDDotGrid {
    switch style {
    case .bars, .sineWave, .oscilloscope, .hearth, .hearthBlueCore, .hearthBlue, .snowGlobe, .aurora,
         .newYear, .valentine, .stPatrick, .easter, .halloween, .dayOfTheDead, .lunarNewYear, .lunarDragon, .midAutumn:
      // Only Yarn Cat needs a shorter upright field. Bars draw separately.
      return position.isVertical ? tallOscilloscopeGrid : wideOscilloscopeGrid
    case .yarnCat:
      return position.isVertical ? tallYarnCatGrid : wideYarnCatGrid
    }
  }

  /// The grid, pitch and padding the HUD draws a style with on an edge. `locked`
  /// adds the hold-to-talk padlock's strip in the leading (or top) cap, so the
  /// capsule grows by the same 18 pt on every edge.
  public static func layout(for style: HUDStyle, position: HUDPosition,
                            showTimer: Bool, locked: Bool = false) -> HUDDotLayout {
    let grid = grid(for: style, position: position)
    let lockPad = locked
      ? (position.isVertical ? HUDLockBadge.fieldHeight : HUDLockBadge.fieldWidth) : 0
    // The padlock's air goes to the leading (or top) padding instead of sitting
    // between lock and field, so the lock is centred in the cap, clear of the
    // border, and the capsule still grows by the same 18 pt.
    let lockShift = locked ? HUDLockBadge.spacing(for: position) : 0
    let lockSpace = 0.0
    if !position.isVertical {
      // Edge to edge; a timer takes the trailing cap, clear of its curve.
      let inset = fieldInset
      return HUDDotLayout(grid: grid, pitch: fieldPitch, top: inset, leading: inset + lockShift,
                          bottom: inset, trailing: showTimer ? 12 : inset,
                          timerSpacing: 8, timerMaxWidth: nil,
                          lockPad: lockPad, lockSpace: lockSpace)
    } else {
      // The timer beneath shrinks to a narrow column inside the field's width,
      // so a long `10:00` keeps clear air on both sides of the digits instead
      // of running into the capsule's curve.
      let inset = fieldInset
      return HUDDotLayout(grid: grid, pitch: fieldPitch, top: inset + lockShift, leading: inset,
                          bottom: showTimer ? 12 : inset, trailing: inset,
                          timerSpacing: 6,
                          timerMaxWidth: uprightTimerMaxWidth,
                          lockPad: lockPad, lockSpace: lockSpace)
    }
  }

  /// The widest the upright timer may draw: 20.5 pt inside the 30 pt capsule
  /// leaves 4.75 pt of clear air on each side of the digits — the same
  /// breathing room the Bars upright pill gets — while `minimumScaleFactor`
  /// shrinks `10:00`/`100:00` to fit rather than widening the pill.
  public static let uprightTimerMaxWidth: Double = 20.5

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

  public var speed: Double { velocity.length }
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
    case "#": return Cell(intensity: 0.82, tint: .fur)
    // An eye is a hole in the fur: on a white face only a dark gap reads as an
    // eye, in Ember and Monochrome alike.
    case "e": return Cell(intensity: 0, tint: .neutral)
    case "w": return Cell(intensity: 0.95, tint: .warm)
    case "-": return Cell(intensity: 0.5, tint: .fur)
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
    /// Ears up, eyes bright, batting the ball about.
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
  /// Seconds since the voice was last heard. It starts already past the sleep
  /// threshold, so a fresh cat is genuinely asleep.
  public var quietTime: Double = HUDYarnCat.sleepAfter
  /// The smoothed, auto-levelled voice drive, 0…1: how lively the scene is.
  public var energy: Float = 0
  /// The ball of yarn, always there: simmering at rest when the room is quiet.
  public var yarn = HUDYarn(position: .zero)

  public init() {}
}

/// The per-grid scratch a dot-matrix character paints into: the stadium mask,
/// the live light a frame draws and the phosphor afterglow behind it. Allocated
/// once per grid, so a 30 fps canvas allocates nothing per frame.
struct HUDDotBuffers: Equatable, Sendable {
  private(set) var grid: HUDDotGrid?
  private(set) var mask: [Float] = []
  /// The live beam of this frame, and the heat it arrives with.
  private(set) var light: [Float] = []
  private(set) var heat: [Float] = []
  /// The afterglow: a hot core, a cooler tail and the heat left in each dot.
  private(set) var core: [Float] = []
  private(set) var tail: [Float] = []
  private(set) var glowHeat: [Float] = []

  /// Points the buffers at `grid`, clearing the afterglow that belonged to the
  /// old one. True when the grid changed (a style or edge switch).
  @discardableResult
  mutating func adopt(_ grid: HUDDotGrid) -> Bool {
    guard self.grid != grid else { return false }
    self.grid = grid
    mask = HUDDotMatrix.capsuleMask(grid)
    let empty = [Float](repeating: 0, count: grid.count)
    light = empty
    heat = empty
    core = empty
    tail = empty
    glowHeat = empty
    return true
  }

  mutating func clearLive() {
    for index in light.indices {
      light[index] = 0
      heat[index] = 0
    }
  }

  /// Brightens one dot of the live beam to at least this light and heat.
  mutating func setLive(_ intensity: Float, heat newHeat: Float, at index: Int) {
    guard light.indices.contains(index) else { return }
    light[index] = max(light[index], intensity)
    heat[index] = max(heat[index], newHeat)
  }

  /// Adds a soft dot's light and heat to the live beam.
  mutating func addLive(_ intensity: Float, heat newHeat: Float, at point: HUDVector) {
    guard intensity > 0, let grid else { return }
    let x0 = point.x.rounded(.down)
    let y0 = point.y.rounded(.down)
    let fx = point.x - x0
    let fy = point.y - y0
    for dy in 0...1 {
      for dx in 0...1 {
        let weight = (dx == 0 ? 1 - fx : fx) * (dy == 0 ? 1 - fy : fy)
        let row = Int(y0) + dy, column = Int(x0) + dx
        guard weight > 0, grid.contains(row: row, column: column) else { continue }
        let index = grid.index(row: row, column: column)
        light[index] = max(light[index], Float(weight) * intensity)
        heat[index] = max(heat[index], newHeat)
      }
    }
  }

  /// Fades the afterglow by `dt`, folds in this frame's live beam and leaves
  /// the light to draw in `light` and its temperature in `glowHeat`.
  mutating func fade(dt: Double) {
    let coreFade = Float(exp(-dt / max(HUDYarnCat.coreDecay, 0.001)))
    let tailFade = Float(exp(-dt / max(HUDYarnCat.tailDecay, 0.001)))
    let heatFade = Float(exp(-dt / max(HUDYarnCat.heatDecay, 0.001)))
    for index in light.indices {
      let lit = light[index]
      core[index] = max(lit, core[index] * coreFade)
      let cooled = tail[index] * tailFade
      tail[index] = max(lit * HUDYarnCat.tailShare,
                        cooled >= HUDYarnCat.tailFloor ? cooled : 0)
      glowHeat[index] = max(heat[index], glowHeat[index] * heatFade)
      light[index] = max(core[index], tail[index])
    }
  }
}

/// One soft dot of the cat's figure, before the stadium mask.
struct HUDYarnCatStroke: Equatable, Sendable {
  let point: HUDVector
  let intensity: Float
  let tint: HUDDotTint

  init(_ intensity: Float, tint: HUDDotTint, at point: HUDVector) {
    self.point = point
    self.intensity = intensity
    self.tint = tint
  }
}

/// The yarn cat: a cat that dozes in the quiet and perks up, batting a blazing
/// ball of yarn, as soon as someone speaks.
///
/// It is a small simulation, not a function of the current level: an
/// auto-levelled voice envelope (the oscilloscope's adaptive peak, so a quiet
/// talker still gets a response) drives the cat's wakefulness, its tail and its
/// paw, and every syllable onset kicks the ball so it bounces. The yarn keeps a
/// phosphor afterglow — a hot core and a cooler thread — like the oscilloscope's
/// ember trails. Everything is advanced by `dt`, so it looks the same at any
/// frame rate and stays deterministic for tests.
public struct HUDYarnCat: Sendable, Equatable {
  // MARK: Voice tuning

  /// Responsive level (after `HUDLevelCurve`) treated as room tone.
  static let noiseFloor: Float = 0.045
  /// The auto-level never amplifies beyond this peak, so room tone and the odd
  /// keyboard click stay calm while a murmur still moves the yarn.
  static let minimumPeak: Float = 0.4
  /// How fast the tracked peak relaxes back towards `minimumPeak` (s).
  static let peakRelease: Double = 2.5
  /// A word lands in one fast attack; the release holds the gaps between
  /// syllables, so a normal cadence never drops the cat back to sleep.
  static let attack: Double = 0.03
  static let release: Double = 0.1
  /// The slow average a fresh onset has to beat to kick the yarn (s).
  static let averageTau: Double = 0.25
  static let onsetGain: Float = 1.6
  /// Above this normalised envelope the cat hears a voice.
  static let hearFloor: Float = 0.14
  /// Quiet seconds before the cat curls back down…
  static let sleepAfter: Double = 1.1
  /// …how fast it perks up, and how slowly it dozes off (s).
  static let wakeTau: Double = 0.12
  static let dozeTau: Double = 0.4
  /// The tail, the paw and the hop follow this slow energy (s).
  static let energyTau: Double = 0.3

  // MARK: Yarn tuning

  /// Dots per second squared, and how much of a bounce the floor gives back.
  static let gravity: Double = 42
  static let restitution: Double = 0.45
  /// A syllable onset near the floor kicks the ball up this hard…
  static let bounceImpulse: Double = 8
  static let onsetImpulse: Double = 13
  /// …and while a voice continues the ball is lifted just enough to float.
  static let lift: Double = 22
  static let maxSpeed: Double = 26
  /// How hard a kick bats the ball along a wide pill, and how it rolls back
  /// toward the cat once the voice fades (dots/s, dots/s²).
  static let batImpulse: Double = 16
  static let rollBack: Double = 6
  static let impulseCooldown: Double = 0.1
  static let quietDamping: Double = 3.5
  static let yarnRadius: Double = 2.2

  // MARK: Phosphor tuning

  /// The hot core of a yarn dot fades in this long (s)…
  static let coreDecay: Double = 0.07
  /// …its ember thread glows on longer, at a share of the ball…
  static let tailDecay: Double = 0.3
  static let tailShare: Float = 0.6
  /// …and a thread below this floor goes dark rather than lingering as dust.
  static let tailFloor: Float = 0.05
  /// Every dot keeps cooling at this pace (s), so a trail fades to deep ember.
  static let heatDecay: Double = 0.17

  // MARK: Look

  /// Unlit dots: the oscilloscope's warm ember charcoal, so the cat sits in a
  /// dim dot-matrix field instead of floating in black.
  static let backdrop: Float = 0.085
  /// The Reduce Motion pose: an awake cat with its yarn on the mat.
  static let stillWakefulness: Float = 1
  static let stillEnergy: Float = 0.5

  // MARK: State

  public private(set) var state = HUDYarnCatState()
  /// The auto-level's tracked peak, in responsive units.
  public private(set) var peak: Float = 0.5
  private var envelope: Float = 0
  private var average: Float = 0
  private var cooldown: Double = 0
  private var kicks = 0
  private var buffers = HUDDotBuffers()

  public init() {}

  // MARK: Simulation

  /// Advances by `dt` seconds with a raw `InputLevel.normalized` reading and
  /// renders the frame, fading the yarn's afterglow by the same `dt`.
  public mutating func frame(dt: Double, level: Float, grid: HUDDotGrid) -> HUDDotFrame {
    let step = HUDOscilloscope.clamped(dt)
    if buffers.adopt(grid) { state.yarn = HUDYarn(position: Self.restPosition(grid)) }
    advance(dt: step, level: level, grid: grid)
    return render(dt: step, grid: grid)
  }

  /// Reduce Motion: one cozy still frame — the awake cat, its yarn on the mat
  /// and the dim backdrop — with no simulation, no afterglow and no time.
  public static func stillFrame(grid: HUDDotGrid) -> HUDDotFrame {
    var cat = HUDYarnCat()
    cat.buffers.adopt(grid)
    cat.state.mood = .settling
    cat.state.wakefulness = stillWakefulness
    cat.state.energy = stillEnergy
    cat.state.yarn = HUDYarn(position: restPosition(grid))
    return cat.render(dt: 0, grid: grid)
  }

  private mutating func advance(dt: Double, level: Float, grid: HUDDotGrid) {
    state.elapsed += dt
    let responsive = HUDLevelCurve.responsive(level)

    // Auto-level: track the speaker's recent peak, never below the minimum, so
    // a quiet talker is lifted into the same range as a loud one.
    let peakFade = Float(exp(-dt / Self.peakRelease))
    peak = max(responsive, Self.minimumPeak + (peak - Self.minimumPeak) * peakFade)
    let normalized = min(max((responsive - Self.noiseFloor) / (peak - Self.noiseFloor), 0), 1)

    // Fast attack, a short hold on release: words land at once, gaps don't
    // drop the scene.
    let rise = Float(1 - exp(-dt / Self.attack))
    let fall = Float(1 - exp(-dt / Self.release))
    envelope += (normalized - envelope) * (normalized > envelope ? rise : fall)
    average += (envelope - average) * Float(1 - exp(-dt / Self.averageTau))
    let onset = max(0, envelope - average) * Self.onsetGain
    state.energy += (envelope - state.energy) * Float(1 - exp(-dt / Self.energyTau))

    let speaking = envelope > Self.hearFloor
    state.quietTime = speaking ? 0 : state.quietTime + dt
    state.mood = speaking ? .playing
      : (state.quietTime < Self.sleepAfter ? .settling : .snoozing)

    // Ease toward the mood, quickly awake and slowly asleep, so a snore
    // becomes a perk-up and a pause becomes a doze rather than a cut.
    let target: Float = speaking ? 1 : (state.quietTime < Self.sleepAfter ? 0.55 : 0)
    let tau = target > state.wakefulness ? Self.wakeTau : Self.dozeTau
    state.wakefulness += (target - state.wakefulness) * Float(1 - exp(-dt / tau))

    stepYarn(dt: dt, grid: grid, onset: onset)
  }

  /// Gravity, the pill's floor and walls, and the cat's paws: sub-stepped so a
  /// fast ball can never tunnel out of its box between two frames.
  private mutating func stepYarn(dt: Double, grid: HUDDotGrid, onset: Float) {
    let box = Self.yarnBox(grid)
    var yarn = state.yarn
    cooldown = max(0, cooldown - dt)
    let lift = Double(state.energy)

    // A syllable onset near the floor kicks the ball up and to one side; the
    // same onset while it is already flying is left alone, so the bounce keeps
    // its own rhythm instead of being pinned.
    if onset > 0.08, cooldown == 0, yarn.position.y > box.maxY - 1.2 {
      let strength = Double(min(onset, 1))
      kicks += 1
      yarn.velocity.y = min(yarn.velocity.y, 0) - (Self.bounceImpulse + Self.onsetImpulse * strength)
      if grid.isWide {
        // Batted away from the cat across the whole pen; once it is far out,
        // every few kicks send it bouncing back toward the paws.
        let reach = (yarn.position.x - box.minX) / max(box.maxX - box.minX, 1)
        let away = reach < 0.7 && !kicks.isMultiple(of: 4)
        yarn.velocity.x = (away ? 1 : -1) * (Self.batImpulse * (0.5 + 0.5 * strength))
      } else {
        yarn.velocity.x += (kicks.isMultiple(of: 2) ? 1 : -1) * (1.5 + 3.5 * strength)
      }
      cooldown = Self.impulseCooldown
    }

    let gravity = Self.gravity * (0.75 + 0.5 * lift)
    let quiet = state.quietTime > 0.35
    let steps = max(1, Int((dt / 0.02).rounded(.up)))
    let h = dt / Double(steps)

    for _ in 0..<steps {
      if state.mood == .playing {
        // Speech lifts the ball: a light float rather than a dead weight.
        yarn.velocity.y -= Self.lift * lift * h
      } else if quiet {
        // Silence: roll gently to rest instead of dying mid-air.
        yarn.velocity = yarn.velocity * exp(-Self.quietDamping * h)
      }
      if state.mood != .playing, grid.isWide {
        // Speech fading: the ball rolls back down the pen to the cat's paws.
        yarn.velocity.x -= Self.rollBack * h
      }
      yarn.velocity.y += gravity * h
      let speed = yarn.speed
      if speed > Self.maxSpeed { yarn.velocity = yarn.velocity * (Self.maxSpeed / speed) }
      yarn.position = yarn.position + yarn.velocity * h

      if yarn.position.x < box.minX {
        yarn.position.x = box.minX
        yarn.velocity.x = abs(yarn.velocity.x) * Self.restitution
      } else if yarn.position.x > box.maxX {
        yarn.position.x = box.maxX
        yarn.velocity.x = -abs(yarn.velocity.x) * Self.restitution
      }
      if yarn.position.y < box.minY {
        yarn.position.y = box.minY
        yarn.velocity.y = abs(yarn.velocity.y) * Self.restitution
      } else if yarn.position.y > box.maxY {
        yarn.position.y = box.maxY
        yarn.velocity.y = -abs(yarn.velocity.y) * Self.restitution
      }
      yarn.spin += yarn.speed * h
    }
    state.yarn = yarn
  }

  // MARK: Rendering

  private mutating func render(dt: Double, grid: HUDDotGrid) -> HUDDotFrame {
    var frame = HUDDotFrame(grid: grid)
    // The dim dot-matrix backdrop: the same warm ember charcoal the
    // oscilloscope rests on (a neutral charcoal in Monochrome, which maps the
    // ember tint through its own ramp).
    for index in grid.indices { frame.set(HUDDot(Self.backdrop, tint: .ember), at: index) }
    for stroke in figureStrokes(grid: grid) {
      frame.blend(stroke.intensity, tint: stroke.tint, at: stroke.point)
    }
    drawYarn(dt: dt, grid: grid, into: &frame)

    // The stadium mask: nothing leaves the capsule's rounded ends, and every
    // dot dims with the capsule's own curve.
    for index in grid.indices {
      let dot = frame[index]
      guard dot.intensity > 0 else { continue }
      frame.set(HUDDot(dot.intensity * buffers.mask[index], tint: dot.tint, heat: dot.heat),
                at: index)
    }
    return frame
  }

  /// Every soft dot the cat, its tail, the sleeping z and the paw would blend
  /// this frame, before the stadium mask: the tests check these coordinates
  /// against the grid and the mask directly.
  func figureStrokes(grid: HUDDotGrid) -> [HUDYarnCatStroke] {
    var strokes: [HUDYarnCatStroke] = []
    strokes.reserveCapacity(160)
    drawCat(grid: grid, into: &strokes)
    drawTail(grid: grid, into: &strokes)
    if state.wakefulness < 0.5 { drawSleepZ(grid: grid, into: &strokes) }
    if state.wakefulness > 0.4 { drawPaw(grid: grid, into: &strokes) }
    return strokes
  }

  /// The sprite, cross-faded from the curled pose to the awake one by
  /// `wakefulness`, sitting on the floor and breathing.
  private func drawCat(grid: HUDDotGrid, into strokes: inout [HUDYarnCatStroke]) {
    let sprites = Self.sprites(for: grid)
    let origin = Self.catOrigin(grid)
    let wake = Double(min(max(state.wakefulness, 0), 1))
    let breath = sin(state.elapsed * 2 * .pi / 2.6)
    // Breathing lifts the cat off its floor row and never sinks it through:
    // on a 9-row wide pill the sprite's bottom row is the field's last row.
    let lift = (1 + breath) / 2 * (0.3 * (1 - wake) + 0.06)
    let top = HUDVector(x: origin.x, y: origin.y - lift)
    for row in 0..<sprites.awake.height {
      for column in 0..<sprites.awake.width {
        let sleeping = sprites.sleeping.cell(row: row, column: column)
        let awake = sprites.awake.cell(row: row, column: column)
        let intensity = sleeping.intensity + (awake.intensity - sleeping.intensity) * Float(wake)
        guard intensity > 0.02 else { continue }
        // Whichever pose contributes the light decides its tint, so a dozing
        // cat's closed eyes never inherit the awake pose's amber.
        let awakeShare = awake.intensity * Float(wake)
        let sleepingShare = sleeping.intensity * Float(1 - wake)
        let tint = awakeShare >= sleepingShare ? awake.tint : sleeping.tint
        strokes.append(HUDYarnCatStroke(intensity, tint: tint,
                    at: HUDVector(x: top.x + Double(column), y: top.y + Double(row))))
      }
    }
  }

  /// The tail, drawn beside the body and swishing with the cat's energy.
  private func drawTail(grid: HUDDotGrid, into strokes: inout [HUDYarnCatStroke]) {
    let sprites = Self.sprites(for: grid)
    let origin = Self.catOrigin(grid)
    let wake = Double(state.wakefulness)
    let energy = Double(state.energy)
    let swish = sin(state.elapsed * 2.3) * (0.3 + 1.1 * max(wake, energy))
    let points: [HUDVector]
    if grid.isWide {
      // Behind the rump (the leading end): curling up when awake, laid flat
      // along the floor when the cat is lying down.
      let up: [HUDVector] = [
        HUDVector(x: origin.x + 1, y: origin.y + 4),
        HUDVector(x: origin.x + 0.2, y: origin.y + 3),
        HUDVector(x: origin.x + 0.1 + swish * 0.25, y: origin.y + 2),
        HUDVector(x: origin.x + 0.6 + swish * 0.5, y: origin.y + 1),
      ]
      // Lying down, it trails back from the rump and curls its tip up, inside
      // the field's last full rows rather than off the bottom edge.
      let down: [HUDVector] = [
        HUDVector(x: origin.x + 2, y: origin.y + 5),
        HUDVector(x: origin.x + 1, y: origin.y + 5.6),
        HUDVector(x: origin.x + 0.2, y: origin.y + 6),
        HUDVector(x: origin.x - 0.5 + swish * 0.2, y: origin.y + 5.4),
      ]
      // Snapped to whole dots: a tail split across two dots reads as dust.
      points = zip(up, down).map { pair in
        let point = pair.1 + (pair.0 - pair.1) * wake
        return HUDVector(x: point.x.rounded(), y: point.y.rounded())
      }
    } else {
      // Up the last column beside the haunch: the 9-column pill has one
      // column free to the cat's side, and the tail flicks within it.
      let base = HUDVector(x: origin.x + Double(sprites.awake.width),
                           y: origin.y + Double(sprites.awake.height) - 2)
      points = [
        HUDVector(x: base.x, y: base.y),
        HUDVector(x: base.x, y: base.y - 1),
        HUDVector(x: base.x, y: (base.y - 2 + swish * 0.4).rounded()),
      ]
    }
    for (index, point) in points.enumerated() {
      // Full strength: a blend across two dots halves each one, and a dim tail
      // reads as dust beside a crisp cat.
      strokes.append(HUDYarnCatStroke(index == 0 ? 1 : 0.92 - 0.06 * Float(index), tint: .fur, at: point))
    }
  }

  /// A drifting `z` while the cat is down: up and to the right, fading.
  private func drawSleepZ(grid: HUDDotGrid, into strokes: inout [HUDYarnCatStroke]) {
    let fade = Float(min(max(1 - Double(state.wakefulness) * 2, 0), 1))
    guard fade > 0.02 else { return }
    let cycle = state.elapsed.truncatingRemainder(dividingBy: 2.8) / 2.8
    let sprites = Self.sprites(for: grid)
    let origin = Self.catOrigin(grid)
    let start: HUDVector
    if grid.isWide {
      // Above the resting ball, clear of the ears: the 9-row field leaves two
      // rows beside a 7-dot cat, so the z drifts up in the empty corner.
      start = HUDVector(x: origin.x + Double(sprites.awake.width) - 1 + cycle * 1.5,
                        y: 1.2 - cycle)
    } else {
      // Beside the ball rather than behind it: the 9-column pill has no room
      // above the cat, and the yarn rests just over its head.
      start = HUDVector(x: Double(grid.columns - 3),
                        y: origin.y - 2 - cycle * 2)
    }
    let strength = Float(1 - cycle) * fade
    for row in 0..<Self.sleepZ.height {
      for column in 0..<Self.sleepZ.width {
        let cell = Self.sleepZ.cell(row: row, column: column)
        guard cell.intensity > 0 else { continue }
        strokes.append(HUDYarnCatStroke(cell.intensity * strength, tint: .fur,
                    at: HUDVector(x: start.x + Double(column), y: start.y + Double(row))))
      }
    }
  }

  /// A paw batting at the yarn: out to the side on a wide pill, up above the
  /// head on an upright one.
  private func drawPaw(grid: HUDDotGrid, into strokes: inout [HUDYarnCatStroke]) {
    guard state.energy > 0.2 else { return }
    let sprites = Self.sprites(for: grid)
    let origin = Self.catOrigin(grid)
    let swing = sin(state.elapsed * 9)
    let point: HUDVector
    if grid.isWide {
      // A front paw reaching forward from the chest toward the ball.
      point = HUDVector(x: origin.x + Double(sprites.awake.width) - 4 + swing * 0.8,
                        y: origin.y + 5 - swing * 0.9)
    } else {
      point = HUDVector(x: Double(grid.columns) / 2 + swing * 0.7,
                        y: origin.y - 0.8 - swing * 0.5)
    }
    strokes.append(HUDYarnCatStroke(0.95, tint: .fur, at: point))
  }

  /// The yarn: a blazing ball with a trailing thread, both phosphorescent.
  private mutating func drawYarn(dt: Double, grid: HUDDotGrid, into frame: inout HUDDotFrame) {
    buffers.clearLive()
    let yarn = state.yarn
    let radius = Self.yarnRadius
    let blaze = Float(0.65 + 0.35 * min(max(state.wakefulness, 0), 1))
    let low = (row: max(0, Int((yarn.position.y - radius).rounded(.down))),
               end: min(grid.rows - 1, Int((yarn.position.y + radius).rounded(.up))),
               column: max(0, Int((yarn.position.x - radius).rounded(.down))),
               endColumn: min(grid.columns - 1, Int((yarn.position.x + radius).rounded(.up))))
    if low.row <= low.end, low.column <= low.endColumn {
      for row in low.row...low.end {
        for column in low.column...low.endColumn {
          let dx = Double(column) - yarn.position.x
          let dy = Double(row) - yarn.position.y
          let distance = (dx * dx + dy * dy).squareRoot()
          guard distance < radius else { continue }
          let core = Float(1 - distance / radius)
          let index = grid.index(row: row, column: column)
          buffers.setLive(max(buffers.light[index], (0.5 + 0.5 * core) * blaze),
                          heat: max(buffers.heat[index], 0.5 + 0.5 * core), at: index)
        }
      }
    }
    let speed = yarn.speed
    if speed > 2.5 {
      for step in 0..<Self.trailSteps {
        // A glowing ember thread, not dust: bright enough to climb the ramp to
        // amber, and hot so it carries a little halo of its own.
        let strength = (0.5 + 0.3 * Float(min(speed / 10, 1))) * (1 - 0.2 * Float(step))
        buffers.addLive(strength * blaze, heat: 0.72 - 0.1 * Float(step),
                        at: trailPoint(step, grid: grid))
      }
    }
    buffers.fade(dt: dt)
    for index in grid.indices {
      let glow = buffers.light[index]
      guard glow > 0.02 else { continue }
      let previous = frame[index]
      frame.set(HUDDot(previous.intensity + glow,
                       tint: glow >= previous.intensity ? .ember : previous.tint,
                       heat: max(previous.heat, buffers.glowHeat[index])), at: index)
    }
  }

  static let trailSteps = 4

  /// One dot of the yarn's trailing thread, behind the ball and clamped into
  /// the box the ball plays in, so a thread that has just bounced off a wall
  /// never reaches past it into the capsule's caps or off the grid.
  func trailPoint(_ step: Int, grid: HUDDotGrid) -> HUDVector {
    let yarn = state.yarn
    let speed = yarn.speed
    guard speed > 0 else { return yarn.position }
    let behind = yarn.position - (yarn.velocity / speed) * (Self.yarnRadius * 1.3 + Double(step) * 1.1)
    let box = Self.yarnBox(grid)
    return HUDVector(x: min(max(behind.x, box.minX), box.maxX),
                     y: min(max(behind.y, box.minY), box.maxY))
  }

  // MARK: Geometry

  /// The two poses of the cat, each drawn for its own pill: a 16 × 8 profile
  /// on a 9-row wide pill, and 7 wide by 10 tall on a 9-column upright one,
  /// leaving the last column for its tail.
  static func sprites(for grid: HUDDotGrid) -> (awake: HUDSprite, sleeping: HUDSprite) {
    grid.isWide ? (wideAwakeCat, wideSleepingCat) : (tallAwakeCat, tallSleepingCat)
  }

  /// The sprite's top-left dot: clear of the leading curve on a wide pill, and
  /// just above the bottom cap's fade on an upright one, so the paws never sit
  /// in a dot the mask has already dimmed.
  static func catOrigin(_ grid: HUDDotGrid) -> HUDVector {
    let sprite = sprites(for: grid).awake
    if grid.isWide {
      return HUDVector(x: 3, y: Double(grid.rows - sprite.height))
    }
    return HUDVector(x: 1, y: Double(grid.rows - 4 - sprite.height))
  }

  /// The box the ball's centre plays in: beside the cat on a wide pill, and
  /// above its head on an upright one, whose 30 pt width has no room beside
  /// the cat.
  static func yarnBox(_ grid: HUDDotGrid) -> (minX: Double, maxX: Double,
                                              minY: Double, maxY: Double) {
    let radius = yarnRadius
    let sprite = sprites(for: grid).awake
    let origin = catOrigin(grid)
    if grid.isWide {
      return (origin.x + Double(sprite.width) + 0.6 + radius,
              Double(grid.columns - 4) - radius,
              radius + 0.2,
              Double(grid.rows - 1) - radius)
    }
    return (radius + 1, Double(grid.columns - 2) - radius,
            radius + 1.5, origin.y - radius)
  }

  static func restPosition(_ grid: HUDDotGrid) -> HUDVector {
    let box = yarnBox(grid)
    return HUDVector(x: grid.isWide ? box.minX : (box.minX + box.maxX) / 2, y: box.maxY)
  }

  // MARK: Sprites

  /// A side-profile cat facing the yarn: pointed ears, a dark eye, a warm
  /// nose, a body on four legs. 16 × 8 dots on the 9-row wide pill; the tail
  /// is drawn behind it so it can curl up and swish.
  static let wideAwakeCat = HUDSprite(rows: [
    "..........#..#..",
    "..........####..",
    "..........##e##.",
    "..........#####w",
    "..#########.....",
    ".###########....",
    "..##.....##.....",
    "..##.....##.....",
  ])

  /// The same cat lying down: head low on its paws, ears relaxed, eye shut.
  static let wideSleepingCat = HUDSprite(rows: [
    "................",
    "................",
    "................",
    "...........#..#.",
    "...........####.",
    "...#########-##w",
    "..#############.",
    ".##############.",
  ])

  /// The upright pill's cat: 7 × 10 dots, front-facing, two-dot-tall dark
  /// eyes framed by fur so they read at 3 pt, and a warm nose beneath.
  static let tallAwakeCat = HUDSprite(rows: [
    "#.....#",
    "##...##",
    "#######",
    "#e###e#",
    "#e###e#",
    "###w###",
    ".#####.",
    "#######",
    "#######",
    "##...##",
  ])

  static let tallSleepingCat = HUDSprite(rows: [
    ".......",
    ".......",
    ".......",
    "#.....#",
    "##...##",
    "#######",
    "#-###-#",
    "###w###",
    "#######",
    "#######",
  ])

  static let sleepZ = HUDSprite(rows: [
    "###",
    ".#.",
    "###",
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
  public private(set) var sineWave: HUDSineWave
  private lazy var landscape = HUDLandscape(grid: grid)

  public init(style: HUDStyle = .bars, position: HUDPosition = .bottom) {
    self.style = style
    self.position = position
    self.yarnCat = HUDYarnCat()
    self.oscilloscope = HUDOscilloscope()
    self.sineWave = HUDSineWave()
  }

  public var grid: HUDDotGrid { HUDDotMatrix.grid(for: style, position: position) }
  public var yarnCatState: HUDYarnCatState { yarnCat.state }

  /// Switching style or edge while the pill is on screen starts a fresh scene.
  public mutating func configure(style: HUDStyle, position: HUDPosition) {
    guard style != self.style || position != self.position else { return }
    self = HUDDotMatrixScene(style: style, position: position)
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
    case .sineWave:
      // One calm travelling strand, its amplitude following the voice.
      guard !reduceMotion else { return HUDSineWave.stillFrame(grid: grid) }
      return sineWave.frame(dt: step, level: level, grid: grid)
    case .hearth, .hearthBlueCore, .hearthBlue, .snowGlobe, .aurora,
         .newYear, .valentine, .stPatrick, .easter, .halloween, .dayOfTheDead, .lunarNewYear, .lunarDragon, .midAutumn:
      if reduceMotion { return HUDLandscape.stillFrame(style: style, grid: grid) }
      return landscape.frame(style: style, dt: step, level: level)
    case .yarnCat:
      // One cozy still pose under Reduce Motion: no time, no afterglow.
      guard !reduceMotion else { return HUDYarnCat.stillFrame(grid: grid) }
      return yarnCat.frame(dt: step, level: level, grid: grid)
    }
  }
}
