/// Window colours are independent of the menu bar icon and recording HUD.
public enum AppTheme: String, CaseIterable, Sendable {
  case `default`, dracula, catppuccinMocha = "catppuccin-mocha", ivory

  public init(storedValue: String?) {
    self = Self(rawValue: storedValue ?? "") ?? .default
  }

  public var title: String {
    switch self {
    case .default: "Default"
    case .dracula: "Dracula"
    case .catppuccinMocha: "Catppuccin Mocha"
    case .ivory: "Ivory"
    }
  }
}
