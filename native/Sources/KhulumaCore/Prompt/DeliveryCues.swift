import Accelerate
import Foundation

/// One audible delivery signal in a take: a word said louder than its
/// neighbours, a stretch of raised voice, a long pause, a sigh-like breath.
///
/// Cues describe sound, not feeling. `emphasis` means "acoustically
/// prominent", never "angry"; `raisedPitch` means "higher than this speaker's
/// usual pitch in this take", never "surprised". Whoever renders cues decides
/// how to phrase them and must not upgrade them to emotions.
public struct DeliveryCue: Equatable, Codable, Sendable {
  public enum Kind: String, Codable, Sendable, CaseIterable {
    /// One word (or, without word timings, one short voiced chunk) clearly
    /// louder than the words around it, sometimes also higher.
    case emphasis
    /// A word or run of words spoken well above the take's median pitch.
    case raisedPitch
    /// A clear upward pitch glide within a word or at the end of a phrase
    /// (question-like or exclamatory intonation).
    case pitchRise
    /// A stretch of at least ~1.2 s spoken clearly louder than the rest.
    case sustainedLoud
    /// A stretch of at least ~1.2 s spoken clearly quieter than the rest.
    case sustainedSoft
    /// Loudness building word by word over a phrase (a crescendo).
    case risingIntensity
    /// An unvoiced breath outside words that peaks early and fades: a
    /// sigh-like exhalation. Often `tentative`.
    case sigh
    /// Silence of at least a second between stretches of speech.
    case pause
    /// The input hit full scale: loudness cues nearby are understated.
    case clipping
    /// A short, sharp non-speech sound (a knock, clap, bang) outside words.
    case noiseBurst
  }

  public let kind: Kind
  /// Milliseconds from the start of the samples.
  public let startMs: Int
  public let endMs: Int
  /// How clear the cue is, 0...1. Cues below ~0.5 are not emitted.
  public let strength: Double
  /// Index into the `wordSpansMs` given to `analyze`, when the cue belongs to
  /// one word. Nil for multi-word stretches, pauses, sighs and noises.
  public let wordIndex: Int?
  /// The signal fits but could plausibly be something else (a sigh that
  /// might be a breathy word). Render with hedging or drop.
  public let tentative: Bool
  /// Loudness against the comparison used for this cue (neighbouring words,
  /// the rest of the take, or the rise across a crescendo), in dB.
  public let levelDeltaDb: Double?
  /// Pitch against the comparison used for this cue, in semitones.
  public let pitchDeltaSemitones: Double?

  public init(
    kind: Kind,
    startMs: Int,
    endMs: Int,
    strength: Double,
    wordIndex: Int? = nil,
    tentative: Bool = false,
    levelDeltaDb: Double? = nil,
    pitchDeltaSemitones: Double? = nil
  ) {
    self.kind = kind
    self.startMs = startMs
    self.endMs = endMs
    self.strength = strength
    self.wordIndex = wordIndex
    self.tentative = tentative
    self.levelDeltaDb = levelDeltaDb
    self.pitchDeltaSemitones = pitchDeltaSemitones
  }
}

/// Finds audible delivery cues in a finished take's 16 kHz mono samples:
/// loudness, pitch, pauses, breaths, clipping and noises. Energy, zero
/// crossings and a normalised-autocorrelation pitch track only: no model.
///
/// Everything is relative to the speaker within the same take (microphone
/// gain is unknown), so a take that is loud throughout has no `sustainedLoud`
/// cue. Cues needing a reference abstain when the take has too little voiced
/// speech (see `Diagnostics`). When in doubt, a detector stays silent.
///
/// Cost is linear in duration: about 50 ms per minute of speech on an M1
/// in a release build, with working memory of about 1.5x the input. Input
/// past `Tuning.maxAnalyzedMs` (10 minutes) is ignored.
public enum DeliveryCues {
  public static let sampleRate = 16_000

  /// In-memory measurements for the lab. No samples or words.
  public struct Diagnostics: Equatable, Codable, Sendable {
    public let durationMs: Int
    /// Shorter than `durationMs` when the take was over the limit.
    public let analyzedMs: Int
    /// The room: 10th-percentile frame level, capped at -48 dBFS.
    public let noiseFloorDbfs: Double
    /// Frames above this count as sound rather than room.
    public let activeGateDbfs: Double
    public let voicedMs: Int
    /// Median level of voiced frames; nil when too little voiced speech.
    public let speechLevelDbfs: Double?
    /// Median pitch of voiced frames; nil when too little voiced speech.
    public let medianPitchHz: Double?
    public let clippedSamples: Int
    /// Enough voiced speech for emphasis, pitch and intensity cues.
    public let relativeCuesAvailable: Bool
    /// Enough voiced speech for loud and soft stretches.
    public let sustainedCuesAvailable: Bool
    /// Word spans that were valid and inside the analysed audio.
    public let wordsUsed: Int
    /// Words with enough voiced audio to measure loudness.
    public let wordsMeasured: Int
  }

  public struct Analysis: Equatable, Codable, Sendable {
    public let cues: [DeliveryCue]
    public let diagnostics: Diagnostics
    public let windows: [DeliveryWindow]
  }

  /// Every threshold in one place. Synthetic calibration notes are in
  /// `DeliveryCuesTests`; tune against real takes before loosening.
  public enum Tuning {
    /// Input beyond this is not analysed (bounds time and memory).
    public static let maxAnalyzedMs = 600_000

    // Activity
    /// The adaptive room floor never counts above this: in a take that is
    /// nearly all speech the 10th percentile is the speaker, not the room.
    public static let maxNoiseFloorDbfs: Float = -48
    /// A frame is active above the floor plus this, and above `minActiveDbfs`.
    public static let activeMarginDb: Float = 8
    public static let minActiveDbfs: Float = -62

    // Pitch
    public static let minPitchHz: Float = 70
    public static let maxPitchHz: Float = 500
    /// Normalised autocorrelation needed to call a frame voiced.
    public static let voicingThreshold: Float = 0.6

