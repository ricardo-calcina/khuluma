import Foundation

/// Settings' footer line: a confirmation that clears itself after
/// `confirmationDuration`, or an error that stays until a newer status
/// replaces it. Pure bookkeeping — the owner schedules the clear and hands
/// back the `generation` it captured, so a timer started for an older
/// confirmation can never clear a newer status or error.
public struct TransientStatus: Equatable {
  public enum Kind: Equatable, Sendable {
    case confirmation
    case error
  }

  /// How long a confirmation stays before it clears itself.
  public static let confirmationDuration: TimeInterval = 2.5

  /// The line to show, nil when the footer has nothing to say.
  public private(set) var text: String?
  public private(set) var kind: Kind = .confirmation
  /// Bumped on every change: a scheduled clear applies only to its own.
  public private(set) var generation: UInt64 = 0

  public init() {}

  public var isError: Bool { text != nil && kind == .error }

  /// Shows a confirmation and returns its generation; schedule the clear
  /// against it once `confirmationDuration` has passed.
  @discardableResult
  public mutating func confirm(_ text: String) -> UInt64 {
    set(text, .confirmation)
  }

  /// Shows an error, which is never cleared by a timer.
  @discardableResult
  public mutating func fail(_ text: String) -> UInt64 {
    set(text, .error)
  }

  /// Drops the line at once: a save started, or the setting now reads right.
  @discardableResult
  public mutating func clear() -> UInt64 {
    set(nil, .confirmation)
  }

  /// Stops a scheduled clear from applying, without touching the line.
  @discardableResult
  public mutating func invalidate() -> UInt64 {
    generation &+= 1
    return generation
  }

  /// Clears the confirmation `generation` was scheduled for, unless something
  /// newer replaced it or it became an error. Returns whether it cleared.
  @discardableResult
  public mutating func clearIfCurrent(_ generation: UInt64) -> Bool {
    guard generation == self.generation, !isError else { return false }
    clear()
    return true
  }

  private mutating func set(_ text: String?, _ kind: Kind) -> UInt64 {
    self.text = text
    self.kind = kind
    generation &+= 1
    return generation
  }
}
