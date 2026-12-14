@preconcurrency import FluidAudio
import Foundation

/// For the separate, local-only prompt lab. Never instantiate in khulumad.
/// The lab loads existing directories only. FluidAudio's repair/download
/// path must never touch the user's model cache from this process.
package actor LabRecognizer {
  package enum Model: String, CaseIterable, Sendable {
    case parakeet, ultra, nano

    package var name: String {
      switch self {
      case .parakeet: "Parakeet v3"
      case .ultra: "Parakeet Ultra"
      case .nano: "Cohere Nano"
      }
    }
  }

  package struct Word: Sendable, Equatable {
    package let text: String
    package let startMs: Int
    package let endMs: Int
    package let confidence: Float
  }

  package struct Reading: Sendable {
    package let text: String
    package let words: [Word]
    package let inferenceMs: Double
    package let reused: Int
    package let decoded: Int
  }

  package enum Failure: Error {
    case missingModel, busy, notLoaded, noAudio
  }

  private enum Engine {
    case parakeet(AsrManager, layers: Int)
    case nano(CohereNanoRunner, vocabulary: [Int: String])
  }

  private let locations: [Model: URL]
  private let nanoGraphs: URL
  private var loaded: Model?
  private var engine: Engine?
  private var busy = false
  private var recording: UUID?
  private var context: BatchWindowReuseContext?
  private var nanoWindows = NanoWindows()

  package init(locations: [Model: URL], nanoGraphs: URL) {
    self.locations = locations
    self.nanoGraphs = nanoGraphs
  }

  /// Actor methods re-enter across model loading and inference. A second
  /// request must await the first outside the actor or be rejected.
  @discardableResult
  package func prepare(_ model: Model) async throws -> Double {
    guard !busy else { throw Failure.busy }
    guard loaded != model else { return 0 }
    guard let url = locations[model], FileManager.default.fileExists(atPath: url.path) else {
      throw Failure.missingModel
    }
    busy = true
    defer { busy = false }
    ModelHub.offlineMode = true
    let start = DispatchTime.now().uptimeNanoseconds
    reset()
    if case .parakeet(let manager, _) = engine { await manager.cleanup() }
    engine = nil
    loaded = nil
    try Task.checkCancellation()
    let silence = [Float](repeating: 0, count: 16_000)
    switch model {
    case .parakeet, .ultra:
      let family: AsrModelVersion = model == .ultra ? .ultra : .v3
      let models = try AsrModels.loadLocal(from: url, version: family)
      let manager = AsrManager()
      do {
        try await manager.loadModels(models)
        var state = TdtDecoderState.make(decoderLayers: family.decoderLayers)
        _ = try await manager.transcribe(silence, decoderState: &state)
        try Task.checkCancellation()
        engine = .parakeet(manager, layers: family.decoderLayers)
      } catch {
        await manager.cleanup()
        throw error
      }
    case .nano:
      let models = try await CoherePipeline.loadModels(
        encoderDir: url, decoderDir: url, vocabDir: url, model: .transcribe2Nano, decoderVariant: .v3)
      let compact = await CompactNanoDecoder.load(
        from: url, cache: nanoGraphs.appendingPathComponent("Nano-224x256-v1.mlmodelc"))
      let runner = try CohereNanoRunner(models: models, compactModel: compact)
      if compact != nil {
        runner.shortEncoder = await ShortNanoEncoder.load(
          from: url, cache: nanoGraphs.appendingPathComponent("Nano-encoder-1792-v1.mlmodelc"))
      }
      try Task.checkCancellation()
      _ = try runner.transcribeLong(audio: silence, language: ASREngine.cohereLanguage("en"))
      engine = .nano(runner, vocabulary: models.vocabulary)
    }
    loaded = model
    return Self.elapsed(since: start)
  }

  private func reset() {
    recording = nil
    context = nil
    nanoWindows = NanoWindows()
  }

  package func discard(_ take: UUID) {
    if take == recording { reset() }
  }

  /// In previews, Parakeet's exact-window cache discards changing windows.
  /// For Nano, prepare only complete 35s windows. The final pass always
  /// covers the remaining audio, even if just one sample was added.
  package func read(_ audio: [Float], model: Model, take: UUID, final: Bool) async throws -> Reading {
    guard !busy else { throw Failure.busy }
    guard let engine, model == loaded else { throw Failure.notLoaded }
    guard !audio.isEmpty else { throw Failure.noAudio }
    try Task.checkCancellation()
    busy = true
    if take != recording {
      reset()
      recording = take
    }
    defer {
      busy = false
      if final || Task.isCancelled { reset() }
    }
    let start = DispatchTime.now().uptimeNanoseconds
    switch engine {
    case .parakeet(let manager, let layers):
      // A file replay without a preview needs no cache or PCM copy.
      if !final, context == nil { context = BatchWindowReuseContext(maximumEntries: 32) }
      let cache = context
      let before = await cache?.statistics()
      var state = TdtDecoderState.make(decoderLayers: layers)
      let result = try await manager.transcribe(audio, decoderState: &state, reuse: cache)
      let after = await cache?.statistics()
      let misses = (after?.misses ?? 0) - (before?.misses ?? 0)
      let hits = (after?.hits ?? 0) - (before?.hits ?? 0)
      return Reading(
        text: result.text, words: final ? Self.words(result.tokenTimings ?? []) : [],
        inferenceMs: Self.elapsed(since: start), reused: hits, decoded: hits + misses == 0 ? 1 : misses)
    case .nano(let runner, let vocabulary):
      let pass = try nanoWindows.read(audio, final: final, vocabulary: vocabulary) { chunk in
        try Task.checkCancellation()
        return try autoreleasepool {
          try runner.transcribeChunk(
            audio: chunk, language: ASREngine.cohereLanguage("en"), transcriptMode: .clean, maxNewTokens: nil)
        }
      }
      return Reading(
        text: CohereNanoRunner.convertTokensToText(pass.tokens, vocabulary: vocabulary), words: [],
        inferenceMs: Self.elapsed(since: start), reused: pass.hits, decoded: pass.misses)
    }
  }

  private static func elapsed(since start: UInt64) -> Double {
    Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
  }

  /// Keep the original word index. Never zip these with cleaned text.
  static func words(_ tokens: [TokenTiming]) -> [Word] {
    var words = [Word]()
    var text = ""
    var start: Double?
    var end = 0.0
    var confidence: Float = 1
    func finish() {
      if let start, end >= start {
        words.append(Word(text: text, startMs: Int((start * 1000).rounded()),
                          endMs: Int((end * 1000).rounded()), confidence: confidence))
      }
      text = ""
      start = nil
      end = 0
      confidence = 1
    }
    for t in tokens {
      guard !t.token.isEmpty, t.token != "<blank>", t.token != "<pad>" else { continue }
      if t.token.hasPrefix("▁") || t.token.hasPrefix(" ") { finish() }
      let piece = t.token.trimmingCharacters(in: CharacterSet(charactersIn: "▁ "))
      guard piece.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) else {
        if start != nil && ["'", "’", "-"].contains(piece) { text += piece }
        continue
      }
      guard t.startTime.isFinite, t.endTime.isFinite, (0...1e7).contains(t.startTime),
            t.endTime >= t.startTime else { return [] }
      text += piece
      if start == nil { start = t.startTime }
      end = max(end, min(t.endTime, t.startTime + 0.24))
      confidence = t.confidence.isFinite ? min(confidence, max(0, t.confidence)) : 0
    }
    finish()
    return words
  }
}

