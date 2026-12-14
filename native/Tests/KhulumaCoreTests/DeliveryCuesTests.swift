import Foundation
import KhulumaCore
import Testing

/// Calibration is synthetic: harmonic "words" (pitch, glide, level), shaped
/// breath noise, clicks and clipping over a faint noise floor. Real-speech
/// tuning happens in the evaluation harness, not here.
struct DeliveryCuesTests {
  // MARK: - Abstaining

  @Test func emptyAndTinyInputsHaveNoCues() {
    #expect(DeliveryCues.analyze(samples: []).isEmpty)
    #expect(DeliveryCues.analyze(samples: [Float](repeating: 0.1, count: 100)).isEmpty)
    let analysis = DeliveryCues.analyzeWithDiagnostics(samples: [])
    #expect(analysis.diagnostics.durationMs == 0)
    #expect(!analysis.diagnostics.relativeCuesAvailable)
  }

  @Test func digitalSilenceAndNonFiniteSamplesAreSafe() {
    #expect(DeliveryCues.analyze(samples: [Float](repeating: 0, count: 32_000)).isEmpty)
    var junk = [Float](repeating: .nan, count: 16_000)
    junk += [Float](repeating: .infinity, count: 16_000)
    #expect(DeliveryCues.analyze(samples: junk).isEmpty)
  }

  @Test func extremeLimitsAndOutOfRangePCMStayBounded() throws {
    let samples = Array(repeating: Float.greatestFiniteMagnitude, count: 16_000)
    let analysis = DeliveryCues.analyzeWithDiagnostics(samples: samples, maxAnalyzedMs: .max)
    #expect(analysis.diagnostics.analyzedMs == 1_000)
    #expect(analysis.diagnostics.clippedSamples == samples.count)
    #expect(DeliveryCues.analyzeWithDiagnostics(samples: samples, maxAnalyzedMs: .min).cues.isEmpty)
    _ = try JSONEncoder().encode(analysis)
  }

  @Test func neutralSpeechHasNoCues() {
    for seed in 1...4 {
      var take = CueSynth(seed: UInt64(seed))
      take.silence(300)
      take.sentence(words: 14)
      take.silence(400)
      take.sentence(words: 12)
      take.silence(300)
      let samples = take.render()
      let withWords = DeliveryCues.analyze(samples: samples, wordSpansMs: take.spans)
      let withoutWords = DeliveryCues.analyze(samples: samples)
      #expect(withWords.isEmpty, "seed \(seed): \(withWords)")
      #expect(withoutWords.isEmpty, "seed \(seed): \(withoutWords)")
    }
  }

  @Test func tooLittleSpeechAbstainsFromRelativeCues() {
    var take = CueSynth(seed: 5)
    take.silence(200)
    take.word(db: -24)
    take.word(db: -12)
    take.silence(200)
    let analysis = DeliveryCues.analyzeWithDiagnostics(samples: take.render(), wordSpansMs: take.spans)
    #expect(!analysis.diagnostics.relativeCuesAvailable)
    #expect(analysis.diagnostics.speechLevelDbfs == nil)
    #expect(!analysis.cues.contains { $0.kind == .emphasis || $0.kind == .raisedPitch })
  }

  // MARK: - Words

  @Test func louderWordIsEmphasised() {
    var take = CueSynth(seed: 6)
    take.silence(300)
    take.sentence(words: 6)
    let stressed = take.spans.count
    take.word(db: -24 + 9)
    take.sentence(words: 7)
    take.silence(300)
    let cues = DeliveryCues.analyze(samples: take.render(), wordSpansMs: take.spans)
    let emphasis = cues.filter { $0.kind == .emphasis }
    #expect(emphasis.count == 1, "\(cues)")
    #expect(emphasis.first?.wordIndex == stressed)
    #expect((emphasis.first?.levelDeltaDb ?? 0) >= 6)
    #expect(emphasis.first.map { $0.startMs == take.spans[stressed][0] } == true)
  }

