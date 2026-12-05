import Foundation
import KhulumaCore

/// Every global shortcut the app binds, and when. The toggle (settings.json),
/// hold-to-talk and paste-last (Settings, when set) stay bound while the app
/// runs; cancel (Ctrl+Esc) and paste-without-sending only while a take
/// records, so those combinations stay free for other apps otherwise.
///
/// Nothing is re-registered mid-take or mid-start (that could drop the press
/// that stops the take): a change waiting then is applied by `applyPending`
/// when the take ends. A registration that fails keeps the old binding.
/// Main thread only.
final class HotkeyCoordinator {
  static let cancelKey = try! HotkeySpec.parse("ctrl+escape")

  struct Actions {
    var toggle: () -> Void = {}
    var holdPressed: () -> Void = {}
    var holdReleased: () -> Void = {}
    var cancel: () -> Void = {}
    var pasteOnly: () -> Void = {}
    var pasteLast: () -> Void = {}
  }

  var actions = Actions()
  /// A take is recording or starting: bindings wait.
  var isBusy: () -> Bool = { false }
  /// Settings' current hold-to-talk and paste-last shortcuts ("" = off).
  var holdText: () -> String = { "" }
  var pasteLastText: () -> String = { "" }
  /// Settings' own cancel shortcut ("" = off), bound only while a take records.
  var cancelText: () -> String = { "" }
  /// Reports a registration failure to the user.
  var fail: (String) -> Void = { _ in }

  private lazy var toggleKey = HotkeyMonitor { [weak self] in self?.actions.toggle() }
  /// Its press starts a `.hold` take, its release finishes or discards it.
  private lazy var holdKey = HotkeyMonitor(signature: 0x4B484C44 /* 'KHLD' */,
                                           onRelease: { [weak self] in self?.actions.holdReleased() }) { [weak self] in
    self?.actions.holdPressed()
  }
  private lazy var pasteLastKey = HotkeyMonitor(signature: 0x4B48504C /* 'KHPL' */) { [weak self] in
    self?.actions.pasteLast()
  }
  private lazy var cancelKey = HotkeyMonitor(signature: 0x4B48434E /* 'KHCN' */) { [weak self] in
    self?.actions.cancel()
  }
  /// Settings' cancel shortcut, beside the built-in Control–Escape.
  private lazy var customCancelKey = HotkeyMonitor(signature: 0x4B484358 /* 'KHCX' */) { [weak self] in
    self?.actions.cancel()
  }
  /// The toggle plus the chosen modifier (Shift by default) finishes a take
  /// and pastes without sending.
  private lazy var pasteOnlyKey = HotkeyMonitor(signature: 0x4B48504F /* 'KHPO' */) { [weak self] in
    self?.actions.pasteOnly()
  }
  /// A toggle change read while a take was recording, applied when it ends.
  private var pendingToggle: HotkeySpec?

  /// The toggle shortcut as bound now.
  var toggleBinding: HotkeySpec? { toggleKey.binding }

  // MARK: - The toggle

  /// Binds the toggle; if `spec` can't be registered the old binding stays.
  /// Returns whether `spec` is now bound.
  @discardableResult
  func registerToggle(_ spec: HotkeySpec) -> Bool {
    register(toggleKey, spec)
  }

  /// The toggle from freshly applied settings. Mid-take it waits (the latest
  /// settings win: a change back to the current key clears it); otherwise it
  /// is bound along with the other always-on keys.
  func adoptToggle(_ spec: HotkeySpec, onBound: () -> Void) {
    if isBusy() {
      pendingToggle = spec != toggleKey.binding ? spec : nil
      if let pendingToggle {
        Log.write("settings: hotkey change to \(pendingToggle.display) waits for the current take to end")
      }
      return
    }
    pendingToggle = nil
    if registerToggle(spec) { onBound() }
    syncAlwaysOnKeys()
  }

  /// Settings with an unusable toggle: nothing waits; the other keys still follow Settings.
  func adoptInvalidToggle() {
    pendingToggle = nil
    syncAlwaysOnKeys()
  }

  /// Once a take ends: a toggle change that waited, then the other keys.
  func applyPending() {
    guard !isBusy() else { return }
    if let spec = pendingToggle {
      pendingToggle = nil
      if registerToggle(spec) { Log.write("settings: hotkey changed to \(spec.display)") }
    }
    syncAlwaysOnKeys()
  }

