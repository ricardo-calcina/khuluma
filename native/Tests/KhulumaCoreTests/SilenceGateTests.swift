import Foundation
import Testing
@testable import KhulumaCore

/// The energy-based keep/discard decision made before transcription.
struct SilenceGateTests {
  private let rate = 16000

  // MARK: Signal helpers

  private func sampleCount(_ seconds: Double) -> Int { Int((Double(rate) * seconds).rounded()) }

  private func amplitude(dbfs: Float) -> Float { pow(10, dbfs / 20) }

  /// A sine at `frequency` whose RMS is `dbfs` (so its peak is ~3 dB higher).
  private func sine(seconds: Double, dbfs: Float, frequency: Double = 300, sampleRate: Int = 16000) -> [Float] {
    let count = Int((Double(sampleRate) * seconds).rounded())
    let peak = amplitude(dbfs: dbfs) * Float(2).squareRoot()
    return (0..<count).map { index in
      peak * Float(sin(2 * Double.pi * frequency * Double(index) / Double(sampleRate)))
    }
  }

  /// Uniform noise whose RMS is `dbfs` (peak ~5 dB higher, as real hiss is).
  private func noise(seconds: Double, dbfs: Float, seed: UInt64 = 0x5EED) -> [Float] {
    let count = sampleCount(seconds)
    let amplitude = self.amplitude(dbfs: dbfs) * Float(3).squareRoot()
    var state = seed
    return (0..<count).map { _ in
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      let unit = Float((state >> 33) & 0xFFFF) / Float(0xFFFF) * 2 - 1
      return unit * amplitude
    }
  }

  private func padded(_ body: [Float], lead: Double, tail: Double) -> [Float] {
    [Float](repeating: 0, count: sampleCount(lead)) + body + [Float](repeating: 0, count: sampleCount(tail))
  }

  private func mixed(_ base: [Float], adding addition: [Float], at seconds: Double) -> [Float] {
    var out = base
    let offset = min(sampleCount(seconds), out.count)
    for index in 0..<min(addition.count, out.count - offset) {
      out[offset + index] += addition[index]
    }
    return out
  }

  // MARK: The required decisions

  @Test func digitalSilenceIsDiscarded() {
    let decision = SilenceGate.decide(samples: [Float](repeating: 0, count: sampleCount(3)), sampleRate: rate)
    #expect(decision.reason == SilenceGate.Reason.digitalSilence)
    #expect(!decision.isKept)
    #expect(decision.metrics.durationMs == 3000)
    #expect(decision.metrics.voicedMs == 0)
  }