    // Baselines
    public static let minVoicedMsForRelative = 1_000
    public static let minVoicedMsForSustained = 3_000

    // Emphasis
    /// Neighbouring words within this distance form the comparison.
    public static let emphasisContextMs = 2_500
    /// Louder than the neighbours by this alone...
    public static let emphasisLevelDb: Float = 6
    /// ...or by this together with `emphasisPitchSemitones` higher.
    public static let emphasisMixedLevelDb: Float = 3
    public static let emphasisPitchSemitones: Float = 3
    /// At most one emphasised word in this many measured words.
    public static let wordsPerEmphasis = 6

    // Pitch
    public static let raisedPitchSemitones: Float = 5
    public static let pitchRiseSemitones: Float = 4

    // Stretches
    public static let sustainedContrastDb: Float = 6
    public static let sustainedMinMs = 1_200
    public static let risingMinDb: Float = 6
    public static let risingMaxMs = 15_000

    // Sigh
    public static let sighMinMs = 350
    public static let sighMaxMs = 2_500
    public static let sighMinDecayDb: Float = 8

    // Silence and noise
    public static let pauseMinMs = 1_000
    public static let noiseBurstMaxMs = 300
    /// Peak-to-RMS within a frame that marks an impulsive sound, in dB.
    public static let noiseBurstCrestDb: Float = 11

    /// Cues below this strength are dropped.
    public static let minStrength = 0.5
  }

  /// Cues sorted by start time. Word spans are `[startMs, endMs]` pairs from
  /// the transcriber; malformed or out-of-range spans are ignored.
  public static func analyze(samples: [Float], wordSpansMs: [[Int]] = []) -> [DeliveryCue] {
    analyzeWithDiagnostics(samples: samples, wordSpansMs: wordSpansMs).cues
  }

  public static func analyzeWithDiagnostics(
    samples: [Float],
    wordSpansMs: [[Int]] = [],
    maxAnalyzedMs: Int = Tuning.maxAnalyzedMs,
    collectWindows: Bool = false
  ) -> Analysis {
    let durationMs = samples.count * 1000 / sampleRate
    let limitMs = min(Tuning.maxAnalyzedMs, max(0, maxAnalyzedMs))
    let limit = min(samples.count, limitMs * (sampleRate / 1000))
    let frameCount = limit / hop
    guard frameCount >= 3 else {
      return Analysis(cues: [], diagnostics: .init(
        durationMs: durationMs, analyzedMs: frameCount * hopMs, noiseFloorDbfs: Double(floorDbfs),
        activeGateDbfs: Double(Tuning.minActiveDbfs), voicedMs: 0, speechLevelDbfs: nil,
        medianPitchHz: nil, clippedSamples: 0, relativeCuesAvailable: false,
        sustainedCuesAvailable: false, wordsUsed: 0, wordsMeasured: 0), windows: [])
    }
    let analyzedMs = frameCount * hopMs

    // Cleaned signal, clipping and per-frame features.
    let (filtered, clipEvents) = samples.withUnsafeBufferPointer { prepare($0, count: frameCount * hop) }
    let features = filtered.withUnsafeBufferPointer { frameFeatures($0, frameCount: frameCount) }
    let noiseFloor = min(percentile(features.level, 0.10), Tuning.maxNoiseFloorDbfs)
    let gate = max(noiseFloor + Tuning.activeMarginDb, Tuning.minActiveDbfs)
    let active = features.level.map { $0 >= gate }
    let pitch = filtered.withUnsafeBufferPointer {
      pitchTrack($0, frameCount: frameCount, active: active, hf: features.hf)
    }

    let voicedFrames = (0..<frameCount).filter { pitch.voiced[$0] }
    let voicedMs = voicedFrames.count * hopMs
    let relative = voicedMs >= Tuning.minVoicedMsForRelative
    let sustained = voicedMs >= Tuning.minVoicedMsForSustained
    let baseLevel = voicedFrames.isEmpty ? nil : median(voicedFrames.map { features.level[$0] })
    let basePitch = voicedFrames.isEmpty ? nil : median(voicedFrames.map { pitch.semitones[$0] })

    let words = wordUnits(wordSpansMs, frameCount: frameCount, analyzedMs: analyzedMs)
    let units = measure(
      words.isEmpty ? chunkUnits(pitch.voiced) : words,
      level: features.level, pitch: pitch)

    let take = Take(
      frameCount: frameCount, level: features.level, hf: features.hf, peak: features.peak,
      active: active, voiced: pitch.voiced, semitones: pitch.semitones, noiseFloor: noiseFloor,
      gate: gate, baseLevel: relative ? baseLevel : nil, basePitch: relative ? basePitch : nil,
      voicedFrames: voicedFrames, units: units, hasWords: !words.isEmpty,
      wordSpans: words.map { ($0.startMs, $0.endMs, $0.word ?? -1) })

    var cues: [DeliveryCue] = []
    cues += clippingCues(clipEvents, take: take)
    cues += pauseCues(take)
    cues += noiseBurstCues(take)
    cues += sighCues(take)
    if relative {
      cues += emphasisCues(take)
      cues += raisedPitchCues(take)
      cues += pitchRiseCues(take)
      cues += risingIntensityCues(take)
    }
    if sustained {
      cues += sustainedCues(take, loud: true)
      cues += sustainedCues(take, loud: false)
    }
    cues = cues.filter { $0.strength >= Tuning.minStrength }.sorted(by: cueOrder)

    let diagnostics = Diagnostics(
      durationMs: durationMs, analyzedMs: analyzedMs, noiseFloorDbfs: round1(noiseFloor),
      activeGateDbfs: round1(gate), voicedMs: voicedMs,
      speechLevelDbfs: relative ? baseLevel.map(round1) : nil,
      medianPitchHz: relative ? basePitch.map { round1(hz(fromSemitones: $0)) } : nil,
      clippedSamples: clipEvents.reduce(0) { $0 + $1.count },
      relativeCuesAvailable: relative, sustainedCuesAvailable: sustained,
      wordsUsed: words.count, wordsMeasured: words.isEmpty ? 0 : units.filter { $0.level != nil }.count)
    return Analysis(
      cues: cues, diagnostics: diagnostics,
      windows: collectWindows ? DeliveryWindow.measure(take) : [])
  }

