import Foundation

/// The `bars` style's geometry, in points: nine bars that fill the pill on both
/// the horizontal and the upright edge without touching the capsule.
///
/// Everything here is pure value code, so the tests can check the fit: a bar
/// grows from `restLength` (calm and low in silence) to `maxLength`, the column
/// of bars keeps `axisInset` clear of each rounded end, and `capsuleThickness`
/// leaves `crossClearance` either side across the bar axis.
public enum HUDBarLayout {
  /// Nine bars, as the indicator has always drawn.
  public static let count = 9
  /// Across the bar.
  public static let thickness: Double = 3
  /// Between bars.
  public static let gap: Double = 2.5
  /// A silent bar's length: low and calm, still visible.
  public static let restLength: Double = 4
  /// A full-scale bar: 19 pt of the 30 pt capsule, so it fills the pill without
  /// reaching its edge.
  public static let maxLength: Double = 19
  /// Padding between the bar column and the capsule's rounded ends.
  public static let axisInset: Double = 12
  /// The pill's thickness across the bar axis: the 30 pt capsule.
  public static let capsuleThickness: Double = 30
  /// The widest an upright timer may draw before it shrinks, so a long one
  /// (10:00, 100:00) stays clear of the capsule's curve.
  public static let uprightTimerMaxWidth: Double = 22

  /// Clear between a full bar's tip and the capsule's edge.
  public static var crossClearance: Double { (capsuleThickness - maxLength) / 2 }
  /// The nine bars and the gaps between them, without the padding either side.
  public static var columnLength: Double {
    Double(count) * thickness + Double(count - 1) * gap
  }
  /// The length of the bars' own capsule. A timer makes the real one longer,
  /// which only adds clearance at the far end, so this is the tight case.
  public static var capsuleLength: Double { axisInset * 2 + columnLength }
  /// How far a full level stretches a bar past `restLength`.
  public static var travel: Double { maxLength - restLength }

  /// One bar's length in points for a 0…1 fill.
  public static func length(fill: Double) -> Double {
    guard fill.isFinite else { return restLength }
    return restLength + min(max(fill, 0), 1) * travel
  }

  /// A bar's near edge inside the column of bars, measured from the column's
  /// near end: the canvas the bars are drawn in is exactly one column wide, and
  /// the pill's `axisInset` padding places the column inside the capsule.
  public static func origin(_ index: Int) -> Double {
    Double(max(index, 0)) * (thickness + gap)
  }

  /// The same edge measured from the capsule's near end, which is where
  /// `clearance` measures from.
  public static func alongAxis(_ index: Int) -> Double {
    axisInset + origin(index)
  }

  /// How far inside the capsule's edge a point sits, in points: positive
  /// inside, negative outside. `along` runs from the capsule's near end (so a
  /// bar's edge is `alongAxis(index)`, not `origin(index)`) and `across` from
  /// its centre line.
  public static func clearance(along: Double, across: Double) -> Double {
    clearance(along: along, across: across, capsuleLength: capsuleLength)
  }

  /// The same, against a capsule of an explicit length: a pill with a timer
  /// beside or beneath the bars is longer than `capsuleLength`.
  public static func clearance(along: Double, across: Double,
                               capsuleLength length: Double) -> Double {
    let radius = capsuleThickness / 2
    let dx = max(max(radius - along, 0), along - (length - radius))
    return radius - (dx * dx + across * across).squareRoot()
  }
}

/// The `bars` style's simulation in pure values: nine fills from the live meter.
///
/// Raw `InputLevel.normalized` readings sit around 0.15–0.35 in conversation,
/// where a linear height barely moves. Like the oscilloscope, it lifts the
/// voice with `HUDLevelCurve`, tracks the speaker's recent peak (never below
/// `minimumPeak`, so neither a quiet room nor ordinary talk pegs the bars at
/// full height), smooths fast up and quickly down, and keeps the last nine samples so the bars sweep along the
/// pill instead of all pumping together. Silence settles exactly onto the rest
/// length.
public struct HUDBars: Equatable, Sendable {
  /// Nine bars, one metered sample each: the column is the last 0.3 s.
  public static let count = HUDBarLayout.count

