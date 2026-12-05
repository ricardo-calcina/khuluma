import Testing
@testable import KhulumaCore

/// Hold-to-talk: the release policy and which shortcuts may be bound.
struct HoldPolicyTests {
  @Test func aTapDiscardsTheTake() {
    #expect(HoldPolicy.onRelease(heldMs: 0) == .discard)
    #expect(HoldPolicy.onRelease(heldMs: 299) == .discard)
  }

  @Test func aHoldFinishesWithAShortTail() {
    #expect(HoldPolicy.onRelease(heldMs: 300) == .finish(tailMs: 200))
    #expect(HoldPolicy.onRelease(heldMs: 5000) == .finish(tailMs: 200))
  }

  @Test func emptyHoldHotkeyTurnsItOff() {
    #expect(HoldPolicy.hotkey("", toggle: nil, pasteOnly: nil) == .ok(nil))
  }

  @Test func anInvalidHoldHotkeyIsRefused() {
    for text in ["banana", "x", "space", "ctrl+", "ctrl+space+f15"] {
      guard case .refused = HoldPolicy.hotkey(text, toggle: nil, pasteOnly: nil) else {
        Issue.record("accepted \(text)")
        continue
      }
    }
  }

  @Test func theToggleShortcutCannotBeTheHoldKey() throws {
    let toggle = try HotkeySpec.parse("ctrl+option+space")
    guard case .refused(let reason) = HoldPolicy.hotkey("ctrl+option+space", toggle: toggle, pasteOnly: nil) else {
      Issue.record("accepted the toggle shortcut"); return
    }
    #expect(reason.contains("dictation shortcut"))
  }

  @Test func theCancelShortcutCannotBeTheHoldKey() {
    guard case .refused(let reason) = HoldPolicy.hotkey("ctrl+escape", toggle: nil, pasteOnly: nil) else {
      Issue.record("accepted ctrl+escape"); return
    }
    #expect(reason.contains("cancels"))
  }

  @Test func thePasteOnlyShortcutCannotBeTheHoldKey() throws {
    let toggle = try HotkeySpec.parse("ctrl+option+space")
    let pasteOnly = PasteOnlyModifier.shift.stopShortcut(for: toggle)
    #expect(pasteOnly == (try? HotkeySpec.parse("ctrl+option+shift+space")))
    guard case .refused(let reason) = HoldPolicy.hotkey("ctrl+option+shift+space", toggle: toggle,
                                                        pasteOnly: pasteOnly) else {
      Issue.record("accepted the paste-only shortcut"); return
    }
    #expect(reason.contains("without sending"))
  }

  @Test func aLockedTakeIgnoresTheRelease() {
    #expect(HoldPolicy.onRelease(heldMs: 50, locked: false) == .discard)
    #expect(HoldPolicy.onRelease(heldMs: 900, locked: false) == .finish(tailMs: 200))
    // A locked take keeps recording however long the key was down.
    #expect(HoldPolicy.onRelease(heldMs: 50, locked: true) == nil)
    #expect(HoldPolicy.onRelease(heldMs: 900, locked: true) == nil)
  }

  @Test func theDoubleTapWindowIsFourHundredMilliseconds() {
    #expect(HoldPolicy.doubleTapWindowMs == 400)
  }

  @Test func aSecondPressInsideTheWindowLocksTheTake() {
    #expect(HoldPolicy.lockOnPress(lockEnabled: true, nowMs: 1_000, lastTapReleaseMs: 1_000))
    #expect(HoldPolicy.lockOnPress(lockEnabled: true, nowMs: 1_400, lastTapReleaseMs: 1_000))
  }

  @Test func aSecondPressOutsideTheWindowDoesNotLock() {
    #expect(!HoldPolicy.lockOnPress(lockEnabled: true, nowMs: 1_401, lastTapReleaseMs: 1_000))
    // Before the tap ended (clock skew, or no tap at all) never locks.
    #expect(!HoldPolicy.lockOnPress(lockEnabled: true, nowMs: 999, lastTapReleaseMs: 1_000))
    #expect(!HoldPolicy.lockOnPress(lockEnabled: true, nowMs: 1_000, lastTapReleaseMs: nil))
  }

