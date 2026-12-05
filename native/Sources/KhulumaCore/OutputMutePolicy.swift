import Foundation

/// What a take does to the system output volume while it records
/// (Settings › Dictation › Other audio). The decisions only; `OutputMuter`
/// (the app) does the CoreAudio calls.
public enum AudioDucking: String, CaseIterable, Sendable {
  /// Leave the output alone.
  case off
  /// Turn the output down to `duckFactor` of what it was.
  case duck
  /// Silence the output outright.
  case mute

  /// How far ducking lowers the volume.
  public static let duckFactor: Float = 0.2

  /// The stored setting, with the older Bool as the fallback: a user who
  /// had "mute other audio" on stays muted until they choose otherwise.
  public static func stored(_ raw: String?, legacyMute: Bool) -> AudioDucking {
    if let raw, let choice = AudioDucking(rawValue: raw) { return choice }
    return legacyMute ? .mute : .off
  }

  /// The name shown in the picker.
  public var title: String {
    switch self {
    case .off: return "Off"
    case .duck: return "Duck to 20%"
    case .mute: return "Mute"
    }
  }
}

/// Whether and how to silence the system default output while a take
/// records, and when it is safe to put the sound back (Settings ›
/// Dictation › Mute other audio). The decisions only; `OutputMuter` (the
/// app) does the CoreAudio calls.
public enum OutputMutePolicy {
  public enum Plan: Equatable, Sendable {
    /// Nothing was done; the reason is logged.
    case none(reason: String)
    /// Set the device's mute property.
    case setMute
    /// Zero the main volume; put it back at `restore` afterwards.
    case zeroVolume(restore: Float)
    /// Lower the main volume to `to`; put it back at `restore` afterwards.
    case lowerVolume(to: Float, restore: Float)
  }

  /// Prefer the mute property; fall back to zeroing the volume when only
  /// that is settable. An already-muted (or already-silent) device is left
  /// alone: we would have nothing to restore to.
  public static func plan(muteSettable: Bool, currentlyMuted: Bool, volumeSettable: Bool, currentVolume: Float) -> Plan {
    if currentlyMuted { return .none(reason: "output is already muted") }
    if muteSettable { return .setMute }
    guard volumeSettable else { return .none(reason: "no mute or volume control on the output device") }
    if currentVolume <= 0.001 { return .none(reason: "output volume is already zero") }
    return .zeroVolume(restore: currentVolume)
  }

  /// Ducking keeps the output audible but quiet, so it always goes through
  /// the volume: a muted or already-silent device has nothing worth lowering.
  public static func duckPlan(volumeSettable: Bool, currentlyMuted: Bool, currentVolume: Float) -> Plan {
    if currentlyMuted { return .none(reason: "output is already muted") }
    guard volumeSettable else { return .none(reason: "no volume control on the output device") }
    if currentVolume <= 0.001 { return .none(reason: "output volume is already zero") }
    return .lowerVolume(to: currentVolume * AudioDucking.duckFactor, restore: currentVolume)
  }

  /// Restore only while the device is still in the state `applied` left it
  /// in. If the user unmuted it or raised the volume meanwhile, leave it:
  /// their choice stands.
  public static func shouldRestore(applied: Plan, nowMuted: Bool, nowVolume: Float) -> Bool {
    switch applied {
    case .setMute: return nowMuted
    case .zeroVolume: return nowVolume <= 0.001
    case .lowerVolume(let to, _): return !nowMuted && abs(nowVolume - to) <= 0.02
    case .none: return false
    }
  }
}
