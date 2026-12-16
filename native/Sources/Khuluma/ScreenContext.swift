import AppKit
import ApplicationServices
import Foundation
import KhulumaCore

/// "Use on-screen names as spelling hints" (Settings › Text): at take start,
/// a short read of the target app's focused window title and focused field
/// through Accessibility, turned into `ContextHints` on a background queue.
/// Experimental › Words on screen reads the whole window instead
/// (`ScreenText`) and also respells near-miss names (`ScreenNames`).
/// Never prompts for Accessibility, never waits at processing time, and the
/// text is neither logged, stored nor sent: only counts are logged.
enum ScreenContext {
  /// The whole read stops after this long.
  static let budgetMs: Double = 150
  /// Per-call AX messaging timeout, so a hung app can't hold the read.
  static let messagingTimeout: Float = 0.1
  /// The most on-screen text read.
  static let maxChars = 4000

  /// What one take's read found: the exact-letter hints, and with Words on
  /// screen the candidate names and how long the read took.
  struct Found {
    var exact: [String]
    var names: [ScreenNames.Name]? = nil
    var readMs = 0
  }

  /// The hints for one take, filled in once the background read finishes.
  final class Hints: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Found?
    fileprivate let wholeWindow: Bool

    fileprivate init(wholeWindow: Bool) { self.wholeWindow = wholeWindow }

    fileprivate func set(_ found: Found) {
      lock.lock(); defer { lock.unlock() }
      value = found
    }

    /// The hints if the read has finished; nil (no hints) otherwise.
    var ready: Found? {
      lock.lock(); defer { lock.unlock() }
      return value
    }

    /// Respells `text` with the hints that are ready, logging counts only.
    /// Near-miss names are respelled only once the word list has loaded.
    func apply(to text: String) -> String {
      guard wholeWindow else {
        guard let hints = ready?.exact else {
          Log.write("hints: n=0 applied=0")
          return text
        }
        let result = ContextHints.apply(hints, to: text)
        Log.write("hints: n=\(hints.count) applied=\(result.applied)")
        return result.text
      }
      guard let found = ready else {
        Log.write("hints: n=0 applied=0 names=0 near=0 read_ms=unfinished")
        return text
      }
      let exact = ContextHints.apply(found.exact, to: text)
      let names = found.names ?? []
      var near = (text: exact.text, applied: 0)
      if !names.isEmpty, let words = KnownWords.loaded {
        near = ScreenNames.respell(exact.text, names: names) { KnownWords.isKnown($0, in: words) }
      }
      Log.write("hints: n=\(found.exact.count) applied=\(exact.applied) names=\(names.count) "
                + "near=\(near.applied) read_ms=\(found.readMs)")
      return near.text
    }
  }

  /// Starts the read for the app at `pid`, or returns nil when there is no
  /// target or Accessibility isn't already allowed. `wholeWindow` (Words on
  /// screen) reads the window's visible text and finds names in it too.
  static func start(pid: pid_t?, wholeWindow: Bool) -> Hints? {
    guard let pid, pid != getpid(), AXIsProcessTrusted() else { return nil }
    let hints = Hints(wholeWindow: wholeWindow)
    if wholeWindow { KnownWords.prepare() }
    DispatchQueue.global(qos: .userInitiated).async {
      guard wholeWindow else {
        hints.set(Found(exact: ContextHints.extract(from: snapshot(pid: pid))))
        return
      }
      let read = ScreenText.read(pid: pid)
      // The word list keeps a window's ordinary labels ("Settings") out of
      // the hints and lets line-opening names ("Telnyx pricing") count. It
      // usually loads during the read; this is a background queue.
      let known = KnownWords.wait(seconds: 1).map { words in { (word: String) in KnownWords.isKnown(word, in: words) } }
      // Whole-window text has stray punctuation ("Re;Boot", "Hello,World"):
      // only names spelled with letters, digits, "_", "." and "-" may be pasted.
      let exact = ContextHints.extract(from: read.text, maxChars: ScreenText.maxChars, isKnownWord: known)
        .filter { $0.allSatisfy { $0.isLetter || $0.isNumber || "_.-".contains($0) } }
      hints.set(Found(exact: exact,
                      names: ScreenNames.extract(from: read.text, isKnownWord: known),
                      readMs: Int(read.ms.rounded())))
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
      full() ? nil : AXRead.attribute(element, attribute)
    }
    func element(_ owner: AXUIElement, _ attribute: String) -> AXUIElement? {
      AXRead.element(value(owner, attribute))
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
