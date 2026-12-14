@preconcurrency import FluidAudio
import Foundation
import os

/// For the separate, local-only prompt lab. Never instantiate in khulumad.
/// The lab loads existing directories only. FluidAudio's repair/download
/// path must never touch the user's model cache from this process.
package actor LabRecognizer {
  package enum Model: String, CaseIterable, Sendable {
    case parakeet, ultra, nano, fastNano

    package var isNano: Bool { self == .nano || self == .fastNano }

    package var files: [String] {
      switch self {
      case .parakeet, .ultra:
        ["Encoder.mlmodelc", "Decoder.mlmodelc", "Preprocessor.mlmodelc", "JointDecisionv3.mlmodelc",
         "parakeet_vocab.json"]
      case .nano:
        ["cohere_encoder.mlmodelc", "cohere_decoder_cache_external_v3.mlmodelc", "vocab.json"]
      case .fastNano: FastNano.assets
      }
    }

    package var name: String {
      switch self {
      case .parakeet: "Parakeet v3"
      case .ultra: "Parakeet Ultra"
      case .nano: "Cohere Nano"
      case .fastNano: "Nano Fast"
      }
    }
  }

  package struct Word: Sendable, Equatable {
    package let text: String
    package let startMs: Int
    package let endMs: Int
    package let confidence: Float
    package let reviewMargin: Float?

    package init(text: String, startMs: Int, endMs: Int, confidence: Float, reviewMargin: Float? = nil) {
      self.text = text
      self.startMs = startMs
      self.endMs = endMs
      self.confidence = confidence
      self.reviewMargin = reviewMargin
    }
  }

  package struct Reading: Sendable {
    package let text: String
    package let words: [Word]
    package let inferenceMs: Double
    package let reused: Int
    package let decoded: Int
    /// Sample count at which another preview could be useful. A nil value
    /// also lets the lab stop previewing before the window cache thrashes.
    package let nextPreview: Int?
    /// nil when the optional acoustic event classifier was unavailable.
    package let vocalEvents: [VocalEvent]?
    /// A missing optional predictor affects speed. The verifier can
    /// still run. Other recognisers have no draft model to report.
    package let draftModelLoaded: Bool?

    package init(text: String, words: [Word], inferenceMs: Double, reused: Int, decoded: Int,
                 nextPreview: Int? = nil, vocalEvents: [VocalEvent]? = nil, draftModelLoaded: Bool? = nil) {
      self.text = text
      self.words = words
      self.inferenceMs = inferenceMs
      self.reused = reused
      self.decoded = decoded
      self.nextPreview = nextPreview
      self.vocalEvents = vocalEvents
      self.draftModelLoaded = draftModelLoaded
    }
  }

  package enum Failure: Error {
    case missingModel, busy, notLoaded, noAudio
  }

  private enum Engine {
    case parakeet(AsrManager, preview: AsrManager, layers: Int)
    case nano(CohereNanoRunner, vocabulary: [Int: String])
    case fastNano(FastNano)
  }

  private let locations: [Model: URL]
  private let nanoGraphs: URL
  private var loaded: Model?
  private var engine: Engine?
  private var busy = false
  private var recording: UUID?
  private var context: BatchWindowReuseContext?
  private var nanoWindows = NanoRolling(interval: nil)
  private var previewPlan = ParakeetPreview()

  package static func firstPreview(for model: Model) -> Int {
    switch model {
    case .nano: NanoRolling(interval: nil).nextPreview
    case .fastNano: NanoRolling().nextPreview
    case .parakeet, .ultra: ParakeetPreview.firstSample
    }
  }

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
    if case .parakeet(let manager, let preview, _) = engine {
      await preview.cleanup()
      await manager.cleanup()
    }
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
        // The two managers share the exact same MLModel references. The
        // preview must run windows in order. Keep parallelism for Stop.
        let preview = AsrManager(config: ASRConfig(parallelChunkConcurrency: 1), models: models)
        engine = .parakeet(manager, preview: preview, layers: family.decoderLayers)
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
    case .fastNano:
      engine = .fastNano(try await FastNano.load(url))
    }
    loaded = model
    return Self.elapsed(since: start)
  }

  private func reset() {
    recording = nil
    context = nil
    nanoWindows = loaded == .fastNano ? NanoRolling() : NanoRolling(interval: nil)
    previewPlan = ParakeetPreview()
  }

  package func discard(_ take: UUID) {
    if take == recording { reset() }
  }

  /// In previews, Parakeet's exact-window cache discards changing windows.
  /// Both Nano variants only commit complete 35 s windows. Nano Fast
  /// may use the last partial reading to propose the next decoder inputs.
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
    case .parakeet(let manager, let preview, let layers):
      // A file replay without a preview needs no cache or PCM copy.
      if !final, context == nil { context = BatchWindowReuseContext(maximumEntries: 32) }
      let cache = context
      let before = await cache?.statistics()
      if !final, let cache {
        let stable = try await ParakeetPreview.fill(audio, manager: preview, layers: layers, cache: cache)
        let after = await cache.statistics()
        let next = previewPlan.advance(after: audio.count, stable: stable)
        return Reading(
          text: stable?.text ?? "", words: [], inferenceMs: Self.elapsed(since: start),
          reused: after.hits - (before?.hits ?? 0), decoded: after.misses - (before?.misses ?? 0),
          nextPreview: next)
      }
      var state = TdtDecoderState.make(decoderLayers: layers)
      let result = try await manager.transcribe(audio, decoderState: &state, reuse: cache)
      let after = await cache?.statistics()
      let misses = (after?.misses ?? 0) - (before?.misses ?? 0)
      let hits = (after?.hits ?? 0) - (before?.hits ?? 0)
      return Reading(
        text: result.text, words: Self.words(result.tokenTimings ?? []),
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
        inferenceMs: Self.elapsed(since: start), reused: pass.hits, decoded: pass.misses,
        nextPreview: final ? nil : nanoWindows.nextPreview)
    case .fastNano(let runner):
      let pass = try nanoWindows.read(audio, final: final, vocabulary: runner.vocabulary) { chunk, earlier in
        try Task.checkCancellation()
        return try runner.infer(chunk, proposal: .prefix(earlier), timingNeeded: final || chunk.count == 560_000)
      }
      // Forced alignment estimates positions, never recognition confidence.
      let marks = final ? pass.marks.map {
        Word(text: $0.text, startMs: $0.startMs, endMs: $0.endMs, confidence: -1, reviewMargin: $0.reviewMargin)
      } : []
      return Reading(
        text: CohereNanoRunner.convertTokensToText(pass.tokens, vocabulary: runner.vocabulary), words: marks,
        inferenceMs: Self.elapsed(since: start), reused: pass.hits, decoded: pass.misses,
        nextPreview: final ? nil : nanoWindows.nextPreview,
        vocalEvents: final && runner.hasVocalHead ? pass.events : nil, draftModelLoaded: runner.hasDraftHead)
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