  // MARK: - Framing

  /// 10 ms hop: frame `i` stands for milliseconds `[i*10, i*10+10)`.
  static let hopMs = 10
  static let hop = 160
  /// 25 ms analysis window, centred on the hop.
  static let window = 400
  static let floorDbfs: Float = -140

  static func startMs(_ frame: Int) -> Int { frame * hopMs }
  static func endMs(_ frame: Int) -> Int { (frame + 1) * hopMs }

  struct ClipEvent {
    var first: Int
    var last: Int
    var count: Int
  }

  /// Finite, DC-blocked copy (one-pole high-pass near 40 Hz) plus clipped
  /// regions: samples at or over full scale, or runs of three or more equal
  /// samples at the take's own peak (clipped, then scaled down). A smooth
  /// peak above ~20 Hz never holds still for three samples.
  static func prepare(_ src: UnsafeBufferPointer<Float>, count: Int) -> ([Float], [ClipEvent]) {
    var peak: Float = 0
    for n in 0..<count where src[n].isFinite { peak = max(peak, min(4, abs(src[n]))) }
    let flatLevel = peak * 0.998
    let flatCheck = peak >= 0.25
    let mergeGap = sampleRate * 150 / 1000

    var out = [Float](repeating: 0, count: count)
    var events: [ClipEvent] = []
    var runStart = -1
    var runLength = 0
    var runHasOver = false
    var previous: Float = 0
    var previousOut: Float = 0
    var previousIn: Float = 0

    func closeRun(endingBefore n: Int) {
      defer { runStart = -1; runLength = 0; runHasOver = false }
      guard runStart >= 0, runLength >= 3 || runHasOver else { return }
      let last = n - 1
      if var event = events.last, runStart - event.last <= mergeGap {
        event.last = last
        event.count += runLength
        events[events.count - 1] = event
      } else {
        events.append(ClipEvent(first: runStart, last: last, count: runLength))
      }
    }

    out.withUnsafeMutableBufferPointer { dst in
      for n in 0..<count {
        // Leave headroom for resampling overshoot but bound malformed
        // floating-point audio before taking differences and squaring.
        let v = src[n].isFinite ? max(-4, min(4, src[n])) : 0
        let y = v - previousIn + 0.985 * previousOut
        dst[n] = y
        previousIn = v
        previousOut = y

        let a = abs(v)
        let over = a >= 1
        let flat = flatCheck && a >= flatLevel && abs(v - previous) <= peak * 1e-4
        if over || flat {
          if runStart < 0 {
            // A flat run starts on the sample before the first repeat.
            runStart = over ? n : n - 1
            runLength = over ? 1 : 2
          } else {
            runLength += 1
          }
          // Overs count from a single sample; flat tops need three.
          runHasOver = runHasOver || over
        } else {
          closeRun(endingBefore: n)
        }
        previous = v
      }
      closeRun(endingBefore: count)
    }
    return (out, events)
  }

  struct Features {
    var level: [Float]
    /// Energy of the first difference over energy: about 0.05 for vowels,
    /// 0.3-1.5 for breath, 2 for white noise, higher for /s/.
    var hf: [Float]
    /// Peak-to-RMS in dB.
    var peak: [Float]
  }

  static func frameFeatures(_ x: UnsafeBufferPointer<Float>, frameCount: Int) -> Features {
    var level = [Float](repeating: floorDbfs, count: frameCount)
    var hf = [Float](repeating: 0, count: frameCount)
    var crest = [Float](repeating: 0, count: frameCount)
    let n = x.count
    guard let base = x.baseAddress else { return Features(level: level, hf: hf, peak: crest) }
    for i in 0..<frameCount {
      let centre = i * hop + hop / 2
      let lo = max(0, centre - window / 2)
      let hi = min(n, centre + window / 2)
      let length = hi - lo
      guard length > 1 else { continue }
      var energy: Float = 0
      vDSP_svesq(base + lo, 1, &energy, vDSP_Length(length))
      var maxMagnitude: Float = 0
      vDSP_maxmgv(base + lo, 1, &maxMagnitude, vDSP_Length(length))
      var diff: Float = 0
      for k in (lo + 1)..<hi {
        let d = x[k] - x[k - 1]
        diff += d * d
      }
      let meanSquare = energy / Float(length)
      level[i] = max(floorDbfs, 10 * log10(max(meanSquare, 1e-14)))
      hf[i] = energy > 1e-12 ? diff / energy : 0
      crest[i] = meanSquare > 1e-14 ? 20 * log10(maxMagnitude / sqrt(meanSquare)) : 0
    }
    return Features(level: level, hf: hf, peak: crest)
  }

  // MARK: - Pitch

  struct Pitch {
    var voiced: [Bool]
    /// Semitones re 100 Hz; meaningless where not voiced.
    var semitones: [Float]
  }

  static func semitones(fromHz value: Float) -> Float { 12 * log2(value / 100) }
  static func hz(fromSemitones value: Float) -> Float { 100 * pow(2, value / 12) }

