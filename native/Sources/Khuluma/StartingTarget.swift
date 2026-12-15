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
    route(autoSend: false, afterPaste: afterPaste) == .foreground
  }

  private func route(autoSend: Bool, afterPaste: Bool) -> StartingRoute {
    switch self {
    case .thread(let app, let target):
      return T3Capture.route(app, target: target, autoSend: autoSend, afterPaste: afterPaste)
    case .field(let field):
      return StartingRoute.decide(.nativeField, focused: field.isFocused(afterPaste: afterPaste), autoSend: autoSend)
    case .unavailable: return .keep
    }
  }

  static var unavailableError: NSError {
    NSError(domain: "Khuluma", code: 6, userInfo: [
      NSLocalizedDescriptionKey: "Couldn’t verify the starting destination. Check History for your dictation."
    ])
  }

  /// Only the foreground path can use the clipboard or post keys.
  func deliver(_ text: String, autoSend: Bool, onSubmitted: () -> Void, foreground: () throws -> String?) throws -> String? {
    let destination = DispatchQueue.main.sync { route(autoSend: autoSend, afterPaste: false) }
    switch destination {
    case .foreground:
      return try foreground()
    case .submitThread:
      guard case .thread(let app, let target) = self, !app.isTerminated else { throw Self.unavailableError }
      try T3Sender.send(text, to: target.address) {
        DispatchQueue.main.sync { route(autoSend: autoSend, afterPaste: false) == .submitThread }
      }
      onSubmitted()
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
