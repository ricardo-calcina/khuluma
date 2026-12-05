import Foundation
import KhulumaCore

/// What a take optionally does to the rest of the Mac while it records
/// (Settings › Recording › While recording): mutes or ducks the output after
/// the start chime and keeps the Mac awake. Owned by AppController; `end` is
/// idempotent so every take-ending path makes the one call.
final class RecordingEnvironment {
  private let muter: OutputMuter
  private var activity: NSObjectProtocol?
  /// Mute or duck applied for this take, to restore at `end`.
  private var applied = false
  private var takeID: UUID?

  init(muter: OutputMuter = OutputMuter()) {
    self.muter = muter
  }

  /// A previous run that crashed mid-take may have left the output muted or ducked.
  func restoreAfterLaunch() {
    muter.restorePending()
  }

  /// Called once the take exists, on main.
  func begin(takeID: UUID, keepAwake: Bool) {
    self.takeID = takeID
    if keepAwake, activity == nil {
      activity = ProcessInfo.processInfo.beginActivity(
        options: [.idleSystemSleepDisabled], reason: "Khuluma is recording")
    }
  }

  /// Mutes or ducks other audio for this take; ignored once the take has
  /// ended, and for `.off`.
  func apply(_ mode: AudioDucking, takeID: UUID) {
    guard self.takeID == takeID, !applied, mode != .off else { return }
    applied = true
    switch mode {
    case .off: break
    case .duck: muter.duck()
    case .mute: muter.mute()
    }
  }

  /// Ends the mute or duck and the wake block. Safe to call from every
  /// take-ending path, and again.
  func end() {
    takeID = nil
    if let activity {
      ProcessInfo.processInfo.endActivity(activity)
      self.activity = nil
    }
    if applied {
      applied = false
      muter.restore()
    }
  }
}
