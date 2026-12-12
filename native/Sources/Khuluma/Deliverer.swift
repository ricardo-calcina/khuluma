import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import KhulumaCore

/// Executes a DeliveryPlan: clipboard, optional re-activation, and synthetic
/// key presses via CGEvent (needs the Accessibility permission).
enum Deliverer {
  static func isTrusted(prompt: Bool) -> Bool {
    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
    return AXIsProcessTrustedWithOptions(options)
  }

  /// The post-event check, replaceable in tests.
  nonisolated(unsafe) static var postEventAllowed: () -> Bool = { CGPreflightPostEventAccess() }

  /// Delivery and copy jobs share this queue, including delayed restores.
  /// AppKit access runs on main while the delivery queue waits for it.
  private static let queue = DispatchQueue(label: "khuluma.delivery", qos: .userInitiated)

  /// nspasteboard.org markers on delivery pastes: concealed (clipboard
  /// managers shouldn't keep a dictation) and, when the clipboard will be
  /// restored, transient (it is only there for the paste).
  private static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
  private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

  private typealias ClipboardSnapshot = [[String: Data]]
  private typealias ClipboardRestoreState = (snapshot: ClipboardSnapshot, written: Int)
  // Only accessed by delivery queue jobs.
  nonisolated(unsafe) private static var pendingRestore: (state: ClipboardRestoreState, token: Int)?
  nonisolated(unsafe) private static var restoreToken = 0

  private static func snapshotClipboard(_ board: NSPasteboard) -> ClipboardSnapshot? {
    let items = (board.pasteboardItems ?? []).map { item -> [String: Data] in
      var types: [String: Data] = [:]
      // Transient is a marker of an earlier paste of ours, not the user's
      // content; a concealed marker stays so a password stays concealed.
      for type in item.types where type != transientType {
        if let data = item.data(forType: type) { types[type.rawValue] = data }
      }
      return types
    }.filter { !$0.isEmpty }
    let sizes = items.map { $0.values.reduce(0) { $0 + $1.count } }
    switch ClipboardRestore.plan(itemSizes: sizes, limitBytes: DeliveryPlan.clipboardRestoreLimitBytes) {
    case .restore:
      return items
    case .skip(let reason):
      Log.write("deliver: clipboard not restored (\(reason))")
      return nil
    }
  }

  /// Adopt a pending snapshot only while the clipboard still holds our text.
  /// An explicit copy clears the pending restore and leaves the new text there.
  @discardableResult
  private static func writeClipboard(_ text: String, restoring: Bool = false,
                                     delivery: Bool = false) -> ClipboardRestoreState? {
    let pending = pendingRestore?.state
    pendingRestore = nil
    return DispatchQueue.main.sync {
      let board = NSPasteboard.general
      let snapshot: ClipboardSnapshot?
      if !restoring {
        snapshot = nil
      } else if let pending, ClipboardRestore.shouldRestore(written: pending.written, current: board.changeCount) {
        snapshot = pending.snapshot
      } else {
        snapshot = snapshotClipboard(board)
      }
      board.clearContents()
      board.setString(text, forType: .string)
      if delivery {
        board.setData(Data(), forType: concealedType)
        if restoring { board.setData(Data(), forType: transientType) }
      }
      return snapshot.map { ($0, board.changeCount) }
    }
  }

  /// A copy from a background worker completes before the worker continues.
  static func copyToClipboard(_ text: String) {
    queue.sync { _ = writeClipboard(text) }
  }

  /// A UI copy queues the write and reports completion on main.
  static func copyToClipboard(_ text: String, onCopied: @escaping @MainActor @Sendable () -> Void) {
    queue.async {
      writeClipboard(text)
      DispatchQueue.main.async { onCopied() }
    }
  }

  private static func scheduleRestore(_ state: ClipboardRestoreState, afterMs: Int) {
    restoreToken += 1
    let token = restoreToken
    pendingRestore = (state, token)
    queue.asyncAfter(deadline: .now() + .milliseconds(afterMs)) {
      guard pendingRestore?.token == token else { return }
      pendingRestore = nil
      DispatchQueue.main.sync {
        let board = NSPasteboard.general
        guard ClipboardRestore.shouldRestore(written: state.written, current: board.changeCount) else {
          Log.write("deliver: clipboard left alone (changed since paste)")
          return
        }
        board.clearContents()
        board.writeObjects(state.snapshot.map { types -> NSPasteboardItem in
          let item = NSPasteboardItem()
          for (type, data) in types { item.setData(data, forType: NSPasteboard.PasteboardType(rawValue: type)) }
          return item
        })
      }
    }
  }

  /// Call from a background worker. Holds the delivery queue through the
  /// paste and any send delay. Returns the name of the app that got Cmd+V.
  @discardableResult
  static func perform(_ steps: [DeliveryStep], originalApp: NSRunningApplication?, currentPID: Int32?,
                      learnFrom: String? = nil, startingTarget: StartingTarget? = nil,
                      onPosted: (DeliveryStep, Double) -> Void = { _, _ in }) throws -> String? {
    try queue.sync {
      try performOnQueue(steps, originalApp: originalApp, currentPID: currentPID, learnFrom: learnFrom,
                         startingTarget: startingTarget, onPosted: onPosted)
    }
  }

