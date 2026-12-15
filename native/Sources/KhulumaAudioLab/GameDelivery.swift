import AppKit
import ApplicationServices
import Carbon.HIToolbox
import KhulumaCore

/// Only explicit audio review actions use this path. A file paste and
/// a text paste are separate events in T3. Never send on elapsed time alone.
@MainActor
enum GameDelivery {
  enum Failure: LocalizedError {
    case target, clipboard, text, files, send, uncertain

    var errorDescription: String? {
      switch self {
      case .target: "Choose an empty T3 Code message box and keep it focused. Nothing sent."
      case .clipboard: "Clipboard changed or paste unavailable. Check the draft. Nothing sent."
      case .text: "Couldn’t confirm the prompt in T3. Check the draft. Nothing sent."
      case .files: "Couldn’t confirm all WAVs. Check the attachments in T3. Nothing sent."
      case .send: "Check your draft in T3. Send wasn’t available."
      case .uncertain: "Send was attempted. Check T3 before trying again."
      }
    }
  }

  struct Snapshot {
    let text: String
    let names: [String]
    let pending: Bool
    let ready: Bool

    func matches(_ expected: String) -> Bool {
      text.trimmingCharacters(in: .newlines) == expected.trimmingCharacters(in: .newlines)
    }
  }

  @MainActor protocol Target {
    func read() throws -> Snapshot
    func paste() throws
    func send() throws
  }

  static func writeFiles(_ urls: [URL], board: NSPasteboard) throws -> Int {
    let items = urls.map { url in
      let item = NSPasteboardItem()
      item.setString(url.absoluteString, forType: .fileURL)
      item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
      return item
    }
    board.clearContents()
    guard !items.isEmpty, board.writeObjects(items) else { throw Failure.clipboard }
    return board.changeCount
  }

  static func deliver(prompt: String?, urls: [URL], to target: any Target, autoSend: Bool,
                      board: NSPasteboard, attempts: Int = 45, sendDelayMs: Int = 300) async throws {
    let expected = urls.map(\.lastPathComponent).sorted()
    if let prompt {
      guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.text }
    } else if expected.count != 1 { throw Failure.files }
    guard (1...12).contains(expected.count), Set(expected).count == expected.count,
          urls.allSatisfy({ $0.isFileURL && $0.pathExtension == "wav" }) else { throw Failure.files }
    try Task.checkCancellation()
    let initial = try target.read()
    guard initial.matches(""), initial.names.isEmpty, !initial.pending else { throw Failure.target }
    var generation = board.changeCount
    func waitFor(_ failure: Failure, _ accept: (Snapshot) throws -> Bool) async throws {
      for _ in 0..<attempts {
        try await Task.sleep(for: .milliseconds(120))
        guard board.changeCount == generation else { throw Failure.clipboard }
        let view = try target.read()
        guard board.changeCount == generation else { throw Failure.clipboard }
        if try accept(view) { return }
      }
      throw failure
    }
    // Only explicit Copy keeps WAV URLs on the clipboard. Never clear a
    // clipboard another app changed while we waited for T3.
    var staged = false
    defer { if staged, board.changeCount == generation { board.clearContents() } }
    if let prompt {
      try Task.checkCancellation()
      let item = NSPasteboardItem()
      item.setString(prompt, forType: .string)
      item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
      board.clearContents()
      guard board.writeObjects([item]) else { throw Failure.clipboard }
      generation = board.changeCount
      staged = true
      try target.paste()
      try await waitFor(.text) { $0.matches(prompt) && $0.names.isEmpty && !$0.pending }
    }
    try Task.checkCancellation()
    generation = try writeFiles(urls, board: board)
    staged = true
    try target.paste()
    func complete(_ view: Snapshot) throws -> Bool {
      guard view.matches(prompt ?? "") else { throw Failure.text }
      guard Set(view.names).isSubset(of: expected), Set(view.names).count == view.names.count else { throw Failure.files }
      return view.names.sorted() == expected && !view.pending
    }
    try await waitFor(.files, complete)
    guard autoSend else { return }
    try await Task.sleep(for: .milliseconds(max(300, sendDelayMs)))
    try await waitFor(.send) { view in
      guard try complete(view) else { throw Failure.files }
      return view.ready
    }
    try Task.checkCancellation()
    guard board.changeCount == generation else { throw Failure.clipboard }
    try target.send()
  }
}

