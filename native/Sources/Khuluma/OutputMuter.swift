import CoreAudio
import Foundation
import KhulumaCore

/// Silences the system default output while a take records (Settings ›
/// Dictation › Mute other audio). What it applied is kept in defaults, so a
/// crash can't leave the Mac silent: `restorePending()` at launch puts it
/// back by the same rule. Restore always targets the device that was muted,
/// never whatever happens to be default then.
final class OutputMuter {
  private struct Applied: Codable {
    enum Method: String, Codable { case mute, volume }
    var deviceID: UInt32
    var uid: String
    var method: Method
    /// The volume to put back (method .volume only).
    var volume: Float
  }

  private let defaults: UserDefaults
  private static let recordKey = "outputMuteApplied"
  private var applied: Applied?

  init(defaults: UserDefaults = AppRuntimePaths.defaults) {
    self.defaults = defaults
  }

  /// Mutes the default output per `OutputMutePolicy`. One mute at a time; a
  /// second call while muted does nothing.
  func mute() {
    guard applied == nil, persisted() == nil else { return }
    guard let device = Self.defaultOutput(), let uid = Self.uid(of: device) else {
      Log.write("mute: skipped (no default output device)")
      return
    }
    let muteAddress = Self.muteAddress
    let muteSettable = CoreAudioProperty.isSettable(device, muteAddress)
    let muted = CoreAudioProperty.uint32(device, muteAddress) == 1
    let volumeAddress = Self.volumeAddress(for: device)
    let volumeSettable = volumeAddress != nil
    let volume = volumeAddress.flatMap { CoreAudioProperty.float(device, $0) } ?? 0
    switch OutputMutePolicy.plan(muteSettable: muteSettable, currentlyMuted: muted,
                                 volumeSettable: volumeSettable, currentVolume: volume) {
    case .none(let reason):
      Log.write("mute: skipped (\(reason))")
    case .setMute:
      guard CoreAudioProperty.set(device, muteAddress, UInt32(1)) else {
        Log.write("mute: could not mute \(uid)")
        return
      }
      save(Applied(deviceID: device, uid: uid, method: .mute, volume: volume))
      Log.write("mute: muted \(uid)")
    case .zeroVolume(let restore):
      guard let address = volumeAddress, CoreAudioProperty.set(device, address, Float(0)) else {
        Log.write("mute: could not zero the volume of \(uid)")
        return
      }
      save(Applied(deviceID: device, uid: uid, method: .volume, volume: restore))
      Log.write("mute: zeroed \(uid) (was \(String(format: "%.2f", restore)))")
    }
  }

  /// Puts the device's sound back, unless the user changed it meanwhile.
  /// Idempotent.
  func restore() {
    guard let applied = take() else { return }
    restore(applied)
  }

  /// At launch: a previous run that crashed mid-take may have left the
  /// output muted. Replay the same restore rule, then drop the record.
  func restorePending() {
    guard applied == nil, let record = takePersisted() else { return }
    restore(record)
  }

  private func restore(_ applied: Applied) {
    guard let device = Self.device(uid: applied.uid) ?? Self.device(id: applied.deviceID) else {
      Log.write("mute: the muted device (\(applied.uid)) is gone; nothing to restore")
      return
    }
    let muteAddress = Self.muteAddress
    let nowMuted = CoreAudioProperty.uint32(device, muteAddress) == 1
    let volumeAddress = Self.volumeAddress(for: device)
    let nowVolume = volumeAddress.flatMap { CoreAudioProperty.float(device, $0) } ?? 0
    let plan: OutputMutePolicy.Plan = applied.method == .mute ? .setMute : .zeroVolume(restore: applied.volume)
    guard OutputMutePolicy.shouldRestore(applied: plan, nowMuted: nowMuted, nowVolume: nowVolume) else {
      Log.write("mute: left \(applied.uid) alone (changed while muted)")
      return
    }
    switch applied.method {
    case .mute:
      guard CoreAudioProperty.set(device, muteAddress, UInt32(0)) else {
        Log.write("mute: could not unmute \(applied.uid)")
        return
      }
    case .volume:
      guard let address = volumeAddress, CoreAudioProperty.set(device, address, applied.volume) else {
        Log.write("mute: could not restore the volume of \(applied.uid)")
        return
      }
    }
    Log.write("mute: restored \(applied.uid)")
  }

  // MARK: Record

  private func save(_ record: Applied) {
    applied = record
    defaults.set(try? JSONEncoder().encode(record), forKey: Self.recordKey)
  }

  /// Clears the in-memory and persisted record, returning what was applied.
  private func take() -> Applied? {
    defer { defaults.removeObject(forKey: Self.recordKey) }
    if let applied { self.applied = nil; return applied }
    return takePersisted()
  }

  private func takePersisted() -> Applied? {
    defer { defaults.removeObject(forKey: Self.recordKey) }
    return persisted()
  }

  private func persisted() -> Applied? {
    guard let data = defaults.data(forKey: Self.recordKey) else { return nil }
    return try? JSONDecoder().decode(Applied.self, from: data)
  }

  // MARK: CoreAudio

  private static let muteAddress = CoreAudioProperty.address(kAudioDevicePropertyMute,
                                                              scope: kAudioDevicePropertyScopeOutput)

  /// The main-element volume scalar, else the virtual main volume.
  private static func volumeAddress(for device: AudioDeviceID) -> AudioObjectPropertyAddress? {
    let scalar = CoreAudioProperty.address(kAudioDevicePropertyVolumeScalar, scope: kAudioDevicePropertyScopeOutput)
    if CoreAudioProperty.isSettable(device, scalar) { return scalar }
    // The virtual main volume ('vvol'), for devices without a per-channel
    // volume (the constant isn't in this SDK's Swift overlay).
    let virtual = CoreAudioProperty.address(AudioObjectPropertySelector(0x7676_6F6C), scope: kAudioDevicePropertyScopeOutput)
    return CoreAudioProperty.isSettable(device, virtual) ? virtual : nil
  }

  private static func defaultOutput() -> AudioDeviceID? {
    CoreAudioProperty.systemDevice(kAudioHardwarePropertyDefaultOutputDevice)
  }

  private static func uid(of device: AudioDeviceID) -> String? {
    CoreAudioProperty.string(device, kAudioDevicePropertyDeviceUID)
  }

  private static func device(uid: String) -> AudioDeviceID? {
    CoreAudioProperty.allDevices().first { self.uid(of: $0) == uid }
  }

  private static func device(id: AudioDeviceID) -> AudioDeviceID? {
    CoreAudioProperty.allDevices().contains(id) ? id : nil
  }
}
