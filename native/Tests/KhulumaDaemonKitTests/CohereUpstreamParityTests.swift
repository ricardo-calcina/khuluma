import Accelerate
@preconcurrency import CoreML
@testable import FluidAudio
import Foundation
import Testing
@testable import KhulumaDaemonKit

// `CohereNanoRunner` is a fork of FluidAudio's `CoherePipeline` (see its
// header). These tests feed both the same inputs so a FluidAudio update that
// changes upstream behaviour fails here instead of silently changing
// transcripts. The upstream helpers they call are `internal`; SwiftPM builds
// every module with testability in debug, so `@testable import FluidAudio`
// reaches them without copying upstream code.
//
// Compared: `mergeTokenStreams`, `pauseAlignedChunks`, `quietestWindowStart`,
// `convertTokensToText` and logits `argmax` directly; the decoder loop,
// budget arithmetic, attention masks and both long-form paths end to end on
// the real models (the mel frontend is `fastMelMatchesFluidAudioReference`).
// The prompt is not forked: the runner calls upstream's
// `CohereAsrConfig.Model.promptSequence` itself.
//
// The one intended difference is the cce6240 repeated-phrase boundary rule,
// pinned below. Any other failure after a FluidAudio update means upstream
// changed: port the change into `CohereNanoRunner`, or pin it here as a
// decision.

/// Deterministic generator so a failing case can be replayed from its index.
private struct SplitMix64: RandomNumberGenerator {
  var state: UInt64
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}

/// Stops a generated-case loop after a few failures, so a real drift prints
/// a handful of replayable inputs rather than thousands.
private struct FailureBudget {
  private var remaining = 5
  var exhausted: Bool { remaining <= 0 }

  mutating func check(
    _ condition: Bool, _ message: @autoclosure () -> String, sourceLocation: SourceLocation = #_sourceLocation
  ) {
    guard !condition else { return }
    remaining -= 1
    Issue.record(Comment(rawValue: message()), sourceLocation: sourceLocation)
  }
}

struct CohereUpstreamParityTests {
  // MARK: - Token merge

  /// Ids 100..<100+n are words; id+1000 is the same word capitalized; every
  /// fifth word is a continuation piece (no `▁`), so decoded boundaries can
  /// split mid-word the way SentencePiece output does.
  private static func mergeVocabulary(words: Int) -> [Int: String] {
    var vocabulary: [Int: String] = [:]
    for i in 0..<words {
      let marker = i % 5 == 4 ? "" : "\u{2581}"
      vocabulary[100 + i] = "\(marker)w\(i)"
      vocabulary[1_100 + i] = "\(marker)W\(i)"
    }
    return vocabulary
  }

  private static func mergeCase(
    _ rng: inout SplitMix64
  ) -> (prefix: [Int], suffix: [Int], windowTokens: Int, minMatch: Int) {
    // Small alphabets make chance repeats (and so the cce6240 boundary rule)
    // common; large ones look like real text.
    let alphabet = [2, 3, 5, 12, 60, 900].randomElement(using: &rng)!
    func word() -> Int { 100 + Int.random(in: 0..<alphabet, using: &rng) }
    func words(_ count: Int) -> [Int] { (0..<count).map { _ in word() } }

    var prefix: [Int]
    var suffix: [Int]
    switch Int.random(in: 0..<7, using: &rng) {
    case 0, 1, 2:
      // A seam: both chunks transcribe the same stretch of speech.
      let text = words(Int.random(in: 0...160, using: &rng))
      let prefixEnd = Int.random(in: 0...text.count, using: &rng)
      let overlap = Int.random(in: 0...min(prefixEnd, 70), using: &rng)
      prefix = Array(text[..<prefixEnd])
      suffix = Array(text[(prefixEnd - overlap)...])
      // Each chunk hears the shared audio slightly differently.
      for _ in 0..<Int.random(in: 0...3, using: &rng) where !suffix.isEmpty {
        let at = Int.random(in: 0..<min(suffix.count, 50), using: &rng)
        suffix[at] = word()
      }
      for _ in 0..<Int.random(in: 0...2, using: &rng) where !prefix.isEmpty {
        let at = prefix.count - 1 - Int.random(in: 0..<min(prefix.count, 50), using: &rng)
        prefix[at] = word()
      }
      if !suffix.isEmpty, Bool.random(using: &rng) { suffix[0] += 1_000 }  // capitalized first word
      if Bool.random(using: &rng) { suffix.insert(word(), at: 0) }  // a word only this chunk heard
    case 3:
      // A phrase repeated on both sides of the seam, as in cce6240.
      let phrase = words(Int.random(in: 4...10, using: &rng))
      let seam = words(Int.random(in: 0...12, using: &rng))
      prefix = words(Int.random(in: 0...40, using: &rng)) + phrase
        + words(Int.random(in: 0...20, using: &rng)) + seam
      suffix = seam + words(Int.random(in: 0...20, using: &rng)) + phrase
        + words(Int.random(in: 0...40, using: &rng))
      if !suffix.isEmpty, Bool.random(using: &rng) { suffix[0] += 1_000 }
    case 4:
      prefix = words(Int.random(in: 0...80, using: &rng))
      suffix = words(Int.random(in: 0...80, using: &rng))
    case 5:
      // Periodic streams: every position ties.
      let period = words(Int.random(in: 1...4, using: &rng))
      prefix = Array(repeating: period, count: Int.random(in: 0...20, using: &rng)).flatMap { $0 }
      suffix = Array(repeating: period, count: Int.random(in: 0...20, using: &rng)).flatMap { $0 }
    default:
      prefix = words(Int.random(in: 0...6, using: &rng))
      suffix = Bool.random(using: &rng) ? prefix : words(Int.random(in: 0...6, using: &rng))
    }
    let windowTokens = Int.random(in: 0..<10, using: &rng) < 7 ? 48 : Int.random(in: 1...64, using: &rng)
    let minMatch = Int.random(in: 0..<10, using: &rng) < 7 ? 4 : Int.random(in: 1...8, using: &rng)
    return (prefix, suffix, windowTokens, minMatch)
  }