  /// Normalised cross-correlation on a 2x-decimated copy, one estimate per
  /// active, non-noisy frame; then octave-island cleanup, a 5-frame median
  /// and removal of voiced stretches shorter than 40 ms.
  static func pitchTrack(
    _ x: UnsafeBufferPointer<Float>, frameCount: Int, active: [Bool], hf: [Float]
  ) -> Pitch {
    let rate = Float(sampleRate / 2)
    let length = 240  // 30 ms at 8 kHz
    let minLag = Int((rate / Tuning.maxPitchHz).rounded(.down))
    let maxLag = Int((rate / Tuning.minPitchHz).rounded(.up))
    let reach = length + maxLag + 1

    // [1 3 3 1]/8 low-pass and decimate.
    let count8 = x.count / 2
    var x8 = [Float](repeating: 0, count: count8)
    for k in 0..<count8 {
      let j = 2 * k
      let a = j > 0 ? x[j - 1] : 0
      let b = x[j]
      let c = j + 1 < x.count ? x[j + 1] : 0
      let d = j + 2 < x.count ? x[j + 2] : 0
      x8[k] = (a + 3 * b + 3 * c + d) * 0.125
    }

    var hzTrack = [Float](repeating: 0, count: frameCount)
    var r = [Float](repeating: 0, count: maxLag + 2)
    x8.withUnsafeBufferPointer { buffer in
      guard let p = buffer.baseAddress else { return }
      for i in 0..<frameCount where active[i] && hf[i] < 1.0 {
        let centre = i * (hop / 2) + hop / 4
        let s = centre - reach / 2
        guard s >= 0, s + reach <= count8 else { continue }
        var e0: Float = 0
        vDSP_svesq(p + s, 1, &e0, vDSP_Length(length))
        guard e0 > 1e-10 else { continue }
        let first = minLag - 1
        var eLag: Float = 0
        vDSP_svesq(p + s + first, 1, &eLag, vDSP_Length(length))
        var best: Float = -1
        for lag in first...(maxLag + 1) {
          if lag > first {
            let out = p[s + lag - 1]
            let into = p[s + lag - 1 + length]
            eLag = max(0, eLag - out * out + into * into)
          }
          var dot: Float = 0
          vDSP_dotpr(p + s, 1, p + s + lag, 1, &dot, vDSP_Length(length))
          let value = dot / sqrt(e0 * eLag + 1e-20)
          r[lag] = value
          if lag >= minLag && lag <= maxLag { best = max(best, value) }
        }
        guard best >= Tuning.voicingThreshold else { continue }
        // Shortest period among near-best peaks: avoids halving the pitch.
        var chosen = -1
        for lag in minLag...maxLag
        where r[lag] >= 0.9 * best && r[lag] >= r[lag - 1] && r[lag] >= r[lag + 1] {
          chosen = lag
          break
        }
        guard chosen > 0 else { continue }
        let left = r[chosen - 1], mid = r[chosen], right = r[chosen + 1]
        let denominator = left - 2 * mid + right
        let shift = denominator < 0 ? max(-0.5, min(0.5, 0.5 * (left - right) / denominator)) : 0
        hzTrack[i] = rate / (Float(chosen) + shift)
      }
    }

    var voiced = hzTrack.map { $0 > 0 }
    let st = hzTrack.map { $0 > 0 ? semitones(fromHz: $0) : 0 }

    // Segments: voiced frames joined while pitch moves under 5 semitones per
    // 10 ms (faster is a tracking error or a new word, never a glide).
    var segments: [ClosedRange<Int>] = []
    var i = 0
    while i < frameCount {
      guard voiced[i] else { i += 1; continue }
      var j = i
      while j + 1 < frameCount && voiced[j + 1] && abs(st[j + 1] - st[j]) <= 5 { j += 1 }
      segments.append(i...j)
      i = j + 1
    }
    // Octave errors: short islands about an octave off a longer neighbour.
    let medians = segments.map { median(Array(st[$0])) }
    for (index, segment) in segments.enumerated() where segment.count <= 8 {
      for other in [index - 1, index + 1] where segments.indices.contains(other) {
        let neighbour = segments[other]
        let touching = neighbour.upperBound + 1 == segment.lowerBound || segment.upperBound + 1 == neighbour.lowerBound
        guard touching, neighbour.count > segment.count else { continue }
        let distance = abs(medians[index] - medians[other])
        if distance >= 9 && distance <= 15 { for k in segment { voiced[k] = false } }
      }
    }
    // 5-frame median within each segment, then drop blips under 40 ms.
    var smoothed = st
    for segment in segments {
      for k in segment where voiced[k] {
        var window: [Float] = []
        for m in max(segment.lowerBound, k - 2)...min(segment.upperBound, k + 2) where voiced[m] {
          window.append(st[m])
        }
        smoothed[k] = median(window)
      }
      let kept = segment.filter { voiced[$0] }
      if kept.count < 4 { for k in kept { voiced[k] = false } }
    }
    return Pitch(voiced: voiced, semitones: smoothed)
  }

  // MARK: - Units (words, or voiced chunks without word timings)

  struct Unit {
    var first: Int
    var last: Int
    var startMs: Int
    var endMs: Int
    var word: Int?
    /// 80th percentile of voiced frame levels; nil under 3 voiced frames.
    var level: Float?
    /// Median voiced pitch in semitones; nil under 3 voiced frames.
    var pitch: Float?
    var voiced: [Int] = []

    var centreMs: Double { Double(startMs + endMs) / 2 }
  }

  static func wordUnits(_ spans: [[Int]], frameCount: Int, analyzedMs: Int) -> [Unit] {
    var units: [Unit] = []
    for (index, span) in spans.enumerated() {
      guard span.count == 2, span[0] >= 0, span[1] > span[0], span[0] < analyzedMs else { continue }
      let start = span[0]
      let end = min(span[1], analyzedMs)
      var first = (start + hopMs / 2 - 1) / hopMs
      var last = (end - hopMs / 2 - 1) / hopMs
      if last < first {
        first = min(frameCount - 1, (start + end) / 2 / hopMs)
        last = first
      }
      first = max(0, min(frameCount - 1, first))
      last = max(first, min(frameCount - 1, last))
      units.append(Unit(first: first, last: last, startMs: start, endMs: end, word: index))
    }
    return units.sorted { ($0.startMs, $0.word ?? 0) < ($1.startMs, $1.word ?? 0) }
  }

