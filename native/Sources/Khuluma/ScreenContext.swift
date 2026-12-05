import AppKit
import ApplicationServices
import Foundation
import KhulumaCore

/// "Use on-screen names as spelling hints" (Settings › Text): at take start,
/// a short read of the target app's focused window title and focused field
/// through Accessibility, turned into `ContextHints` on a background queue.
/// Never prompts for Accessibility, never waits at processing time, and the
/// text is neither logged, stored nor sent: only counts are logged.
enum ScreenContext {
  /// The whole read stops after this long.
  static let budgetMs: Double = 150
  /// Per-call AX messaging timeout, so a hung app can't hold the read.
  static let messagingTimeout: Float = 0.1
  /// The most on-screen text read.
  static let maxChars = 4000

  /// The hints for one take, filled in once the background read finishes.
  final class Hints: @unchecked Sendable {
    private let lock = NSLock()
    private var value: [String]?

    fileprivate func set(_ hints: [String]) {
      lock.lock(); defer { lock.unlock() }
      value = hints
    }

    /// The hints if the read has finished; nil (no hints) otherwise.
    var ready: [String]? {
      lock.lock(); defer { lock.unlock() }
      return value
    }

    /// Respells `text` with the hints that are ready, logging counts only.
    func apply(to text: String) -> String {
      guard let hints = ready else {
        Log.write("hints: n=0 applied=0")
        return text
      }
      let result = ContextHints.apply(hints, to: text)
      Log.write("hints: n=\(hints.count) applied=\(result.applied)")
      return result.text
    }
  }

  /// Starts the read for the app at `pid`, or returns nil when there is no
  /// target or Accessibility isn't already allowed.
  static func start(pid: pid_t?) -> Hints? {
    guard let pid, pid != getpid(), AXIsProcessTrusted() else { return nil }
    let hints = Hints()
    DispatchQueue.global(qos: .userInitiated).async {
      hints.set(ContextHints.extract(from: snapshot(pid: pid)))
    }
    return hints
  }

  /// The focused window's title and the focused element's text, within the
  /// time and size budgets. Secure text fields are skipped entirely.
  private static func snapshot(pid: pid_t) -> String {
    let deadline = monotonicMs() + budgetMs
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, messagingTimeout)
    var parts: [String] = []
    var total = 0
    func full() -> Bool { total >= maxChars || monotonicMs() >= deadline }
    func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
      guard !full() else { return nil }
      var value: CFTypeRef?
      guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
      return value
    }
    func element(_ owner: AXUIElement, _ attribute: String) -> AXUIElement? {
      guard let value = value(owner, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
      return (value as! AXUIElement)
    }
    func add(_ owner: AXUIElement, _ attribute: String) {
      guard let text = value(owner, attribute) as? String, !text.isEmpty else { return }
      let piece = String(text.prefix(maxChars - total))
      parts.append(piece)
      total += piece.count
    }
    if let window = element(app, kAXFocusedWindowAttribute) {
      AXUIElementSetMessagingTimeout(window, messagingTimeout)
      add(window, kAXTitleAttribute)
    }
    if let focused = element(app, kAXFocusedUIElementAttribute) {
      AXUIElementSetMessagingTimeout(focused, messagingTimeout)
      let role = value(focused, kAXRoleAttribute) as? String
      let subrole = value(focused, kAXSubroleAttribute) as? String
      let secure = role == "AXSecureTextField" || subrole == kAXSecureTextFieldSubrole
      if !secure {
        add(focused, kAXValueAttribute)
        add(focused, kAXSelectedTextAttribute)
        add(focused, kAXTitleAttribute)
        add(focused, kAXDescriptionAttribute)
      }
    }
    return parts.joined(separator: "\n")
  }
}