  /// Khuluma's documented departure (README `## Decisions`, "Local ASR
  /// models"): where upstream finds a match it rejects as too far from the
  /// seam and concatenates, Khuluma may still join, but only by dropping a
  /// suffix head that repeats the prefix's end exactly, or whose decoded words
  /// match it ignoring case.
  private static func isVerifiedBoundaryJoin(
    prefix: [Int], suffix: [Int], merged: [Int], vocabulary: [Int: String], windowTokens: Int, minMatch: Int
  ) -> Bool {
    let dropped = prefix.count + suffix.count - merged.count
    guard dropped >= minMatch, dropped <= min(windowTokens, suffix.count),
          merged == prefix + suffix.dropFirst(dropped)
    else { return false }
    let head = Array(suffix.prefix(dropped))
    if dropped <= min(windowTokens, prefix.count), Array(prefix.suffix(dropped)) == head { return true }
    let headText = CoherePipeline.convertTokensToText(head, vocabulary: vocabulary).lowercased()
    guard minMatch <= min(windowTokens, prefix.count) else { return false }
    return (minMatch...min(windowTokens, prefix.count)).contains { length in
      CoherePipeline.convertTokensToText(Array(prefix.suffix(length)), vocabulary: vocabulary)
        .lowercased() == headText
    }
  }

  @Test func mergeMatchesUpstreamExceptAtVerifiedRepeatedPhraseBoundaries() {
    let vocabulary = Self.mergeVocabulary(words: 900)
    var rng = SplitMix64(state: 0xC0FE_2026_1213)
    var agreed = 0
    var upstreamJoined = 0
    var departures = 0
    var budget = FailureBudget()
    for index in 0..<6_000 where !budget.exhausted {
      let (prefix, suffix, windowTokens, minMatch) = Self.mergeCase(&rng)
      let upstream = CoherePipeline.mergeTokenStreams(
        prefix: prefix, suffix: suffix, windowTokens: windowTokens, minMatch: minMatch)
      // Production passes the model vocabulary, which enables the word rule.
      let khuluma = CohereNanoRunner.mergeTokenStreams(
        prefix: prefix, suffix: suffix, vocabulary: vocabulary,
        windowTokens: windowTokens, minMatch: minMatch)
      // Without a vocabulary only the exact-boundary half of the rule is left.
      let khulumaTokensOnly = CohereNanoRunner.mergeTokenStreams(
        prefix: prefix, suffix: suffix, windowTokens: windowTokens, minMatch: minMatch)
      if upstream != prefix + suffix { upstreamJoined += 1 }
      for (label, result, words) in [("vocabulary", khuluma, vocabulary), ("tokens only", khulumaTokensOnly, [:])] {
        if result == upstream {
          agreed += 1
          continue
        }
        departures += 1
        let context = "case \(index) [\(label)] window=\(windowTokens) minMatch=\(minMatch)\n"
          + "prefix=\(prefix)\nsuffix=\(suffix)\nupstream=\(upstream)\nkhuluma=\(result)"
        budget.check(upstream == prefix + suffix, "Khuluma differs where upstream joined: \(context)")
        budget.check(Self.isVerifiedBoundaryJoin(
          prefix: prefix, suffix: suffix, merged: result, vocabulary: words,
          windowTokens: windowTokens, minMatch: minMatch),
                     "Khuluma joined on an unverified boundary: \(context)")
        if words.isEmpty {
          let dropped = prefix.count + suffix.count - result.count
          budget.check(Array(prefix.suffix(dropped)) == Array(suffix.prefix(dropped)),
                       "without a vocabulary only an exact boundary may join: \(context)")
        }
      }
    }
    // The cases must exercise real seams and the departure, not only concatenation.
    #expect(upstreamJoined > 1_500, "upstream joined \(upstreamJoined)")
    #expect(departures > 20, "departures \(departures)")
    #expect(agreed > 10_000, "agreed \(agreed)")
  }

