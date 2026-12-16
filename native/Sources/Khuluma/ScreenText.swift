import ApplicationServices
import Foundation

/// Experimental › Words on screen: the visible text of another app's focused
/// window, read through Accessibility. Each element's visible value, title and
/// description, breadth-first from the focused element, then its ancestors up
/// to the web area (so the conversation beside a chat composer is read before
/// a sidebar), then the window. Bounded by elements, depth, characters and a
/// soft deadline checked between elements. A value over `maxValueChars` gives
/// only its visible range, and nothing when the app names none, so a document
/// or a terminal's scrollback never fills the budget. Secure text fields and
/// their subtrees are skipped. The text is never logged, stored or sent.
/// After Hex's `focused_window_text` (MIT).
enum ScreenText {
  static let maxNodes = 1_500
  static let maxDepth = 40
  static let maxChars = 32 * 1024
  static let maxValueChars = 4 * 1024
  static let deadlineMs: Double = 250
  static let messagingTimeout: Float = 0.1
  /// The most ancestors of the focused element seeded before the window.
  static let maxAncestors = 12

  struct Read {
    var text = ""
    var visited = 0
    var ms: Double = 0
  }

  private static let manual = "AXManualAccessibility" as CFString
  private static let askedLock = NSLock()
  private static var asked: Set<pid_t> = []

  /// Chromium and Electron build their web accessibility tree only for an
  /// assistive app that asks; other apps ignore the attribute. Asked once per
  /// process, so the first take in a fresh app may find no tree yet.
  static func requestWebAccessibility(_ pid: pid_t, _ app: AXUIElement) {
    askedLock.lock()
    let first = asked.insert(pid).inserted
    askedLock.unlock()
    guard first else { return }
    AXUIElementSetAttributeValue(app, manual, kCFBooleanTrue)
  }

  static func read(pid: pid_t, deadlineMs: Double = deadlineMs, seedAncestors: Bool = true) -> Read {
    let started = now()
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, messagingTimeout)
    requestWebAccessibility(pid, app)
    var result = Read()

    var queue: [(AXUIElement, Int)] = []
    var seen: Set<AXUIElement> = []
    func seed(_ element: AXUIElement?) {
      guard let element, seen.insert(element).inserted else { return }
      queue.append((element, 0))
    }
    func expired() -> Bool { now() - started >= deadlineMs }
    let focused = AXRead.element(AXRead.attribute(app, kAXFocusedUIElementAttribute))
    if let focused { AXUIElementSetMessagingTimeout(focused, messagingTimeout) }
    seed(focused)
    if seedAncestors, var node = focused {
      for _ in 0..<maxAncestors where !expired() {
        guard let parent = AXRead.element(AXRead.attribute(node, kAXParentAttribute)) else { break }
        AXUIElementSetMessagingTimeout(parent, messagingTimeout)
        let role = AXRead.attribute(parent, kAXRoleAttribute) as? String
        guard role != kAXWindowRole else { break }
        seed(parent)
        if role == "AXWebArea" { break }
        node = parent
      }
    }
    seed(AXRead.element(AXRead.attribute(app, kAXFocusedWindowAttribute))
         ?? AXRead.element(AXRead.attribute(app, kAXMainWindowAttribute)))

    var parts: [String] = []
    var total = 0
    /// Adds one piece within the total budget; false once the budget is full.
    func append(_ value: String) -> Bool {
      guard !value.isEmpty else { return true }
      let room = maxChars - total
      guard room > 0 else { return false }
      let piece = value.count <= room ? value : String(value.prefix(room))
      parts.append(piece)
      total += piece.count + 1
      return piece.count == value.count && total < maxChars
    }

    var index = 0
    while index < queue.count {
      if result.visited >= maxNodes || expired() || total >= maxChars { break }
      let (element, depth) = queue[index]
      index += 1
      result.visited += 1
      AXUIElementSetMessagingTimeout(element, messagingTimeout)
      if secure(element) { continue }
      var full = false
      if let value = value(element) { full = !append(value) }
      if !full {
        for name in [kAXTitleAttribute, kAXDescriptionAttribute] {
          guard let text = AXRead.attribute(element, name) as? String else { continue }
          if !append(String(text.prefix(maxValueChars))) { full = true; break }
        }
      }
      if full { break }
      let pending = queue.count - index
      guard depth < maxDepth, result.visited + pending < maxNodes,
            let children = AXRead.attribute(element, kAXChildrenAttribute) as? [AXUIElement] else { continue }
      for child in children.prefix(maxNodes - result.visited - pending)
      where seen.insert(child).inserted {
        queue.append((child, depth + 1))
      }
    }
    result.text = parts.joined(separator: "\n")
    result.ms = now() - started
    return result
  }

  /// A password field, by role or subrole.
  private static func secure(_ element: AXUIElement) -> Bool {
    AXRead.attribute(element, kAXRoleAttribute) as? String == kAXSecureTextFieldSubrole
      || AXRead.attribute(element, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole
  }

  /// An element's text value; over `maxValueChars`, only its visible range.
  private static func value(_ element: AXUIElement) -> String? {
    if let count = AXRead.attribute(element, kAXNumberOfCharactersAttribute) as? Int, count > maxValueChars {
      guard let raw = AXRead.attribute(element, kAXVisibleCharacterRangeAttribute),
            CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
      var range = CFRange()
      guard AXValueGetValue(raw as! AXValue, .cfRange, &range), range.location >= 0 else { return nil }
      range.length = min(range.length, maxValueChars)
      guard range.length > 0, let parameter = AXValueCreate(.cfRange, &range) else { return nil }
      var text: CFTypeRef?
      guard AXUIElementCopyParameterizedAttributeValue(
        element, kAXStringForRangeParameterizedAttribute as CFString, parameter, &text) == .success
      else { return nil }
      return text as? String
    }
    guard let text = AXRead.attribute(element, kAXValueAttribute) as? String else { return nil }
    return String(text.prefix(maxValueChars))
  }

  private static func now() -> Double {
    Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000
  }
}
