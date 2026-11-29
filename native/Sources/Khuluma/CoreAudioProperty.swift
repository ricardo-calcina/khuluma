import CoreAudio
import Foundation

/// Typed reads and writes of CoreAudio object properties, shared by the
/// input list (`AudioInputDevices`) and the output mute (`OutputMuter`).
/// Every call is synchronous and returns nil/false on any CoreAudio error.
enum CoreAudioProperty {
  static let system = AudioObjectID(kAudioObjectSystemObject)

  static func address(_ selector: AudioObjectPropertySelector,
                      scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
  }

  /// A fixed-size value (UInt32, Float32, AudioDeviceID, ...).
  static func value<T>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, initial: T) -> T? {
    var address = address
    var value = initial
    var size = UInt32(MemoryLayout<T>.size)
    guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
    return value
  }

  static func uint32(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> UInt32? {
    value(object, address, initial: UInt32(0))
  }

  static func uint32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
    uint32(object, address(selector))
  }

  static func float(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Float? {
    value(object, address, initial: Float(0))
  }

  /// A CFString property. CoreAudio follows the Create Rule here: the
  /// caller owns the returned reference, so it is taken retained (balanced).
  static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    var address = address(selector)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
    return value.takeRetainedValue() as String
  }

  /// A device-id property of the system object (default input or output),
  /// nil when unknown.
  static func systemDevice(_ selector: AudioObjectPropertySelector) -> AudioDeviceID? {
    guard let device = value(system, address(selector), initial: AudioDeviceID(kAudioObjectUnknown)),
          device != kAudioObjectUnknown else { return nil }
    return device
  }

  /// Every audio device, in system order.
  static func allDevices() -> [AudioDeviceID] {
    var address = address(kAudioHardwarePropertyDevices)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
    var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
    return Array(ids.prefix(Int(size) / MemoryLayout<AudioDeviceID>.size))
  }

  static func isSettable(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Bool {
    var address = address
    var settable = DarwinBoolean(false)
    return AudioObjectIsPropertySettable(object, &address, &settable) == noErr && settable.boolValue
  }

  static func set<T>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ value: T) -> Bool {
    var address = address
    var copy = value
    return AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<T>.size), &copy) == noErr
  }
}
