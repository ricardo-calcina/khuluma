import AppKit
import KhulumaCore
import ApplicationServices

/// A take-local reference. The sender must independently check membership in
/// the local T3 environment before using the route.
struct T3Target {
  let address: T3Address
  let empty: Bool
  fileprivate let field: AXUIElement
}

/// Electron only exposes the web area after its accessibility tree is ready.
/// Prepare it on activation. Never infer the destination from a later lookup.
enum T3Capture {
  static let bundleID = StartingRoute.t3BundleID
  private static let manual = "AXManualAccessibility" as CFString
  private static var enabledByUs: NSRunningApplication?

  static func warm(_ app: NSRunningApplication) {
    dispatchPrecondition(condition: .onQueue(.main))
    guard app.bundleIdentifier == bundleID, !app.isTerminated, AXIsProcessTrusted() else { return }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    var previous: CFTypeRef?
    guard AXUIElementSetMessagingTimeout(root, 0.05) == .success,
          AXUIElementCopyAttributeValue(root, manual, &previous) == .success,
          previous as? Bool == false,
          AXUIElementSetAttributeValue(root, manual, kCFBooleanTrue) == .success else { return }
    enabledByUs = app
  }

  static func shutdown() {
    dispatchPrecondition(condition: .onQueue(.main))
    defer { enabledByUs = nil }
    guard let app = enabledByUs, !app.isTerminated else { return }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    if AXUIElementSetMessagingTimeout(root, 0.05) == .success {
      AXUIElementSetAttributeValue(root, manual, kCFBooleanFalse)
    }
  }

  static func isFocused(_ app: NSRunningApplication, target: T3Target) -> Bool {
    guard let now = capture(app) else { return false }
    return now.address == target.address
      && CFEqual(now.field, target.field)
  }

  static func capture(_ app: NSRunningApplication) -> T3Target? {
    guard app.bundleIdentifier == bundleID, app.isActive, !app.isTerminated, AXIsProcessTrusted()
    else { return nil }
    let deadline = ContinuousClock.now + .milliseconds(30)
    func read(_ node: AXUIElement, _ name: String) -> CFTypeRef? {
      guard ContinuousClock.now < deadline, AXUIElementSetMessagingTimeout(node, 0.01) == .success
      else { return nil }
      var value: CFTypeRef?
      guard AXUIElementCopyAttributeValue(node, name as CFString, &value) == .success else { return nil }
      return value
    }
    func element(_ node: AXUIElement, _ name: String) -> AXUIElement? {
      guard let value = read(node, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
      return (value as! AXUIElement)
    }
    func hasClass(_ node: AXUIElement, _ name: String) -> Bool {
      (read(node, "AXDOMClassList") as? [String])?.contains(name) == true
    }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    guard let field = element(root, kAXFocusedUIElementAttribute),
          read(field, kAXRoleAttribute) as? String == kAXTextAreaRole,
          hasClass(field, "composer-tiptap") else { return nil }

    // Empty ProseMirror editors can report one character for the trailing
    // break. Require the empty paragraph and placeholder, never read AXValue.
    func emptyEditor() -> Bool {
      guard let length = read(field, kAXNumberOfCharactersAttribute) as? Int, (0...1).contains(length),
            let children = read(field, kAXChildrenAttribute) as? [AXUIElement], children.count == 1,
            read(children[0], kAXSubroleAttribute) as? String == "AXEmptyGroup",
            let parent = element(field, kAXParentAttribute),
            let grid = read(parent, kAXChildrenAttribute) as? [AXUIElement], grid.count == 2,
            CFEqual(grid[0], field), hasClass(grid[1], "pointer-events-none") else { return false }
      return true
    }
    var empty = emptyEditor()
    var composer = false
    var node = field
    for _ in 0..<36 {
      guard let parent = element(node, kAXParentAttribute),
            let role = read(parent, kAXRoleAttribute) as? String else { return nil }
      if role == "AXWebArea" {
        guard composer, let url = read(parent, kAXURLAttribute) as? URL,
              let address = T3Address(url),
              let focused = element(root, kAXFocusedUIElementAttribute), CFEqual(focused, field),
              app.isActive, ContinuousClock.now < deadline else { return nil }
        return T3Target(address: address, empty: empty, field: field)
      }
      if !composer {
        if hasClass(parent, "group/composer-surface") {
          composer = true
          // An extra context row may hold attachments. Unknown layouts must
          // stay on the foreground path so submission uses T3's own editor.
          if empty {
            guard let rows = read(parent, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
            empty = rows.count == 2 && CFEqual(rows[0], node)
              && read(rows[1], kAXSubroleAttribute) as? String == "AXEmptyGroup"
          }
        }
      }
      node = parent
    }
    return nil
  }
}
