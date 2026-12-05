import CoreAudio
import Foundation
import KhulumaCore

/// Silences or turns down (ducks) the system default output while a take
/// records (Settings › Recording › Other audio while recording). What it applied is kept in defaults, so a
/// crash can't leave the Mac silent: `restorePending()` at launch puts it
/// back by the same rule. Restore always targets the device that was muted,
/// never whatever happens to be default then.
final class OutputMuter {
  private struct Applied: Codable {
    enum Method: String, Codable { case mute, volume, duck }
    var deviceID: UInt32
    var uid: String
    var method: Method
    /// The volume to put back (methods .volume and .duck).
    var volume: Float
    /// The lowered level set by .duck; absent in older records.
    var duckedTo: Float?

    /// What was applied, as the policy's plan, for `shouldRestore`.
    var plan: OutputMutePolicy.Plan {
      switch method {
      case .mute: return .setMute
      case .volume: return .zeroVolume(restore: volume)
      case .duck: return .lowerVolume(to: duckedTo ?? 0, restore: volume)
      }
    }
  }

  private let defaults: UserDefaults
  private static let recordKey = "outputMuteApplied"
  private var applied: Applied?

  init(defaults: UserDefaults = AppRuntimePaths.defaults) {
    self.defaults = defaults
  }

  /// Mutes the default output per `OutputMutePolicy`. One mute or duck at
  /// a time; a second call while applied does nothing.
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
    case .lowerVolume:
      // `plan` never lowers; only `duckPlan` does.
      break
    }
  }

  /// Turns the default output down per `OutputMutePolicy.duckPlan`. Shares
  /// the one record with `mute`, so only one of them applies at a time.
  func duck() {
    guard applied == nil, persisted() == nil else { return }
    guard let device = Self.defaultOutput(), let uid = Self.uid(of: device) else {
      Log.write("duck: skipped (no default output device)")
      return
    }
    let muted = CoreAudioProperty.uint32(device, Self.muteAddress) == 1
    let volumeAddress = Self.volumeAddress(for: device)
    let volume = volumeAddress.flatMap { CoreAudioProperty.float(device, $0) } ?? 0
    switch OutputMutePolicy.duckPlan(volumeSettable: volumeAddress != nil, currentlyMuted: muted, currentVolume: volume) {
    case .none(let reason):
      Log.write("duck: skipped (\(reason))")
    case .lowerVolume(let to, let restore):
      guard let address = volumeAddress, CoreAudioProperty.set(device, address, to) else {
        Log.write("duck: could not lower the volume of \(uid)")
        return
      }
      // Read back: the device may round the level, and restore compares to it.
      let set = CoreAudioProperty.float(device, address) ?? to
      save(Applied(deviceID: device, uid: uid, method: .duck, volume: restore, duckedTo: set))
      Log.write("duck: lowered \(uid) to \(String(format: "%.2f", set)) (was \(String(format: "%.2f", restore)))")
    case .setMute, .zeroVolume:
      break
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
      let tag = applied.method == .duck ? "duck" : "mute"
      Log.write("\(tag): the \(applied.method == .duck ? "ducked" : "muted") device (\(applied.uid)) is gone; nothing to restore")
      return
    }
    let muteAddress = Self.muteAddress
    let nowMuted = CoreAudioProperty.uint32(device, muteAddress) == 1
    let volumeAddress = Self.volumeAddress(for: device)
    let nowVolume = volumeAddress.flatMap { CoreAudioProperty.float(device, $0) } ?? 0
    let tag = applied.method == .duck ? "duck" : "mute"
    guard OutputMutePolicy.shouldRestore(applied: applied.plan, nowMuted: nowMuted, nowVolume: nowVolume) else {
      Log.write("\(tag): left \(applied.uid) alone (changed while \(applied.method == .duck ? "ducked" : "muted"))")
      return
    }
    switch applied.method {
    case .mute:
      guard CoreAudioProperty.set(device, muteAddress, UInt32(0)) else {
        Log.write("mute: could not unmute \(applied.uid)")
        return
      }
    case .volume, .duck:
      guard let address = volumeAddress, CoreAudioProperty.set(device, address, applied.volume) else {
        Log.write("\(tag): could not restore the volume of \(applied.uid)")
        return
      }
    }
    Log.write("\(tag): restored \(applied.uid)")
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
