import Foundation

// What a dot's colour is, in pure values: the dot-matrix palettes live here,
// Foundation only, so Ember and Monochrome are comparable in tests and the
// SwiftUI painter only turns these numbers into `Color`s.
//
// The Ember stop components are `Palette.dark`'s own sRGB values carried over
// from the app's theme (hex 0xD93A26, 0xEA5F2A, 0xF28C38, 0xF6B44B), so the
// ramp is identical to the one the painter used to hard-code.

/// One dot's fill as the canvas draws it: sRGB components (0...1), an opacity
/// and, on the hottest dots, a bloom of its own colour.
public struct HUDDotPaint: Equatable, Sendable {
  public var red: Double
  public var green: Double
  public var blue: Double
  public var opacity: Double
  public var glow: HUDDotGlow?

  public init(red: Double, green: Double, blue: Double, opacity: Double,
              glow: HUDDotGlow? = nil) {
    self.red = red
    self.green = green
    self.blue = blue
    self.opacity = opacity
    self.glow = glow
  }

  init(_ rgb: (Double, Double, Double), opacity: Double, glow: HUDDotGlow? = nil) {
    self.init(red: rgb.0, green: rgb.1, blue: rgb.2, opacity: opacity, glow: glow)
  }

  /// A neutral grey, the only colour the Monochrome palette ever draws.
  public var isNeutral: Bool { red == green && green == blue }

  /// Perceived brightness, for a neutral colour its own grey level.
  public var luminance: Double { 0.2126 * red + 0.7152 * green + 0.0722 * blue }
}

/// A dot's bloom: its own sRGB colour at a fraction of its opacity, spread
/// past the dot so a hot crest glows without smearing.
public struct HUDDotGlow: Equatable, Sendable {
  public var red: Double
  public var green: Double
  public var blue: Double
  public var opacity: Double

  public init(red: Double, green: Double, blue: Double, opacity: Double) {
    self.red = red
    self.green = green
    self.blue = blue
    self.opacity = opacity
  }

  public var isNeutral: Bool { red == green && green == blue }
}

/// One end of a bar's fill: the palette's ramp colour at that point.
public struct HUDBarColour: Equatable, Sendable {
  public var red: Double
  public var green: Double
  public var blue: Double
  public var opacity: Double

  public init(red: Double, green: Double, blue: Double, opacity: Double) {
    self.red = red
    self.green = green
    self.blue = blue
    self.opacity = opacity
  }

  init(_ rgb: (Double, Double, Double), opacity: Double) {
    self.init(red: rgb.0, green: rgb.1, blue: rgb.2, opacity: opacity)
  }

  /// A neutral grey, the only colour the Monochrome palette ever draws.
  public var isNeutral: Bool { red == green && green == blue }

  /// Perceived brightness, for a neutral colour its own grey level.
  public var luminance: Double { 0.2126 * red + 0.7152 * green + 0.0722 * blue }

  /// 1 for a pure amber or cream-gold, 0 for a neutral grey or white: how warm
  /// the colour reads, so a test can tell Ember's hot tips from Monochrome's.
  public var warmth: Double { max(red - blue, 0) }
}

/// A bar's fill as the canvas draws it: the ramp runs from `base` to `tip`
/// along the bar, so a tall bar climbs to a hot crest and a resting one glows
/// deep.
public struct HUDBarPaint: Equatable, Sendable {
  public var base: HUDBarColour
  public var tip: HUDBarColour

  public init(base: HUDBarColour, tip: HUDBarColour) {
    self.base = base
    self.tip = tip
  }
}

/// The dot-matrix palettes, as ramps. A dot's intensity decides how bright it
/// is drawn (its opacity); its heat decides how far up the ramp its colour
/// burns. The ember ramp runs from deep ember charcoal through red, flame and
/// orange to a cream-gold crest; the monochrome ramp runs the same distance
/// from a neutral charcoal through silvers to a pure white crest, so a
/// grayscale indicator keeps every bit of the fire's shape without its hue.
public enum HUDPaletteRamp {
  /// Above this temperature a dot blooms a soft halo into its neighbours.
  public static let glowThreshold = 0.5

  /// The dark-surface fire ramp, cool to hot.
  private static let emberRamp: [(stop: Double, rgb: (Double, Double, Double))] = [
    (0, (0.36, 0.11, 0.06)), (0.18, srgb(0xD93A26)), (0.38, srgb(0xEA5F2A)),
    (0.58, srgb(0xF28C38)), (0.78, srgb(0xF6B44B)), (1, (1, 0.94, 0.76)),
  ]

  /// The grayscale ramp: charcoal dim dots, silver strands, a white crest.
  private static let monochromeRamp: [(stop: Double, rgb: (Double, Double, Double))] = [
    (0, (0.40, 0.40, 0.40)), (0.25, (0.62, 0.62, 0.62)), (0.5, (0.80, 0.80, 0.80)),
    (0.75, (0.92, 0.92, 0.92)), (1, (1, 1, 1)),
  ]