  @Test func doubleTapLockIsOffUnlessEnabled() {
    #expect(!HoldPolicy.lockOnPress(lockEnabled: false, nowMs: 1_100, lastTapReleaseMs: 1_000))
    #expect(!HoldPolicy.lockOnPress(lockEnabled: false, nowMs: 1_100, lastTapReleaseMs: nil))
  }

  @Test func emptyCancelHotkeyTurnsItOff() {
    #expect(HoldPolicy.cancelHotkey("", toggle: nil, hold: nil, pasteLast: nil, pasteOnly: nil) == .ok(nil))
  }

  @Test func anInvalidCancelHotkeyIsRefused() {
    for text in ["banana", "x", "space", "ctrl+", "ctrl+space+f15"] {
      guard case .refused = HoldPolicy.cancelHotkey(text, toggle: nil, hold: nil,
                                                    pasteLast: nil, pasteOnly: nil) else {
        Issue.record("accepted \(text)")
        continue
      }
    }
  }

  @Test func theBuiltInCancelCannotBeTheCancelShortcut() {
    guard case .refused(let reason) = HoldPolicy.cancelHotkey("ctrl+escape", toggle: nil, hold: nil,
                                                             pasteLast: nil, pasteOnly: nil) else {
      Issue.record("accepted ctrl+escape"); return
    }
    #expect(reason == "Control–Escape already cancels a take")
  }

  @Test func theCancelShortcutCannotCollideWithAnotherShortcut() throws {
    let toggle = try HotkeySpec.parse("ctrl+option+space")
    let hold = try HotkeySpec.parse("cmd+option+d")
    let pasteLast = try HotkeySpec.parse("cmd+option+v")
    let pasteOnly = PasteOnlyModifier.shift.stopShortcut(for: toggle)

    let cases: [(String, String)] = [
      ("ctrl+option+space", "dictation shortcut"),
      ("cmd+option+d", "hold-to-talk"),
      ("cmd+option+v", "last transcript"),
      ("ctrl+option+shift+space", "without sending"),
    ]
    for (text, expected) in cases {
      guard case .refused(let reason) = HoldPolicy.cancelHotkey(text, toggle: toggle, hold: hold,
                                                               pasteLast: pasteLast,
                                                               pasteOnly: pasteOnly) else {
        Issue.record("accepted \(text)")
        continue
      }
      #expect(reason.contains(expected), "\(text): \(reason)")
    }
  }

  @Test func aDistinctCancelShortcutIsAccepted() throws {
    let toggle = try HotkeySpec.parse("ctrl+option+space")
    let pasteOnly = PasteOnlyModifier.shift.stopShortcut(for: toggle)
    #expect(HoldPolicy.cancelHotkey("cmd+option+x", toggle: toggle, hold: nil,
                                    pasteLast: nil, pasteOnly: pasteOnly)
      == .ok(try HotkeySpec.parse("cmd+option+x")))
    #expect(HoldPolicy.cancelHotkey("f14", toggle: toggle, hold: nil, pasteLast: nil, pasteOnly: pasteOnly)
      == .ok(try HotkeySpec.parse("f14")))
  }

  @Test func theCustomCancelShortcutCannotBeTheHoldKey() throws {
    let cancel = try HotkeySpec.parse("cmd+option+x")
    guard case .refused(let reason) = HoldPolicy.hotkey("cmd+option+x", toggle: nil, pasteOnly: nil,
                                                        cancel: cancel) else {
      Issue.record("accepted the cancel shortcut"); return
    }
    #expect(reason.contains("cancels"))
    // Without a custom cancel key the same shortcut is fine.
    #expect(HoldPolicy.hotkey("cmd+option+x", toggle: nil, pasteOnly: nil)
      == .ok(try HotkeySpec.parse("cmd+option+x")))
  }

  @Test func aDistinctShortcutIsAccepted() throws {
    let toggle = try HotkeySpec.parse("ctrl+option+space")
    let pasteOnly = PasteOnlyModifier.shift.stopShortcut(for: toggle)
    #expect(HoldPolicy.hotkey("cmd+option+d", toggle: toggle, pasteOnly: pasteOnly)
      == .ok(try HotkeySpec.parse("cmd+option+d")))
    // A bare F-key is allowed too.
    #expect(HoldPolicy.hotkey("f13", toggle: toggle, pasteOnly: pasteOnly)
      == .ok(try HotkeySpec.parse("f13")))
  }
}