  @Test func louderAndHigherWordIsEmphasisedWithPitch() {
    var take = CueSynth(seed: 7)
    take.silence(300)
    take.sentence(words: 6)
    let stressed = take.spans.count
    take.word(db: -24 + 4.5, semitones: 4)
    take.sentence(words: 6)
    take.silence(300)
    let cues = DeliveryCues.analyze(samples: take.render(), wordSpansMs: take.spans)
    let emphasis = cues.first { $0.kind == .emphasis }
    #expect(emphasis?.wordIndex == stressed, "\(cues)")
    #expect((emphasis?.pitchDeltaSemitones ?? 0) >= 3)
  }

  @Test func emphasisWithoutWordTimingsUsesTime() {
    var take = CueSynth(seed: 8)
    take.silence(300)
    take.sentence(words: 6)
    let start = take.ms
    take.word(db: -24 + 10)
    let end = take.ms
    take.sentence(words: 6)
    take.silence(300)
    let emphasis = DeliveryCues.analyze(samples: take.render()).filter { $0.kind == .emphasis }
    #expect(emphasis.count == 1, "\(emphasis)")
    #expect(emphasis.allSatisfy { $0.wordIndex == nil && $0.startMs >= start - 20 && $0.endMs <= end + 20 })
  }

  @Test func emphasisIsRationed() {
    var take = CueSynth(seed: 9)
    take.silence(300)
    for index in 0..<18 { take.word(db: index % 2 == 0 ? -16 : -26) }
    take.silence(300)
    let emphasis = DeliveryCues.analyze(samples: take.render(), wordSpansMs: take.spans)
      .filter { $0.kind == .emphasis }
    #expect(emphasis.count <= 18 / DeliveryCues.Tuning.wordsPerEmphasis)
  }

  @Test func higherWordIsRaisedPitch() {
    var take = CueSynth(seed: 10)
    take.silence(300)
    take.sentence(words: 7)
    let high = take.spans.count
    take.word(semitones: 8)
    take.sentence(words: 7)
    take.silence(300)
    let cues = DeliveryCues.analyze(samples: take.render(), wordSpansMs: take.spans)
    let raised = cues.filter { $0.kind == .raisedPitch }
    #expect(raised.count == 1, "\(cues)")
    #expect(raised.first?.wordIndex == high)
    #expect((raised.first?.pitchDeltaSemitones ?? 0) >= 6)
  }

  @Test func highWordRightAfterAnotherKeepsItsPitch() {
    // No gap: the voiced run continues, and a 10-semitone step must not be
    // mistaken for an octave error.
    var take = CueSynth(seed: 30)
    take.silence(300)
    take.sentence(words: 7)
    take.word()
    let high = take.spans.count
    take.word(semitones: 10)
    take.silence(80)
    take.sentence(words: 7)
    take.silence(300)
    let raised = DeliveryCues.analyze(samples: take.render(), wordSpansMs: take.spans)
      .filter { $0.kind == .raisedPitch }
    #expect(raised.map(\.wordIndex) == [high], "\(raised)")
  }

  @Test func risingGlideIsPitchRise() {
    var take = CueSynth(seed: 11)
    take.silence(300)
    take.sentence(words: 7)
    let rising = take.spans.count
    take.word(ms: 450, semitones: 0, toSemitones: 8)
    take.silence(600)
    take.sentence(words: 6)
    take.silence(300)
    let cues = DeliveryCues.analyze(samples: take.render(), wordSpansMs: take.spans)
    let rises = cues.filter { $0.kind == .pitchRise }
    #expect(rises.count == 1, "\(cues)")
    #expect(rises.first?.wordIndex == rising)
    #expect((rises.first?.pitchDeltaSemitones ?? 0) >= 5)
  }