/// Pin the clicked field and its containing composer. Never search other
/// windows, conversation history, or another composer for a matching file.
@MainActor
final class GameComposer: GameDelivery.Target {
  typealias Failure = GameDelivery.Failure
  private let app: NSRunningApplication
  private let root: AXUIElement
  private let field: AXUIElement
  private let surface: AXUIElement
  private let web: AXUIElement
  private let address: URL
  private var sendButton: AXUIElement?
  private var restoreAccessibility = false

  func finish() {
    if restoreAccessibility && !app.isTerminated {
      AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanFalse)
      restoreAccessibility = false
    }
  }

  private static func value(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(node, key as CFString, &result) == .success else { return nil }
    return result
  }

  private static func element(_ node: AXUIElement, _ key: String) -> AXUIElement? {
    guard let raw = value(node, key), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
    return (raw as! AXUIElement)
  }

  private static func has(_ node: AXUIElement, _ name: String) -> Bool {
    (value(node, "AXDOMClassList") as? [String])?.contains(name) == true
  }

  private static func ancestor(_ node: AXUIElement, matching test: (AXUIElement) -> Bool) -> AXUIElement? {
    var next = node
    for _ in 0..<36 {
      if test(next) { return next }
      guard let parent = element(next, kAXParentAttribute) else { break }
      next = parent
    }
    return nil
  }

  init(app: NSRunningApplication, click: CGPoint) throws {
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.15)
    var hit: AXUIElement?
    guard app.isActive, app.bundleIdentifier == StartingRoute.t3BundleID,
          let field = Self.element(root, kAXFocusedUIElementAttribute),
          Self.value(field, kAXRoleAttribute) as? String == kAXTextAreaRole,
          Self.has(field, "composer-tiptap"),
          AXUIElementCopyElementAtPosition(root, Float(click.x), Float(click.y), &hit) == .success,
          let hit, Self.ancestor(hit, matching: { CFEqual($0, field) }) != nil,
          let surface = Self.ancestor(field, matching: { Self.has($0, "group/composer-surface") }),
          let web = Self.ancestor(surface, matching: { Self.value($0, kAXRoleAttribute) as? String == "AXWebArea" }),
          let address = Self.value(web, kAXURLAttribute) as? URL,
          T3Address(address) != nil,
          let children = Self.value(field, kAXChildrenAttribute) as? [AXUIElement],
          let parent = Self.element(field, kAXParentAttribute),
          let grid = Self.value(parent, kAXChildrenAttribute) as? [AXUIElement], grid.count == 2,
          let count = Self.value(field, kAXNumberOfCharactersAttribute) as? Int, count <= 1,
          let rows = Self.value(surface, kAXChildrenAttribute) as? [AXUIElement], rows.count == 2,
          StartingRoute.emptyComposer(characterCount: count,
            emptyParagraph: children.count == 1 && Self.value(children[0], kAXSubroleAttribute) as? String == "AXEmptyGroup",
            placeholder: CFEqual(grid[0], field) && Self.has(grid[1], "pointer-events-none"),
            rowCount: rows.count, editorFirst: Self.ancestor(field, matching: { CFEqual($0, rows[0]) }) != nil,
            emptyFooter: Self.value(rows[1], kAXSubroleAttribute) as? String == "AXEmptyGroup")
    else { throw Failure.target }
    self.app = app
    self.root = root
    self.field = field
    self.surface = surface
    self.web = web
    self.address = address
  }

  private func check() throws {
    guard !app.isTerminated, app.isActive,
          let focus = Self.element(root, kAXFocusedUIElementAttribute), CFEqual(focus, field),
          Self.value(web, kAXURLAttribute) as? URL == address,
          Self.ancestor(field, matching: { CFEqual($0, surface) }) != nil
    else { throw Failure.target }
  }

  func read() throws -> GameDelivery.Snapshot {
    try check()
    guard let text = Self.value(field, kAXValueAttribute) as? String else { throw Failure.target }
    var names = [String]()
    var buttons = [AXUIElement]()
    var pending = false
    var stack = [surface]
    var budget = 350
    let deadline = ContinuousClock.now + .seconds(1)
    while let node = stack.popLast() {
      guard budget > 0, ContinuousClock.now < deadline,
            let role = Self.value(node, kAXRoleAttribute) as? String else { throw Failure.target }
      budget -= 1
      if CFEqual(node, field) { continue }
      if role == kAXButtonRole {
        let labels = [kAXDescriptionAttribute, kAXTitleAttribute].compactMap { Self.value(node, $0) as? String }
        if let label = labels.first(where: { $0.hasPrefix("Remove ") }) { names.append(String(label.dropFirst(7))) }
        if labels.contains("Send message"), Self.value(node, kAXEnabledAttribute) as? Bool == true { buttons.append(node) }
        if labels.contains(where: { $0.localizedCaseInsensitiveContains("retry") }) { pending = true }
      }
      if role == kAXProgressIndicatorRole { pending = true }
      if role == kAXStaticTextRole, let label = Self.value(node, kAXValueAttribute) as? String,
         ["uploading", "attach again", "remove to send", "upload failed"].contains(where: { label.lowercased().hasPrefix($0) }) {
        pending = true
      }
      // A timeout reading part of the composer could hide extra uploads.
      var raw: CFTypeRef?
      switch AXUIElementCopyAttributeValue(node, kAXChildrenAttribute as CFString, &raw) {
      case .success:
        guard let children = raw as? [AXUIElement], children.count <= budget else { throw Failure.target }
        stack.append(contentsOf: children)
      case .attributeUnsupported, .noValue:
        guard [kAXButtonRole, kAXImageRole, kAXStaticTextRole, kAXProgressIndicatorRole].contains(role) else {
          throw Failure.target
        }
      default: throw Failure.target
      }
    }
    sendButton = buttons.count == 1 ? buttons.first : nil
    try check()
    return .init(text: text, names: names, pending: pending, ready: sendButton != nil)
  }

  func paste() throws {
    try check()
    guard CGPreflightPostEventAccess(),
          let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
          let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
    else { throw Failure.clipboard }
    down.flags = .maskCommand
    up.flags = .maskCommand
    down.postToPid(app.processIdentifier)
    up.postToPid(app.processIdentifier)
  }

  func send() throws {
    try check()
    guard let sendButton, Self.value(sendButton, kAXEnabledAttribute) as? Bool == true,
          Self.ancestor(sendButton, matching: { CFEqual($0, surface) }) != nil else { throw Failure.send }
    try check()
    guard AXUIElementPerformAction(sendButton, kAXPressAction as CFString) == .success else { throw Failure.uncertain }
  }
}

