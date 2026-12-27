import Foundation
@preconcurrency import FluidAudio

private struct LoadedModelKey: Equatable {
  let path: String
  let version: String
}

/// The model an engine has loaded, readable without waiting for the engine
/// (pings must answer while a transcription runs).
final class LoadedModelSnapshot: @unchecked Sendable {
  private let lock = NSLock()
  private var value: (path: String, version: String)?

  var current: (path: String, version: String)? {
    lock.lock()
    defer { lock.unlock() }
    return value
  }

  func set(path: String, version: String) {
    lock.lock()
    value = (path, version)
    lock.unlock()
  }

  func clear() {
    lock.lock()
    value = nil
    lock.unlock()
  }
}

public struct TranscriptionResult: Sendable {
  public let text: String
  public let model: String
  public let durationMs: Int
  /// Word spans as [startMs, endMs] from the model's token timings, or nil
  /// when it gave none. Only measured, never used to change the audio.
  public var wordSpansMs: [[Int]]? = nil
}

/// Serializes async critical sections. Actor methods are reentrant at `await`
/// points, so actor isolation alone does not stop two callers from
/// interleaving inside FluidAudio.
actor SerialGate {
  private var busy = false
  private var waiters: [CheckedContinuation<Void, Never>] = []

  func acquire() async {
    if !busy {
      busy = true
      return
    }
    await withCheckedContinuation { waiters.append($0) }
  }

  func release() {
    if waiters.isEmpty {
      busy = false
    } else {
      // Ownership passes straight to the next waiter; `busy` stays true.
      waiters.removeFirst().resume()
    }
  }

  func withExclusiveAccess<T: Sendable>(_ body: @Sendable () async throws -> T) async rethrows -> T {
    await acquire()
    do {
      let value = try await body()
      release()
      return value
    } catch {
      release()
      throw error
    }
  }
}