  @Test func phraseFinalRiseWithoutWordTimings() {
    var take = CueSynth(seed: 31)
    take.silence(300)
    take.sentence(words: 7)
    let start = take.ms
    take.word(ms: 450, semitones: 0, toSemitones: 7)
    take.silence(600)
    take.sentence(words: 6)
    take.silence(300)
    let rises = DeliveryCues.analyze(samples: take.render()).filter { $0.kind == .pitchRise }
    #expect(rises.count == 1, "\(rises)")
    #expect(rises.allSatisfy { $0.wordIndex == nil && $0.startMs >= start - 20 })
  }

  @Test func fallingGlideIsNotPitchRise() {
    var take = CueSynth(seed: 12)
    take.silence(300)
    take.sentence(words: 7)
    take.word(ms: 450, semitones: 6, toSemitones: -2)
    take.silence(600)
    take.sentence(words: 6)
    take.silence(300)
    let cues = DeliveryCues.analyze(samples: take.render(), wordSpansMs: take.spans)
    #expect(!cues.contains { $0.kind == .pitchRise }, "\(cues)")
  }

  // MARK: - Stretches

  @Test func loudStretchIsSustainedLoud() {
    var take = CueSynth(seed: 13)
    take.silence(300)
    take.sentence(words: 10)
    let start = take.ms
    take.sentence(words: 9, db: -24 + 9)
    let end = take.ms
    take.sentence(words: 10)
    take.silence(300)
    let cues = DeliveryCues.analyze(samples: take.render(), wordSpansMs: take.spans)
    let loud = cues.filter { $0.kind == .sustainedLoud }
    #expect(loud.count == 1, "\(cues)")
    if let cue = loud.first {
      #expect(abs(cue.startMs - start) < 400 && abs(cue.endMs - end) < 400)
      #expect((cue.levelDeltaDb ?? 0) >= 6)
      #expect(cue.wordIndex == nil)
    }
    // Every word in the stretch is loud, so none stands out on its own.
    #expect(cues.filter { $0.kind == .emphasis }.count <= 1)
    #expect(!cues.contains { $0.kind == .sustainedSoft })
  }

  @Test func quietStretchIsSustainedSoft() {
    var take = CueSynth(seed: 14)
    take.silence(300)
    take.sentence(words: 10)
    take.sentence(words: 9, db: -24 - 10)
    take.sentence(words: 10)
    take.silence(300)
    let cues = DeliveryCues.analyze(samples: take.render(), wordSpansMs: take.spans)
    #expect(cues.filter { $0.kind == .sustainedSoft }.count == 1, "\(cues)")
    #expect(!cues.contains { $0.kind == .sustainedLoud })
  }

  @Test func evenlyLoudTakeHasNoSustainedCue() {
    var take = CueSynth(seed: 15)
    take.silence(300)
    take.sentence(words: 24, db: -10)
    take.silence(300)
    let cues = DeliveryCues.analyze(samples: take.render(), wordSpansMs: take.spans)
    #expect(!cues.contains { $0.kind == .sustainedLoud || $0.kind == .sustainedSoft }, "\(cues)")
  }

  @Test func climbingWordsAreRisingIntensity() {
    var take = CueSynth(seed: 16)
    take.silence(300)
    take.sentence(words: 8)
    take.silence(300)
    let first = take.ms
    for step in 0..<8 { take.word(db: -30 + Float(step) * 2) }
    let last = take.ms
    take.silence(300)
    take.sentence(words: 6)
    take.silence(300)
    let cues = DeliveryCues.analyze(samples: take.render(), wordSpansMs: take.spans)
    let rising = cues.filter { $0.kind == .risingIntensity }
    #expect(rising.count == 1, "\(cues)")
    if let cue = rising.first {
      #expect(cue.startMs >= first - 50 && cue.endMs <= last + 50)
      #expect((cue.levelDeltaDb ?? 0) >= 8)
    }
  }

  // MARK: - Breath, silence and noise

