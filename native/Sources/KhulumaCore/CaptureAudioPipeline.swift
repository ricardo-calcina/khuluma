import AVFoundation
import Darwin
import Foundation

/// Pure format helpers for `AVAudioSinkNode` capture, unit-testable without
/// touching hardware.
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

/// Wakes the thread that drains a `CaptureRing`. A Mach semaphore: a signal
/// is one kernel call that never blocks, allocates, or takes a user-space
/// lock, so CoreAudio's real-time thread may send it. Signals sent while the
/// drain thread is busy are counted, so a wake-up is never lost.
public final class CaptureSignal: @unchecked Sendable {
  /// The semaphore's port name: a plain integer the audio thread can use
  /// without touching this object.
  public let port: semaphore_t

  public init() {
    var port = semaphore_t()
    let status = semaphore_create(mach_task_self_, &port, SYNC_POLICY_FIFO, 0)
    precondition(status == KERN_SUCCESS, "semaphore_create failed (\(status))")
    self.port = port
  }

  deinit { semaphore_destroy(mach_task_self_, port) }

  public func signal() { semaphore_signal(port) }

  /// Blocks until signalled.
  public func wait() {
    while semaphore_wait(port) == KERN_ABORTED {}
  }

  /// Blocks until signalled or `seconds` pass; true when signalled.
  public func wait(seconds: Double) -> Bool {
    let whole = max(0, seconds.rounded(.down))
    let time = mach_timespec_t(tv_sec: UInt32(whole), tv_nsec: clock_res_t((max(0, seconds) - whole) * 1e9))
    return semaphore_timedwait(port, time) == KERN_SUCCESS
  }
}

/// A preallocated single-producer, single-consumer ring of raw Float32
/// frames between CoreAudio's real-time thread (the producer: the sink
/// callback) and the thread that converts them to 16 kHz (the consumer).
///
/// The producer's path (`receive`, `write`) allocates nothing, takes no
/// lock, and calls no Objective-C or Swift runtime function: it reads only
/// `let` properties, copies with `memmove` into storage allocated and
/// touched before capture starts, publishes with lock-free `OSAtomic`
/// barrier operations, and wakes the consumer with one Mach
/// `semaphore_signal`. (`Synchronization.Atomic` needs macOS 15; the
/// package targets 14.)
///
/// A block that doesn't fit (`overflow`) or doesn't match the format
/// (`malformed`) latches a fault and is refused, as is every later block,
/// until the next `arm`. Blocks accepted before the fault stay readable in
/// order, so the consumer converts them and then reports the fault.
///
/// Consumer-side calls (`arm`, `disarm`, `read`, `fault`) must come from one
/// thread at a time; `disarm` may also come from the consumer while it reads.
public final class CaptureRing: @unchecked Sendable {
  public enum Fault: Equatable, Sendable {
    /// A block of `frames` arrived while `queued` frames were still unread.
    case overflow(frames: Int, queued: Int)
    /// A block's buffer list had `buffers` buffers or the wrong shape.
    case malformed(frames: Int, buffers: Int)
  }

  public enum WriteResult: Equatable, Sendable {
    /// Copied and published.
    case accepted
    /// Not armed, already faulted, or empty: nothing happened.
    case ignored
    /// This block latched a fault: it and every later block are refused.
    case faulted
  }

  /// How long the consumer may stall before capture stops. The old limit of
  /// 1024 queued blocks was 10.9 s at the built-in microphone's 512-frame,
  /// 48 kHz blocks (but 2.7 s at 128-frame blocks and 87 s at 4096); this
  /// holds the same time whatever the block size.
  public static let stallSeconds = 20.0
  /// The old queue's byte limit, kept as the ceiling for many-channel inputs.
  public static let maxBytes = 32 << 20
  /// A floor far above CoreAudio's usual I/O buffer sizes (a few thousand
  /// frames), for inputs with so many channels that `maxBytes` binds.
  public static let minimumFrames = 1 << 16

  /// Frames a ring holds for `sampleRate` and `channels`: `stallSeconds` of
  /// input, capped at `maxBytes`, never fewer than `minimumFrames`.
  public static func capacity(sampleRate: Double, channels: Int) -> Int {
    let wanted = Int((max(0, sampleRate) * stallSeconds).rounded(.up))
    let fitting = maxBytes / (max(1, channels) * MemoryLayout<Float>.size)
    return max(minimumFrames, min(wanted, fitting))
  }

