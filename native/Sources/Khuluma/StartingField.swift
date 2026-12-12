import AppKit
import ApplicationServices

/// An AppKit editor, pinned by Accessibility identity rather than by app name.
/// Never read the document or selected text. In particular, a web composer can
/// reuse the very same element for a different conversation.
struct StartingField {
  private let app: NSRunningApplication
  private let window: AXUIElement
  private let field: AXUIElement
  private let position: Position

  private struct Position: Equatable {
    let count: Int
    let selection: NSRange
  }

  static func capture(_ app: NSRunningApplication) -> StartingField? {
    let deadline = ContinuousClock.now + .milliseconds(75)
    guard app.processIdentifier != getpid(), app.isActive, AXIsProcessTrusted(),
          let (window, field) = focusedEditor(app, deadline: deadline),
          let position = position(field), ContinuousClock.now < deadline else { return nil }
    return StartingField(app: app, window: window, field: field, position: position)
  }

  func isFocused(afterPaste: Bool = false) -> Bool {
    app.isActive && matches(afterPaste: afterPaste)
  }

  private func matches(afterPaste: Bool = false) -> Bool {
    guard !app.isTerminated, AXIsProcessTrusted(),
          let (currentWindow, currentField) = Self.focusedEditor(app, deadline: .now + .milliseconds(75)),
          CFEqual(currentWindow, window), CFEqual(currentField, field) else { return false }
    return afterPaste || Self.position(field) == position
  }

  /// A single targeted write. Never retry an ambiguous response and never
  /// simulate a send key, even if the other app became active again.
  func insert(_ text: String) throws {
    guard !text.isEmpty, matches() else {
      throw NSError(domain: "Khuluma", code: 6, userInfo: [
        NSLocalizedDescriptionKey: "The starting field changed or is unavailable. Check History.",
      ])
    }
    guard AXUIElementSetMessagingTimeout(field, 0.4) == .success,
          AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString) == .success,
          let after = Self.position(field),
          after.count == position.count - position.selection.length + text.utf16.count else {
      throw NSError(domain: "Khuluma", code: 7, userInfo: [
        NSLocalizedDescriptionKey: "Couldn’t confirm insertion. Check the starting field before copying from History.",
      ])
    }
  }

  private static func focusedEditor(_ app: NSRunningApplication, deadline: ContinuousClock.Instant)
    -> (AXUIElement, AXUIElement)? {
    let application = AXUIElementCreateApplication(app.processIdentifier)
    guard AXUIElementSetMessagingTimeout(application, 0.025) == .success,
          let field = element(application, kAXFocusedUIElementAttribute),
          let window = element(application, kAXFocusedWindowAttribute),
          let owner = element(field, kAXWindowAttribute), CFEqual(owner, window),
          let role = attribute(field, kAXRoleAttribute) as? String,
          role == kAXTextAreaRole || role == kAXTextFieldRole else { return nil }

    var subrole: CFTypeRef?
    switch AXUIElementCopyAttributeValue(field, kAXSubroleAttribute as CFString, &subrole) {
    case .attributeUnsupported, .noValue: break
    default: return nil // Includes secure fields, search fields and unknown subroles.
    }

    // Require a native text input and an unbroken chain to its own window.
    var attributes: CFArray?
    var writable = DarwinBoolean(false)
    guard AXUIElementCopyAttributeNames(field, &attributes) == .success,
          (attributes as? [String])?.contains("AXTextInputMarkedRange") == true,
          AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &writable) == .success,
          writable.boolValue else { return nil }
    var node = field
    for _ in 0..<24 {
      guard ContinuousClock.now < deadline, let parent = element(node, kAXParentAttribute),
            let role = attribute(parent, kAXRoleAttribute) as? String, role != "AXWebArea" else { return nil }
      if CFEqual(parent, window) { return (window, field) }
      node = parent
    }
    return nil
  }

  private static func position(_ field: AXUIElement) -> Position? {
    var range = CFRange()
    guard let count = attribute(field, kAXNumberOfCharactersAttribute) as? Int,
          let value = attribute(field, kAXSelectedTextRangeAttribute),
          CFGetTypeID(value) == AXValueGetTypeID(), AXValueGetValue(value as! AXValue, .cfRange, &range),
          range.location >= 0, range.location <= count, range.length >= 0,
          range.length <= count - range.location else { return nil }
    return Position(count: count, selection: NSRange(location: range.location, length: range.length))
  }

  private static func element(_ object: AXUIElement, _ key: String) -> AXUIElement? {
    guard let value = attribute(object, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    let result = value as! AXUIElement
    return AXUIElementSetMessagingTimeout(result, 0.015) == .success ? result : nil
  }

  private static func attribute(_ object: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(object, key as CFString, &value) == .success else { return nil }
    return value
  }
}