  @Test func fadingBreathBetweenPhrasesIsSigh() {
    var take = CueSynth(seed: 17)
    take.silence(300)
    take.sentence(words: 8)
    take.silence(300)
    let start = take.ms
    take.breath(ms: 900, db: -34)
    let end = take.ms
    take.silence(300)
    take.sentence(words: 8)
    take.silence(300)
    let samples = take.render()

    let timed = DeliveryCues.analyze(samples: samples, wordSpansMs: take.spans).filter { $0.kind == .sigh }
    #expect(timed.count == 1, "\(timed)")
    if let cue = timed.first {
      #expect(abs(cue.startMs - start) < 120 && abs(cue.endMs - end) < 250)
      #expect(cue.wordIndex == nil)
    }
    // Without word timings the breath could be an unvoiced word: hedge.
    let untimed = DeliveryCues.analyze(samples: samples).filter { $0.kind == .sigh }
    #expect(untimed.count == 1 && untimed.allSatisfy(\.tentative), "\(untimed)")
  }

  @Test func breathInsideAWordSpanIsNotSigh() {
    var take = CueSynth(seed: 18)
    take.silence(300)
    take.sentence(words: 8)
    take.silence(300)
    let start = take.ms
    take.breath(ms: 900, db: -34)
    take.spans.append([start, take.ms])
    take.silence(300)
    take.sentence(words: 8)
    take.silence(300)
    let cues = DeliveryCues.analyze(samples: take.render(), wordSpansMs: take.spans)
    #expect(!cues.contains { $0.kind == .sigh }, "\(cues)")
  }

  @Test func breathLikeSoundsThatAreNotSighsAbstain() {
    // An inhale (rising), a hiss (/s/-like), a steady rush and a faint breath.
    let shapes: [(String, (inout CueSynth) -> Void)] = [
      ("inhale", { $0.breath(ms: 700, db: -34, rising: true) }),
      ("hiss", { $0.breath(ms: 700, db: -30, cutoffHz: nil) }),
      ("steady", { $0.breath(ms: 900, db: -34, steady: true) }),
      ("faint", { $0.breath(ms: 900, db: -60) }),
      ("short", { $0.breath(ms: 220, db: -34) }),
    ]
    for (name, shape) in shapes {
      var take = CueSynth(seed: 19)
      take.silence(300)
      take.sentence(words: 8)
      take.silence(300)
      shape(&take)
      take.silence(300)
      take.sentence(words: 8)
      take.silence(300)
      let cues = DeliveryCues.analyze(samples: take.render(), wordSpansMs: take.spans)
      #expect(!cues.contains { $0.kind == .sigh }, "\(name): \(cues)")
    }
  }

  @Test func longInteriorSilenceIsPause() {
    var take = CueSynth(seed: 20)
    take.silence(1_500)
    take.sentence(words: 6)
    let start = take.ms
    take.silence(1_800)
    let end = take.ms
    take.sentence(words: 6)
    take.silence(700)
    take.sentence(words: 6)
    take.silence(2_000)
    let pauses = DeliveryCues.analyze(samples: take.render(), wordSpansMs: take.spans)
      .filter { $0.kind == .pause }
    #expect(pauses.count == 1, "\(pauses)")
    if let pause = pauses.first {
      #expect(abs(pause.startMs - start) < 60 && abs(pause.endMs - end) < 60)
      #expect(pause.strength > 0.6)
    }
  }

  @Test func clickInsideAPauseDoesNotSplitIt() {
    var take = CueSynth(seed: 21)
    take.silence(300)
    take.sentence(words: 6)
    take.silence(600)
    take.click(db: -40)
    take.silence(600)
    take.sentence(words: 6)
    take.silence(300)
    let pauses = DeliveryCues.analyze(samples: take.render()).filter { $0.kind == .pause }
    #expect(pauses.count == 1, "\(pauses)")
  }

