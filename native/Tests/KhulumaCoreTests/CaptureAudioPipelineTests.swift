import AVFoundation
import Foundation
import os
import Testing
@testable import KhulumaCore

@Suite struct CaptureAudioPipelineTests {
  @Test func liveConversionAcceptsPrimingButRejectsErrorsAndUnexpectedEnd() {
    #expect(CaptureAudioFormat.accepts(.inputRanDry, error: nil))
    #expect(CaptureAudioFormat.accepts(.haveData, error: nil))
    #expect(!CaptureAudioFormat.accepts(.error, error: nil))
    #expect(!CaptureAudioFormat.accepts(.endOfStream, error: nil))
    #expect(!CaptureAudioFormat.accepts(.haveData, error: NSError(domain: "test", code: 1)))
  }

  @Test func sinkConnectionFormatPreservesStandardAndNormalizesNonStandardFormats() throws {
    let mono48 = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    let normalizedMono = try #require(CaptureAudioFormat.sinkConnectionFormat(for: mono48))
    #expect(normalizedMono === mono48)

    let int16Interleaved = try #require(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24_000, channels: 2, interleaved: true))
    let normalizedStereo = try #require(CaptureAudioFormat.sinkConnectionFormat(for: int16Interleaved))
    #expect(normalizedStereo.sampleRate == 24_000)
    #expect(normalizedStereo.channelCount == 2)
    #expect(normalizedStereo.commonFormat == .pcmFormatFloat32)
    #expect(!normalizedStereo.isInterleaved)

    let discreteLayout = try #require(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | 4))
    let fourChInt16 = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000, interleaved: true, channelLayout: discreteLayout)
    let normalizedFour = try #require(CaptureAudioFormat.sinkConnectionFormat(for: fourChInt16))
    #expect(normalizedFour.sampleRate == 48_000)
    #expect(normalizedFour.channelCount == 4)
    #expect(normalizedFour.commonFormat == .pcmFormatFloat32)
    #expect(!normalizedFour.isInterleaved)

