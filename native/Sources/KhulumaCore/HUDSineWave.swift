import Foundation

// The fourth recording style: one strand travelling as a sine wave, its
// amplitude following the voice. Foundation only, like the rest of the
// dot-matrix layer, so every frame is deterministic and unit-testable.
//
// The same maths draws the wide 9 x 40 field and the upright 40 x 9 one: a
// dot is addressed as (`along` the pill, `across` its thickness), and the
// transposition into rows and columns happens in one place.

/// The sine wave style's geometry and simulation.
///
/// A quiet room leaves a low, slowly travelling strand; speech lifts its
/// amplitude, and a breathing gain keeps it alive between syllables. The pace
/// quickens with the loudness so a shout visibly races while a murmur drifts.
/// Everything is advanced by `dt`, so the strand looks the same at any frame
/// rate, and every frame is a pure function of the accumulated time and level.
public struct HUDSineWave: Equatable, Sendable {
  // MARK: Geometry

  /// The two fields the style draws in, shared with the oscilloscope: 9 rows at
  /// a 3 pt pitch make 27 pt of the 30 pt capsule, 40 dots make 120 pt of its
  /// length.
  public static let wideGrid = HUDDotGrid(rows: 9, columns: 40)
  public static let tallGrid = HUDDotGrid(rows: 40, columns: 9)

  // MARK: Look

  /// The resting strand's amplitude, in dots, before the voice lifts it.
  static let ambientAmplitude: Double = 0.5
  /// How much further a full-scale voice swings the strand, in dots: 0.5 + 2.8
  /// reaches the field's own rows without crossing them.
  static let voiceTravel: Double = 2.8
  /// Dots per radian along the pill: 40 dots carry just over two and a half
  /// waves, so the strand reads as a wave rather than a wobble.
  static let spatialFrequency: Double = 0.42
  /// The strand's speed at silence and the extra dots/s a full voice adds.
  static let restingPace: Double = 3.2
  static let paceGain: Double = 2.0
  /// A slow breath in the amplitude, so a held vowel never looks frozen.
  static let breathRate: Double = 3.1
  static let breathDepth: Double = 0.22
  /// How far a dot reaches for the strand, in dots.
  static let falloff: Double = 1.35
  /// Unlit dots: the same warm ember charcoal the other styles rest on.
  static let backdrop: Float = 0.10
  /// The coolest and hottest a strand dot burns, and how much of its colour the
  /// voice's amplitude adds.
  static let heatFloor: Double = 0.18
  static let heatFromVoice: Double = 0.54
  static let heatBase: Double = 0.28
  /// The Reduce Motion pose: one calm, clearly visible wave at rest.
  static let stillAmplitude: Double = 0.65
  static let stillPhase: Double = 1.4

  // MARK: State

  /// Seconds of live frames drawn so far: drives the breath.
  public private(set) var elapsed: Double = 0
  /// The strand's travel phase, integrated per step so a change of voice level
  /// changes the pace without ever jumping or running backwards.
  public private(set) var phase: Double = 0
  /// The smoothed responsive level, 0…1.
  public private(set) var level: Float = 0
  private var smoother = HUDLevelSmoother(attack: 0.06, release: 0.22)

  public init() {}

  /// Advances by `dt` seconds with a raw `InputLevel.normalized` reading and
  /// renders the field.
  public mutating func frame(dt: Double, level raw: Float, grid: HUDDotGrid) -> HUDDotFrame {
    let dt = Self.clamped(dt)
    elapsed += dt
    level = smoother.update(raw, dt: dt)
    let amplitude = Double(HUDLevelCurve.responsive(level))
    phase += dt * (Self.restingPace + amplitude * Self.paceGain)
    return Self.render(at: elapsed, phase: phase, amplitude: amplitude, breathing: true,
                       grid: grid)
  }

  /// A frame step a simulation can take: finite, never backwards, and at most
  /// a quarter second, so a stalled or bogus clock can't freeze or hang it.
  static func clamped(_ dt: Double) -> Double {
    dt.isFinite ? min(max(dt, 0), 0.25) : 0
  }

  /// Reduce Motion: one still pose — no travel, no breath, no time.
  public static func stillFrame(grid: HUDDotGrid) -> HUDDotFrame {
    render(at: stillPhase, phase: stillPhase, amplitude: stillAmplitude, breathing: false, grid: grid)
  }

  // MARK: Rendering

  /// The strand at `time` seconds for a responsive `amplitude` (0…1). Pure: the
  /// same arguments always draw the same dots.
  static func render(at time: Double, phase: Double, amplitude: Double, breathing: Bool,
                     grid: HUDDotGrid) -> HUDDotFrame {
    let amp = min(max(amplitude.isFinite ? amplitude : 0, 0), 1)
    let time = time.isFinite ? time : 0
    let breath = breathing ? 0.78 + 0.22 * sin(time * breathRate) : 1
    let live = amp * breath
    let phase = phase.isFinite ? phase : 0
    let travel = ambientAmplitude + voiceTravel * live
    let mask = HUDDotMatrix.capsuleMask(grid)
    let length = grid.length
    let centre = Double(grid.thickness - 1) / 2

    var frame = HUDDotFrame(grid: grid)
    for index in grid.indices {
      let along = grid.isWide ? grid.column(of: index) : grid.row(of: index)
      let across = grid.isWide ? grid.row(of: index) : grid.column(of: index)
      let covers = mask[index]
      guard covers > 0.01 else {
        frame.set(HUDDot(), at: index)
        continue
      }
      // The strand dies away towards the capsule's caps, so it never runs into
      // the rounded ends.
      let envelope = sin((Double(along) + 0.5) / Double(length) * .pi)
      let wave = centre
        + sin(Double(along) * spatialFrequency - phase) * travel * envelope
      let distance = abs(Double(across) - wave)
      if distance < falloff {
        let share = 1 - distance / falloff
        let heat = heatFloor + (heatBase + heatFromVoice * live) * share
        frame.set(HUDDot((0.35 + 0.65 * Float(share)) * covers, tint: .ember,
                         heat: Float(min(max(heat, 0), 1))), at: index)
      } else {
        frame.set(HUDDot(backdrop * covers, tint: .ember), at: index)
      }
    }
    return frame
  }
}