  @Test func knockBetweenWordsIsNoiseNotEmphasis() {
    var take = CueSynth(seed: 22)
    take.silence(300)
    take.sentence(words: 8)
    take.silence(200)
    let start = take.ms
    take.click(db: -14)
    take.silence(200)
    take.sentence(words: 8)
    take.silence(300)
    let cues = DeliveryCues.analyze(samples: take.render(), wordSpansMs: take.spans)
    let noises = cues.filter { $0.kind == .noiseBurst }
    #expect(noises.count == 1, "\(cues)")
    #expect(noises.first.map { abs($0.startMs - start) <= 30 } == true)
    #expect(!cues.contains { $0.kind == .emphasis || $0.kind == .sigh })
  }

  @Test func quietClicksAreIgnored() {
    var take = CueSynth(seed: 23)
    take.silence(300)
    take.sentence(words: 6)
    take.silence(200)
    take.click(db: -45)
    take.silence(200)
    take.sentence(words: 6)
    take.silence(300)
    let cues = DeliveryCues.analyze(samples: take.render(), wordSpansMs: take.spans)
    #expect(!cues.contains { $0.kind == .noiseBurst }, "\(cues)")
  }

  // MARK: - Clipping

  @Test func flatToppedWordIsClipping() {
    var take = CueSynth(seed: 24)
    take.silence(300)
    take.sentence(words: 6)
    let clipped = take.spans.count
    take.word(db: -2, clipAt: 0.7)
    take.sentence(words: 6)
    take.silence(300)
    let analysis = DeliveryCues.analyzeWithDiagnostics(samples: take.render(), wordSpansMs: take.spans)
    let clips = analysis.cues.filter { $0.kind == .clipping }
    #expect(clips.count == 1, "\(analysis.cues)")
    #expect(clips.first?.wordIndex == clipped)
    #expect(analysis.diagnostics.clippedSamples > 100)
  }

  @Test func overFullScaleIsClipping() {
    var samples = [Float](repeating: 0, count: 16_000)
    samples[8_000] = 1.2
    let clips = DeliveryCues.analyze(samples: samples).filter { $0.kind == .clipping }
    #expect(clips.count == 1)
    #expect(clips.first?.startMs == 500)
  }

  @Test func loudCleanSpeechIsNotClipping() {
    var take = CueSynth(seed: 25)
    take.silence(300)
    take.sentence(words: 8, db: -11)
    take.silence(300)
    let cues = DeliveryCues.analyze(samples: take.render())
    #expect(!cues.contains { $0.kind == .clipping }, "\(cues)")
  }

  // MARK: - Contract

  @Test func malformedSpansAreIgnoredAndIndicesKept() {
    var take = CueSynth(seed: 26)
    take.silence(300)
    take.sentence(words: 6)
    let stressedSpan = { () -> [Int] in
      let start = take.ms
      take.word(db: -24 + 9)
      return [start, take.ms]
    }()
    take.sentence(words: 6)
    take.silence(300)
    let spans: [[Int]] = [[5], [-10, 20], [400, 300], [9_999_000, 9_999_100]]
      + take.spans.filter { $0 != stressedSpan } + [stressedSpan]
    let analysis = DeliveryCues.analyzeWithDiagnostics(samples: take.render(), wordSpansMs: spans)
    #expect(analysis.diagnostics.wordsUsed == take.spans.count)
    let emphasis = analysis.cues.filter { $0.kind == .emphasis }
    #expect(emphasis.map(\.wordIndex) == [spans.count - 1], "\(analysis.cues)")
  }

  @Test func outputIsSortedBoundedAndRounded() {
    var take = CueSynth(seed: 27)
    take.silence(300)
    take.sentence(words: 8)
    take.word(db: -24 + 9, semitones: 7)
    take.silence(1_400)
    take.breath(ms: 900, db: -34)
    take.silence(300)
    take.sentence(words: 8)
    take.silence(300)
    let samples = take.render()
    let cues = DeliveryCues.analyze(samples: samples, wordSpansMs: take.spans)
    #expect(cues.count >= 3)
    #expect(cues.map(\.startMs) == cues.map(\.startMs).sorted())
    for cue in cues {
      #expect((DeliveryCues.Tuning.minStrength...1).contains(cue.strength))
      #expect(cue.startMs >= 0 && cue.startMs < cue.endMs && cue.endMs <= samples.count / 16)
      #expect(cue.strength == (cue.strength * 100).rounded() / 100)
    }
    #expect(DeliveryCues.analyze(samples: samples, wordSpansMs: take.spans) == cues)
  }