  private static let blueRamp: [(stop: Double, rgb: (Double, Double, Double))] = [
    (0, srgb(0x102464)), (0.2, srgb(0x2150EA)), (0.4, srgb(0x218BFF)),
    (0.6, srgb(0x32C5FF)), (0.8, srgb(0x80EDFF)), (1, srgb(0xE2FCFF)),
  ]

  private static let auroraRamp: [(stop: Double, rgb: (Double, Double, Double))] = [
    (0, srgb(0x29234F)), (0.2, srgb(0x5A46B8)), (0.4, srgb(0x9377FB)),
    (0.6, srgb(0x41C1E4)), (0.8, srgb(0x4DF8BF)), (1, srgb(0xDDFFE0)),
  ]

  /// How bright and how hot one dot draws in a palette.
  public static func paint(_ dot: HUDDot, in palette: HUDPalette) -> HUDDotPaint {
    switch dot.tint {
    case .ember:
      return ember(dot, palette: palette)
    case .pink: return tinted(srgb(0xFF6BA7), dot, palette: palette, glow: 0.5 * Double(dot.heat))
    case .purple: return tinted(srgb(0xB480FF), dot, palette: palette, glow: 0.48 * Double(dot.heat))
    case .orange: return tinted(srgb(0xFF681D), dot, palette: palette, glow: 0.46 * Double(dot.heat))
    case .mint: return tinted(srgb(0x68FFAC), dot, palette: palette, glow: 0.45 * Double(dot.heat))
    case .sky: return tinted(srgb(0x55C5FF), dot, palette: palette, glow: 0.52 * Double(dot.heat))
    case .cream: return tinted(srgb(0xFFF2DA), dot, palette: palette, glow: 0.48 * Double(dot.heat))
    case .marigold: return tinted(srgb(0xFFA628), dot, palette: palette, glow: 0.54 * Double(dot.heat))
    case .coal: return tinted(srgb(0x856C61), dot, palette: palette)
    case .fire, .blueFire:
      let ramp = dot.tint == .fire ? emberRamp : blueRamp
      let temperature = Double(dot.heat)
      return tinted(sample(ramp, at: temperature), dot, palette: palette,
                    glow: 0.42 * max(0, 2 * temperature - 1))
    case .spark: return tinted(srgb(0xFFC250), dot, palette: palette, glow: 0.34)
    case .blueSpark: return tinted(srgb(0x83EBFF), dot, palette: palette, glow: 0.34)
    case .aurora: return tinted(sample(auroraRamp, at: Double(dot.heat)), dot,
                                palette: palette, glow: 0.34 * Double(dot.heat))
    case .violet: return tinted(srgb(0xB98CFF), dot, palette: palette, glow: 0.22)
    case .snow: return tinted(srgb(0xDFF2FF), dot, palette: palette, glow: 0.24 * Double(dot.heat))
    case .ice: return tinted(srgb(0x6EA5D1), dot, palette: palette)
    case .gold: return tinted(srgb(0xFFD667), dot, palette: palette, glow: 0.8 * Double(dot.heat))
    case .berry: return tinted(srgb(0xFF4E38), dot, palette: palette, glow: 0.66 * Double(dot.heat))
    case .pine: return tinted(srgb(0x37CB82), dot, palette: palette)
    case .spruce: return tinted(srgb(0x278473), dot, palette: palette)
    case .wood: return tinted(srgb(0xB45E2F), dot, palette: palette)
    case .neutral:
      return tinted((1, 1, 1), dot, palette: palette)
    case .fur:
      return tinted((1, 0.96, 0.89), dot, palette: palette)
    case .warm:
      return tinted((1, 0.74, 0.46), dot, palette: palette)
    }
  }

  /// An ember dot's colour, opacity and temperature. Intensity sets how bright
  /// it is, heat how far up the ramp it burns: a fresh loud crest (both 1) is
  /// the top of the ramp, the resting line a flame, an afterglow deep ember.
  private static func ember(_ dot: HUDDot, palette: HUDPalette) -> HUDDotPaint {
    let intensity = min(max(Double(dot.intensity), 0), 1)
    let heat = Double(dot.heat)
    let temperature = min(1, intensity * (0.62 + 0.38 * heat) + 0.12 * heat * heat * intensity)
    let rgb = sample(palette == .ember ? emberRamp : monochromeRamp, at: temperature)
    let opacity = min(1, intensity * 1.7)
    guard temperature > glowThreshold else { return HUDDotPaint(rgb, opacity: opacity) }
    let strength = (temperature - glowThreshold) / (1 - glowThreshold)
    return HUDDotPaint(rgb, opacity: opacity,
                       glow: HUDDotGlow(red: rgb.0, green: rgb.1, blue: rgb.2,
                                        opacity: 0.42 * strength))
  }

