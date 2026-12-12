import AVFoundation
import Foundation
import os

/// Pure format and buffer-handoff helpers for `AVAudioSinkNode` capture.
/// Keeping these in `KhulumaCore` makes format normalization and real-time
/// `AudioBufferList` copying directly unit-testable without touching hardware.
public enum CaptureAudioFormat {
  // Input starvation is normal between render callbacks, even with no output
  // during priming. A live source never deliberately signals end-of-stream.
  public static func accepts(_ status: AVAudioConverterOutputStatus, error: NSError?) -> Bool {
    error == nil && (status == .haveData || status == .inputRanDry)
  }

  /// Returns a standard Float32 non-interleaved format suitable for connecting
  /// `AVAudioInputNode` to `AVAudioSinkNode`, preserving `format`'s sample rate,
  /// channel count and layout. Returns `nil` when `format` is unusable.
  public static func sinkConnectionFormat(for format: AVAudioFormat) -> AVAudioFormat? {
    guard format.sampleRate > 0, format.channelCount > 0 else { return nil }
    if format.commonFormat == .pcmFormatFloat32, !format.isInterleaved {
      return format
    }
    if format.channelCount <= 2 {
      return AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: format.channelCount)
    }
    if let layout = format.channelLayout {
      return AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channelLayout: layout)
    }
    let discreteTag = kAudioChannelLayoutTag_DiscreteInOrder | format.channelCount
    guard let layout = AVAudioChannelLayout(layoutTag: discreteTag) else { return nil }
    return AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channelLayout: layout)
  }
}

/// Pre-allocated pool of `AVAudioPCMBuffer` instances for copying audio off
/// CoreAudio's real-time I/O thread without steady-state heap allocations.
public final class CaptureBufferPool: @unchecked Sendable {
  public static let defaultSlotCount = 16
  public static let defaultFrameCapacity: AVAudioFrameCount = 4096

  public let format: AVAudioFormat
  public let maxSlots: Int
  private let storage: OSAllocatedUnfairLock<[AVAudioPCMBuffer]>

  public init(format: AVAudioFormat, initialSlots: Int = defaultSlotCount,
              frameCapacity: AVAudioFrameCount = defaultFrameCapacity,
              maxSlots: Int = defaultSlotCount) {
    self.format = format
    self.maxSlots = max(1, maxSlots)
    var buffers: [AVAudioPCMBuffer] = []
    buffers.reserveCapacity(self.maxSlots)
    for _ in 0..<min(max(0, initialSlots), self.maxSlots) {
      if let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(1, frameCapacity)) {
        buffers.append(buffer)
      }
    }
    storage = OSAllocatedUnfairLock(uncheckedState: buffers)
  }

  /// Current number of free buffers sitting in the pool (for tests and diagnostics).
  public var availableCount: Int {
    storage.withLockUnchecked { $0.count }
  }

  /// Copies `frameCount` frames from `inputData` into a pooled buffer (or a
  /// fresh fallback buffer if the pool is temporarily empty or undersized so
  /// speech is never dropped). Returns `nil` if `frameCount == 0` or the buffer
  /// list shape doesn't match `format`.
  public func copy(from inputData: UnsafePointer<AudioBufferList>,
                   frameCount: AVAudioFrameCount) -> AVAudioPCMBuffer? {
    guard frameCount > 0 else { return nil }
    let srcList = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
    guard srcList.count > 0 else { return nil }

    guard let buffer = acquire(minimumFrames: frameCount) else { return nil }
    let dstList = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
    guard srcList.count == dstList.count else {
      recycle(buffer)
      return nil
    }
    let bytesPerFrame = Int(format.streamDescription.pointee.mBytesPerFrame)
    guard bytesPerFrame > 0 else {
      recycle(buffer)
      return nil
    }
    let expectedBytes = Int(frameCount) * bytesPerFrame
    for index in 0..<srcList.count {
      let src = srcList[index], dst = dstList[index]
      guard src.mNumberChannels == dst.mNumberChannels,
            Int(src.mDataByteSize) >= expectedBytes,
            let srcData = src.mData, let dstData = dst.mData else {
        recycle(buffer)
        return nil
      }
      memcpy(dstData, srcData, expectedBytes)
    }
    buffer.frameLength = frameCount
    return buffer
  }

  /// Returns a buffer to the pool once conversion has finished.
  public func recycle(_ buffer: AVAudioPCMBuffer) {
    guard buffer.format == format else { return }
    storage.withLockUnchecked { buffers in
      guard buffers.count < maxSlots else { return }
      buffer.frameLength = 0
      buffers.append(buffer)
    }
  }

  private func acquire(minimumFrames: AVAudioFrameCount) -> AVAudioPCMBuffer? {
    let pooled: AVAudioPCMBuffer? = storage.withLockUnchecked { buffers in
      guard let index = buffers.lastIndex(where: { $0.frameCapacity >= minimumFrames }) else { return nil }
      return buffers.remove(at: index)
    }
    if let pooled {
      return pooled
    }
    return AVAudioPCMBuffer(pcmFormat: format, frameCapacity: minimumFrames)
  }
}

/// Per-tap accounting under the sink lock. Allow transient stalls beyond the
/// preallocated pool, bounding both dispatch work and queued Float32 payload.
public struct CaptureBacklog: Sendable {
  private var blocks = 0
  private var bytes = 0

  public init() {}

  public mutating func reserve(bytes size: Int) -> Bool {
    guard blocks < 1024, size > 0, size <= 32 * 1024 * 1024 - bytes else { return false }
    blocks += 1
    bytes += size
    return true
  }

  public mutating func release(bytes size: Int) {
    blocks -= 1
    bytes -= size
  }
}