  @Test func noSamplesIsDiscarded() {
    let decision = SilenceGate.decide(samples: [], sampleRate: rate)
    #expect(decision.reason == SilenceGate.Reason.empty)
    #expect(decision.metrics == SilenceGate.Metrics(durationMs: 0, peakDbfs: SilenceGate.floorDbfs,
                                                    voicedMs: 0, noiseFloorDbfs: SilenceGate.floorDbfs))
  }

  @Test func steadyLowNoiseIsDiscarded() {
    // Hiss at -60 dBFS for three seconds: no voice, and quiet enough to drop.
    let decision = SilenceGate.decide(samples: noise(seconds: 3, dbfs: -60), sampleRate: rate)
    #expect(decision.reason == SilenceGate.Reason.noVoicedAudio)
    #expect(decision.metrics.voicedMs < SilenceGate.minVoicedMs)
    #expect(decision.metrics.peakDbfs < SilenceGate.quietPeakDbfs)
  }

  @Test func aSingleQuietClickIsDiscarded() {
    // 10 ms at -35 dBFS peak: too brief to be a word and too quiet to be loud.
    let click = sine(seconds: 0.01, dbfs: -38, frequency: 1000)
    let decision = SilenceGate.decide(samples: padded(click, lead: 0.5, tail: 0.5), sampleRate: rate)
    #expect(decision.reason == SilenceGate.Reason.noVoicedAudio)
    #expect(decision.metrics.voicedMs < SilenceGate.minVoicedMs)
  }

  @Test func quietSpeechOverARoomFloorIsKept() {
    // 300 Hz at -42 dBFS RMS for 400 ms on a -65 dBFS floor: quiet but voiced.
    let take = mixed(noise(seconds: 1.2, dbfs: -65),
                     adding: sine(seconds: 0.4, dbfs: -42), at: 0.4)
    let decision = SilenceGate.decide(samples: take, sampleRate: rate)
    #expect(decision.isKept)
    #expect(decision.metrics.voicedMs >= SilenceGate.minVoicedMs)
    #expect(decision.metrics.noiseFloorDbfs < -55)
  }

  @Test func normalSpeechLevelIsKept() {
    let decision = SilenceGate.decide(samples: sine(seconds: 2, dbfs: -20), sampleRate: rate)
    #expect(decision.isKept)
    #expect(decision.metrics.durationMs == 2000)
  }

  @Test func aLoudShortWordIsKeptOnPeakAlone() {
    // 120 ms at -15 dBFS: under 150 ms of voiced audio, but far too loud to be silence.
    let decision = SilenceGate.decide(samples: sine(seconds: 0.12, dbfs: -15), sampleRate: rate)
    #expect(decision.isKept)
    #expect(decision.metrics.voicedMs < SilenceGate.minVoicedMs)
    #expect(decision.metrics.peakDbfs > SilenceGate.quietPeakDbfs)
  }

  // MARK: Staying conservative

  @Test func aQuietButLongEnoughVoiceIsKept() {
    // 200 ms at -50 dBFS over a -70 dBFS floor: past the voiced minimum, so keep.
    let take = mixed(noise(seconds: 0.9, dbfs: -70), adding: sine(seconds: 0.2, dbfs: -50), at: 0.35)
    let decision = SilenceGate.decide(samples: take, sampleRate: rate)
    #expect(decision.isKept)
    #expect(decision.metrics.voicedMs >= SilenceGate.minVoicedMs)
  }

  @Test func aShortTakeIsStillMeasured() {
    // Shorter than one frame: one frame, and the loud peak keeps it.
    let decision = SilenceGate.decide(samples: sine(seconds: 0.01, dbfs: -10), sampleRate: rate)
    #expect(decision.isKept)
    #expect(decision.metrics.durationMs == 10)
  }

  @Test func metricsAreFiniteAndOrdered() {
    let decision = SilenceGate.decide(samples: noise(seconds: 0.5, dbfs: -45), sampleRate: rate)
    let metrics = decision.metrics
    #expect(metrics.durationMs == 500)
    #expect(metrics.peakDbfs.isFinite && metrics.noiseFloorDbfs.isFinite)
    #expect(metrics.peakDbfs > metrics.noiseFloorDbfs)
    #expect(metrics.voicedMs % SilenceGate.frameMs == 0)
  }

  @Test func aDifferentSampleRateUsesTheSameFrameLength() {
    let at48k = SilenceGate.decide(samples: sine(seconds: 1, dbfs: -20, sampleRate: 48000), sampleRate: 48000)
    let at16k = SilenceGate.decide(samples: sine(seconds: 1, dbfs: -20), sampleRate: rate)
    #expect(at48k.isKept)
    #expect(at48k.metrics.durationMs == 1000)
    #expect(abs(at48k.metrics.peakDbfs - at16k.metrics.peakDbfs) < 1)
  }

  @Test func continuousQuietSpeechIsKept() {
    // Speech filling nearly the whole take: the 10th percentile is the
    // speaker, so the adaptive floor must be capped.
    let speech = noise(seconds: 2.5, dbfs: -38)
    let samples = [Float](repeating: 0, count: sampleCount(0.2)) + speech
    let decision = SilenceGate.decide(samples: samples)
    #expect(decision.metrics.peakDbfs < SilenceGate.quietPeakDbfs)
    #expect(decision.isKept)
  }

  @Test func aSteadyQuietToneIsKept() {
    let decision = SilenceGate.decide(samples: sine(seconds: 2, dbfs: -35))
    #expect(decision.metrics.voicedMs > 0)
    #expect(decision.isKept)
  }
}
