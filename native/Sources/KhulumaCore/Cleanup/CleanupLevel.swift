/// Presets for filler and repetition cleanup. Manual combinations have no preset.
public enum CleanupLevel: String, CaseIterable, Sendable {
  case off, light, balanced, strong

  public init?(enabled: Bool, repeatsLevel: String) {
    guard enabled else { self = .off; return }
    switch repeatsLevel {
    case "0": self = .light
    case "1": self = .balanced
    case "5": self = .strong
    default: return nil
    }
  }

  /// Turning cleanup off leaves the previous repeat choice in place.
  public var repeatsLevel: Int? {
    switch self {
    case .off: nil
    case .light: 0
    case .balanced: 1
    case .strong: 5
    }
  }
}
