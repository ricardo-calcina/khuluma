import Foundation

/// How the on-screen recording indicator draws the live voice (Settings ›
/// Recording › Indicator style), stored as `hud.style` in settings.json.
///
/// `bars` is the original ember waveform; the dot-matrix styles share one
/// pill and one canvas (see `HUDDotMatrix`), so another character is a theme
/// there rather than another case in the worker's layout.
public enum HUDStyle: String, Codable, CaseIterable, Hashable, Sendable {
  case bars
  /// One strand travelling as a sine wave, its amplitude following the voice:
  /// the calm middle ground between Bars and the Oscilloscope's braid.
  case sineWave = "sine_wave"
  case oscilloscope
  case yarnCat = "yarn_cat"
  case hearth
  case hearthBlueCore = "hearth_blue_core"
  case hearthBlue = "hearth_blue"
  case snowGlobe = "snow_globe"
  case aurora
  case newYear = "new_year"
  case valentine
  case stPatrick = "st_patrick"
  case easter, halloween
  case dayOfTheDead = "day_of_the_dead"
  case lunarNewYear = "lunar_new_year"
  case midAutumn = "mid_autumn"
  case lunarDragon = "lunar_dragon"

  /// Families are a presentation choice. Each selection is still one atomic
  /// hud.style value in Settings, the menu, and the command-line helper.
  public static let flames: [Self] = [.hearth, .hearthBlueCore, .hearthBlue]
  public static let holidays: [Self] = [.snowGlobe, .newYear, .lunarNewYear, .lunarDragon, .valentine,
                                       .stPatrick, .easter, .midAutumn, .halloween, .dayOfTheDead]
  public static let families: [Self] = [.bars, .sineWave, .oscilloscope, .yarnCat, .hearth, .aurora, .snowGlobe]

  public var family: Self {
    if Self.flames.contains(self) { return .hearth }
    if Self.holidays.contains(self) { return .snowGlobe }
    return self
  }

  /// Holiday artwork keeps its colours. The surrounding trim still follows the palette.
  public func artworkPalette(_ selected: HUDPalette) -> HUDPalette {
    Self.holidays.contains(self) ? .ember : selected
  }

  public var familyTitle: String { family == .snowGlobe ? "Holidays" : family.title }

  public var variantTitle: String {
    switch self {
    case .hearth: return "Ember"
    case .hearthBlueCore: return "Blue core"
    case .hearthBlue: return "Blue flame"
    case .snowGlobe: return "Christmas · Snow Globe"
    default: return title
    }
  }

  public var title: String {
    switch self {
    case .bars: return "Bars"
    case .sineWave: return "Sine Wave"
    case .oscilloscope: return "Oscilloscope"
    case .yarnCat: return "Yarn Cat"
    case .hearth: return "Hearth"
    case .hearthBlueCore: return "Hearth · Blue core"
    case .hearthBlue: return "Hearth · Blue flame"
    case .snowGlobe: return "Snow Globe"
    case .aurora: return "Aurora"
    case .newYear: return "New Year"
    case .lunarNewYear: return "Lunar New Year · Lanterns"
    case .lunarDragon: return "Lunar New Year · Dragon"
    case .midAutumn: return "Mid-Autumn Festival"
    case .valentine: return "Valentine’s Day"
    case .stPatrick: return "St Patrick’s Day"
    case .easter: return "Easter"
    case .halloween: return "Halloween"
    case .dayOfTheDead: return "Día de los Muertos"
    }
  }

  /// The full-colour choice describes the scene's own colours. The stored
  /// palette still governs the timer, lock, processing and outcome states.
  public var colourTitle: String {
    switch self {
    case .bars, .oscilloscope, .sineWave, .yarnCat: return HUDPalette.ember.title
    default: return "Colour"
    }
  }

  /// The dot-matrix styles animate themselves; only `bars` reads the 9-bar
  /// level history.
  public var isDotMatrix: Bool { self != .bars }
}

/// Which ramp the on-screen recording indicator's dots burn with (Settings ›
/// Recording › Indicator colour), stored as `hud.palette` in settings.json.
///
/// `ember` is Khuluma's own fire ramp; `monochrome` is a crisp neutral
/// grayscale for anyone who wants the indicator to stay colourless.
public enum HUDPalette: String, Codable, CaseIterable, Hashable, Sendable {
  case ember, monochrome

  public var title: String {
    switch self {
    case .ember: return "Ember"
    case .monochrome: return "Monochrome"
    }
  }
}

/// How the transcribing pill sets its word (Settings › Recording ›
/// Transcribing label), stored as `hud.transcribing_casing` in settings.json.
///
/// `title` is the calm default — the word reads like a sentence, the way macOS
/// names an activity; `uppercase` is the original status-word register.
public enum HUDTranscribingCasing: String, Codable, CaseIterable, Hashable, Sendable {
  case title
  case uppercase

  public var title: String {
    switch self {
    case .title: return "Title case"
    case .uppercase: return "All caps"
    }
  }
}