  /// The decision from cce6240, pinned against upstream. A five-word phrase
  /// occurs early in the prefix window and late in the suffix window, so the
  /// longest common run is not the seam. Upstream ignores that far match and
  /// concatenates, repeating "control ends the section." Khuluma joins on the
  /// four tokens that end the prefix and start the suffix exactly, or on the
  /// same words with different capitalization.
  @Test func repeatedPhraseBoundaryIsAnIntendedDepartureFromUpstream() {
    let vocabulary = [10: "▁a", 11: "▁different", 12: "▁longer", 13: "▁repeated", 14: "▁phrase",
                      21: "▁control", 22: "▁ends", 23: "▁the", 24: "▁section.", 25: "▁Control"]
    let repeated = [10, 11, 12, 13, 14]
    let boundary = [21, 22, 23, 24]
    let prefix = repeated + boundary
    for suffix in [boundary + repeated, [25, 22, 23, 24] + repeated] {
      let upstream = CoherePipeline.mergeTokenStreams(prefix: prefix, suffix: suffix, windowTokens: 9)
      let khuluma = CohereNanoRunner.mergeTokenStreams(
        prefix: prefix, suffix: suffix, vocabulary: vocabulary, windowTokens: 9)
      #expect(upstream == prefix + suffix)
      #expect(khuluma == prefix + repeated)
      #expect(CohereNanoRunner.convertTokensToText(upstream, vocabulary: vocabulary)
        .lowercased().components(separatedBy: "control ends the section.").count == 3)
      #expect(CohereNanoRunner.convertTokensToText(khuluma, vocabulary: vocabulary)
        == "a different longer repeated phrase control ends the section. a different longer repeated phrase")
    }

    // The same shape at production size (48-token window): an 8-token phrase
    // 35 tokens before the prefix's end and 35 after the suffix's start, with
    // the true seam 5 tokens long. Upstream would cut 78 tokens for the
    // phrase, rejects that, and repeats the seam.
    let phrase = Array(500..<508)
    let seam = Array(600..<605)
    let longPrefix = Array(0..<40) + phrase + Array(700..<730) + seam
    let longSuffix = seam + Array(800..<830) + phrase + Array(900..<930)
    #expect(CoherePipeline.mergeTokenStreams(prefix: longPrefix, suffix: longSuffix) == longPrefix + longSuffix)
    #expect(CohereNanoRunner.mergeTokenStreams(prefix: longPrefix, suffix: longSuffix)
      == longPrefix + longSuffix.dropFirst(seam.count))
  }

  // MARK: - Pause-aligned chunks

  @Test func pauseChunksAndQuietestWindowMatchUpstream() {
    var rng = SplitMix64(state: 0x5EED_0A11)
    func signal(count: Int) -> [Float] {
      var audio = [Float]()
      audio.reserveCapacity(count)
      while audio.count < count {
        let length = min(count - audio.count, Int.random(in: 1...900, using: &rng))
        switch Int.random(in: 0..<4, using: &rng) {
        case 0: audio += repeatElement(0, count: length)  // digital silence: ties
        case 1: audio += repeatElement(Float.random(in: -0.5...0.5, using: &rng), count: length)
        case 2: audio += (0..<length).map { _ in Float.random(in: -0.003...0.003, using: &rng) }
        default:
          let amplitude = Float.random(in: 0.05...0.8, using: &rng)
          audio += (0..<length).map { _ in Float.random(in: -amplitude...amplitude, using: &rng) }
        }
      }
      return audio
    }

    var multiChunk = 0
    var budget = FailureBudget()
    for index in 0..<1_500 where !budget.exhausted {
      let maxChunk = [0, 1, 2, 7, 160, 1_600, 3_200].randomElement(using: &rng)!
      let count = Int.random(in: 0...max(1, maxChunk * 6 + 50), using: &rng)
      let search = Int.random(in: 0...(maxChunk + 20), using: &rng)
      let window = [0, 1, Int.random(in: 1...400, using: &rng), search, search + 1].randomElement(using: &rng)!
      let audio = signal(count: count)
      let upstream = CoherePipeline.pauseAlignedChunks(
        audio, maxChunkSamples: maxChunk, searchSamples: search, windowSamples: window)
      let khuluma = CohereNanoRunner.pauseAlignedChunks(
        audio, maxChunkSamples: maxChunk, searchSamples: search, windowSamples: window)
      budget.check(khuluma == upstream,
                   "case \(index): count=\(count) max=\(maxChunk) search=\(search) window=\(window): "
                     + "upstream \(upstream), khuluma \(khuluma)")
      if upstream.count > 1 { multiChunk += 1 }

      if count > 1 {
        let from = Int.random(in: 0..<count, using: &rng)
        let to = Int.random(in: from...count, using: &rng)
        let upstreamCut = CoherePipeline.quietestWindowStart(audio, from: from, to: to, windowSamples: window)
        let khulumaCut = CohereNanoRunner.quietestWindowStart(audio, from: from, to: to, windowSamples: window)
        budget.check(khulumaCut == upstreamCut,
                     "case \(index): from=\(from) to=\(to) window=\(window): upstream \(upstreamCut), khuluma \(khulumaCut)")
      }
    }
    #expect(multiChunk > 500, "multi-chunk cases \(multiChunk)")

    // Production sizes: 95 s of noise bursts with pauses of varied depth.
    let sr = CohereAsrConfig.sampleRate
    var long = signal(count: 95 * sr)
    for second in stride(from: 7, to: 95, by: 6) {
      let start = second * sr + Int.random(in: 0..<sr, using: &rng)
      let depth = Float.random(in: 0...0.01, using: &rng)
      for i in start..<min(start + 4_000, long.count) { long[i] *= depth }
    }
    let maxSamples = Int(CohereAsrConfig.pauseChunkSeconds * Float(sr))
    let searchSamples = Int(CohereAsrConfig.pauseSearchSeconds * Float(sr))
    let upstream = CoherePipeline.pauseAlignedChunks(
      long, maxChunkSamples: maxSamples, searchSamples: searchSamples,
      windowSamples: CohereAsrConfig.pauseEnergyWindowSamples)
    #expect(upstream.count >= 5)
    #expect(CohereNanoRunner.pauseAlignedChunks(
      long, maxChunkSamples: maxSamples, searchSamples: searchSamples,
      windowSamples: CohereAsrConfig.pauseEnergyWindowSamples) == upstream)
  }

  // MARK: - Detokenization

  private static let detokenizerVocabulary: [Int: String] = {
    var vocabulary: [Int: String] = [
      0: "<unk>", 1: "<|nospeech|>", 2: "<pad>", 3: "<|endoftext|>", 4: "<|startoftranscript|>",
      5: "<|pnc|>", 6: "", 7: "<|startofcontext|>", 8: "\u{2581}", 9: "\u{2581}\u{2581}",
      10: "<0x41>", 11: "<0xc3>", 12: "<0xC3>", 13: "<0xA9>", 14: "<0xE3>", 15: "<0x81>",
      16: "<0x82>", 17: "<0xFF>", 18: "<0xZZ>", 19: "<0x4>", 20: "<0x041>", 21: "<|", 22: "<|en|>",
      23: " ", 24: "\u{2581}café", 25: "日本", 26: "\u{2581}Hello", 27: ",", 28: ".", 29: "\u{2581}a",
      30: "<0x0A>", 31: "\u{2581}<0x41>", 32: "<0x20>", 33: "x\u{2581}y", 34: "\t",
    ]
    for i in 40..<80 { vocabulary[i] = "\u{2581}w\(i)" }
    return vocabulary
  }()

  @Test func detokenizationMatchesUpstream() throws {
    var rng = SplitMix64(state: 0xDE70_C0DE)
    let ids = Array(-2..<90)  // includes negatives and ids missing from the vocabulary
    var budget = FailureBudget()
    for index in 0..<4_000 where !budget.exhausted {
      let tokens = (0..<Int.random(in: 0...40, using: &rng)).map { _ in ids.randomElement(using: &rng)! }
      let upstream = CoherePipeline.convertTokensToText(tokens, vocabulary: Self.detokenizerVocabulary)
      let khuluma = CohereNanoRunner.convertTokensToText(tokens, vocabulary: Self.detokenizerVocabulary)
      budget.check(khuluma == upstream, "case \(index): \(tokens): upstream \(upstream.debugDescription), "
                     + "khuluma \(khuluma.debugDescription)")
    }

    // The real 16,384-piece vocabulary when the model is on disk (read only).
    let vocabURL = CohereUpstreamEndToEndTests.modelDirectory
      .appendingPathComponent(ModelNames.CohereTranscribe.vocab)
    guard let data = try? Data(contentsOf: vocabURL),
          let raw = try JSONSerialization.jsonObject(with: data) as? [String: String]
    else { return }
    let vocabulary = Dictionary(uniqueKeysWithValues: raw.compactMap { key, value in Int(key).map { ($0, value) } })
    let byteIds = vocabulary.filter { $0.value.hasPrefix("<0x") }.map(\.key)
    #expect(byteIds.count == 256)
    for index in 0..<2_000 where !budget.exhausted {
      let tokens = (0..<Int.random(in: 0...60, using: &rng)).map { _ in
        Bool.random(using: &rng) ? byteIds.randomElement(using: &rng)! : Int.random(in: 0..<16_400, using: &rng)
      }
      let upstream = CoherePipeline.convertTokensToText(tokens, vocabulary: vocabulary)
      let khuluma = CohereNanoRunner.convertTokensToText(tokens, vocabulary: vocabulary)
      budget.check(khuluma == upstream, "real vocabulary case \(index): \(tokens): "
                     + "upstream \(upstream.debugDescription), khuluma \(khuluma.debugDescription)")
    }
  }

  // MARK: - Greedy token choice

  /// The runner takes argmax over the decoder's logits in place (FP16 or
  /// FP32); upstream converts to FP32 first and uses `vDSP_maxvi`.
  @Test func logitsArgmaxMatchesUpstream() throws {
    var rng = SplitMix64(state: 0xA7_6A4A)
    var budget = FailureBudget()
    for dataType in [MLMultiArrayDataType.float16, .float32] {
      for index in 0..<400 where !budget.exhausted {
        let count = [1, 2, 7, 16_384].randomElement(using: &rng)!
        let logits = try MLMultiArray(shape: [1, 1, NSNumber(value: count)], dataType: dataType)
        var values = (0..<count).map { _ in Float.random(in: -30...30, using: &rng) }
        switch index % 6 {
        case 0: values = values.map { ($0 * 4).rounded() / 4 }  // FP16-exact, many ties
        case 1: values = Array(repeating: -7, count: count)  // all tied
        case 2:  // tied maximum at several positions
          let top = Float(40)
          for _ in 0..<3 { values[Int.random(in: 0..<count, using: &rng)] = top }
        case 3: values[count - 1] = 50  // maximum at the end
        case 4: values = values.map { $0 - 1_000 }  // all negative, beyond FP16 integer precision
        default:
          if count > 2 { values[Int.random(in: 0..<count, using: &rng)] = -.infinity }
        }
        for (i, value) in values.enumerated() {
          if dataType == .float16 {
            logits.dataPointer.bindMemory(to: Float16.self, capacity: count)[i] = Float16(value)
          } else {
            logits.dataPointer.bindMemory(to: Float.self, capacity: count)[i] = value
          }
        }
        let upstream = CoherePipeline.argmax(CoherePipeline.copyLogitsFloat32(logits))
        let khuluma = CohereNanoRunner.argmax(logits)
        budget.check(khuluma == upstream, "\(dataType == .float16 ? "fp16" : "fp32") case \(index) "
                       + "count=\(count): upstream \(upstream), khuluma \(khuluma)")
      }
    }
  }
}

