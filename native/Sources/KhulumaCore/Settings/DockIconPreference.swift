import Foundation

/// Whether Khuluma stays in the Dock after its main window closes.
public enum DockIconPreference: Equatable, Sendable {
  case whileWindowOpen
  case always

  private static let key = "showDockIcon"

  public init(defaults: UserDefaults) {
    self = defaults.bool(forKey: Self.key) ? .always : .whileWindowOpen
  }

  public func save(to defaults: UserDefaults) {
    defaults.set(self == .always, forKey: Self.key)
  }

  public func showsIcon(windowIsOpen: Bool) -> Bool {
    self == .always || windowIsOpen
  }
}