  /// Voiced runs (bridging gaps up to 30 ms), split into chunks of at most
  /// 300 ms: syllable-sized stand-ins for words.
  static func chunkUnits(_ voiced: [Bool]) -> [Unit] {
    var runs: [(Int, Int)] = []
    var i = 0
    while i < voiced.count {
      guard voiced[i] else { i += 1; continue }
      var j = i
      while true {
        var k = j + 1
        while k < voiced.count && !voiced[k] && k - j <= 3 { k += 1 }
        if k < voiced.count && voiced[k] && k - j <= 3 { j = k } else { break }
      }
      runs.append((i, j))
      i = j + 1
    }
    var units: [Unit] = []
    for (first, last) in runs where last - first + 1 >= 5 {
      let length = last - first + 1
      let pieces = (length + 29) / 30
      for piece in 0..<pieces {
        let a = first + piece * length / pieces
        let b = first + (piece + 1) * length / pieces - 1
        units.append(Unit(first: a, last: b, startMs: startMs(a), endMs: endMs(b), word: nil))
      }
    }
    return units
  }

  static func measure(_ units: [Unit], level: [Float], pitch: Pitch) -> [Unit] {
    units.map { unit in
      var unit = unit
      unit.voiced = (unit.first...unit.last).filter { pitch.voiced[$0] }
      if unit.voiced.count >= 3 {
        unit.level = percentile(unit.voiced.map { level[$0] }, 0.8)
        unit.pitch = median(unit.voiced.map { pitch.semitones[$0] })
      }
      return unit
    }
  }

  // MARK: - Detectors

  struct Take {
    let frameCount: Int
    let level: [Float]
    let hf: [Float]
    let peak: [Float]
    let active: [Bool]
    let voiced: [Bool]
    let semitones: [Float]
    let noiseFloor: Float
    let gate: Float
    /// Nil when there is too little voiced speech to compare against.
    let baseLevel: Float?
    let basePitch: Float?
    let voicedFrames: [Int]
    let units: [Unit]
    let hasWords: Bool
    /// (startMs, endMs, original index), sorted by start.
    let wordSpans: [(Int, Int, Int)]

    func overlapMs(_ start: Int, _ end: Int) -> Int {
      wordSpans.reduce(0) { $0 + max(0, min(end, $1.1) - max(start, $1.0)) }
    }

    func word(mostOverlapping start: Int, _ end: Int) -> Int? {
      var best: (Int, Int)?
      for span in wordSpans {
        let overlap = min(end, span.1) - max(start, span.0)
        if overlap > 0 && overlap > (best?.1 ?? 0) { best = (span.2, overlap) }
      }
      return best?.0
    }
  }

  static func clippingCues(_ events: [ClipEvent], take: Take) -> [DeliveryCue] {
    events.map { event in
      let start = event.first * 1000 / sampleRate
      let end = max(start + hopMs, (event.last + 1) * 1000 / sampleRate)
      // 3 clipped samples ~0.5, 100 or more 1.0.
      let strength = min(1, 0.25 + 0.75 * log10(Double(event.count)) / 2)
      return DeliveryCue(
        kind: .clipping, startMs: start, endMs: end, strength: round2(max(0.5, strength)),
        wordIndex: take.word(mostOverlapping: start, end))
    }
  }

  /// Silences of a second or more between the first and last voiced
  /// frames. Unvoiced blips of up to 30 ms inside a silence do not break it.
  static func pauseCues(_ take: Take) -> [DeliveryCue] {
    guard let first = take.voicedFrames.first, let last = take.voicedFrames.last, last > first else { return [] }
    var silent = (0..<take.frameCount).map { !take.active[$0] }
    var i = first
    while i <= last {
      guard take.active[i] else { i += 1; continue }
      var j = i
      while j + 1 <= last && take.active[j + 1] { j += 1 }
      if j - i + 1 <= 3, i > first, j < last, !(i...j).contains(where: { take.voiced[$0] }) {
        for k in i...j { silent[k] = true }
      }
      i = j + 1
    }
    var cues: [DeliveryCue] = []
    i = first
    while i <= last {
      guard silent[i] else { i += 1; continue }
      var j = i
      while j + 1 <= last && silent[j + 1] { j += 1 }
      let length = (j - i + 1) * hopMs
      if length >= Tuning.pauseMinMs {
        cues.append(DeliveryCue(
          kind: .pause, startMs: startMs(i), endMs: endMs(j),
          strength: round2(min(1, 0.5 + 0.5 * Double(length - Tuning.pauseMinMs) / 2_000))))
      }
      i = j + 1
    }
    return cues
  }

  /// Short, impulsive, unvoiced sounds at least about as loud as speech,
  /// away from voicing and outside word spans.
  static func noiseBurstCues(_ take: Take) -> [DeliveryCue] {
    let threshold = take.baseLevel.map { $0 - 3 } ?? (take.noiseFloor + 30)
    let maxFrames = Tuning.noiseBurstMaxMs / hopMs
    var cues: [DeliveryCue] = []
    var i = 0
    while i < take.frameCount {
      guard take.active[i] else { i += 1; continue }
      var j = i
      while j + 1 < take.frameCount && take.active[j + 1] { j += 1 }
      defer { i = j + 1 }
      guard j - i + 1 <= maxFrames else { continue }
      let lo = max(0, i - 2), hi = min(take.frameCount - 1, j + 2)
      guard !(lo...hi).contains(where: { take.voiced[$0] }) else { continue }
      let loudest = (i...j).max { take.level[$0] < take.level[$1] }!
      let peak = take.level[loudest]
      guard peak >= threshold else { continue }
      let before = i > 0 ? take.level[i - 1] : take.noiseFloor
      let attack = (i...j).map { k in take.level[k] - (k > i ? take.level[k - 1] : before) }.max() ?? 0
      let crest = (i...j).map { take.peak[$0] }.max() ?? 0
      guard attack >= 12, crest >= Tuning.noiseBurstCrestDb else { continue }
      let start = startMs(i), end = endMs(j)
      if take.hasWords && take.overlapMs(start - 30, end + 30) > 0 { continue }
      cues.append(DeliveryCue(
        kind: .noiseBurst, startMs: start, endMs: end,
        strength: round2(min(1, 0.5 + Double(peak - threshold) / 20)),
        levelDeltaDb: take.baseLevel.map { round1(peak - $0) }))
    }
    return cues
  }