extension GameComposer {
  static func requestAccess() -> Bool {
    let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
      && (CGPreflightPostEventAccess() || CGRequestPostEventAccess())
  }

  /// Only listen for a single click while the user is explicitly choosing a destination.
  static func waitForClick() async throws -> GameComposer {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: StartingRoute.t3BundleID)
      .first(where: { !$0.isTerminated }) else { throw Failure.target }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.15)
    let manual = "AXManualAccessibility" as CFString
    let enabled = value(root, "AXManualAccessibility") as? Bool == false
      && AXUIElementSetAttributeValue(root, manual, kCFBooleanTrue) == .success
    var transferred = false
    defer {
      if enabled && !transferred { AXUIElementSetAttributeValue(root, manual, kCFBooleanFalse) }
    }
    var click: CGPoint?
    guard let monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp, handler: { event in
      if click == nil { click = event.cgEvent?.location }
    }) else { throw Failure.target }
    defer { NSEvent.removeMonitor(monitor) }
    let deadline = ContinuousClock.now + .seconds(20)
    while ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(50))
      if let click {
        try await Task.sleep(for: .milliseconds(140))
        let target = try GameComposer(app: app, click: click)
        target.restoreAccessibility = enabled
        transferred = true
        return target
      }
    }
    throw Failure.target
  }
}