// MARK: - End to end on the real models

/// Runs the same audio through `CohereNanoRunner` and upstream
/// `CoherePipeline` on the Cohere Transcribe 2.0 Nano `q8/` models already in
/// FluidAudio's cache, which is where the app keeps them. Never downloads:
/// without the models (CI) every test here is skipped with the reason.
/// Serialized so the clips share one model load and the timings are honest.
@Suite(.serialized)
struct CohereUpstreamEndToEndTests {
  static let modelDirectory = MLModelConfigurationUtils.defaultModelsDirectory(for: .cohereTranscribe2NanoCoreml)
  static var modelsPresent: Bool { ASREngine.cohereFilesExist(at: modelDirectory) }
  static let missingModels = Comment(rawValue:
    "Cohere Transcribe 2.0 Nano q8 models not found at \(modelDirectory.path); this parity test never downloads them")

  /// Upstream's own real-speech recordings (English), from the resolved
  /// FluidAudio checkout that SwiftPM keeps beside the build.
  static let fixtureDirectory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent(".build/checkouts/FluidAudio/Tests/FluidAudioTests/ASR/Parakeet/SlidingWindow/Fixtures")
  static let fixtureNames = [
    "01-validation-request-21.4s.wav", "02-release-readiness-19.8s.wav", "03-diff-explanation-16.9s.wav",
  ]
  static var fixturesPresent: Bool {
    fixtureNames.allSatisfy { FileManager.default.fileExists(atPath: fixtureDirectory.appendingPathComponent($0).path) }
  }
  static let missingFixtures = Comment(rawValue:
    "FluidAudio's speech fixtures not found under \(fixtureDirectory.path)")