  private static func performOnQueue(_ steps: [DeliveryStep], originalApp: NSRunningApplication?,
                                     currentPID: Int32?, learnFrom: String?,
                                     startingTarget: StartingTarget?,
                                     onPosted: (DeliveryStep, Double) -> Void) throws -> String? {
    CorrectionLearner.cancel()
    if let startingTarget, !DispatchQueue.main.sync(execute: { startingTarget.isFocused(afterPaste: false) }) {
      throw StartingTarget.unavailableError
    }
    // Copy first, then require Accessibility for activation and key events.
    var remaining = steps[...]
    let restoring = steps.contains { if case .restoreClipboard = $0 { return true }; return false }
    var restore: ClipboardRestoreState?
    while case .setClipboard(let text)? = remaining.first {
      restore = writeClipboard(text, restoring: restoring, delivery: true)
      remaining = remaining.dropFirst()
    }
    if let failure = PermissionPolicy.deliveryFailure(accessibilityTrusted: isTrusted(prompt: false),
                                                      postEventAllowed: postEventAllowed()) {
      Log.write("deliver: refused, \(failure.code == PermissionPolicy.postEventMissingCode ? "no permission to post key events" : "accessibility not granted")")
      throw failure
    }

    var target: String?
    var intendedPID = currentPID
    func postIfFocused(_ step: DeliveryStep, command: Bool, control: Bool, resolveCode: () throws -> UInt16) throws {
      try DispatchQueue.main.sync {
        if let startingTarget, !startingTarget.isFocused(afterPaste: target != nil) {
          throw StartingTarget.unavailableError
        }
        let (down, up) = keyEvents(code: try resolveCode(), command: command, control: control)
        let front = NSWorkspace.shared.frontmostApplication
        guard DeliveryTarget.canPostKey(frontmostPID: front?.processIdentifier, intendedPID: intendedPID,
                                        ownPID: getpid()) else {
          let reason = DeliveryTarget.isSelf(frontmostPID: front?.processIdentifier, ownPID: getpid())
            ? "Khuluma was in front" : "\(front?.localizedName ?? "no app") was in front instead of the target"
          if target != nil {
            Log.write("deliver: send suppressed because \(reason)")
            return
          }
          throw NSError(domain: "Khuluma", code: 4, userInfo: [
            NSLocalizedDescriptionKey: "\(reason): text is on the clipboard",
          ])
        }
        guard let down, let up else {
          if target != nil {
            Log.write("deliver: send suppressed because the key pair could not be created")
            return
          }
          throw NSError(domain: "Khuluma", code: 7, userInfo: [
            NSLocalizedDescriptionKey: "Couldn’t create the paste shortcut. Press ⌘V to paste the copied text."
          ])
        }
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        onPosted(step, monotonicMs())
        target = front?.localizedName ?? "-"
      }
    }

    for step in remaining {
      switch step {
      case .setClipboard(let text):
        restore = writeClipboard(text, restoring: restoring, delivery: true)
      case .activateOriginalApp:
        guard let originalApp else {
          Log.write("deliver: could not activate the original app; paste suppressed")
          throw NSError(domain: "Khuluma", code: 4, userInfo: [
            NSLocalizedDescriptionKey: "could not activate the original app: text is on the clipboard",
          ])
        }
        intendedPID = originalApp.processIdentifier
        DispatchQueue.main.sync {
          if NSWorkspace.shared.frontmostApplication?.processIdentifier != originalApp.processIdentifier {
            // Cooperative activation can return false before focus changes.
            // The plan waits, then checks the actual focus before posting.
            _ = originalApp.activate()
          }
        }
      case .wait(let milliseconds):
        usleep(DeliveryDelay.microseconds(milliseconds))
      case .shortcut(let character, let command, let control):
        let watch = learnFrom.flatMap { text -> CorrectionLearner? in
          guard command, character == "v", AppRuntimePaths.defaults.bool(forKey: "learnCorrections") else { return nil }
          return CorrectionLearner.prepare(text: text, pid: intendedPID)
        }
        try postIfFocused(step, command: command, control: control) {
          guard let code = KeyboardLayout.keyCode(for: character) else {
            throw NSError(domain: "Khuluma", code: 3, userInfo: [
              NSLocalizedDescriptionKey: "no key types \"\(character)\" in the current keyboard layout: text is on the clipboard",
            ])
          }
          return code
        }
        watch?.start()
      case .key(let code, let command, let control):
        try postIfFocused(step, command: command, control: control) { code }
      case .restoreClipboard(let afterMs):
        if let restore { scheduleRestore(restore, afterMs: afterMs) }
      }
    }
    return target
  }

  private static func keyEvents(code: UInt16, command: Bool, control: Bool) -> (CGEvent?, CGEvent?) {
    let source = CGEventSource(stateID: .combinedSessionState)
    var flags: CGEventFlags = []
    if command { flags.insert(.maskCommand) }
    if control { flags.insert(.maskControl) }
    let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true)
    let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)
    down?.flags = flags
    up?.flags = flags
    return (down, up)
  }
}

/// Maps a character to the virtual key that types it in the active keyboard
/// layout (US: v = 9; Dvorak: v = 47), as AppleScript's `keystroke` does.
enum KeyboardLayout {
  static func keyCode(for character: Character) -> UInt16? {
    let target = String(character).lowercased()
    guard
      let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()
        ?? TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
      let dataPointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
    else {
      return fallback[target]
    }
    let layoutData = Unmanaged<CFData>.fromOpaque(dataPointer).takeUnretainedValue() as Data
    return layoutData.withUnsafeBytes { raw -> UInt16? in
      guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
      for code in UInt16(0)..<128 {
        var deadKeyState: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = UCKeyTranslate(
          layout, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
          OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeyState, chars.count, &length, &chars
        )
        if status == noErr, length > 0, String(utf16CodeUnits: chars, count: length).lowercased() == target {
          return code
        }
      }
      return fallback[target]
    }
  }

  /// US positions, used only if the layout data is unavailable.
  private static let fallback: [String: UInt16] = ["v": 9, "j": 38]
}
