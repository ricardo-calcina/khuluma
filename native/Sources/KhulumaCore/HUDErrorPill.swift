import Foundation

// The indicator's error pill: crisp system text (never the dot matrix), with
// one pure decision — how its warning triangle is coloured. Foundation only,
// so the rule is unit-testable and the SwiftUI view only draws.

/// The error pill's look: which colour its warning triangle takes.
public enum HUDErrorPill {
  /// The words that say the audio itself is safe. A pill carrying them is a
  /// reassurance as much as a warning, so its triangle warms to amber instead
  /// of the ember accent.
  public static let savedMarker = "(recording saved)"

  /// The triangle's colour choice for a message in a palette.
  public enum Icon: String, CaseIterable, Hashable, Sendable {
    /// Khuluma's ember accent: the default warning.
    case ember
    /// A neutral near-white, when the Monochrome palette is active.
    case monochrome
    /// Warm amber, whenever the message carries `savedMarker`.
    case saved
  }

  /// Which triangle a message gets. The saved marker wins over the palette
  /// (a kept recording is good news even on Ember), and Monochrome would
  /// otherwise be tinted ember on the one surface that isn't dot-matrix.
  public static func icon(message: String, palette: HUDPalette) -> Icon {
    if message.lowercased().contains(savedMarker) { return .saved }
    return palette == .monochrome ? .monochrome : .ember
  }

  /// The triangle's own paint, in the palette-independent sRGB values the
  /// capsule already draws with.
  public static func iconPaint(message: String, palette: HUDPalette) -> HUDDotPaint {
    switch icon(message: message, palette: palette) {
    case .ember:
      return HUDDotPaint(red: emberRed, green: emberGreen, blue: emberBlue, opacity: 1)
    case .monochrome:
      return HUDDotPaint(red: monochromeLevel, green: monochromeLevel, blue: monochromeLevel,
                         opacity: 0.82)
    case .saved:
      return HUDDotPaint(red: savedRed, green: savedGreen, blue: savedBlue, opacity: 1)
    }
  }

  /// The dark theme's accent orange (0xEA5F2A), the pill's existing ember.
  static let emberRed: Double = 0xEA / 255
  static let emberGreen: Double = 0x5F / 255
  static let emberBlue: Double = 0x2A / 255
  /// Warm amber (0xF6B44B): the same stop the Ember ramp and the timer use.
  static let savedRed: Double = 0xF6 / 255
  static let savedGreen: Double = 0xB4 / 255
  static let savedBlue: Double = 0x4B / 255
  /// Monochrome's calm near-white, neutral on all three channels.
  static let monochromeLevel: Double = 0.92
}
