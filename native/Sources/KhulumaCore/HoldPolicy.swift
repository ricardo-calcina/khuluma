import Foundation

/// Hold-to-talk: what releasing the hold key does to a take, and which
/// shortcuts may be bound to it (Settings › Dictation › Hold to talk).
public enum HoldPolicy {
  public enum Action: Equatable, Sendable {
    /// A tap: the take is thrown away.
    case discard
    /// Held long enough to mean it: finish after a short tail, so the last
    /// word is captured.
    case finish(tailMs: Int)
  }

  /// A second press this soon after a discarded tap starts a locked take.
  public static let doubleTapWindowMs: Double = 400

  /// Under 300 ms is a tap; longer finishes the take with a 200 ms tail.
  public static func onRelease(heldMs: Int) -> Action {
    heldMs < 300 ? .discard : .finish(tailMs: 200)
  }

  /// Releasing a locked (double-tapped) take keeps it recording, so nil means
  /// "nothing to do"; otherwise the plain release rule applies.
  public static func onRelease(heldMs: Int, locked: Bool) -> Action? {
    locked ? nil : onRelease(heldMs: heldMs)
  }

  /// Whether a press should start a locked take: only with double-tap lock on,
  /// and only when a discarded tap ended within the window (300 ms of this
  /// being a second press is the caller's timing, not ours).
  public static func lockOnPress(lockEnabled: Bool, nowMs: Double, lastTapReleaseMs: Double?) -> Bool {
    guard lockEnabled, let lastTapReleaseMs else { return false }
    let elapsed = nowMs - lastTapReleaseMs
    return elapsed >= 0 && elapsed <= doubleTapWindowMs
  }

  /// What `hotkey` decided: a parsed spec (nil = off), or why it refused.
  public enum Choice: Equatable, Sendable {
    case ok(HotkeySpec?)
    case refused(String)
  }

  /// The "Hold to talk" rule: "" turns it off; anything else must pass the
  /// app's hotkey rule and not collide with the dictation shortcut, the
  /// Control–Escape cancel, the custom cancel shortcut or the
  /// paste-without-sending stop shortcut.
  public static func hotkey(_ text: String, toggle: HotkeySpec?, pasteOnly: HotkeySpec?,
                            cancel: HotkeySpec? = nil) -> Choice {
    if text.isEmpty { return .ok(nil) }
    guard AppSettings.isValidHotkey(text), let spec = try? HotkeySpec.parse(text) else {
      return .refused("invalid hotkey; use a modifier and key, or F1–F20")
    }
    if spec == toggle {
      return .refused("\(spec.display) is the dictation shortcut; choose another")
    }
    if spec == (try? HotkeySpec.parse("ctrl+escape")) {
      return .refused("\(spec.display) cancels a take; choose another")
    }
    if let cancel, spec == cancel {
      return .refused("\(spec.display) cancels a take; choose another")
    }
    if let pasteOnly, spec == pasteOnly {
      return .refused("\(spec.display) pastes without sending; choose another")
    }
    return .ok(spec)
  }

  /// The "Cancel take" rule: "" turns it off; anything else must pass the
  /// app's hotkey rule and not collide with the other shortcuts.
  /// Control–Escape is refused because it already cancels a take.
  public static func cancelHotkey(_ text: String, toggle: HotkeySpec?, hold: HotkeySpec?,
                                  pasteLast: HotkeySpec?, pasteOnly: HotkeySpec?) -> Choice {
    if text.isEmpty { return .ok(nil) }
    guard AppSettings.isValidHotkey(text), let spec = try? HotkeySpec.parse(text) else {
      return .refused("invalid hotkey; use a modifier and key, or F1–F20")
    }
    if spec == (try? HotkeySpec.parse("ctrl+escape")) {
      return .refused("Control–Escape already cancels a take")
    }
    if spec == toggle {
      return .refused("\(spec.display) is the dictation shortcut; choose another")
    }
    if let hold, spec == hold {
      return .refused("\(spec.display) is the hold-to-talk key; choose another")
    }
    if let pasteLast, spec == pasteLast {
      return .refused("\(spec.display) pastes the last transcript; choose another")
    }
    if let pasteOnly, spec == pasteOnly {
      return .refused("\(spec.display) pastes without sending; choose another")
    }
    return .ok(spec)
  }
}
