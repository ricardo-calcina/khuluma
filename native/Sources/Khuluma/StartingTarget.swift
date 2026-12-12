import AppKit
import KhulumaCore

/// Captured before the microphone starts. No identifiers leave this take.
enum StartingTarget {
  case unavailable
  case thread(NSRunningApplication, T3Target)
  case field(StartingField)

  static func capture(_ app: NSRunningApplication?) -> Self {
    guard !AppRuntimePaths.isolated, let app, app.isActive, app.processIdentifier != getpid() else {
      return .unavailable
    }
    if app.bundleIdentifier == T3Capture.bundleID {
      guard let target = T3Capture.capture(app) else { return .unavailable }
      return .thread(app, target)
    }
    guard let field = StartingField.capture(app) else { return .unavailable }
    return .field(field)
  }

  func isFocused(afterPaste: Bool) -> Bool {
    switch self {
    case .thread(let app, let target): return T3Capture.isFocused(app, target: target)
    case .field(let field): return field.isFocused(afterPaste: afterPaste)
    case .unavailable: return false
    }
  }

  private var captureKind: StartingRoute.Capture {
    switch self {
    case .thread(_, let target): return .t3(empty: target.empty)
    case .field: return .nativeField
    case .unavailable: return .unavailable
    }
  }

  static var unavailableError: NSError {
    NSError(domain: "Khuluma", code: 6, userInfo: [
      NSLocalizedDescriptionKey: "Couldn’t verify the starting destination. Check History for your dictation."
    ])
  }

  /// Only the foreground path can use the clipboard or post keys.
  func deliver(_ text: String, autoSend: Bool, foreground: () throws -> String?) throws -> String? {
    let focused = DispatchQueue.main.sync { isFocused(afterPaste: false) }
    switch StartingRoute.decide(captureKind, focused: focused, autoSend: autoSend) {
    case .foreground:
      return try foreground()
    case .submitThread:
      guard case .thread(let app, let target) = self, !app.isTerminated else { throw Self.unavailableError }
      try T3Sender.send(text, to: target.address)
      return "T3 Code"
    case .insertText:
      guard case .field(let field) = self else { throw Self.unavailableError }
      try field.insert(text)
      return "native field"
    case .keep:
      throw Self.unavailableError
    }
  }
}
