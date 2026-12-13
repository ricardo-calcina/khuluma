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
  private static let mismatchLock = NSLock()
  private static var mismatchesLogged: Set<String> = []

  /// T3 changed its composer markup if a focused text area fails these checks.
  /// Log each fixed reason once per launch; never log field contents or URLs.
  private static func logMismatch(_ reason: String) {
    mismatchLock.lock()
    let first = mismatchesLogged.insert(reason).inserted
    mismatchLock.unlock()
    if first { Log.write("t3 capture: focused text area did not match composer (\(reason))") }
  }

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

  static func route(_ app: NSRunningApplication, target: T3Target, autoSend: Bool,
                    afterPaste: Bool = false) -> StartingRoute {
    guard let current = inspect(app, pinned: target.field),
          current.target.address == target.address,
          !afterPaste || current.hasText else { return .keep }
    return StartingRoute.decide(.t3(startedEmpty: target.empty, stillEmpty: current.target.empty),
                                focused: current.focused, autoSend: autoSend, afterPaste: afterPaste)
  }

  static func capture(_ app: NSRunningApplication) -> T3Target? {
    guard let current = inspect(app, pinned: nil), current.focused == true else { return nil }
    return current.target
  }

  /// Re-read the original field even while looking at a different app or
  /// an in-window preview. Never substitute the editor that has focus now.
  private static func inspect(_ app: NSRunningApplication, pinned: AXUIElement?)
    -> (target: T3Target, focused: Bool?, hasText: Bool)? {
    guard app.bundleIdentifier == bundleID, !app.isTerminated, AXIsProcessTrusted(),
          pinned != nil || app.isActive else { return nil }
    let deadline = ContinuousClock.now + .milliseconds(30)
    func read(_ node: AXUIElement, _ name: String) -> CFTypeRef? {
      guard ContinuousClock.now < deadline, AXUIElementSetMessagingTimeout(node, 0.01) == .success
      else { return nil }
      return AXRead.attribute(node, name)
    }
    func element(_ node: AXUIElement, _ name: String) -> AXUIElement? {
      AXRead.element(read(node, name))
    }
    func hasClass(_ node: AXUIElement, _ name: String) -> Bool {
      (read(node, "AXDOMClassList") as? [String])?.contains(name) == true
    }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    guard let field = pinned ?? element(root, kAXFocusedUIElementAttribute),
          read(field, kAXRoleAttribute) as? String == kAXTextAreaRole else { return nil }
    // Only a fresh capture of a focused T3 text area within the deadline counts
    // as a markup mismatch. Timeouts and pinned re-reads stay quiet.
    func mismatch(_ reason: String) -> (target: T3Target, focused: Bool?, hasText: Bool)? {
      if pinned == nil, ContinuousClock.now < deadline { logMismatch(reason) }
      return nil
    }
    guard hasClass(field, "composer-tiptap") else { return mismatch("no composer-tiptap class") }

    // Empty ProseMirror editors can report one character for the trailing
    // break. Require the empty paragraph and placeholder, never read AXValue.
    let length = read(field, kAXNumberOfCharactersAttribute) as? Int
    guard let length, let children = read(field, kAXChildrenAttribute) as? [AXUIElement] else {
      return mismatch("no character count or children")
    }
    let paragraph = children.count == 1 && children.first.flatMap {
      read($0, kAXSubroleAttribute) as? String
    } == "AXEmptyGroup"
    var placeholder = false
    var empty = false
    var composer = false
    var node = field
    for _ in 0..<36 {
      guard let parent = element(node, kAXParentAttribute),
            let role = read(parent, kAXRoleAttribute) as? String else { return mismatch("ancestor unreadable") }
      if role == "AXWebArea" {
        guard composer else { return mismatch("no group/composer-surface ancestor") }
        guard let url = read(parent, kAXURLAttribute) as? URL,
              let address = T3Address(url) else { return mismatch("web area address not recognised") }
        let active = app.isActive
        let focused: Bool? = active
          ? element(root, kAXFocusedUIElementAttribute).map { CFEqual($0, field) }
          : false
        guard active == app.isActive, !app.isTerminated, ContinuousClock.now < deadline else { return nil }
        return (T3Target(address: address, empty: empty, field: field), focused, length > 0 && !paragraph)
      }
      if CFEqual(node, field), paragraph,
         let grid = read(parent, kAXChildrenAttribute) as? [AXUIElement], grid.count == 2 {
        placeholder = CFEqual(grid[0], field) && hasClass(grid[1], "pointer-events-none")
      }
      if !composer, hasClass(parent, "group/composer-surface") {
        composer = true
        if placeholder, let rows = read(parent, kAXChildrenAttribute) as? [AXUIElement] {
          empty = StartingRoute.emptyComposer(
            characterCount: length, emptyParagraph: paragraph, placeholder: placeholder,
            rowCount: rows.count, editorFirst: rows.first.map { CFEqual($0, node) } == true,
            emptyFooter: rows.count == 2 && read(rows[1], kAXSubroleAttribute) as? String == "AXEmptyGroup")
        }
      }
      node = parent
    }
    return mismatch("no web area within 36 ancestors")
  }
}