  /// One load for the whole suite, started by the first test that runs.
  private static let models = Task {
    try await CoherePipeline.loadModels(
      encoderDir: modelDirectory, decoderDir: modelDirectory, vocabDir: modelDirectory,
      model: .transcribe2Nano, decoderVariant: .v3)
  }

  private static func samples(_ url: URL) throws -> [Float] {
    try CohereNanoRunner.fastReadPCM16Mono16kWAV(url) ?? AudioConverter().resampleAudioFile(url)
  }

  private static func fixture(_ name: String) throws -> [Float] {
    try samples(fixtureDirectory.appendingPathComponent(name))
  }

  private static func seconds(_ start: ContinuousClock.Instant) -> String {
    let elapsed = ContinuousClock.now - start
    return String(format: "%.2f s", Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18)
  }

  private static func duration(_ audio: [Float]) -> String {
    String(format: "%.1f s", Double(audio.count) / Double(CohereAsrConfig.sampleRate))
  }

  static let compactURL = ProcessInfo.processInfo.environment["KHULUMA_TEST_COMPACT_DECODER"]
    .map { URL(fileURLWithPath: $0) } ?? CompactNanoDecoder.cacheURL

  static let shortURL = ProcessInfo.processInfo.environment["KHULUMA_TEST_SHORT_ENCODER"]
    .map { URL(fileURLWithPath: $0) } ?? ShortNanoEncoder.cacheURL

  static let labURL = ProcessInfo.processInfo.environment["KHULUMA_TEST_NANO_FAST"]
    .map { URL(fileURLWithPath: $0) }