  public let format: AVAudioFormat
  /// In frames.
  public let capacity: Int
  /// One plane per `AudioBuffer`: each channel when non-interleaved.
  private let planes: Int
  /// Samples per frame within a plane: 1, or every channel when interleaved.
  private let samplesPerFrame: Int
  private let storage: UnsafeMutablePointer<Float>
  private let storageCount: Int
  /// Frames published (producer-owned), consumed (consumer-owned), producers
  /// inside `write`, and a fault's details, each counter on its own 128-byte line.
  private let counters: UnsafeMutablePointer<Int64>
  private var written: UnsafeMutablePointer<Int64> { counters }
  private var consumed: UnsafeMutablePointer<Int64> { counters + 16 }
  private var busy: UnsafeMutablePointer<Int64> { counters + 32 }
  private var faultFrames: UnsafeMutablePointer<Int64> { counters + 48 }
  private var faultDetail: UnsafeMutablePointer<Int64> { counters + 49 }
  private let state: UnsafeMutablePointer<UInt32>
  private static let armedBit: UInt32 = 1
  private static let overflowBit: UInt32 = 2
  private static let malformedBit: UInt32 = 4
  /// Kept so the semaphore outlives every callback that can signal `wakePort`.
  private let wake: CaptureSignal?
  private let wakePort: semaphore_t?

  /// Nil unless `format` is Float32 PCM with a rate and channels. `capacity`
  /// defaults to `capacity(sampleRate:channels:)`; `wake` is signalled after
  /// each accepted block and on a fault.
  public init?(format: AVAudioFormat, capacity: Int? = nil, wake: CaptureSignal? = nil) {
    guard format.commonFormat == .pcmFormatFloat32, format.channelCount > 0, format.sampleRate > 0 else { return nil }
    let channels = Int(format.channelCount)
    let frames = capacity ?? Self.capacity(sampleRate: format.sampleRate, channels: channels)
    guard frames > 0 else { return nil }
    self.format = format
    self.capacity = frames
    planes = format.isInterleaved ? 1 : channels
    samplesPerFrame = format.isInterleaved ? channels : 1
    storageCount = frames * channels
    storage = .allocate(capacity: storageCount)
    storage.initialize(repeating: 0, count: storageCount)
    counters = .allocate(capacity: 64)
    counters.initialize(repeating: 0, count: 64)
    state = .allocate(capacity: 1)
    state.initialize(to: 0)
    self.wake = wake
    wakePort = wake?.port
  }

  deinit {
    storage.deallocate()
    counters.deallocate()
    state.deallocate()
  }

  // MARK: Producer (CoreAudio's real-time thread)

  /// The sink callback: `write`, then wake the consumer unless nothing happened.
  @inline(__always)
  public func receive(_ list: UnsafePointer<AudioBufferList>, frameCount: AVAudioFrameCount) {
    if write(list, frameCount: Int(frameCount)) != .ignored, let wakePort {
      semaphore_signal(wakePort)
    }
  }

  /// Copies one hardware block into the ring and publishes it, or latches a
  /// fault. Never waits.
  public func write(_ list: UnsafePointer<AudioBufferList>, frameCount: Int) -> WriteResult {
    guard frameCount > 0 else { return .ignored }
    // Counted before `state` is read, so `disarm` can wait out this call.
    OSAtomicAdd64Barrier(1, busy)
    defer { OSAtomicAdd64Barrier(-1, busy) }
    guard loadState() == Self.armedBit else { return .ignored }
    let count = Int(list.pointee.mNumberBuffers)
    let buffers = Self.buffers(of: list)
    let bytes = frameCount * samplesPerFrame * MemoryLayout<Float>.size
    guard count == planes else { return latch(Self.malformedBit, frames: frameCount, detail: count) }
    for plane in 0..<planes {
      let buffer = buffers[plane]
      guard Int(buffer.mNumberChannels) == samplesPerFrame, buffer.mData != nil, Int(buffer.mDataByteSize) >= bytes else {
        return latch(Self.malformedBit, frames: frameCount, detail: count)
      }
    }
    let head = OSAtomicAdd64Barrier(0, written)
    let queued = Int(head - OSAtomicAdd64Barrier(0, consumed))
    guard frameCount <= capacity - queued else { return latch(Self.overflowBit, frames: frameCount, detail: queued) }
    let start = Int(head % Int64(capacity))
    let first = min(frameCount, capacity - start)
    let stride = samplesPerFrame * MemoryLayout<Float>.size
    for plane in 0..<planes {
      guard let source = buffers[plane].mData else { continue }
      let base = storage + plane * capacity * samplesPerFrame
      UnsafeMutableRawPointer(base + start * samplesPerFrame).copyMemory(from: source, byteCount: first * stride)
      if first < frameCount {
        UnsafeMutableRawPointer(base).copyMemory(from: source + first * stride, byteCount: (frameCount - first) * stride)
      }
    }
    // The barrier orders the copies before the frames become visible.
    OSAtomicAdd64Barrier(Int64(frameCount), written)
    return .accepted
  }