  @Test func analysisStopsAtTheLimit() {
    var take = CueSynth(seed: 28)
    take.silence(300)
    take.sentence(words: 8)
    take.silence(2_000)
    take.sentence(words: 8)
    let analysis = DeliveryCues.analyzeWithDiagnostics(
      samples: take.render(), wordSpansMs: take.spans, maxAnalyzedMs: 2_000)
    #expect(analysis.diagnostics.analyzedMs == 2_000)
    #expect(analysis.diagnostics.durationMs == take.ms)
    #expect(analysis.cues.allSatisfy { $0.endMs <= 2_000 })
    #expect(!analysis.cues.contains { $0.kind == .pause })
  }

  @Test func diagnosticsDescribeTheSpeaker() {
    var take = CueSynth(seed: 29)
    take.silence(300)
    take.sentence(words: 10, db: -20, hz: 180, jitterDb: 0, jitterSemitones: 0, declines: false)
    take.silence(300)
    let diagnostics = DeliveryCues.analyzeWithDiagnostics(samples: take.render()).diagnostics
    #expect(diagnostics.relativeCuesAvailable)
    #expect(abs((diagnostics.medianPitchHz ?? 0) - 180) < 6)
    #expect(abs((diagnostics.speechLevelDbfs ?? 0) - -20) < 3)
    #expect(diagnostics.noiseFloorDbfs < -60)
  }

  @Test func cuesRoundTripThroughJSON() throws {
    let cues = [
      DeliveryCue(kind: .emphasis, startMs: 100, endMs: 400, strength: 0.8, wordIndex: 2, levelDeltaDb: 7.5),
      DeliveryCue(kind: .sigh, startMs: 900, endMs: 1_700, strength: 0.6, tentative: true),
    ]
    let data = try JSONEncoder().encode(cues)
    #expect(try JSONDecoder().decode([DeliveryCue].self, from: data) == cues)
    #expect(String(decoding: data, as: UTF8.self).contains("\"kind\":\"emphasis\""))
    #expect(DeliveryCue.Kind.allCases.map(\.rawValue) == [
      "emphasis", "raisedPitch", "pitchRise", "sustainedLoud", "sustainedSoft",
      "risingIntensity", "sigh", "pause", "clipping", "noiseBurst",
    ])
  }
}

/// Deterministic speech-like audio at 16 kHz with word spans in ms.
struct CueSynth {
  static let rate: Float = 16_000
  private(set) var samples: [Float] = []
  var spans: [[Int]] = []
  private var state: UInt64
  private var phase: Float = 0