  @Test(.enabled(if: modelsPresent, missingModels), .enabled(if: fixturesPresent, missingFixtures),
        .enabled(if: labURL != nil, "Set KHULUMA_TEST_NANO_FAST for the separate lab graphs"))
  func labVerifierUsesBothLengthsAndRejectsWrongDrafts() async throws {
    let url = try #require(Self.labURL)
    let models = try await Self.models.value
    let loaded = await CompactNanoDecoder.load(from: Self.modelDirectory, cache: Self.compactURL)
    let decoder = try #require(loaded)
    let control = try CohereNanoRunner(models: models, compactModel: decoder)
    let loadedShort = await ShortNanoEncoder.load(from: Self.modelDirectory, cache: Self.shortURL)
    let short = try #require(loadedShort)
    control.shortEncoder = short
    let verifier = try await FastNano.load(url)
    let speech = try Self.fixture(Self.fixtureNames[0])
    for n in [64_000, 1792 * 160, 1793 * 160, speech.count, 136_000] {
      let audio = Array(speech.prefix(n))
      let expected = try control.transcribeChunk(
        audio: audio, language: .english, transcriptMode: .clean, maxNewTokens: nil)
      let wrong = try verifier.infer(audio, proposal: .fixed(Array(repeating: 42, count: 251)))
      #expect(wrong.tokens == expected)
      #expect(!wrong.marks.isEmpty)
      let replay = try verifier.infer(audio, proposal: .fixed(expected))
      #expect(replay.tokens == expected)
      let width = n / 160 <= 1792 ? 32 : 64
      #expect(replay.calls <= (expected.count + 6 + width - 1) / width)
      #expect(replay.calls < wrong.calls)
      #expect(replay.marks == wrong.marks)
      let live = try verifier.infer(audio, proposal: .prefix(Array(expected.prefix(expected.count / 2))))
      #expect(live.tokens == expected)
      #expect(live.marks == replay.marks)
      #expect(replay.marks.allSatisfy { $0.startMs >= 0 && $0.endMs <= n / 16 })
    }
  }