  /// Unvoiced breath regions that rise quickly, then fade by at least 8 dB
  /// in a roughly straight line (in dB), outside words. Without word
  /// timings, or when the fit is loose, the cue is tentative.
  static func sighCues(_ take: Take) -> [DeliveryCue] {
    let edge = take.noiseFloor + 5
    let minPeak = max(take.gate + 4, take.noiseFloor + 12)
    // 50 ms moving average, so syllable flutter does not pick the peak.
    var smooth = [Float](repeating: take.noiseFloor, count: take.frameCount)
    for k in 0..<take.frameCount {
      let lo = max(0, k - 2), hi = min(take.frameCount - 1, k + 2)
      smooth[k] = (lo...hi).reduce(0) { $0 + take.level[$1] } / Float(hi - lo + 1)
    }
    var cues: [DeliveryCue] = []
    var i = 0
    while i < take.frameCount {
      guard smooth[i] >= edge else { i += 1; continue }
      var j = i
      while j + 1 < take.frameCount {
        if smooth[j + 1] >= edge { j += 1; continue }
        var k = j + 1
        while k < take.frameCount && smooth[k] < edge && k - j <= 5 { k += 1 }
        if k < take.frameCount && smooth[k] >= edge && k - j <= 5 { j = k } else { break }
      }
      defer { i = j + 1 }
      let length = (j - i + 1) * hopMs
      guard length >= Tuning.sighMinMs, length <= Tuning.sighMaxMs else { continue }

      // Unvoiced, except perhaps a voiced onset ("haaah").
      let voicedCount = (i...j).filter { take.voiced[$0] }.count
      let voicedShare = Double(voicedCount) / Double(j - i + 1)
      let tail = i + (j - i + 1) * 2 / 5
      guard voicedShare <= 0.3, !(tail...j).contains(where: { take.voiced[$0] }) else { continue }

      // Loud enough to hear, not louder than speech.
      let peakFrame = (i...j).max { smooth[$0] < smooth[$1] }!
      let peak = smooth[peakFrame]
      guard peak >= minPeak else { continue }
      if let base = take.baseLevel, peak < base - 22 || peak > base + 6 { continue }

      // Breath noise, not hum or hiss.
      let breathy = (i...j).filter { !take.voiced[$0] && take.level[$0] >= take.noiseFloor + 8 }
      guard breathy.count >= 10 else { continue }
      let hf = median(breathy.map { take.hf[$0] })
      guard hf >= 0.12, hf <= 1.6 else { continue }

      // Early peak, then a steady fade.
      guard peakFrame - i <= (j - i) * 45 / 100 else { continue }
      let decayFrames = Array(peakFrame...j)
      guard decayFrames.count >= 15 else { continue }
      let lastShare = max(3, (j - i + 1) * 15 / 100)
      let end = (j - lastShare + 1...j).reduce(Float(0)) { $0 + smooth[$1] } / Float(lastShare)
      let decay = peak - end
      guard decay >= Tuning.sighMinDecayDb,
        let fit = fitLine(decayFrames.map { Double($0) * 0.01 }, decayFrames.map { Double(smooth[$0]) }),
        fit.slope <= -6, fit.r2 >= 0.5
      else { continue }

      // Something just before it (a word ending, a click) makes it ambiguous.
      let quietBefore = i < 10 || (max(0, i - 10)..<i).allSatisfy { !take.active[$0] }
      let start = startMs(i), stop = endMs(j)
      if take.hasWords && take.overlapMs(start, stop) * 5 > length { continue }

      let decayScore = Double(min(1, (decay - Tuning.sighMinDecayDb) / 12))
      let fitScore = min(1, max(0, (fit.r2 - 0.5) / 0.4))
      let unvoicedScore = 1 - voicedShare / 0.3
      let durationScore = (500...1_800).contains(length) ? 1.0 : 0.5
      let strength = 0.3 + 0.25 * decayScore + 0.2 * fitScore + 0.15 * unvoicedScore + 0.1 * durationScore
      let tentative = strength < 0.75 || !take.hasWords || !quietBefore || take.baseLevel == nil
      cues.append(DeliveryCue(
        kind: .sigh, startMs: start, endMs: stop, strength: round2(min(1, strength)),
        tentative: tentative, levelDeltaDb: take.baseLevel.map { round1(peak - $0) }))
    }
    return cues
  }

  /// Words clearly louder (or louder and higher) than the words within
  /// 2.5 s either side, and not quieter than their immediate neighbours.
  static func emphasisCues(_ take: Take) -> [DeliveryCue] {
    let measured = take.units.filter { $0.level != nil }
    guard measured.count >= 3 else { return [] }
    var found: [DeliveryCue] = []
    for (index, unit) in measured.enumerated() {
      let context = measured.enumerated().filter { other in
        other.offset != index
          && abs(other.element.centreMs - unit.centreMs) <= Double(Tuning.emphasisContextMs)
      }.map(\.element)
      guard context.count >= 2, let level = unit.level else { continue }
      let extra: Float = context.count < 4 ? 2 : 0
      let levelDelta = level - median(context.compactMap(\.level))
      let contextPitch = context.compactMap(\.pitch)
      let pitchDelta: Float? =
        if let pitch = unit.pitch, contextPitch.count >= 2 { pitch - median(contextPitch) } else { nil }

      var neighbourOK = true
      for neighbour in [index - 1, index + 1] where measured.indices.contains(neighbour) {
        let other = measured[neighbour]
        let gap = max(other.startMs - unit.endMs, unit.startMs - other.endMs)
        if gap <= 800, let otherLevel = other.level, level < otherLevel - 1.5 { neighbourOK = false }
      }
      guard neighbourOK else { continue }

      let pitchUp = pitchDelta ?? 0
      let qualifies =
        levelDelta >= Tuning.emphasisLevelDb + extra
        || (levelDelta >= Tuning.emphasisMixedLevelDb + extra && pitchUp >= Tuning.emphasisPitchSemitones)
      guard qualifies else { continue }
      let strength = 0.2 + 0.07 * Double(levelDelta - extra) + 0.05 * Double(max(0, pitchUp))
      found.append(DeliveryCue(
        kind: .emphasis, startMs: unit.startMs, endMs: unit.endMs, strength: round2(min(1, strength)),
        wordIndex: unit.word, levelDeltaDb: round1(levelDelta),
        pitchDeltaSemitones: pitchDelta.map(round1)))
    }
    let cap = max(1, measured.count / Tuning.wordsPerEmphasis)
    return Array(found.sorted { $0.strength > $1.strength }.prefix(cap))
  }