    var zeroRate = AudioStreamBasicDescription()
    zeroRate.mSampleRate = 0
    zeroRate.mFormatID = kAudioFormatLinearPCM
    zeroRate.mChannelsPerFrame = 1
    if let unusable = AVAudioFormat(streamDescription: &zeroRate) {
      #expect(CaptureAudioFormat.sinkConnectionFormat(for: unusable) == nil)
    }
  }

  // MARK: Ring sizing

  @Test func ringHoldsTwentySecondsCappedAtTheOldByteLimit() {
    // Built-in microphone: 20 s, more than the old 1024 × 512-frame queue limit (10.9 s).
    let builtIn = CaptureRing.capacity(sampleRate: 48_000, channels: 1)
    #expect(builtIn == 960_000)
    #expect(builtIn > 1024 * 512)
    #expect(CaptureRing.capacity(sampleRate: 44_100, channels: 2) == 882_000)
    // Many channels at a high rate hit the old 32 MB byte limit first.
    let eight96 = CaptureRing.capacity(sampleRate: 96_000, channels: 8)
    #expect(eight96 * 8 * MemoryLayout<Float>.size == 32 << 20)
    // However many channels, any hardware block still fits.
    #expect(CaptureRing.capacity(sampleRate: 48_000, channels: 512) == CaptureRing.minimumFrames)
    #expect(CaptureRing.capacity(sampleRate: 8_000, channels: 1) == 160_000)
  }

  @Test func ringRefusesFormatsItCannotHold() throws {
    let int16 = try #require(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000, channels: 1, interleaved: false))
    #expect(CaptureRing(format: int16, capacity: 64) == nil)
    let mono = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    #expect(CaptureRing(format: mono, capacity: 0) == nil)
    let ring = try #require(CaptureRing(format: mono))
    #expect(ring.capacity == 960_000)
  }

  // MARK: Ring behavior

  @Test func disarmedRingIgnoresBlocksAndArmStartsEmpty() throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    let ring = try #require(CaptureRing(format: format, capacity: 1024))
    let block = try Self.block(format, first: 0, frames: 256)
    #expect(ring.write(block.audioBufferList, frameCount: 256) == .ignored)
    #expect(!ring.isAccepting)
    ring.arm()
    #expect(ring.isAccepting)
    #expect(ring.write(block.audioBufferList, frameCount: 0) == .ignored)
    #expect(ring.write(block.audioBufferList, frameCount: 256) == .accepted)
    #expect(ring.queuedFrames == 256)
    // Disarming refuses new blocks but keeps what was accepted.
    ring.disarm()
    #expect(ring.write(block.audioBufferList, frameCount: 256) == .ignored)
    #expect(try Self.drainAll(ring) == Self.expected(format, first: 0, frames: 256))
    // A fresh arm drops anything left unread.
    #expect(ring.write(block.audioBufferList, frameCount: 256) == .ignored)
    ring.arm()
    #expect(ring.write(block.audioBufferList, frameCount: 256) == .accepted)
    ring.arm()
    #expect(ring.queuedFrames == 0)
  }

  @Test func ringKeepsOrderAcrossWrapAroundForEveryLayout() throws {
    let discrete = try #require(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | 6))
    let mono = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    let stereo = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
    let six = AVAudioFormat(standardFormatWithSampleRate: 96_000, channelLayout: discrete)
    let interleaved = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: true))
    for format in [mono, stereo, six, interleaved] {
      // 1000 frames: odd block and read sizes cross the end many times.
      let ring = try #require(CaptureRing(format: format, capacity: 1000))
      ring.arm()
      let out = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 333))
      var written = 0
      var received: [[Float]] = Array(repeating: [], count: Int(format.channelCount))
      for (index, frames) in [512, 300, 7, 999, 1, 640, 471, 1000, 2, 250].enumerated() {
        while ring.queuedFrames + frames > ring.capacity {
          ring.read(into: out)
          Self.collect(out, into: &received)
        }
        let block = try Self.block(format, first: written, frames: frames)
        #expect(ring.write(block.audioBufferList, frameCount: frames) == .accepted, "block \(index) in \(format)")
        written += frames
      }
      while ring.read(into: out) > 0 { Self.collect(out, into: &received) }
      #expect(received == Self.expected(format, first: 0, frames: written), "\(format)")
      #expect(ring.fault == nil)
    }
  }

  @Test func overflowLatchesAndKeepsEverythingAcceptedBeforeIt() throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
    let ring = try #require(CaptureRing(format: format, capacity: 2048))
    ring.arm()
    let block = try Self.block(format, first: 0, frames: 512)
    for _ in 0..<4 { #expect(ring.write(block.audioBufferList, frameCount: 512) == .accepted) }
    #expect(ring.write(block.audioBufferList, frameCount: 512) == .faulted)
    #expect(ring.fault == .overflow(frames: 512, queued: 2048))
    #expect(!ring.isAccepting)
    // Latched: room freed by reading doesn't reopen the ring.
    let out = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096))
    #expect(ring.read(into: out) == 2048)
    #expect(ring.write(block.audioBufferList, frameCount: 512) == .ignored)
    #expect(ring.fault == .overflow(frames: 512, queued: 2048))
    // Re-arming clears it.
    ring.arm()
    #expect(ring.fault == nil)
    #expect(ring.write(block.audioBufferList, frameCount: 512) == .accepted)
  }

  @Test func blocksLargerThan4096FramesWorkAndOnlyBlocksLargerThanTheRingFault() throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    let ring = try #require(CaptureRing(format: format, capacity: 20_000))
    ring.arm()
    let big = try Self.block(format, first: 0, frames: 16_384)
    #expect(ring.write(big.audioBufferList, frameCount: 16_384) == .accepted)
    #expect(try Self.drainAll(ring) == Self.expected(format, first: 0, frames: 16_384))
    // Wraps: the second big block straddles the end of the 20 000 frames.
    let next = try Self.block(format, first: 16_384, frames: 16_384)
    #expect(ring.write(next.audioBufferList, frameCount: 16_384) == .accepted)
    #expect(try Self.drainAll(ring) == Self.expected(format, first: 16_384, frames: 16_384))

    let huge = try Self.block(format, first: 0, frames: 20_001)
    #expect(ring.write(huge.audioBufferList, frameCount: 20_001) == .faulted)
    #expect(ring.fault == .overflow(frames: 20_001, queued: 0))
  }

  @Test func malformedBlocksLatchAFault() throws {
    let mono = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    let stereo = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
    let interleaved = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: true))

    func faultAfter(_ format: AVAudioFormat, _ write: (CaptureRing) -> CaptureRing.WriteResult) throws -> CaptureRing.Fault? {
      let ring = try #require(CaptureRing(format: format, capacity: 4096))
      ring.arm()
      let good = try Self.block(format, first: 0, frames: 64)
      #expect(ring.write(good.audioBufferList, frameCount: 64) == .accepted)
      #expect(write(ring) == .faulted)
      #expect(!ring.isAccepting)
      // What was accepted before the bad block is still there.
      #expect(ring.queuedFrames == 64)
      return ring.fault
    }

    // Two buffers for a one-buffer ring.
    let stereoBlock = try Self.block(stereo, first: 0, frames: 64)
    #expect(try faultAfter(mono) { $0.write(stereoBlock.audioBufferList, frameCount: 64) } == .malformed(frames: 64, buffers: 2))
    // One buffer for a two-buffer ring.
    let monoBlock = try Self.block(mono, first: 0, frames: 64)
    #expect(try faultAfter(stereo) { $0.write(monoBlock.audioBufferList, frameCount: 64) } == .malformed(frames: 64, buffers: 1))
    // Non-interleaved buffers (one channel each) for an interleaved ring.
    #expect(try faultAfter(interleaved) { $0.write(stereoBlock.audioBufferList, frameCount: 64) } == .malformed(frames: 64, buffers: 2))
    // Fewer bytes than the frame count claims: never a partial block.
    #expect(try faultAfter(mono) { $0.write(monoBlock.audioBufferList, frameCount: 65) } == .malformed(frames: 65, buffers: 1))
    // No data pointer.
    var empty = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: 4096, mData: nil))
    #expect(try faultAfter(mono) { $0.write(&empty, frameCount: 64) } == .malformed(frames: 64, buffers: 1))
  }

  /// The audio thread addresses `mBuffers` directly; it must agree with the
  /// CoreAudio overlay it avoids calling.
  @Test func directBufferAddressingMatchesTheOverlay() throws {
    let layout = try #require(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | 5))
    let five = AVAudioFormat(standardFormatWithSampleRate: 48_000, channelLayout: layout)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: five, frameCapacity: 64))
    let list = buffer.mutableAudioBufferList
    let overlay = UnsafeMutableAudioBufferListPointer(list)
    let direct = CaptureRing.buffers(of: list)
    #expect(overlay.count == 5)
    for index in 0..<overlay.count {
      #expect(direct[index].mData == overlay[index].mData)
      #expect(direct[index].mNumberChannels == overlay[index].mNumberChannels)
      #expect(direct[index].mDataByteSize == overlay[index].mDataByteSize)
    }
  }

  @Test func readRefusesABufferInAnotherLayout() throws {
    let mono = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    let stereo = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
    let ring = try #require(CaptureRing(format: mono, capacity: 1024))
    ring.arm()
    let block = try Self.block(mono, first: 0, frames: 100)
    #expect(ring.write(block.audioBufferList, frameCount: 100) == .accepted)
    let wrong = try #require(AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 256))
    #expect(ring.read(into: wrong) == 0)
    #expect(ring.queuedFrames == 100)
  }

  @Test func signalCountsWakeUpsAndTimesOut() {
    let signal = CaptureSignal()
    #expect(!signal.wait(seconds: 0.01))
    signal.signal()
    signal.signal()
    #expect(signal.wait(seconds: 0.01))
    #expect(signal.wait(seconds: 0.01))
    #expect(!signal.wait(seconds: 0.01))
  }

  // MARK: Concurrency

  /// A producer thread writes blocks of varied sizes (some over 4096 frames)
  /// into a small ring, as fast as space allows; a consumer woken by the
  /// signal reads odd-sized chunks. Every frame arrives once, in order.
  @Test func concurrentProducerAndConsumerKeepEveryFrameInOrder() throws {
    let discrete = try #require(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | 3))
    let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channelLayout: discrete)
    let signal = CaptureSignal()
    let ring = try #require(CaptureRing(format: format, capacity: 9_000, wake: signal))
    ring.arm()
    let sizes = [512, 480, 4_800, 1, 8_192, 256, 1_024, 4_097, 333, 7]
    let total = 1_500_000
    let done = OSAllocatedUnfairLock(initialState: false)
    let outcome = OSAllocatedUnfairLock(initialState: (written: 0, results: [CaptureRing.WriteResult](), received: 0, mismatch: nil as String?))

    let group = DispatchGroup()
    DispatchQueue.global(qos: .userInitiated).async(group: group) {
      let format = ring.format
      var written = 0, index = 0
      var results: [CaptureRing.WriteResult] = []
      while written < total {
        let frames = min(sizes[index % sizes.count], total - written)
        index += 1
        guard let block = try? Self.block(format, first: written, frames: frames) else { break }
        // Test-only back-pressure: the real producer never waits.
        while ring.queuedFrames + frames > ring.capacity { sched_yield() }
        let result = ring.write(block.audioBufferList, frameCount: frames)
        if result != .accepted { results.append(result); break }
        signal.signal()
        written += frames
      }
      outcome.withLock { [written, results] in $0.written = written; $0.results = results }
      done.withLock { $0 = true }
      signal.signal()
    }
    DispatchQueue.global(qos: .userInitiated).async(group: group) {
      let format = ring.format
      guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 777) else { return }
      var next = 0
      var mismatch: String?
      while true {
        let finished = done.withLock { $0 }
        while ring.read(into: out) > 0, mismatch == nil {
          mismatch = Self.mismatch(out, first: next)
          next += Int(out.frameLength)
        }
        if finished || mismatch != nil { break }
        _ = signal.wait(seconds: 0.05)
      }
      outcome.withLock { [next, mismatch] in $0.received = next; $0.mismatch = mismatch }
    }
    #expect(group.wait(timeout: .now() + 60) == .success)
    let result = outcome.withLock { $0 }
    #expect(result.results.isEmpty)
    #expect(result.mismatch == nil)
    #expect(result.written == total)
    #expect(result.received == total)
    #expect(ring.fault == nil)
  }

  /// The real producer never waits: against a consumer that falls behind,
  /// the ring latches an overflow, and every frame accepted before it is
  /// still read, in order.
  @Test func overflowUnderConcurrencyKeepsTheAcceptedPrefix() throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
    let ring = try #require(CaptureRing(format: format, capacity: 8_192))
    ring.arm()
    let accepted = OSAllocatedUnfairLock(initialState: -1)
    let group = DispatchGroup()
    DispatchQueue.global(qos: .userInitiated).async(group: group) {
      let format = ring.format
      var written = 0
      while true {
        guard let block = try? Self.block(format, first: written, frames: 512) else { break }
        let result = ring.write(block.audioBufferList, frameCount: 512)
        guard result == .accepted else { break }
        written += 512
      }
      accepted.withLock { [written] in $0 = written }
    }
    let out = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 100))
    var next = 0
    var mismatch: String?
    // A slow consumer: small reads with pauses until the producer has stopped.
    while accepted.withLock({ $0 }) < 0 {
      if ring.read(into: out) > 0, mismatch == nil {
        mismatch = Self.mismatch(out, first: next)
        next += Int(out.frameLength)
      }
      usleep(20)
    }
    #expect(group.wait(timeout: .now() + 30) == .success)
    var overflowed = false
    if case .overflow = ring.fault { overflowed = true }
    #expect(overflowed)
    while ring.read(into: out) > 0, mismatch == nil {
      mismatch = Self.mismatch(out, first: next)
      next += Int(out.frameLength)
    }
    #expect(mismatch == nil)
    #expect(next == accepted.withLock { $0 })
    #expect(next > 0)
  }

  /// `disarm` returns only once no producer is mid-copy: nothing is published
  /// after it, even with a producer hammering the ring from another thread.
  @Test func disarmWaitsOutAProducerMidWrite() throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    let ring = try #require(CaptureRing(format: format, capacity: 1 << 20))
    let stop = OSAllocatedUnfairLock(initialState: false)
    let group = DispatchGroup()
    DispatchQueue.global(qos: .userInitiated).async(group: group) {
      guard let block = try? Self.block(ring.format, first: 0, frames: 2_048) else { return }
      while !stop.withLock({ $0 }) {
        _ = ring.write(block.audioBufferList, frameCount: 2_048)
      }
    }
    var changedAfterDisarm = 0
    for _ in 0..<300 {
      ring.arm()
      usleep(30)
      ring.disarm()
      let queued = ring.queuedFrames
      usleep(30)
      if ring.queuedFrames != queued { changedAfterDisarm += 1 }
      #expect(queued % 2_048 == 0)
    }
    stop.withLock { $0 = true }
    #expect(group.wait(timeout: .now() + 10) == .success)
    #expect(changedAfterDisarm == 0)
  }

  // MARK: Conversion

  @Test func ringChunksConvertIdenticallyToTapSizedChunksAcrossFormats() throws {
    let target = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false))

    func convert(rate: Double, channels: AVAudioChannelCount, chunkFrames: Int) throws -> (firstOut: Int, all: [Float]) {
      let base: AVAudioFormat
      if channels <= 2 {
        base = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
      } else {
        let layout = try #require(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | channels))
        base = AVAudioFormat(standardFormatWithSampleRate: rate, channelLayout: layout)
      }
      let format = try #require(CaptureAudioFormat.sinkConnectionFormat(for: base))
      let converter = try #require(AVAudioConverter(from: format, to: target))
      let ring = try #require(CaptureRing(format: format, capacity: 4 * max(512, chunkFrames)))
      ring.arm()
      let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(chunkFrames)))
      let totalFrames = Int(rate * 0.5)
      var result: [Float] = []
      var firstOut = 0
      var offset = 0
      while offset < totalFrames {
        let count = min(chunkFrames, totalFrames - offset)
        let src = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)))
        src.frameLength = AVAudioFrameCount(count)
        for ch in 0..<Int(channels) {
          let dst = src.floatChannelData![ch]
          for i in 0..<count {
            dst[i] = sin(2.0 * Float.pi * 440.0 * Float(offset + i) / Float(rate)) * 0.5
          }
        }
        #expect(ring.write(src.audioBufferList, frameCount: count) == .accepted)
        #expect(ring.read(into: input) == count)
        let cap = AVAudioFrameCount(Double(count) * (target.sampleRate / rate)) + 32
        let out = try #require(AVAudioPCMBuffer(pcmFormat: target, frameCapacity: cap))
        var supplied = false
        var err: NSError?
        let status = converter.convert(to: out, error: &err) { _, status in
          if supplied { status.pointee = .noDataNow; return nil }
          supplied = true; status.pointee = .haveData; return input
        }
        #expect(CaptureAudioFormat.accepts(status, error: err))
        if out.frameLength > 0, let data = out.floatChannelData?[0] {
          if firstOut == 0 { firstOut = Int(out.frameLength) }
          result.append(contentsOf: UnsafeBufferPointer(start: data, count: Int(out.frameLength)))
        }
        offset += count
      }
      return (firstOut, result)
    }

    // Verify first-quantum non-empty output across common mic rates and channel counts.
    for (rate, channels) in [(16_000.0, UInt32(1)), (24_000.0, 1), (44_100.0, 1), (48_000.0, 1), (48_000.0, 2), (48_000.0, 4), (96_000.0, 1)] {
      let (firstOut, all) = try convert(rate: rate, channels: channels, chunkFrames: 512)
      #expect(firstOut > 0, "expected non-empty first converted buffer for \(rate) Hz \(channels) ch")
      #expect(all.count > 7_500)
    }

    // 512-frame render-quantum chunks match 4800-frame chunks (a drain that
    // fell behind) within -80 dB: resampler boundary rounding only.
    let quantum = try convert(rate: 48_000, channels: 1, chunkFrames: 512)
    let tapSized = try convert(rate: 48_000, channels: 1, chunkFrames: 4800)
    let overlap = min(quantum.all.count, tapSized.all.count)
    #expect(overlap > 7_500)
    var maxDiff: Float = 0
    for i in 0..<overlap {
      maxDiff = max(maxDiff, abs(quantum.all[i] - tapSized.all[i]))
    }
    #expect(maxDiff < 1e-4)
  }

  // MARK: Helpers

  /// Frame `k`'s sample on channel `c`: distinct per channel, exact in Float,
  /// and consecutive, so any loss, repeat or channel swap shows.
  private static func value(channel: Int, frame: Int) -> Float {
    Float((frame % (1 << 20)) * 8 + channel)
  }

  /// A block of `frames` starting at frame `first`, in `format`'s layout.
  private static func block(_ format: AVAudioFormat, first: Int, frames: Int) throws -> AVAudioPCMBuffer {
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(1, frames))))
    buffer.frameLength = AVAudioFrameCount(frames)
    let channels = Int(format.channelCount)
    let data = try #require(buffer.floatChannelData)
    for k in 0..<frames {
      for c in 0..<channels {
        if format.isInterleaved {
          data[0][k * channels + c] = value(channel: c, frame: first + k)
        } else {
          data[c][k] = value(channel: c, frame: first + k)
        }
      }
    }
    return buffer
  }

  private static func expected(_ format: AVAudioFormat, first: Int, frames: Int) -> [[Float]] {
    (0..<Int(format.channelCount)).map { c in (0..<frames).map { value(channel: c, frame: first + $0) } }
  }

  /// Per-channel samples of `buffer`, appended to `received`.
  private static func collect(_ buffer: AVAudioPCMBuffer, into received: inout [[Float]]) {
    let channels = Int(buffer.format.channelCount), frames = Int(buffer.frameLength)
    guard let data = buffer.floatChannelData else { return }
    for k in 0..<frames {
      for c in 0..<channels {
        received[c].append(buffer.format.isInterleaved ? data[0][k * channels + c] : data[c][k])
      }
    }
  }

  private static func drainAll(_ ring: CaptureRing) throws -> [[Float]] {
    let out = try #require(AVAudioPCMBuffer(pcmFormat: ring.format, frameCapacity: 1_000))
    var received: [[Float]] = Array(repeating: [], count: Int(ring.format.channelCount))
    while ring.read(into: out) > 0 { collect(out, into: &received) }
    return received
  }

  /// Nil when `buffer` holds frames `first...` on every channel; else where it doesn't.
  private static func mismatch(_ buffer: AVAudioPCMBuffer, first: Int) -> String? {
    var received: [[Float]] = Array(repeating: [], count: Int(buffer.format.channelCount))
    collect(buffer, into: &received)
    for (c, samples) in received.enumerated() {
      for (k, sample) in samples.enumerated() where sample != value(channel: c, frame: first + k) {
        return "channel \(c) frame \(first + k): \(sample), expected \(value(channel: c, frame: first + k))"
      }
    }
    return nil
  }
}