/// The end-aligned window changes whenever more audio arrives. Stop the
/// serial preview immediately after caching its last *interior* window.
/// The final pass still chooses all boundaries, checks every cache key and
/// runs the normal seam merge and repair, including the unfinished tail.
struct ParakeetPreview {
  static let firstSample = 15_400 * 16
  private var lastCount = 0

  struct Stable: Sendable {
    let count: Int
    let end: Double
    let text: String
  }

  mutating func advance(after samples: Int, stable: Stable?) -> Int? {
    guard let stable else { return samples + 3 * 16_000 }
    // The pinned dependency has a 32-window LRU. Leave one spare. Once
    // full, re-reading from the start evicts the next key on every miss.
    guard stable.count < 31 else { return nil }
    guard stable.count > lastCount else { return samples + 16_000 }
    lastCount = stable.count
    // V3 moves its ~13 s stride to a nearby pause. Use the actual end
    // and leave room for that adjustment. This affects scheduling only.
    return max(samples + 24_000, Int((stable.end + 14.56) * 16_000))
  }

  static func fill(
    _ samples: [Float], manager: AsrManager, layers: Int, cache: BatchWindowReuseContext
  ) async throws -> Stable? {
    let result = OSAllocatedUnfairLock<Stable?>(initialState: nil)
    // The scope of cancellation is one speculative read. Never cancel
    // the caller or use a partial transcript as the final answer.
    let pass = Task {
      var state = TdtDecoderState.make(decoderLayers: layers)
      await manager.setWindowHandler { window in
        guard window.index == window.windowCount - 2 || window.index == 30 else { return }
        result.withLock { $0 = Stable(count: window.index + 1, end: window.endSeconds, text: window.text) }
        withUnsafeCurrentTask { $0?.cancel() }
      }
      do {
        _ = try await manager.transcribe(samples, decoderState: &state, reuse: cache)
      } catch {
        await manager.setWindowHandler(nil)
        guard error is CancellationError, let saved = result.withLock({ $0 }) else { throw error }
        return Optional(saved)
      }
      await manager.setWindowHandler(nil)
      return result.withLock { $0 }
    }
    let saved = try await withTaskCancellationHandler {
      try await pass.value
    } onCancel: { pass.cancel() }
    try Task.checkCancellation()
    return saved
  }
}