  /// The first of `list`'s `AudioBuffer`s: the C struct's trailing array,
  /// addressed directly. (`UnsafeMutableAudioBufferListPointer` is a
  /// resilient overlay type: using it calls into the Swift runtime.)
  @inline(__always)
  static func buffers(of list: UnsafePointer<AudioBufferList>) -> UnsafeMutablePointer<AudioBuffer> {
    (UnsafeMutableRawPointer(mutating: list) + (MemoryLayout<AudioBufferList>.size - MemoryLayout<AudioBuffer>.size))
      .assumingMemoryBound(to: AudioBuffer.self)
  }

  private func latch(_ bit: UInt32, frames: Int, detail: Int) -> WriteResult {
    // Published by the barrier below; read only once the bit is seen.
    faultFrames.pointee = Int64(frames)
    faultDetail.pointee = Int64(detail)
    OSAtomicOr32Barrier(bit, state)
    return .faulted
  }

  @inline(__always)
  private func loadState() -> UInt32 { UInt32(bitPattern: OSAtomicOr32Barrier(0, state)) }

  // MARK: Consumer

  /// Empties the ring, clears a fault, touches its storage (so the audio
  /// thread never takes a first-touch or decompression page fault on it),
  /// then accepts blocks. Waits out a producer still inside `write`.
  public func arm() {
    disarm()
    OSAtomicAnd32Barrier(0, state)
    // No producer can be inside `write` (disarmed and drained above), and
    // none publishes before the barrier that sets the armed bit.
    written.pointee = 0
    consumed.pointee = 0
    faultFrames.pointee = 0
    faultDetail.pointee = 0
    storage.update(repeating: 0, count: storageCount)
    OSAtomicOr32Barrier(Self.armedBit, state)
  }

  /// Refuses further blocks, then waits until no producer is inside `write`
  /// (a few microseconds at most: one block's copy). After it returns
  /// nothing more is published, and everything accepted stays readable.
  public func disarm() {
    OSAtomicAnd32Barrier(~Self.armedBit, state)
    while OSAtomicAdd64Barrier(0, busy) != 0 { sched_yield() }
  }

  /// Armed and not faulted.
  public var isAccepting: Bool { loadState() == Self.armedBit }

  /// The latched fault, if any. Read it before draining: every block
  /// accepted before the fault was published before it.
  public var fault: Fault? {
    let current = loadState()
    guard current & (Self.overflowBit | Self.malformedBit) != 0 else { return nil }
    let frames = Int(faultFrames.pointee), detail = Int(faultDetail.pointee)
    return current & Self.overflowBit != 0
      ? .overflow(frames: frames, queued: detail)
      : .malformed(frames: frames, buffers: detail)
  }

  /// Frames published and not yet read.
  public var queuedFrames: Int { Int(OSAtomicAdd64Barrier(0, written) - OSAtomicAdd64Barrier(0, consumed)) }

  /// Moves up to `buffer.frameCapacity` of the oldest frames into `buffer`
  /// (which must be in this ring's layout: one buffer per plane) and sets its
  /// `frameLength`. Returns the frames moved; 0 when empty.
  @discardableResult
  public func read(into buffer: AVAudioPCMBuffer) -> Int {
    let list = buffer.mutableAudioBufferList
    let buffers = Self.buffers(of: list)
    guard buffer.format.commonFormat == .pcmFormatFloat32, Int(list.pointee.mNumberBuffers) == planes,
          (0..<planes).allSatisfy({ Int(buffers[$0].mNumberChannels) == samplesPerFrame && buffers[$0].mData != nil })
    else { return 0 }
    let tail = OSAtomicAdd64Barrier(0, consumed)
    let frames = min(Int(OSAtomicAdd64Barrier(0, written) - tail), Int(buffer.frameCapacity))
    guard frames > 0 else {
      buffer.frameLength = 0
      return 0
    }
    let start = Int(tail % Int64(capacity))
    let first = min(frames, capacity - start)
    let stride = samplesPerFrame * MemoryLayout<Float>.size
    for plane in 0..<planes {
      guard let destination = buffers[plane].mData else { continue }
      let base = storage + plane * capacity * samplesPerFrame
      destination.copyMemory(from: base + start * samplesPerFrame, byteCount: first * stride)
      if first < frames {
        (destination + first * stride).copyMemory(from: base, byteCount: (frames - first) * stride)
      }
    }
    // The barrier orders the copies before the producer may reuse the space.
    OSAtomicAdd64Barrier(Int64(frames), consumed)
    buffer.frameLength = AVAudioFrameCount(frames)
    return frames
  }
}
