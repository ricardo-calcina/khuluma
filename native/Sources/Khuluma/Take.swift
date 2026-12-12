import AppKit
import Foundation
import KhulumaCore

/// How the take was started: a toggle press, or the hold-to-talk key.
enum TakeMode {
  case toggle, hold
}

/// A recording in progress, and what it carries into processing.
struct Take {
  /// Tells takes apart, so a delayed hold-release finish can't stop the
  /// next take.
  let id: UUID
  var mode: TakeMode = .toggle
  let hotkeyAt: Double
  let startedAt: Double
  let startedEpochMs: Int
  let startupMs: Int
  let originalApp: NSRunningApplication?
  /// Khuluma was in front at the hotkey, so `originalApp` is the app before
  /// it and must be re-activated for delivery.
  let retargeted: Bool
  /// Settings read while recording, so each take uses the current
  /// settings.json (e.g. after a Settings change), not launch-time values.
  let settings: SettingsFetch?
  /// The start chime: played once, when capture is confirmed.
  let chime: OneShot
  /// Stopped with the paste-only shortcut: paste, never send.
  var pasteOnly = false
  /// "Transcribe while recording" side-band, when it was on at take start.
  var live: LiveTake?
  /// "Skip silent takes" as it was at take start.
  var silenceGate = false
  var cloudCleanup = false
  /// Started by a hold-key double-tap: releasing the key doesn't end it.
  var locked = false
  /// On-screen spelling hints, read in the background from take start
  /// (nil when the setting was off or Accessibility isn't allowed).
  var hints: ScreenContext.Hints?

  func delivery(_ base: Delivery) -> Delivery {
    let delivery = retargeted ? base.restoringOriginalApp() : base
    return pasteOnly ? delivery.withoutSending() : delivery
  }

  /// The take's delivery with `inline.app_rules` applied — the target is
  /// the app the paste will reach: `originalApp` when the delivery
  /// re-activates it (restore or retargeted), else the frontmost app read
  /// by the caller just before the plan is built. Fallback-default safety
  /// always wins over a rule; paste-only still wins over everything.
  /// Returns the `rule=` log value when a rule matched.
  func ruledDelivery(_ config: AppConfig,
                     frontmostBundleID: () -> String?) -> (Delivery, rule: String?) {
    var delivery = config.delivery
    var rule: String?
    if !config.usingFallbackDefaults {
      let reactivates = (delivery.pasteTarget == "restore" || retargeted)
      let bundleID = reactivates ? (originalApp?.bundleIdentifier ?? frontmostBundleID())
                                 : frontmostBundleID()
      let resolved = AppRules.autosend(bundleID: bundleID, default: delivery.autosend,
                                       rules: config.inline.appRules)
      if resolved.matched {
        delivery = delivery.withAutosend(resolved.autosend)
        rule = resolved.autosend ? "send" : "nosend"
      }
    }
    return (self.delivery(delivery), rule)
  }
}

/// A take stopped for Quit whose audio couldn't be written yet.
struct UnsavedTake {
  let samples: [Float]
  let takeId: String
  let startedEpochMs: Int
  let startupMs: Int
  let app: String?
  /// Its spool file is removed once the recovered copy is safely written.
  let live: LiveTake?
}

/// The settings (settings.json), read in the background while recording.
final class SettingsFetch: @unchecked Sendable {
  enum Outcome {
    case loaded(settings: AppSettings, config: AppConfig)
    /// Not read in time.
    case unavailable(String)
  }

  private let done = DispatchGroup()
  private var outcome: Outcome = .unavailable("settings unavailable")

  init(queue: DispatchQueue, load: @escaping () -> (settings: AppSettings, config: AppConfig)) {
    done.enter()
    queue.async {
      let resolved = load()
      self.outcome = .loaded(settings: resolved.settings, config: resolved.config)
      self.done.leave()
    }
  }

  func wait(timeout: TimeInterval) -> Outcome {
    guard done.wait(timeout: .now() + timeout) == .success else { return .unavailable("timed out reading settings") }
    return outcome
  }
}