  init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }

  var ms: Int { samples.count * 1000 / Int(Self.rate) }

  /// Uniform in -1...1.
  mutating func random() -> Float {
    state ^= state << 13
    state ^= state >> 7
    state ^= state << 17
    return Float(state >> 40) / Float(1 << 23) - 1
  }

  mutating func silence(_ ms: Int) {
    samples += [Float](repeating: 0, count: ms * 16)
  }

  /// A voiced word: harmonics of a pitch gliding from `semitones` to
  /// `toSemitones` (relative to `hz`), at `db` dBFS RMS, 20 ms ramps.
  mutating func word(
    ms: Int = 260, db: Float = -24, hz: Float = 120, semitones: Float = 0,
    toSemitones: Float? = nil, clipAt: Float? = nil
  ) {
    let count = ms * 16
    let start = msAt(samples.count)
    var out = [Float](repeating: 0, count: count)
    var sumSquares: Float = 0
    for n in 0..<count {
      let t = Float(n) / Float(count)
      let st = semitones + ((toSemitones ?? semitones) - semitones) * t
      let f0 = hz * pow(2, st / 12)
      phase += 2 * .pi * f0 / Self.rate
      if phase > 2 * .pi { phase -= 2 * .pi }
      var value: Float = 0
      var k: Float = 1
      while k * f0 < 3_800 {
        value += sin(k * phase) / k
        k += 1
      }
      out[n] = value
      sumSquares += value * value
    }
    let gain = pow(10, db / 20) / sqrt(sumSquares / Float(count))
    let ramp = 320
    for n in 0..<count {
      let edge = min(1, Float(min(n, count - 1 - n)) / Float(ramp))
      var value = out[n] * gain * edge
      if let clipAt { value = max(-clipAt, min(clipAt, value)) }
      out[n] = value
    }
    samples += out
    spans.append([start, msAt(samples.count)])
  }

  /// Words with gaps, small random level and pitch variation and (by
  /// default) a gentle fall in level and pitch across the sentence.
  mutating func sentence(
    words: Int, db: Float = -24, hz: Float = 120, jitterDb: Float = 1.5,
    jitterSemitones: Float = 1, declines: Bool = true
  ) {
    for index in 0..<words {
      let progress = Float(index) / Float(max(1, words - 1))
      let fall: Float = declines ? progress : 0
      let length = 200 + Int((random() + 1) * 90)
      let pitch = (declines ? 1 - 2 * fall : 0) + random() * jitterSemitones
      word(
        ms: length, db: db - 2 * fall + random() * jitterDb, hz: hz, semitones: pitch,
        toSemitones: pitch - (declines ? 1 : 0))
      silence(60 + Int((random() + 1) * 40))
    }
  }

  /// Breath noise: white noise through a one-pole low-pass (or unfiltered
  /// for a hiss), with a 60 ms rise and a linear-in-dB fade of 24 dB.
  mutating func breath(
    ms: Int, db: Float, cutoffHz: Float? = 1_800, rising: Bool = false, steady: Bool = false
  ) {
    let count = ms * 16
    let alpha = cutoffHz.map { 1 - exp(-2 * .pi * $0 / Self.rate) } ?? 1
    var low: Float = 0
    var raw = [Float](repeating: 0, count: count)
    var sumSquares: Float = 0
    for n in 0..<count {
      var value = random()
      if cutoffHz == nil {
        // Emphasise highs like /s/: first difference of white noise.
        let next = random()
        value = next - value
      }
      low += alpha * (value - low)
      raw[n] = low
      sumSquares += low * low
    }
    let gain = pow(10, db / 20) / sqrt(sumSquares / Float(count))
    let attack = 60 * 16
    for n in 0..<count {
      let t = Float(n) / Float(count)
      let fade = -24 * max(0, Float(n - attack)) / Float(count - attack)
      let envelopeDb: Float = steady ? 0 : (rising ? -24 * (1 - t) : fade)
      let ramp = min(1, Float(min(n, count - 1 - n)) / 160)
      let rise = rising || steady ? 1 : min(1, Float(n) / Float(attack))
      raw[n] *= gain * pow(10, envelopeDb / 20) * rise * ramp
    }
    samples += raw
  }

  /// A 6 ms decaying impulse burst at `db` dBFS peak RMS.
  mutating func click(db: Float) {
    let count = 96
    let amplitude = pow(10, db / 20) * 3
    for n in 0..<count {
      samples.append(random() * amplitude * exp(-Float(n) / 20))
    }
    silence(4)
  }

  /// The samples with a faint white noise floor (-75 dBFS RMS).
  mutating func render() -> [Float] {
    let floor = pow(10, Float(-75) / 20) * sqrt(3)
    var out = samples
    for n in out.indices { out[n] += random() * floor }
    return out
  }

  private func msAt(_ count: Int) -> Int { count * 1000 / Int(Self.rate) }
}