  /// Words at least 5 semitones above the take's median pitch and 3 above
  /// their neighbours; adjacent words merge into one stretch.
  static func raisedPitchCues(_ take: Take) -> [DeliveryCue] {
    guard let base = take.basePitch else { return [] }
    let pitched = take.units.filter { $0.pitch != nil }
    guard pitched.count >= 2 else { return [] }
    var raised: [(unit: Unit, delta: Float)] = []
    for (index, unit) in pitched.enumerated() {
      guard let pitch = unit.pitch, pitch - base >= Tuning.raisedPitchSemitones else { continue }
      let context = pitched.enumerated().filter {
        $0.offset != index && abs($0.element.centreMs - unit.centreMs) <= Double(Tuning.emphasisContextMs)
      }.compactMap(\.element.pitch)
      if context.count >= 2 && pitch - median(context) < 3 { continue }
      raised.append((unit, pitch - base))
    }
    // Merge neighbours into stretches.
    var groups: [[(unit: Unit, delta: Float)]] = []
    for item in raised {
      if let last = groups.last?.last, item.unit.startMs - last.unit.endMs <= 500 {
        groups[groups.count - 1].append(item)
      } else {
        groups.append([item])
      }
    }
    // A stretch covering most of the take is its register, not a rise.
    return groups.filter { $0.count * 5 <= pitched.count * 3 }.map { group in
      let delta = group.map(\.delta).max()!
      return DeliveryCue(
        kind: .raisedPitch, startMs: group.first!.unit.startMs, endMs: group.last!.unit.endMs,
        strength: round2(min(1, 0.5 + 0.07 * Double(delta - Tuning.raisedPitchSemitones))),
        wordIndex: group.count == 1 ? group[0].unit.word : nil,
        pitchDeltaSemitones: round1(delta))
    }
  }

  /// Straight-line upward glides of 4+ semitones within a word, or across
  /// the last 500 ms of a phrase. Steps (octave errors) are rejected.
  static func pitchRiseCues(_ take: Take) -> [DeliveryCue] {
    var windows: [(frames: [Int], word: Int?)] = []
    for unit in take.units where unit.voiced.count >= 12 { windows.append((unit.voiced, unit.word)) }
    // Phrases: voiced frames separated by 250 ms or more.
    var phrase: [Int] = []
    func closePhrase() {
      guard let last = phrase.last else { return }
      let tail = phrase.filter { $0 > last - 50 }
      if tail.count >= 12 {
        let word = take.hasWords ? take.word(mostOverlapping: startMs(tail[0]), endMs(last)) : nil
        windows.append((tail, word))
      }
      phrase = []
    }
    for frame in take.voicedFrames {
      if let last = phrase.last, frame - last >= 25 { closePhrase() }
      phrase.append(frame)
    }
    closePhrase()

    var found: [DeliveryCue] = []
    for window in windows {
      let frames = window.frames
      var jump: Float = 0
      for (a, b) in zip(frames, frames.dropFirst()) where b - a <= 2 {
        jump = max(jump, abs(take.semitones[b] - take.semitones[a]))
      }
      guard jump <= 2.5,
        let fit = fitLine(frames.map { Double($0) * 0.01 }, frames.map { Double(take.semitones[$0]) })
      else { continue }
      let span = Double(frames.last! - frames.first!) * 0.01
      let rise = fit.slope * span
      let endPitch = fit.slope * Double(frames.last!) * 0.01 + fit.intercept
      guard rise >= Double(Tuning.pitchRiseSemitones), fit.r2 >= 0.6 else { continue }
      if let base = take.basePitch, endPitch < Double(base) + 1 { continue }
      found.append(DeliveryCue(
        kind: .pitchRise, startMs: startMs(frames.first!), endMs: endMs(frames.last!),
        strength: round2(min(1, 0.45 + 0.08 * (rise - Double(Tuning.pitchRiseSemitones)))),
        wordIndex: window.word, pitchDeltaSemitones: round1(rise)))
    }
    // The same glide seen as a word and as a phrase ending: keep the
    // stronger, and the one tied to a word on a tie.
    return keepStrongest(found.sorted { ($0.wordIndex != nil) && $1.wordIndex == nil })
  }

  /// Runs of five or more words over 1.5 s whose loudness climbs steadily
  /// by 6 dB or more (most steps up), ending above the take's typical word.
  static func risingIntensityCues(_ take: Take) -> [DeliveryCue] {
    let measured = take.units.filter { $0.level != nil }
    // Chunks of one word are not independent steps: ask for more of them.
    let minUnits = take.hasWords ? 5 : 8
    guard measured.count >= minUnits else { return [] }
    let typical = median(measured.map { $0.level! })
    var candidates: [(cue: DeliveryCue, score: Double)] = []
    for i in 0...(measured.count - minUnits) {
      var xs: [Double] = [measured[i].centreMs / 1000]
      var ys: [Double] = [Double(measured[i].level!)]
      var ups = 0
      for j in (i + 1)..<measured.count {
        let unit = measured[j]
        guard unit.startMs - measured[j - 1].endMs <= 1_200,
          unit.endMs - measured[i].startMs <= Tuning.risingMaxMs
        else { break }
        xs.append(unit.centreMs / 1000)
        ys.append(Double(unit.level!))
        if ys[ys.count - 1] > ys[ys.count - 2] { ups += 1 }
        guard xs.count >= minUnits, unit.endMs - measured[i].startMs >= 1_500,
          let fit = fitLine(xs, ys)
        else { continue }
        let rise = fit.slope * (xs.last! - xs.first!)
        // Ends, not just the fit, must show the climb.
        let n = ys.count
        let climb = (ys[n - 1] + ys[n - 2]) / 2 - (ys[0] + ys[1]) / 2
        guard rise >= Double(Tuning.risingMinDb), fit.r2 >= 0.7, climb >= Double(Tuning.risingMinDb) - 1,
          ys[n - 1] >= Double(typical) + 2, Double(ups) >= 0.7 * Double(n - 1)
        else { continue }
        let cue = DeliveryCue(
          kind: .risingIntensity, startMs: measured[i].startMs, endMs: unit.endMs,
          strength: round2(min(1, 0.45 + 0.08 * (rise - Double(Tuning.risingMinDb)))),
          levelDeltaDb: round1(rise))
        candidates.append((cue, rise * fit.r2))
      }
    }
    var kept: [DeliveryCue] = []
    for candidate in candidates.sorted(by: { $0.score > $1.score })
    where !kept.contains(where: { overlaps($0, candidate.cue) }) {
      kept.append(candidate.cue)
    }
    return kept
  }