  /// Responsive level treated as room tone.
  static let noiseFloor: Double = 0.06
  /// The auto-level never amplifies beyond this peak, which sits above a
  /// conversational syllable, so normal speech sweeps the bars and only a
  /// raised voice pushes the tracked peak (and the tallest bars) higher…
  static let minimumPeak: Double = 0.65
  /// …and relaxes back towards it this fast (s).
  static let peakRelease: Double = 2.5
  /// A metering poll with no audio since the last one reads exactly 0: hold the
  /// last reading this long, so tap-buffer timing never flickers the bars.
  static let pollHold: Double = 0.12
  /// A fast rise and a fall quick enough that the dips between syllables show
  /// instead of being smoothed over (s).
  static let attack: Double = 0.045
  static let release: Double = 0.04
  /// Conversation sweeps roughly half to nine tenths; a raised voice tops out.
  static let gain: Double = 1.2
  /// One bar sample per frame of the canvas's 30 fps.
  static let sampleRate: Double = 30
  /// The most one step may carry, so a stalled or bogus clock can't jump it.
  static let maxStep: Double = 0.25

  /// The bar fills, oldest first, 0…1.
  public private(set) var fills: [Double]
  /// The auto-level's tracked peak, in responsive units.
  public private(set) var peak: Double = HUDBars.minimumPeak
  private var smoothed: Double = 0
  private var held: Double = 0
  private var heldFor: Double = .infinity
  private var pending: Double = 0

  public init() {
    fills = [Double](repeating: 0, count: Self.count)
  }

  /// A still pose: the fills a snapshot or a Reduce Motion frame shows, never
  /// advanced.
  public init(fills: [Double]) {
    self.init()
    seed(fills)
  }

  /// Sets the nine fills outright, padding short lists with rest.
  public mutating func seed(_ values: [Double]) {
    fills = (0..<Self.count).map { index in
      let value = index < values.count ? values[index] : 0
      return value.isFinite ? min(max(value, 0), 1) : 0
    }
  }

  /// Advances by `dt` seconds with one raw `InputLevel.normalized` reading and
  /// returns the nine bar fills.
  @discardableResult
  public mutating func frame(dt: Double, level: Float) -> [Double] {
    let step = dt.isFinite ? min(max(dt, 0), Self.maxStep) : 0
    guard step > 0 else { return fills }
    var responsive = Double(HUDLevelCurve.responsive(level))
    if level > 0 {
      held = responsive
      heldFor = 0
    } else {
      heldFor += step
      if heldFor < Self.pollHold { responsive = held }
    }

    // Auto-level: track the speaker's recent peak, never below the minimum.
    let fade = exp(-step / Self.peakRelease)
    peak = max(responsive, Self.minimumPeak + (peak - Self.minimumPeak) * fade)
    let span = max(peak - Self.noiseFloor, 0.01)
    let normalized = min(max((responsive - Self.noiseFloor) / span, 0), 1)
    let target = min(normalized * Self.gain, 1)

    // A fast attack and a short release, so a word lands at once and the bars
    // glide back instead of collapsing.
    let tau = target > smoothed ? Self.attack : Self.release
    smoothed += (target - smoothed) * (1 - exp(-step / tau))

    // One sample per canvas frame: the column scrolls as the voice moves. A
    // long step (a stalled frame) scrolls by the samples it really covered.
    pending += step
    let interval = 1 / Self.sampleRate
    var samples = 0
    while pending >= interval {
      pending -= interval
      samples += 1
    }
    let shifted = min(samples, Self.count)
    if shifted > 0 {
      fills.removeFirst(shifted)
      fills.append(contentsOf: repeatElement(smoothed, count: shifted))
    }
    return fills
  }
}