  /// Why `value` can't become the toggle (it is already hold-to-talk or
  /// paste-last), or nil.
  func toggleConflict(_ value: String) -> String? {
    guard let spec = try? HotkeySpec.parse(value) else { return nil }
    if let hold = holdKey.binding ?? (try? HotkeySpec.parse(holdText())), spec == hold {
      return "\(hold.display) is your hold-to-talk shortcut; clear it or choose another"
    }
    if let last = pasteLastKey.binding ?? (try? HotkeySpec.parse(pasteLastText())), spec == last {
      return "\(last.display) is your paste-last-dictation shortcut; clear it or choose another"
    }
    if let cancel = try? HotkeySpec.parse(cancelText()), spec == cancel {
      return "\(cancel.display) is your cancel-recording shortcut; clear it or choose another"
    }
    return nil
  }

  /// Binds `value` as the toggle before it is saved; throws (binding nothing)
  /// if it can't be. Returns what to restore if the save then fails.
  func bindToggleForSave(_ value: String, configured: String?) throws -> HotkeySpec? {
    let previous = toggleKey.binding ?? (try? HotkeySpec.parse(configured ?? ""))
    try toggleKey.register(HotkeySpec.parse(value))
    return previous
  }

  // MARK: - Hold-to-talk and paste-last

  /// Binds or unbinds hold-to-talk and paste-last from Settings. Never
  /// mid-take or mid-start (`applyPending` picks a change up then).
  func syncAlwaysOnKeys() {
    guard !isBusy() else { return }
    sync(holdKey, holdText())
    sync(pasteLastKey, pasteLastText())
  }

  /// Settings validates before storing; an unparseable leftover just leaves
  /// the key unbound.
  private func sync(_ monitor: HotkeyMonitor, _ text: String) {
    guard !text.isEmpty else {
      if monitor.binding != nil { monitor.unregister() }
      return
    }
    guard let spec = try? HotkeySpec.parse(text) else {
      monitor.unregister()
      return
    }
    register(monitor, spec)
  }

  /// While Settings records a new shortcut, every always-on key is off so
  /// the press reaches the recorder; afterwards they come back.
  /// `restoreToggle` is the toggle to bind again (nil while still starting).
  func suspendForRecording(_ recording: Bool, restoreToggle: String?) {
    if recording {
      toggleKey.unregister()
      holdKey.unregister()
      pasteLastKey.unregister()
      customCancelKey.unregister()
      return
    }
    if toggleKey.binding == nil, let text = restoreToggle, let spec = try? HotkeySpec.parse(text) {
      registerToggle(spec)
    }
    syncAlwaysOnKeys()
  }

  // MARK: - While recording

  /// Binds cancel and, for toggle takes, paste-without-sending. A key that
  /// can't be bound is only unavailable for this take.
  func bindTakeKeys(mode: TakeMode, pasteOnlyModifier: PasteOnlyModifier) {
    let cancel = Self.cancelKey
    do {
      // A toggle bound to the same keys already stops the take.
      if toggleKey.binding != cancel { try cancelKey.register(cancel) }
    } catch {
      Log.write("hotkey: \(cancel.display) to cancel is unavailable this take: \(error.localizedDescription)")
    }
    let pasteOnlyCombo = mode == .toggle ? toggleKey.binding.flatMap { pasteOnlyModifier.stopShortcut(for: $0) } : nil
    if let custom = try? HotkeySpec.parse(cancelText()), custom != cancel {
      let clash: String? = custom == toggleKey.binding ? "the dictation shortcut"
        : custom == holdKey.binding ? "the hold-to-talk shortcut"
        : custom == pasteOnlyCombo ? "the paste-without-sending shortcut" : nil
      if let clash {
        Log.write("hotkey: \(custom.display) to cancel is skipped this take (it is \(clash))")
      } else {
        do { try customCancelKey.register(custom) } catch {
          Log.write("hotkey: \(custom.display) to cancel is unavailable this take: \(error.localizedDescription)")
        }
      }
    }
    if mode == .toggle, let pasteOnly = pasteOnlyCombo {
      do { try pasteOnlyKey.register(pasteOnly) } catch {
        Log.write("hotkey: \(pasteOnly.display) to paste without sending is unavailable this take: \(error.localizedDescription)")
      }
    }
  }

  func unbindTakeKeys() {
    cancelKey.unregister()
    customCancelKey.unregister()
    pasteOnlyKey.unregister()
  }

  // MARK: -

  @discardableResult
  private func register(_ monitor: HotkeyMonitor, _ spec: HotkeySpec) -> Bool {
    do {
      try monitor.register(spec)
      return true
    } catch {
      let kept = monitor.binding.map { "; keeping \($0.display)" } ?? ""
      fail("\(error.localizedDescription)\(kept)")
      return false
    }
  }
}
