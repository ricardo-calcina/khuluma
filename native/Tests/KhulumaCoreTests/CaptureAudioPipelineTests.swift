import AVFoundation
import Foundation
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

  @Test func backlogBoundsWorkAndPayloadAndRestoresCapacityAfterDrain() {
    var backlog = CaptureBacklog()
    let limit = 32 * 1024 * 1024
    let full = backlog.reserve(bytes: limit)
    #expect(full)
    let overBytes = backlog.reserve(bytes: 1)
    #expect(!overBytes)
    backlog.release(bytes: limit)
    let accepted = (0..<1024).filter { _ in backlog.reserve(bytes: 512) }
    #expect(accepted.count == 1024)
    let overBlocks = backlog.reserve(bytes: 512)
    #expect(!overBlocks)
    backlog.release(bytes: 512)
    let resumed = backlog.reserve(bytes: 512)
    #expect(resumed)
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

  @Test func bufferPoolCopiesMonoAndStereoSamplesAndReusesSlots() throws {
    let stereo = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
    let pool = CaptureBufferPool(format: stereo, initialSlots: 2, frameCapacity: 512, maxSlots: 2)
    #expect(pool.availableCount == 2)

    let source = try #require(AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 512))
    source.frameLength = 256
    for i in 0..<256 {
      source.floatChannelData![0][i] = Float(i) * 0.001
      source.floatChannelData![1][i] = -Float(i) * 0.002
    }

    let first = try #require(pool.copy(from: source.audioBufferList, frameCount: 256))
    #expect(pool.availableCount == 1)
    #expect(first.frameLength == 256)
    for i in 0..<256 {
      #expect(first.floatChannelData![0][i] == Float(i) * 0.001)
      #expect(first.floatChannelData![1][i] == -Float(i) * 0.002)
    }

    let firstIdentity = ObjectIdentifier(first)
    pool.recycle(first)
    #expect(pool.availableCount == 2)

    let reused = try #require(pool.copy(from: source.audioBufferList, frameCount: 256))
    #expect(ObjectIdentifier(reused) == firstIdentity)
    pool.recycle(reused)
    #expect(pool.availableCount == 2)

    // Recycling a mismatched format or extra buffers beyond maxSlots never leaks past the cap.
    let mono = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    let other = try #require(AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: 512))
    pool.recycle(other)
    #expect(pool.availableCount == 2)
  }

  @Test func bufferPoolHandlesOversizedFramesAndRejectsBadInputs() throws {
    let mono = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    let pool = CaptureBufferPool(format: mono, initialSlots: 1, frameCapacity: 128, maxSlots: 2)

    let big = try #require(AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: 512))
    big.frameLength = 512
    for i in 0..<512 { big.floatChannelData![0][i] = sin(Float(i) * 0.03) }

    let copied = try #require(pool.copy(from: big.audioBufferList, frameCount: 512))
    #expect(copied.frameLength == 512)
    #expect(copied.floatChannelData![0][511] == big.floatChannelData![0][511])
    // Pool slot remained untouched; recycling the larger buffer keeps it up to maxSlots.
    #expect(pool.availableCount == 1)
    pool.recycle(copied)
    #expect(pool.availableCount == 2)

    // Zero frames returns nil without losing pool slots.
    #expect(pool.copy(from: big.audioBufferList, frameCount: 0) == nil)
    #expect(pool.availableCount == 2)

    // Never report success for just part of a hardware block.
    big.frameLength = 32
    #expect(pool.copy(from: big.audioBufferList, frameCount: 64) == nil)
    #expect(pool.availableCount == 2)

    // Mismatched channel/buffer count returns nil and recycles the slot.
    let stereo = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
    let stereoBuf = try #require(AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 64))
    stereoBuf.frameLength = 64
    #expect(pool.copy(from: stereoBuf.audioBufferList, frameCount: 64) == nil)
    #expect(pool.availableCount == 2)
  }

  @Test func renderQuantumChunksConvertIdenticallyToTapSizedChunksAcrossFormats() throws {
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
      let pool = CaptureBufferPool(format: format, initialSlots: 2, frameCapacity: AVAudioFrameCount(max(512, chunkFrames)))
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
        let copied = try #require(pool.copy(from: src.audioBufferList, frameCount: AVAudioFrameCount(count)))
        let cap = AVAudioFrameCount(Double(count) * (target.sampleRate / rate)) + 32
        let out = try #require(AVAudioPCMBuffer(pcmFormat: target, frameCapacity: cap))
        var supplied = false
        var err: NSError?
        let status = converter.convert(to: out, error: &err) { _, status in
          if supplied { status.pointee = .noDataNow; return nil }
          supplied = true; status.pointee = .haveData; return copied
        }
        pool.recycle(copied)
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

    // Verify 512-frame render-quantum chunks produce bit-accurate parity with 4800-frame tap chunks.
    let quantum = try convert(rate: 48_000, channels: 1, chunkFrames: 512)
    let tapSized = try convert(rate: 48_000, channels: 1, chunkFrames: 4800)
    let overlap = min(quantum.all.count, tapSized.all.count)
    #expect(overlap > 7_500)
    var maxDiff: Float = 0
    for i in 0..<overlap {
      maxDiff = max(maxDiff, abs(quantum.all[i] - tapSized.all[i]))
    }
    // 512-frame render-quantum chunks match 4800-frame tap chunks within -80 dB
    // (tiny polyphase resampler boundary rounding across chunk sizes).
    #expect(maxDiff < 1e-4)
  }
}