/// How the indicator says a discarded take goodbye (Settings › Recording ›
/// Cancelled indicator), stored as `hud.cancel_style` in settings.json.
///
/// `pulseX` is the calm default — a bright centred X with a visible expanding
/// ripple; `wipe` sweeps the wave away, `crossStrike` slashes an X across it,
/// and `word` simply says Cancelled in the micro-dot font.
public enum HUDCancelStyle: String, Codable, CaseIterable, Hashable, Sendable {
  case pulseX = "pulse_x"
  case wipe
  case crossStrike = "cross_strike"
  case word

  public var title: String {
    switch self {
    case .pulseX: return "Pulse X"
    case .wipe: return "Wipe"
    case .crossStrike: return "Cross strike"
    case .word: return "Word"
    }
  }
}

/// How the indicator says nothing was heard (Settings › Recording › No speech
/// indicator), stored as `hud.no_speech_style` in settings.json.
///
/// `flatline` is the calm default — the live wave settling onto a flat horizon
/// — `ellipsis` is the bold multi-dot pause, and `word` reads No Speech.
public enum HUDNoSpeechStyle: String, Codable, CaseIterable, Hashable, Sendable {
  case flatline
  case ellipsis
  case word

  public var title: String {
    switch self {
    case .flatline: return "Flatline"
    case .ellipsis: return "Ellipsis"
    case .word: return "Word"
    }
  }
}

/// Where the on-screen recording indicator sits (Settings › Recording ›
/// Indicator position), stored as `hud.position` in settings.json.
public enum HUDPosition: String, Codable, CaseIterable, Hashable, Sendable {
  case bottom, top, left, right

  public var title: String {
    switch self {
    case .bottom: return "Bottom"
    case .top: return "Top"
    case .left: return "Left"
    case .right: return "Right"
    }
  }

  /// A side edge: the capsule stands upright (bars stacked top to bottom).
  public var isVertical: Bool {
    switch self {
    case .left, .right: return true
    case .bottom, .top: return false
    }
  }
}

/// Pure placement math for the indicator's panel: no AppKit, so the edges,
/// the insets and the clamping are all testable.
///
/// `visibleFrame` is the screen's frame in AppKit's bottom-left coordinates,
/// and `panelSize` is the whole panel, including the transparent `margin`
/// that leaves room for the capsule's shadow. The capsule itself therefore
/// sits inside the panel at `margin` on every side, and `origin` returns the
/// panel's bottom-left corner.
public enum HUDPlacement {
  /// Transparent padding around the capsule inside the panel, so the
  /// capsule's shadow is drawn in full instead of clipping to the view.
  public static let margin: CGFloat = 16
  /// How far the capsule's own edge stays from the screen's edge.
  public static let edgeInset: CGFloat = 24

  /// The panel origin that puts the capsule `edgeInset` from `position`'s
  /// edge and centred along the other axis, clamped so the capsule never
  /// leaves `visibleFrame` (even on a screen smaller than the capsule).
  public static func origin(panelSize: CGSize, visibleFrame: CGRect, position: HUDPosition,
                            margin: CGFloat = HUDPlacement.margin,
                            edgeInset: CGFloat = HUDPlacement.edgeInset) -> CGPoint {
    let desired: CGPoint
    switch position {
    case .bottom:
      desired = CGPoint(x: visibleFrame.midX - panelSize.width / 2,
                        y: visibleFrame.minY + edgeInset - margin)
    case .top:
      // Keeps the capsule `edgeInset` below the menu bar.
      desired = CGPoint(x: visibleFrame.midX - panelSize.width / 2,
                        y: visibleFrame.maxY - edgeInset - panelSize.height + margin)
    case .left:
      desired = CGPoint(x: visibleFrame.minX + edgeInset - margin,
                        y: visibleFrame.midY - panelSize.height / 2)
    case .right:
      desired = CGPoint(x: visibleFrame.maxX - edgeInset - panelSize.width + margin,
                        y: visibleFrame.midY - panelSize.height / 2)
    }
    return CGPoint(x: clamped(desired.x, panelExtent: panelSize.width,
                              from: visibleFrame.minX, to: visibleFrame.maxX, margin: margin),
                   y: clamped(desired.y, panelExtent: panelSize.height,
                              from: visibleFrame.minY, to: visibleFrame.maxY, margin: margin))
  }

  /// Keeps the capsule inside the visible frame: the origin can't push its
  /// near edge past `lower`, nor its far edge past `upper`. A capsule too
  /// big for the screen is centred instead, so it stays symmetric.
  private static func clamped(_ value: CGFloat, panelExtent: CGFloat,
                              from lower: CGFloat, to upper: CGFloat, margin: CGFloat) -> CGFloat {
    let lowest = lower - margin
    let highest = upper - margin - max(0, panelExtent - 2 * margin)
    guard lowest <= highest else { return (lower + upper) / 2 - panelExtent / 2 }
    return min(max(value, lowest), highest)
  }
}

public enum HUDBorder: String, Codable, CaseIterable, Sendable {
  case solid, outer, inner, recessed

  public var title: String {
    switch self {
    case .solid: "Solid edge"
    case .outer: "Outer glow"
    case .inner: "Inner glow"
    case .recessed: "Recessed"
    }
  }

  public static let terracotta = "#E8643E"

  public static func hex(_ value: String) -> String? {
    let digits = value.hasPrefix("#") ? value.dropFirst() : value[...]
    guard digits.utf8.count == 6, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
    return "#" + digits.uppercased()
  }
}