/// Speech recognition with a warm, reusable model: Parakeet (v2/v3/Ultra, via
/// FluidAudio's `AsrManager`), standard Nano (`q8/`) or English Nano Fast.
///
/// FluidAudio's managers are actors, but actors are reentrant at `await`
/// points and keep per-source decoder state, so two transcriptions must not
/// interleave. Model loading and transcription run one at a time through a
/// gate. Exactly one engine is resident at a time: switching model or
/// version drops the previous one *before* the next loads, because both
/// together do not fit on an 8 GB Mac.
public actor ASREngine {
  /// What a request asked for.
  public enum ModelKind: Equatable, Sendable {
    case parakeet(AsrModelVersion)
    /// Cohere Transcribe 2.0 Nano (`cohere-2-nano`, FluidAudio `q8/`).
    case cohereNano
    case fastNano
  }

  /// The one engine that is loaded, with its model.
  private enum Loaded {
    case parakeet(AsrManager)
    case cohere(CohereNanoRunner)
    case fastNano(FastNano)
  }

  private var shortUltra: [Int: AsrManager] = [:]
  private var currentKey: LoadedModelKey?
  private var loaded: Loaded?
  private let gate = SerialGate()
  private let snapshot = LoadedModelSnapshot()

  // Only the persistent daemon uses additional prepared graphs across takes.
  private let useCompactDecoder: Bool
  private var encoderPreparation: Task<Void, Never>?

  public init(useCompactDecoder: Bool = false) {
    self.useCompactDecoder = useCompactDecoder
  }

  /// The loaded model as the last request that used it named it (path
  /// string and version label), or nil before any load succeeds. Set as
  /// soon as a load commits, even if the request then fails.
  public nonisolated var loadedModel: (path: String, version: String)? { snapshot.current }

  /// `requestedPath` is the model path as the client sent it, reported back
  /// by `loadedModel` (defaults to `modelURL.path`).
  public func warmup(
    modelURL: URL, modelVersion: String, requestedPath: String? = nil
  ) async throws -> (model: String, durationMs: Int) {
    let kind = try Self.parseModelVersion(modelVersion)
    return try await gate.withExclusiveAccess {
      let started = ContinuousClock.now
      let wasLoaded = await self.isLoaded(path: modelURL.path, version: modelVersion)
      try await self.ensureLoaded(
        modelURL: modelURL, kind: kind, versionLabel: modelVersion, requestedPath: requestedPath)
      // Loading the model isn't enough: Core ML specialises it on the first
      // prediction (tens of seconds cold). Run one second of silence now so
      // "ready" means the next real take is fast.
      if !wasLoaded { await self.primeFirstPrediction(kind: kind) }
      return (DaemonInfo.modelName(forModelVersion: modelVersion, path: modelURL.path),
              Self.elapsedMs(since: started))
    }
  }

  private enum AudioInput: Sendable {
    case url(URL)
    case samples([Float])
  }

  /// `language` is the client's ISO code or "auto"; Parakeet ignores it (its
  /// model is multilingual by itself) and Cohere uses it as the prompt's
  /// language, with "auto"/nil/missing letting the model detect it.
  public func transcribe(
    audioURL: URL, modelURL: URL, modelVersion: String, language: String? = nil,
    requestedPath: String? = nil
  ) async throws -> TranscriptionResult {
    try await transcribe(
      input: .url(audioURL), modelURL: modelURL, modelVersion: modelVersion,
      language: language, requestedPath: requestedPath)
  }

  /// Direct 16 kHz mono Float32 PCM entry point (skips disk read and WAV decoding).
  public func transcribe(
    samples: [Float], modelURL: URL, modelVersion: String, language: String? = nil,
    requestedPath: String? = nil
  ) async throws -> TranscriptionResult {
    try await transcribe(
      input: .samples(samples), modelURL: modelURL, modelVersion: modelVersion,
      language: language, requestedPath: requestedPath)
  }

  private func transcribe(
    input: AudioInput, modelURL: URL, modelVersion: String, language: String?,
    requestedPath: String?
  ) async throws -> TranscriptionResult {
    let kind = try Self.parseModelVersion(modelVersion)
    // Settings selects multilingual Nano for Auto and other languages.
    // Never reinterpret a Fast request as permission to use another model.
    if kind == .fastNano, Self.cohereLanguage(language)?.rawValue != "en" {
      throw DaemonServiceError.invalidRequest("Nano Fast requires English")
    }
    return try await gate.withExclusiveAccess {
      try await self.runTranscription(
        input: input, modelURL: modelURL, kind: kind, versionLabel: modelVersion,
        language: language, requestedPath: requestedPath)
    }
  }

  private func runTranscription(
    input: AudioInput,
    modelURL: URL,
    kind: ModelKind,
    versionLabel: String,
    language: String?,
    requestedPath: String?
  ) async throws -> TranscriptionResult {
    try await ensureLoaded(
      modelURL: modelURL, kind: kind, versionLabel: versionLabel, requestedPath: requestedPath)

    switch kind {
    case .parakeet(let version):
      guard case .parakeet(let manager) = loaded else {
        throw DaemonServiceError.invalidRequest("ASR engine was not initialized")
      }
      let started = ContinuousClock.now
      // Reuse direct Float32 samples (or fast-read 16 kHz mono 16-bit WAV) so
      // FluidAudio skips AVAudioFile + AudioConverter on normal dictation takes.
      let directSamples: [Float]?
      switch input {
      case .samples(let s): directSamples = s
      case .url(let url): directSamples = CohereNanoRunner.fastReadPCM16Mono16kWAV(url)
      }
      // A fresh decoder state per take, as the per-source state was before.
      var decoderState = TdtDecoderState.make(decoderLayers: version.decoderLayers)
      if version == .ultra, !shortUltra.isEmpty,
         let samples = directSamples,
         let width = ShortUltra.bucket(samples: samples.count), let short = shortUltra[width],
         ShortUltra.hasQuietEnding(samples) {
        do {
          var scratch = TdtDecoderState.make(decoderLayers: version.decoderLayers)
          let reading = try await short.transcribe(samples, decoderState: &scratch)
          try Task.checkCancellation()
          if !reading.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return TranscriptionResult(
              text: reading.text, model: modelURL.lastPathComponent, durationMs: Self.elapsedMs(since: started),
              wordSpansMs: reading.tokenTimings.map(Self.wordSpansMs))
          }
        } catch {
          try Task.checkCancellation()
          shortUltra[width] = nil
          LocalSpeechPack.log("Ultra \(width) failed, using full encoder")
        }
      }
      let result: ASRResult
      if let samples = directSamples {
        result = try await manager.transcribe(samples, decoderState: &decoderState)
      } else if case .url(let audioURL) = input {
        result = try await manager.transcribe(audioURL, decoderState: &decoderState)
      } else {
        throw DaemonServiceError.invalidRequest("missing audio input")
      }
      return TranscriptionResult(
        text: result.text,
        model: DaemonInfo.modelName(forModelVersion: versionLabel, path: modelURL.path),
        durationMs: Self.elapsedMs(since: started),
        wordSpansMs: result.tokenTimings.map(Self.wordSpansMs)
      )

    case .cohereNano, .fastNano:
      let started = ContinuousClock.now
      let samples: [Float]
      switch input {
      case .samples(let s):
        samples = s
      case .url(let audioURL):
        samples = try CohereNanoRunner.fastReadPCM16Mono16kWAV(audioURL)
          ?? AudioConverter().resampleAudioFile(audioURL)
      }
      if case .fastNano(let runner) = loaded {
        do {
          let text = try runner.transcribe(samples)
          return TranscriptionResult(
            text: text, model: DaemonInfo.fastNanoName, durationMs: Self.elapsedMs(since: started))
        } catch {
          try Task.checkCancellation()
          // Discard the entire failed decode. Retry starts with a fresh Fast runner.
          LocalSpeechPack.log("Nano Fast prediction failed")
          await releaseLoaded()
          throw error
        }
      }
      guard case .cohere(let runner) = loaded else { throw NanoBlockError.invalidModel }
      // `clean` drops fillers and repetitions, which is what a dictation take
      // wants; chunks longer than the model's 35 s window are stitched.
      let text = try runner.transcribeLong(
        audio: samples, language: Self.cohereLanguage(language), transcriptMode: .clean)
      // Cohere Transcribe 2.0 does not export its alignment heads yet, so
      // there are no word timings: callers treat nil as "unmeasured".
      return TranscriptionResult(
        text: text,
        model: DaemonInfo.cohereModelName,
        durationMs: Self.elapsedMs(since: started),
        wordSpansMs: nil
      )
    }
  }

  /// Longest a single token is taken to last. Without TDT durations
  /// FluidAudio ends each token where the next one starts, so a pause would
  /// sit inside the word before it; capping keeps pauses visible as gaps.
  /// Only for measuring speaking time.
  static let maxTokenSeconds: TimeInterval = 0.24

  /// [startMs, endMs] per word, from FluidAudio's token timings.
  static func wordSpansMs(_ tokens: [TokenTiming]) -> [[Int]] {
    // Words are grouped here, not with buildWordTimings: a boundary token
    // (▁ or a leading space) always ends the word, even when it is only
    // punctuation or a space, and only tokens with letters or digits give a
    // word its span. Punctuation is often emitted late (a full stop just
    // before the next word, after the pause), so it never extends a span.
    var spans: [[Int]] = []
    var current: (start: TimeInterval, end: TimeInterval)?
    func flush() {
      if let c = current, c.start.isFinite, c.end.isFinite, abs(c.end) < 1e7 {
        spans.append([Int((c.start * 1000).rounded()), Int((c.end * 1000).rounded())])
      }
      current = nil
    }
    for token in tokens {
      let text = token.token
      if text.isEmpty || text == "<blank>" || text == "<pad>" { continue }
      if text.hasPrefix("▁") || text.hasPrefix(" ") { flush() }
      guard text.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) else { continue }
      let end = min(token.endTime, token.startTime + maxTokenSeconds)
      if let c = current {
        current = (c.start, max(c.end, end))
      } else {
        current = (token.startTime, end)
      }
    }
    flush()
    return spans
  }

  /// Loads the requested model, replacing whatever was resident.
  ///
  /// The previous engine is dropped before the new one loads, on purpose:
  /// Parakeet v3 and Cohere 2.0 Nano together do not fit in an 8 GB Mac's
  /// memory, so the two are never resident at once, whatever the switch. A
  /// model folder that fails validation is refused *before* that drop, so a
  /// bad path costs nothing but its own request.
  private func ensureLoaded(
    modelURL: URL, kind: ModelKind, versionLabel: String, requestedPath: String?
  ) async throws {
    let key = LoadedModelKey(path: modelURL.path, version: versionLabel)
    if currentKey == key, loaded != nil {
      snapshot.set(path: requestedPath ?? modelURL.path, version: versionLabel)
      return
    }

    switch kind {
    case .parakeet(let version):
      if version == .ultra {
        guard modelURL.standardizedFileURL.path == LocalSpeechPack.ultra.path,
              LocalSpeechPack.matches(modelURL, LocalSpeechPins.ultra) else {
          throw DaemonServiceError.modelPathInvalid(modelURL.path)
        }
      } else if !AsrModels.modelsExist(at: modelURL, version: version) {
        throw DaemonServiceError.modelPathInvalid(modelURL.path)
      }
    case .fastNano:
      guard modelURL.standardizedFileURL.path == LocalSpeechPack.directory.standardizedFileURL.path,
            LocalSpeechPack.valid(modelURL) else {
        throw DaemonServiceError.modelPathInvalid(modelURL.path)
      }
    case .cohereNano:
      guard Self.cohereFilesExist(at: modelURL) else {
        throw DaemonServiceError.modelPathInvalid(modelURL.path)
      }
    }

    await releaseLoaded()

    switch kind {
    case .parakeet(let version):
      let configuration = AsrModels.defaultConfiguration()
      let models: AsrModels
      if version == .ultra {
        // A private copy. Never enter the download or repair code.
        models = try AsrModels.loadLocal(from: modelURL, version: version)
      } else {
        models = try await AsrModels.load(from: modelURL, configuration: configuration, version: version)
      }
      let manager = AsrManager()
      try await manager.loadModels(models)
      if version == .ultra {
        shortUltra = try await ShortUltra.build(models)
        LocalSpeechPack.log("Parakeet Ultra ready, short encoders \(shortUltra.keys.sorted())")
      }
      loaded = .parakeet(manager)

    case .fastNano:
      do {
        let runner = try await FastNano.load(LocalSpeechPack.directory, optimized: true)
        loaded = .fastNano(runner)
        LocalSpeechPack.log("Nano Fast ready, verified draft, short encoder \(runner.shortAvailable)")
      } catch {
        try Task.checkCancellation()
        LocalSpeechPack.log("Nano Fast failed to load")
        throw error
      }

    case .cohereNano:
      try await loadStandardNano(modelURL)
    }

    currentKey = key
    snapshot.set(path: requestedPath ?? modelURL.path, version: versionLabel)
  }

  private func loadStandardNano(_ modelURL: URL) async throws {
    let models = try await CoherePipeline.loadModels(
      encoderDir: modelURL, decoderDir: modelURL, vocabDir: modelURL,
      model: .transcribe2Nano, decoderVariant: .v3)
    let compact = useCompactDecoder ? await CompactNanoDecoder.load(from: modelURL) : nil
    let runner = try CohereNanoRunner(models: models, compactModel: compact)
    loaded = .cohere(runner)
    if compact != nil {
      // Core ML may take tens of seconds to specialize a fresh graph.
      // Never await it on the request gate or share the runner's buffers.
      encoderPreparation = Task.detached(priority: .utility) { [weak self, weak runner] in
        guard let encoder = await ShortNanoEncoder.load(from: modelURL), let runner else { return }
        await self?.install(encoder, for: runner)
      }
    }
  }

  // Cohere inference is synchronous on this actor. Publish only between
  // predictions, and never to a replacement runner (even at the same URL).
  private func install(_ encoder: ShortNanoEncoder, for runner: CohereNanoRunner) {
    guard !Task.isCancelled, case .cohere(let current) = loaded, current === runner,
          current.hasCompactDecoder else { return }
    current.shortEncoder = encoder
    ShortNanoEncoder.log("ready after background warmup")
  }

  /// Frees the resident engine. Called before a load so the old model's
  /// weights leave memory before the new model's arrive.
  private func releaseLoaded() async {
    guard loaded != nil || currentKey != nil else { return }
    encoderPreparation?.cancel()
    encoderPreparation = nil
    // Parakeet keeps prewarmed `MLMultiArray` buffers in FluidAudio's shared
    // cache; cleanup() clears them, so they cannot sit in memory beside
    // Cohere's weights.
    for manager in shortUltra.values { await manager.cleanup() }
    shortUltra.removeAll()
    if case .parakeet(let manager) = loaded { await manager.cleanup() }
    loaded = nil
    currentKey = nil
    snapshot.clear()
  }

  private func isLoaded(path: String, version: String) -> Bool {
    currentKey == LoadedModelKey(path: path, version: version) && loaded != nil
  }

  /// The files FluidAudio's `CoherePipeline.loadModels` opens. Missing ones
  /// mean the folder isn't a Cohere 2.0 Nano `q8/` export.
  static func cohereFilesExist(at modelURL: URL) -> Bool {
    let fm = FileManager.default
    return ModelNames.CohereTranscribe.requiredModels.allSatisfy { name in
      fm.fileExists(atPath: modelURL.appendingPathComponent(name).path)
    }
  }

  /// One second of silence through the freshly loaded model. Failures are
  /// ignored: a real take reports its own errors.
  private func primeFirstPrediction(kind: ModelKind) async {
    switch (kind, loaded) {
    case (.parakeet(let version), .parakeet(let manager)):
      guard let url = Self.silenceWAV(seconds: 1) else { return }
      defer { try? FileManager.default.removeItem(at: url) }
      var decoderState = TdtDecoderState.make(decoderLayers: version.decoderLayers)
      _ = try? await manager.transcribe(url, decoderState: &decoderState)

    case (.cohereNano, .cohere(let runner)):
      // Silence only warms the Core ML graphs; the token budget is capped so
      // the throwaway decode cannot run long.
      let silence = [Float](repeating: 0, count: CohereAsrConfig.sampleRate)
      _ = try? runner.transcribeChunk(
        audio: silence, language: nil, transcriptMode: .clean, maxNewTokens: 8, allowCompact: false)
      if runner.hasCompactDecoder {
        _ = try? runner.transcribeChunk(audio: silence, language: nil, transcriptMode: .clean, maxNewTokens: 8)
      }

    default:
      return
    }
  }

  /// A 16 kHz mono 16-bit WAV of silence, or nil if it can't be written.
  private static func silenceWAV(seconds: Int) -> URL? {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("khulumad-prime-\(UUID().uuidString).wav")
    let samples = CohereAsrConfig.sampleRate * max(1, seconds)
    var header = Data()
    func le32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { header.append(contentsOf: $0) } }
    func le16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { header.append(contentsOf: $0) } }
    header.append(contentsOf: Array("RIFF".utf8)); le32(UInt32(36 + samples * 2))
    header.append(contentsOf: Array("WAVEfmt ".utf8)); le32(16); le16(1); le16(1)
    le32(16_000); le32(32_000); le16(2); le16(16)
    header.append(contentsOf: Array("data".utf8)); le32(UInt32(samples * 2))
    guard (try? (header + Data(count: samples * 2)).write(to: url)) != nil else { return nil }
    return url
  }

  /// The model a request names: a Parakeet version or Cohere 2.0 Nano.
  /// Anything else is refused rather than guessed at.
  static func parseModelVersion(_ raw: String) throws -> ModelKind {
    let label = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    switch label {
    case "v2":
      return .parakeet(.v2)
    case "v3":
      return .parakeet(.v3)
    case DaemonInfo.ultraVersion:
      return .parakeet(.ultra)
    case DaemonInfo.fastNanoVersion:
      return .fastNano
    case DaemonInfo.cohereModelVersion:
      return .cohereNano
    default:
      throw DaemonServiceError.unsupportedModelVersion(raw)
    }
  }

  /// Cohere's prompt language: a supported ISO code, or nil for
  /// auto-detection (missing, "auto", or a code the model doesn't know).
  /// Never throws: a language the model can't take is detected instead.
  static func cohereLanguage(_ raw: String?) -> CohereAsrConfig.Language? {
    guard let code = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
          !code.isEmpty, code != "auto" else { return nil }
    return CohereAsrConfig.Language(rawValue: code)
  }

  private static func elapsedMs(since start: ContinuousClock.Instant) -> Int {
    let elapsed = start.duration(to: ContinuousClock.now)
    let millis = Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
    return max(0, millis)
  }
}