  /// The cat's fur, eyes and nose at their intensity in the palette's colour
  /// for that tint. Monochrome keeps their brightness and drops the warm hue:
  /// its greys are the tint's own luminance, so R == G == B for every dot.
  private static func tinted(_ rgb: (Double, Double, Double), _ dot: HUDDot,
                             palette: HUDPalette, glow: Double = 0) -> HUDDotPaint {
    let colour = palette == .ember ? rgb : grey(rgb)
    let opacity = Double(dot.intensity)
    let halo = glow > 0 ? HUDDotGlow(red: colour.0, green: colour.1, blue: colour.2,
                                     opacity: glow * opacity) : nil
    return HUDDotPaint(colour, opacity: opacity, glow: halo)
  }

  /// The bars' fill for one bar: the palette's ramp from the bar's base to its
  /// tip. A quiet bar runs deep ember to flame; a loud one climbs to hot amber
  /// and a cream-gold crest. A taller bar reaches further up the ramp, so its
  /// tip is always the hotter end. Monochrome is the same distance in neutral
  /// greys, a silver base to a bright white tip.
  public static func bar(fill: Double, in palette: HUDPalette) -> HUDBarPaint {
    let level = fill.isFinite ? min(max(fill, 0), 1) : 0
    let ramp = palette == .ember ? emberRamp : monochromeRamp
    let base = sample(ramp, at: barBaseHeat + (barTipHeat - barBaseHeat) * level)
    let tip = sample(ramp, at: barTipHeat + (1 - barTipHeat) * level)
    return HUDBarPaint(base: HUDBarColour(base, opacity: 0.72 + 0.28 * level),
                       tip: HUDBarColour(tip, opacity: 1))
  }

  /// Where a resting bar starts and ends on the ramp. Its tip already glows
  /// flame, so a silent pill is calm rather than dark.
  static let barBaseHeat: Double = 0.12
  static let barTipHeat: Double = 0.42

  /// The Reduce Motion dot where the bars would be: the ember ramp's flame, or
  /// a bright neutral white.
  public static func barDot(in palette: HUDPalette) -> HUDBarColour {
    palette == .ember
      ? HUDBarColour(sample(emberRamp, at: 0.4), opacity: 1)
      : HUDBarColour(red: 1, green: 1, blue: 1, opacity: 1)
  }

  /// The elapsed timer's text colour in a palette: the same calm register as
  /// the dots beside it, never a glaring white. Ember reads as warm amber from
  /// the dark theme's own orange-to-amber stretch; Monochrome is a neutral
  /// silver-white with R == G == B, so it can never carry a tint. Both sit well
  /// below full white's 0.92 opacity, so a long take doesn't shine in the
  /// corner of the eye.
  public static func timerColor(in palette: HUDPalette) -> HUDDotPaint {
    switch palette {
    case .ember:
      let warm = sample(emberRamp, at: timerHeat)
      return HUDDotPaint(warm, opacity: timerEmberOpacity)
    case .monochrome:
      return HUDDotPaint(red: timerSilver, green: timerSilver, blue: timerSilver,
                         opacity: timerMonochromeOpacity)
    }
  }

  /// Where on the ember ramp the timer's amber sits: past the flame, in the
  /// orange-to-amber stretch, so it harmonises with the bars' tips and the
  /// dots' hotter middles without competing with the cream-gold crest.
  static let timerHeat: Double = 0.74
  /// Soft enough to rest against matte black, warm enough to stay legible.
  static let timerEmberOpacity: Double = 0.70
  /// The Monochrome timer's grey level and opacity: a calm silver-white.
  static let timerSilver: Double = 0.94
  static let timerMonochromeOpacity: Double = 0.62

  /// The ramp's colour at `t` (0...1), interpolated between its two nearest
  /// stops.
  private static func sample(_ ramp: [(stop: Double, rgb: (Double, Double, Double))],
                             at t: Double) -> (Double, Double, Double) {
    let upper = ramp.firstIndex { $0.stop >= t } ?? ramp.count - 1
    let lower = ramp[max(upper - 1, 0)], high = ramp[upper]
    let f = high.stop > lower.stop ? (t - lower.stop) / (high.stop - lower.stop) : 1
    return (lower.rgb.0 + (high.rgb.0 - lower.rgb.0) * f,
            lower.rgb.1 + (high.rgb.1 - lower.rgb.1) * f,
            lower.rgb.2 + (high.rgb.2 - lower.rgb.2) * f)
  }

  /// One colour's luminance as a neutral grey: the same value on all three
  /// channels, so a monochrome dot can never carry a tint.
  private static func grey(_ rgb: (Double, Double, Double)) -> (Double, Double, Double) {
    let level = 0.2126 * rgb.0 + 0.7152 * rgb.1 + 0.0722 * rgb.2
    return (level, level, level)
  }

  /// sRGB components from 0xRRGGBB, as the app's theme writes its tokens.
  private static func srgb(_ hex: UInt32) -> (Double, Double, Double) {
    (Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
  }
}