  /// Stretches at least 1.2 s long whose voiced level differs from the rest
  /// of the take's voiced speech by 6 dB or more.
  static func sustainedCues(_ take: Take, loud: Bool) -> [DeliveryCue] {
    guard let base = take.baseLevel else { return [] }
    let frames = take.voicedFrames
    let levels = frames.map { take.level[$0] }
    // Mean voiced level within +/-400 ms.
    var smooth = [Float](repeating: 0, count: frames.count)
    var lo = 0, hi = 0
    var sum: Float = 0
    for k in frames.indices {
      while hi < frames.count && frames[hi] <= frames[k] + 40 { sum += levels[hi]; hi += 1 }
      while frames[lo] < frames[k] - 40 { sum -= levels[lo]; lo += 1 }
      smooth[k] = sum / Float(hi - lo)
    }
    let marked = smooth.map { loud ? $0 >= base + 3 : $0 <= base - 3 }

    var regions: [(Int, Int)] = []
    var open: (start: Int, end: Int)?
    var unmarked = 0
    for k in frames.indices {
      if marked[k] {
        if let region = open, frames[k] - frames[region.end] <= 60, unmarked <= 15 {
          open = (region.start, k)
        } else {
          if let region = open { regions.append((region.start, region.end)) }
          open = (k, k)
        }
        unmarked = 0
      } else {
        unmarked += 1
      }
    }
    if let region = open { regions.append((region.start, region.end)) }

    let total = levels.reduce(0, +)
    var cues: [DeliveryCue] = []
    for (a, b) in regions {
      let length = (frames[b] - frames[a] + 1) * hopMs
      let inside = b - a + 1
      let outside = frames.count - inside
      guard length >= Tuning.sustainedMinMs, inside >= 60, outside >= 100 else { continue }
      let insideSum = levels[a...b].reduce(0, +)
      let contrast = (insideSum / Float(inside) - (total - insideSum) / Float(outside)) * (loud ? 1 : -1)
      guard contrast >= Tuning.sustainedContrastDb else { continue }
      cues.append(DeliveryCue(
        kind: loud ? .sustainedLoud : .sustainedSoft, startMs: startMs(frames[a]), endMs: endMs(frames[b]),
        strength: round2(min(1, 0.5 + 0.08 * Double(contrast - Tuning.sustainedContrastDb))),
        levelDeltaDb: round1(loud ? contrast : -contrast)))
    }
    return cues
  }

  // MARK: - Helpers

  static func cueOrder(_ a: DeliveryCue, _ b: DeliveryCue) -> Bool {
    if a.startMs != b.startMs { return a.startMs < b.startMs }
    let order = DeliveryCue.Kind.allCases
    let ka = order.firstIndex(of: a.kind)!, kb = order.firstIndex(of: b.kind)!
    if ka != kb { return ka < kb }
    return a.endMs < b.endMs
  }

  static func overlaps(_ a: DeliveryCue, _ b: DeliveryCue) -> Bool {
    a.startMs < b.endMs && b.startMs < a.endMs
  }

  static func keepStrongest(_ cues: [DeliveryCue]) -> [DeliveryCue] {
    var kept: [DeliveryCue] = []
    // Stable sort: on equal strength the earlier candidate wins.
    let ranked = cues.enumerated().sorted {
      $0.element.strength != $1.element.strength ? $0.element.strength > $1.element.strength : $0.offset < $1.offset
    }.map(\.element)
    for cue in ranked where !kept.contains(where: { overlaps($0, cue) }) {
      kept.append(cue)
    }
    return kept
  }

  struct LineFit {
    let slope: Double
    let intercept: Double
    let r2: Double
  }

  static func fitLine(_ xs: [Double], _ ys: [Double]) -> LineFit? {
    let n = Double(xs.count)
    guard xs.count >= 2, xs.count == ys.count else { return nil }
    let mx = xs.reduce(0, +) / n, my = ys.reduce(0, +) / n
    var sxx = 0.0, sxy = 0.0, syy = 0.0
    for (x, y) in zip(xs, ys) {
      sxx += (x - mx) * (x - mx)
      sxy += (x - mx) * (y - my)
      syy += (y - my) * (y - my)
    }
    guard sxx > 0 else { return nil }
    let slope = sxy / sxx
    let r2 = syy > 0 ? (sxy * sxy) / (sxx * syy) : 0
    return LineFit(slope: slope, intercept: my - slope * mx, r2: r2)
  }

  static func percentile(_ values: [Float], _ p: Double) -> Float {
    guard !values.isEmpty else { return floorDbfs }
    let sorted = values.sorted()
    let position = p * Double(sorted.count - 1)
    let lower = Int(position)
    let upper = min(sorted.count - 1, lower + 1)
    let t = Float(position - Double(lower))
    return sorted[lower] + (sorted[upper] - sorted[lower]) * t
  }

  static func median(_ values: [Float]) -> Float { percentile(values, 0.5) }

  static func round1(_ value: Float) -> Double { (Double(value) * 10).rounded() / 10 }
  static func round1(_ value: Double) -> Double { (value * 10).rounded() / 10 }
  static func round2(_ value: Double) -> Double { (value * 100).rounded() / 100 }
}