  @Test(.enabled(if: modelsPresent, missingModels), .enabled(if: fixturesPresent, missingFixtures),
        .enabled(if: FileManager.default.fileExists(atPath: compactURL.path), "Optional Nano decoder absent"),
        .enabled(if: FileManager.default.fileExists(atPath: shortURL.path), "Optional Nano encoder absent"))
  func shortEncoderMatchesCurrentPathAndRetriesOnFailure() async throws {
    let models = try await Self.models.value
    let decoder = await CompactNanoDecoder.load(from: Self.modelDirectory, cache: Self.compactURL)
    let control = try CohereNanoRunner(models: models, compactModel: try #require(decoder))
    let runner = try CohereNanoRunner(models: models, compactModel: decoder)
    let encoder = await ShortNanoEncoder.load(from: Self.modelDirectory, cache: Self.shortURL)
    runner.shortEncoder = try #require(encoder)
    let audio = try Self.fixture(Self.fixtureNames[0])
    func compare(_ frames: Int, language: CohereAsrConfig.Language? = nil) throws {
      let clip = Array(audio.prefix(frames * 160))
      let expected = try control.transcribeChunk(
        audio: clip, language: language, transcriptMode: .clean, maxNewTokens: nil)
      let actual = try runner.transcribeChunk(
        audio: clip, language: language, transcriptMode: .clean, maxNewTokens: nil)
      #expect(actual == expected)
    }

    // Cross the boundary in both directions and overwrite a long input
    // with a very short one. Count uses so a silent fallback cannot pass.
    try compare(1792)
    #expect(runner.shortPredictions == 1)
    try compare(1793)
    #expect(runner.shortPredictions == 1)
    try compare(8)
    try compare(1500, language: .english)
    #expect(runner.shortPredictions == 3)
    #expect(runner.hasCompactDecoder)

    // Force a shape error with the real 3500-frame encoder, then ensure
    // the compact decoder still works from the unmodified full mel input.
    runner.shortEncoder = try ShortNanoEncoder(model: models.encoder)
    try compare(800)
    #expect(runner.shortEncoder == nil)
    #expect(runner.hasCompactDecoder)
    #expect(runner.didUseCompactDecoder)
    #expect(runner.shortPredictions == 3)

    // An incompatible decoder after a successful short encode must still
    // reach the full encoder and full decoder with clean token caches.
    let badDecoder = try CohereNanoRunner(models: models, compactModel: models.decoder)
    badDecoder.shortEncoder = encoder
    let clip = Array(audio.prefix(8 * 16000))
    let fallback = try badDecoder.transcribeChunk(
      audio: clip, language: nil, transcriptMode: .clean, maxNewTokens: nil)
    let full = try control.transcribeChunk(
      audio: clip, language: nil, transcriptMode: .clean, maxNewTokens: nil, allowCompact: false)
    #expect(fallback == full)
    #expect(!badDecoder.hasCompactDecoder)
    #expect(badDecoder.shortEncoder == nil)
  }

  @Test(.enabled(if: modelsPresent, missingModels), .enabled(if: fixturesPresent, missingFixtures),
        .enabled(if: FileManager.default.fileExists(atPath: compactURL.path), "Optional Nano decoder absent"))
  func compactMatchesFullAcrossWindowChanges() async throws {
    let models = try await Self.models.value
    let loaded = await CompactNanoDecoder.load(from: Self.modelDirectory, cache: Self.compactURL)
    let runner = try CohereNanoRunner(models: models, compactModel: try #require(loaded))
    func compare(_ clip: [Float], language: CohereAsrConfig.Language?) throws {
      let full = try runner.transcribeChunk(
        audio: clip, language: language, transcriptMode: .clean, maxNewTokens: nil, allowCompact: false)
      let actual = try runner.transcribeChunk(
        audio: clip, language: language, transcriptMode: .clean, maxNewTokens: nil)
      #expect(actual == full, "samples = \(clip.count)")
      #expect(runner.hasCompactDecoder)
      #expect(runner.didUseCompactDecoder)
    }
    let speech = try Self.fixture(Self.fixtureNames[0])
    for count in [8, 1792, 1793, 1500, 2100, 800] {
      try compare(Array(speech.prefix(count * 160)), language: nil)
    }
    for name in Self.fixtureNames.dropFirst() {
      try compare(Array(try Self.fixture(name).prefix(15 * 16000)), language: .english)
    }
    if Self.voiceInstalled("Kyoko") {
      try compare(Array(try Self.speak(Self.japanese, voice: "Kyoko").prefix(12 * 16000)), language: .japanese)
    }
  }

  @Test(.enabled(if: modelsPresent, missingModels), .enabled(if: fixturesPresent, missingFixtures))
  func incompatibleCompactPredictionRetriesAndDisables() async throws {
    let models = try await Self.models.value
    // The original decoder requires 438 rows. Offering it 224 forces a
    // real prediction error without corrupting the installed model.
    let runner = try CohereNanoRunner(models: models, compactModel: models.decoder)
    let speech = Array(try Self.fixture(Self.fixtureNames[1]).prefix(8 * 16000))
    let reference = try runner.transcribeChunk(
      audio: speech, language: .english, transcriptMode: .clean, maxNewTokens: nil, allowCompact: false)
    #expect(runner.hasCompactDecoder)
    let retry = try runner.transcribeChunk(
      audio: speech, language: .english, transcriptMode: .clean, maxNewTokens: nil)
    #expect(retry == reference)
    #expect(!runner.hasCompactDecoder)
  }

  /// One window, one prompt: the runner's decoder loop against upstream's on
  /// a dictation-length take, once with English and once with language
  /// detection under a binding token cap (the budget arithmetic). Upstream
  /// runs unoptimized in a test build (about 0.2 s per decode step against the
  /// runner's 20 ms), so every clip is only as long as its path needs.
  @Test(.enabled(if: modelsPresent, missingModels), .enabled(if: fixturesPresent, missingFixtures))
  func shortClipDecodesIdenticalTokens() async throws {
    let loadStart = ContinuousClock.now
    let models = try await Self.models.value
    let runner = try CohereNanoRunner(models: models)
    let upstream = CoherePipeline()
    print("cohere parity: models ready in \(Self.seconds(loadStart))")
    let audio = Array(try Self.fixture(Self.fixtureNames[2]).prefix(10 * CohereAsrConfig.sampleRate))

    for (language, cap) in [(CohereAsrConfig.Language?.some(.english), Int?.none), (nil, 8)] {
      let label = "language=\(language?.rawValue ?? "auto") maxNewTokens=\(cap.map(String.init) ?? "default")"
      var start = ContinuousClock.now
      let reference = try await upstream.transcribe(
        audio: audio, models: models, language: language, transcriptMode: .clean, maxNewTokens: cap)
      let upstreamTime = Self.seconds(start)
      start = ContinuousClock.now
      let tokens = try runner.transcribeChunk(
        audio: audio, language: language, transcriptMode: .clean, maxNewTokens: cap)
      let runnerTime = Self.seconds(start)
      #expect(tokens == reference.tokenIds, "\(label)")
      #expect(try runner.transcribeLong(audio: audio, language: language, transcriptMode: .clean, maxNewTokens: cap)
        == reference.text, "\(label)")
      if let cap {
        #expect(reference.tokenIds.count == cap, "\(label): the cap must bind on this clip")
      } else {
        #expect(reference.tokenIds.count > 15, "\(label): too few tokens to mean anything")
      }
      print("cohere parity short \(Self.duration(audio)) \(label): \(tokens.count) tokens, "
        + "upstream \(upstreamTime), runner \(runnerTime): \(reference.text)")
    }
  }

  /// Over 35 s: 35 s windows every 30 s, merged on tokens. The runner's
  /// windows, merged by its own merge, must give upstream's merged tokens.
  /// 41 s of speech: a full window and an 11 s one, seamed mid-sentence.
  @Test(.enabled(if: modelsPresent, missingModels), .enabled(if: fixturesPresent, missingFixtures))
  func slidingWindowClipMatchesUpstream() async throws {
    let models = try await Self.models.value
    let runner = try CohereNanoRunner(models: models)
    let upstream = CoherePipeline()
    let audio = try Self.fixtureNames.prefix(2).flatMap(Self.fixture)
    let sr = CohereAsrConfig.sampleRate
    let chunk = Int(CohereAsrConfig.maxAudioSeconds) * sr
    let hop = Int(CohereAsrConfig.chunkHopSeconds) * sr
    #expect(audio.count > chunk)

    var start = ContinuousClock.now
    let reference = try await upstream.transcribeLong(
      audio: audio, models: models, language: .english, transcriptMode: .clean)
    let upstreamTime = Self.seconds(start)
    start = ContinuousClock.now
    let text = try runner.transcribeLong(audio: audio, language: .english, transcriptMode: .clean)
    let runnerTime = Self.seconds(start)

    // The window schedule both implementations use, for per-window evidence.
    var windows: [Range<Int>] = []
    var offset = 0
    while offset < audio.count {
      let end = min(offset + chunk, audio.count)
      if !windows.isEmpty, end - offset <= chunk - hop { break }
      windows.append(offset..<end)
      if end >= audio.count { break }
      offset += hop
    }
    #expect(windows.count >= 2)
    var merged: [Int] = []
    var windowTokens: [[Int]] = []
    for window in windows {
      let tokens = try runner.transcribeChunk(
        audio: Array(audio[window]), language: .english, transcriptMode: .clean, maxNewTokens: nil)
      windowTokens.append(tokens)
      merged = CohereNanoRunner.mergeTokenStreams(prefix: merged, suffix: tokens, vocabulary: models.vocabulary)
    }
    #expect(merged == reference.tokenIds)
    if merged != reference.tokenIds {
      // Say whether the decoder or the merge differs (costs another upstream pass).
      for (index, window) in windows.enumerated() {
        let expected = try await upstream.transcribe(
          audio: Array(audio[window]), models: models, language: .english, transcriptMode: .clean).tokenIds
        #expect(windowTokens[index] == expected, "window \(index) \(window) decodes differently")
      }
    }
    #expect(text == reference.text)
    #expect(text == CohereNanoRunner.convertTokensToText(merged, vocabulary: models.vocabulary))
    print("cohere parity sliding window \(Self.duration(audio)), \(windows.count) windows: "
      + "\(reference.tokenIds.count) tokens, upstream \(upstreamTime), runner \(runnerTime): \(reference.text)")
  }

  /// Japanese over 35 s takes the pause-aligned path: non-overlapping chunks
  /// of at most 20 s cut at the quietest 100 ms, texts joined without spaces.
  /// Speech comes from the macOS `Kyoko` voice, generated per run.
  @Test(.enabled(if: modelsPresent, missingModels),
        .enabled(if: voiceInstalled("Kyoko"), "the macOS say voice Kyoko (Japanese) is not installed"))
  func pauseAlignedJapaneseClipMatchesUpstream() async throws {
    let models = try await Self.models.value
    let runner = try CohereNanoRunner(models: models)
    let upstream = CoherePipeline()
    let audio = try Self.speak(Self.japanese, voice: "Kyoko")
    let sr = CohereAsrConfig.sampleRate
    #expect(audio.count > Int(CohereAsrConfig.maxAudioSeconds) * sr)

    var start = ContinuousClock.now
    let reference = try await upstream.transcribeLong(
      audio: audio, models: models, language: .japanese, transcriptMode: .clean)
    let upstreamTime = Self.seconds(start)
    start = ContinuousClock.now
    let text = try runner.transcribeLong(audio: audio, language: .japanese, transcriptMode: .clean)
    let runnerTime = Self.seconds(start)

    let chunks = CohereNanoRunner.pauseAlignedChunks(
      audio, maxChunkSamples: Int(CohereAsrConfig.pauseChunkSeconds * Float(sr)),
      searchSamples: Int(CohereAsrConfig.pauseSearchSeconds * Float(sr)),
      windowSamples: CohereAsrConfig.pauseEnergyWindowSamples)
    #expect(chunks.count >= 2)
    var tokens: [Int] = []
    for range in chunks {
      tokens += try runner.transcribeChunk(
        audio: Array(audio[range]), language: .japanese, transcriptMode: .clean, maxNewTokens: nil)
    }
    #expect(tokens == reference.tokenIds)
    #expect(text == reference.text)
    #expect(!text.contains(" "), "chunks of a language without spaces are joined without one")
    print("cohere parity pause chunks \(Self.duration(audio)), \(chunks.count) chunks: "
      + "\(reference.tokenIds.count) tokens, upstream \(upstreamTime), runner \(runnerTime): \(reference.text)")
  }

  private static let japanese = """
    今日は朝から冷たい雨が降っていました。[[slnc 700]] 駅まで歩く途中で、大学時代の友達に偶然会いました。\
    [[slnc 700]] 彼女は先月から新しい会社で働いていて、毎日とても忙しいそうです。[[slnc 700]] \
    私たちは近くの喫茶店に入って、温かいコーヒーを飲みながら昔の話をしました。[[slnc 700]] \
    窓の外では、傘を持った人たちが急ぎ足で通り過ぎていきました。[[slnc 700]] \
    来月は二人で京都へ旅行に行く約束をしました。[[slnc 700]] 古いお寺を見たり、有名な料理を食べたりするのが楽しみです。
    """

  static func voiceInstalled(_ voice: String) -> Bool {
    guard let listing = try? run("/usr/bin/say", ["-v", "?"]) else { return false }
    return listing.split(separator: "\n").contains { $0.hasPrefix(voice + " ") }
  }

  @discardableResult
  private static func run(_ executable: String, _ arguments: [String]) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    try process.run()
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      throw CocoaError(.executableLoad, userInfo: [NSLocalizedDescriptionKey: "\(executable) exited \(process.terminationStatus)"])
    }
    return String(decoding: output, as: UTF8.self)
  }

  /// 16 kHz mono PCM16 speech from `say`, written to a temporary file.
  private static func speak(_ text: String, voice: String) throws -> [Float] {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("khuluma-cohere-parity-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    try run("/usr/bin/say", ["-v", voice, "--data-format=LEI16@16000", "-o", url.path, text])
    return try samples(url)
  }
}