/// The English window layout of CohereNanoRunner.transcribeLong. This
/// stores one merged prefix and the exact audio that produced it. A new
/// recording, a changed prefix or a failed window can never hit that cache.
struct NanoWindows {
  private let width: Int
  private let hop: Int
  private var prefix = [Float]()
  private var merged = [Int]()
  private var completed = 0

  init(width: Int = Int(CohereAsrConfig.maxAudioSeconds) * CohereAsrConfig.sampleRate,
       hop: Int = Int(CohereAsrConfig.chunkHopSeconds) * CohereAsrConfig.sampleRate) {
    self.width = width
    self.hop = hop
  }

  mutating func read(
    _ audio: [Float], final: Bool, vocabulary: [Int: String], decode: ([Float]) throws -> [Int]
  ) throws -> (tokens: [Int], hits: Int, misses: Int) {
    if !prefix.isEmpty && !audio.starts(with: prefix) {
      self = Self(width: width, hop: hop)
    }
    let hits = completed
    var tokens = merged
    var count = completed
    var covered = prefix.count
    while covered < audio.count {
      let start = count * hop
      let end = min(start + width, audio.count)
      if !final && end - start < width { break }
      let next = try decode(Array(audio[start..<end]))
      tokens = CohereNanoRunner.mergeTokenStreams(prefix: tokens, suffix: next, vocabulary: vocabulary)
      count += 1
      covered = end
    }
    if !final, covered > prefix.count {
      prefix = Array(audio.prefix(covered))
      merged = tokens
      completed = count
    }
    return (tokens, hits, count - hits)
  }
}
