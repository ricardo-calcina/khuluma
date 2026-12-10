// Ported from anomalyco/hex (MIT License),
// ios/HEXMobile/CleanupV3/CleanupV3Engine.swift and CleanupV3Config.swift's budget,
// dev @ 25604a4dbf566393253c96e5c40076bfb2849bc5.
// Copyright (c) 2026 Christopher Langton.
// Permission is hereby granted, free of charge, to any person obtaining a copy of this software
// and associated documentation files (the "Software"), to deal in the Software without
// restriction, including without limitation the rights to use, copy, modify, merge, publish,
// distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the
// Software is furnished to do so, subject to the following conditions: the above copyright
// notice and this permission notice shall be included in all copies or substantial portions of
// the Software. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A
// PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE
// LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
// OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS
// IN THE SOFTWARE.

import Dispatch
import Foundation

/// Dictation style, as the prefix tokens name it: `<style:prose>` or `<style:casual>`.
public enum CleanupV3Style: String, Equatable, Sendable {
  case prose
  case casual
}

/// Why cleanup declined to change the transcript. The caller logs it and uses the original text.
public enum CleanupV3Failure: Error, Equatable, Sendable, LocalizedError {
  /// No model folder, or the folder is not a valid pinned bundle.
  case notInstalled
  /// The bundle's tokenizer, `runtime.json`, zip or weights are malformed.
  case bundleInvalid(String)
  /// The caller's deadline passed before the whole transcript was decoded.
  case deadlineExpired
  /// The task was cancelled before decoding finished.
  case cancelled
  /// The backend or decoder threw (including non-finite head values).
  case model(String)

  public var errorDescription: String? {
    switch self {
    case .notInstalled:
      "the cleanup v3 model is not installed"
    case .bundleInvalid(let message):
      "the cleanup v3 bundle is invalid: \(message)"
    case .deadlineExpired:
      "the cleanup v3 deadline expired"
    case .cancelled:
      "cleanup v3 was cancelled"
    case .model(let message):
      "cleanup v3 failed: \(message)"
    }
  }
}

/// The outcome of one request. `text` is always safe to insert: on any failure it is the
/// original transcript, byte for byte.
public struct CleanupV3Result: Equatable, Sendable {
  public let original: String
  public let text: String
  /// nil when the runtime ran to completion (which may still leave the text unchanged).
  public let failure: CleanupV3Failure?

  public init(original: String, text: String, failure: CleanupV3Failure?) {
    self.original = original
    self.text = text
    self.failure = failure
  }

  public var didChange: Bool { failure == nil && text != original }
  public var keptOriginal: Bool { text == original }

  static func cleaned(original: String, text: String) -> CleanupV3Result {
    CleanupV3Result(original: original, text: text, failure: nil)
  }

  static func unchanged(_ text: String) -> CleanupV3Result {
    CleanupV3Result(original: text, text: text, failure: nil)
  }

  static func failed(_ text: String, _ failure: CleanupV3Failure) -> CleanupV3Result {
    CleanupV3Result(original: text, text: text, failure: failure)
  }
}

/// The engine's clock. Tests inject a fake one to drive idle unloading and deadlines without
/// waiting; production uses the monotonic system clock.
public protocol CleanupV3TimeSource: Sendable {
  var now: ContinuousClock.Instant { get }
  func sleep(for duration: Duration) async
}

public struct CleanupV3SystemTimeSource: CleanupV3TimeSource {
  public init() {}

  public var now: ContinuousClock.Instant { ContinuousClock.now }

  public func sleep(for duration: Duration) async {
    try? await Task.sleep(for: duration)
  }
}

/// Per-request deadline sizing (`src/dictation/cleanup/v2/budget.rs`): a warm first window plus
/// a quarter second for each further 300-word window, capped at the loading allowance.
public enum CleanupV3Budget {
  public static let warmFirstWindow: TimeInterval = 0.350
  public static let perAdditionalWindow: TimeInterval = 0.250
  public static let loadingCap: TimeInterval = 1.000
  public static let wordsPerWindow = 300

  public static func seconds(for text: String, loaded: Bool) -> TimeInterval {
    guard loaded else { return loadingCap }
    let windows = text
      .split(separator: "\n", omittingEmptySubsequences: false)
      .reduce(0) { acc, line in
        let wordCount = line.split(whereSeparator: \.isWhitespace).count
        let lineWindows = wordCount == 0 ? 0 : ((wordCount + wordsPerWindow - 1) / wordsPerWindow)
        return acc + lineWindows
      }
    return min(loadingCap, warmFirstWindow + Double(max(0, windows - 1)) * perAdditionalWindow)
  }

  public static func deadline(for text: String, loaded: Bool) -> Duration {
    .seconds(seconds(for: text, loaded: loaded))
  }
}

/// A loaded bundle: tokenizer, validated `runtime.json`, and the emission backend.
struct CleanupV3Bundle: @unchecked Sendable {
  let tokenizer: BpeTokenizer
  let config: CleanupV3Config
  let backend: any CleanupV3WindowBackend
  /// The real bundle runs one warm window so the first dictation is not the cold one.
  let needsWarmUp: Bool

  static func load(directory: URL) throws -> CleanupV3Bundle {
    let runtimeData = try Data(contentsOf: directory.appendingPathComponent(CleanupV3ModelStore.runtimeName))
    let config = try CleanupV3Config.parse(runtimeData)
    let tokenizerData = try Data(contentsOf: directory.appendingPathComponent(CleanupV3ModelStore.tokenizerName))
    let tokenizer = try BpeTokenizer.fromJSON(tokenizerData)
    if config.prefixTokens {
      for token in CleanupV3Config.requiredPrefixTokens {
        _ = try tokenizer.prefixID(token)
      }
    }
    let compiledURL = try CleanupV3ModelStore.resolveCompiledModelURL(in: directory)
    let backend: CleanupV3CoreMLBackend
    do {
      backend = try CleanupV3CoreMLBackend(compiledModelURL: compiledURL)
    } catch {
      // A stale compiled copy of another weight revision must not survive a failed load.
      if compiledURL.lastPathComponent.hasPrefix("CleanupTaggerV3.") {
        try? FileManager.default.removeItem(at: compiledURL)
      }
      throw error
    }
    return CleanupV3Bundle(
      tokenizer: tokenizer,
      config: config,
      backend: backend,
      needsWarmUp: true
    )
  }

  /// Deterministic tests decode with a fake backend and no Core ML model on disk.
  static func inMemory(
    tokenizer: BpeTokenizer,
    config: CleanupV3Config,
    backend: any CleanupV3WindowBackend
  ) -> CleanupV3Bundle {
    CleanupV3Bundle(tokenizer: tokenizer, config: config, backend: backend, needsWarmUp: false)
  }
}

/// On-device schema-3 `CleanupTaggerV3.1` runtime: load, run and unload one model off the main
/// thread, fail open within a caller's deadline, and release the weights after an idle interval.
///
/// Every model call runs on one serial queue, so the Core ML model is touched by a single thread
/// and requests queue rather than interleave. `clean` never throws: a failed request returns the
/// original transcript with a `CleanupV3Failure` the caller can log.
public final class CleanupV3Engine: @unchecked Sendable {
  /// Release the ~30 MB of weights after two minutes without cleanup.
  public static let defaultIdleInterval: Duration = .seconds(120)

  private static let warmUpLine =
    "Um, so I was going to send the notes at two thirty, actually let's meet tomorrow."

  enum EngineError: Error, Equatable, LocalizedError {
    case deadlineExpired
    case missingAtomScores

    var errorDescription: String? {
      switch self {
      case .deadlineExpired:
        "cleanup deadline expired"
      case .missingAtomScores:
        "cleanup v3 missing atom scores"
      }
    }
  }

  enum Source: Sendable {
    case folder(URL)
    case bundle(CleanupV3Bundle)
  }

  private struct Loaded {
    let tokenizer: BpeTokenizer
    let config: CleanupV3Config
    let backend: any CleanupV3WindowBackend
  }

  private let queue = DispatchQueue(label: "com.ricardo-nth.khuluma.cleanup-v3", qos: .userInitiated)
  private let source: Source
  private let idleInterval: Duration?
  private let time: any CleanupV3TimeSource
  /// Khuluma's setting: the tagger only deletes disfluencies and edits punctuation and
  /// case. No ITN, clock, developer-token or vocabulary-join rewrite runs, so surviving
  /// words are rendered exactly as spoken; Khuluma's own VocabCorrector, SpokenFormatting
  /// and SpokenTimeFormatting own text normalisation. False keeps the ported Hex behaviour.
  private let verbatim: Bool
  private let loadedLock = NSLock()
  private var loaded: Loaded?
  private var loadedFlag = false
  private var lastUsed: ContinuousClock.Instant
  private var idleSweep: Task<Void, Never>?

  /// - Parameters:
  ///   - modelDirectory: the installed bundle folder, for example
  ///     `~/Library/Application Support/Khuluma/models/cleanup-v3`.
  ///   - idleInterval: release the model after this long unused; nil keeps it resident.
  ///   - timeSource: injected by tests to drive idle unloading.
  public init(
    modelDirectory: URL,
    idleInterval: Duration? = CleanupV3Engine.defaultIdleInterval,
    timeSource: any CleanupV3TimeSource = CleanupV3SystemTimeSource(),
    verbatim: Bool = false
  ) {
    self.verbatim = verbatim
    self.source = .folder(modelDirectory)
    self.idleInterval = idleInterval
    self.time = timeSource
    self.lastUsed = timeSource.now
  }

  init(
    bundle: CleanupV3Bundle,
    idleInterval: Duration? = nil,
    timeSource: any CleanupV3TimeSource = CleanupV3SystemTimeSource(),
    verbatim: Bool = false
  ) {
    self.verbatim = verbatim
    self.source = .bundle(bundle)
    self.idleInterval = idleInterval
    self.time = timeSource
    self.lastUsed = timeSource.now
  }

  /// Whether the folder holds a complete, pinned bundle (or a test bundle was injected).
  public var isInstalled: Bool {
    switch source {
    case .bundle:
      true
    case .folder(let directory):
      CleanupV3ModelStore.isInstalled(in: directory)
    }
  }

  /// Whether the model is resident. Reads a mirror flag, so it never waits for a running
  /// request to finish.
  public var isLoaded: Bool {
    loadedLock.withLock { loadedFlag }
  }

  private func setLoaded(_ value: Loaded?) {
    loaded = value
    loadedLock.withLock { loadedFlag = value != nil }
  }

  /// Loads and warms the model, returning the reason it could not. Idempotent.
  @discardableResult
  public func load() async -> CleanupV3Failure? {
    await withCheckedContinuation { (continuation: CheckedContinuation<CleanupV3Failure?, Never>) in
      queue.async {
        do {
          try self.loadOnQueue()
          self.touch()
          continuation.resume(returning: nil)
        } catch {
          continuation.resume(returning: Self.failure(for: error))
        }
      }
    }
  }

  /// Starts a background load and returns at once (Hex's `prepare`).
  public func prepare() {
    guard isInstalled else { return }
    Task.detached(priority: .utility) { [weak self] in
      _ = await self?.load()
    }
  }

  /// Releases the weights. Safe to call while requests are queued: they reload on demand.
  /// Never blocks the caller, so the app can call it from the main thread.
  public func unload() {
    queue.async {
      self.setLoaded(nil)
      let sweep = self.idleSweep
      self.idleSweep = nil
      sweep?.cancel()
    }
  }

  /// Cleans one transcript. On a deadline, cancellation, bad bundle or model error the original
  /// text comes back untouched with the reason; if any line fails the whole transcript is kept.
  public func clean(
    _ text: String,
    asr: CleanupV3AsrFamily,
    protectedTerms: [String] = [],
    style: CleanupV3Style = .prose,
    deadline: Duration
  ) async -> CleanupV3Result {
    let original = text
    guard !Task.isCancelled else { return .failed(original, .cancelled) }
    guard isInstalled else { return .failed(original, .notInstalled) }
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return .unchanged(original)
    }

    let expiry = time.now.advanced(by: deadline)
    let gate = CleanupV3RequestGate<CleanupV3Result>(settled: .failed(original, .cancelled))
    return await withTaskCancellationHandler {
      await withCheckedContinuation { (continuation: CheckedContinuation<CleanupV3Result, Never>) in
        if let ready = gate.attach(continuation) {
          continuation.resume(returning: ready)
          return
        }
        // `async`, not `sync` inside a detached task: a Core ML load or run must not
        // park a Swift-concurrency thread. The gate settles the request either way.
        queue.async { [self] in
          let result = { () -> CleanupV3Result in
            guard time.now < expiry, !gate.isSettled else {
              return .failed(original, .deadlineExpired)
            }
            do {
              let cleaned = try cleanOnQueue(
                text,
                asr: asr,
                casual: style == .casual,
                protectedTerms: protectedTerms,
                expiry: expiry
              )
              touch()
              return .cleaned(original: original, text: cleaned)
            } catch {
              touch()
              return .failed(original, Self.failure(for: error))
            }
          }()
          gate.settle(result)
        }
        let timeout = Task.detached(priority: .userInitiated) { [time] in
          await time.sleep(for: deadline)
          gate.settle(.failed(original, .deadlineExpired))
        }
        gate.track(timeout)
      }
    } onCancel: {
      gate.cancel()
    }
  }

  // MARK: Queue-Isolated Pipeline

  private func cleanOnQueue(
    _ text: String,
    asr: CleanupV3AsrFamily,
    casual: Bool,
    protectedTerms: [String],
    expiry: ContinuousClock.Instant
  ) throws -> String {
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    let hasWords = lines.contains { line in
      line.unicodeScalars.contains { !$0.properties.isWhitespace }
    }
    guard hasWords else { return text }

    let protected = CleanupV3ProtectedTerms(protectedTerms)
    let compounds = CleanupV3Post.CompoundVocabulary(terms: verbatim ? [] : protectedTerms)

    var cleanedLines: [String] = []
    cleanedLines.reserveCapacity(lines.count)
    for line in lines {
      let atoms = CleanupV3Atoms(line)
      if atoms.items.isEmpty {
        cleanedLines.append(line)
        continue
      }
      let modelWords = atoms.modelWords()
      let (logits, scoredConfig) = try scoreLineOnQueue(
        words: modelWords,
        asr: asr,
        casual: casual,
        expiry: expiry
      )
      let (rendered, _, _) = try CleanupV3Decoder.decode(
        atoms: atoms,
        logits: logits,
        config: verbatim ? scoredConfig.withoutITN() : scoredConfig,
        asr: asr,
        protectedTerms: protected
      )
      cleanedLines.append(compounds.join(rendered))
    }

    let joined = cleanedLines.joined(separator: "\n")
    return verbatim ? joined : CleanupV3Post.finish(joined)
  }

  private func scoreLineOnQueue(
    words: [String],
    asr: CleanupV3AsrFamily,
    casual: Bool,
    expiry: ContinuousClock.Instant
  ) throws -> ([CleanupV3Logits], CleanupV3Config) {
    let state = try loadedOnQueue()
    let logits = try Self.scoreWords(
      words,
      tokenizer: state.tokenizer,
      config: state.config,
      asr: asr,
      casual: casual,
      deadline: expiry,
      now: { [time] in time.now }
    ) { inputIDs in
      try state.backend.heads(inputIDs: inputIDs)
    }
    return (logits, state.config)
  }

  private func loadedOnQueue() throws -> Loaded {
    try loadOnQueue()
    guard let loaded else {
      throw CleanupV3Failure.bundleInvalid("the cleanup v3 model did not load")
    }
    return loaded
  }

  private func loadOnQueue() throws {
    guard loaded == nil else { return }
    let bundle: CleanupV3Bundle
    switch source {
    case .bundle(let injected):
      bundle = injected
    case .folder(let directory):
      bundle = try CleanupV3Bundle.load(directory: directory)
    }
    if bundle.needsWarmUp {
      let warmWords = CleanupV3Atoms(Self.warmUpLine).modelWords()
      _ = try Self.scoreWords(
        warmWords,
        tokenizer: bundle.tokenizer,
        config: bundle.config,
        asr: .qwen3,
        casual: false
      ) { inputIDs in
        try bundle.backend.heads(inputIDs: inputIDs)
      }
    }
    setLoaded(Loaded(tokenizer: bundle.tokenizer, config: bundle.config, backend: bundle.backend))
  }

  // MARK: Idle Unloading

  private func touch() {
    lastUsed = time.now
    scheduleIdleSweep()
  }

  private func scheduleIdleSweep() {
    guard let idleInterval, loaded != nil else {
      idleSweep?.cancel()
      idleSweep = nil
      return
    }
    idleSweep?.cancel()
    idleSweep = Task.detached(priority: .utility) { [weak self, time] in
      await time.sleep(for: idleInterval)
      guard !Task.isCancelled else { return }
      self?.releaseIfIdle(idleInterval)
    }
  }

  private func releaseIfIdle(_ idleInterval: Duration) {
    queue.sync {
      // A request that finished after this sweep was scheduled already queued another one.
      guard loaded != nil, time.now - lastUsed >= idleInterval else { return }
      setLoaded(nil)
      idleSweep = nil
    }
  }

  // MARK: Scoring

  /// Overlapping whole-word BPE window scoring with central-emission stitching
  /// (`v3/runtime.rs::score`): the score furthest from either window edge wins, ties keep the
  /// earlier window.
  static func scoreWords(
    _ words: [String],
    tokenizer: BpeTokenizer,
    config: CleanupV3Config,
    asr: CleanupV3AsrFamily,
    casual: Bool,
    deadline: ContinuousClock.Instant? = nil,
    now: @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now },
    runWindow: ([Int32]) throws -> [[Float]]
  ) throws -> [CleanupV3Logits] {
    guard !words.isEmpty else { return [] }
    let prefix: [Int32]
    if config.prefixTokens {
      prefix = [
        try tokenizer.prefixID("<asr:\(asr.name)>"),
        try tokenizer.prefixID(casual ? "<style:casual>" : "<style:prose>"),
      ]
    } else {
      prefix = []
    }
    let maxTokens = min(512, config.maxSeqLen)
    var logits = [CleanupV3Logits](repeating: CleanupV3Logits(), count: words.count)
    var margins = [Int](repeating: 0, count: words.count)

    for window in tokenizer.overlapping(words: words, maxTokens: maxTokens, prefix: prefix, overlap: 16) {
      if let deadline, now() >= deadline {
        throw EngineError.deadlineExpired
      }
      let heads = try runWindow(window.inputIDs)
      if let deadline, now() >= deadline {
        throw EngineError.deadlineExpired
      }
      let tokenLogits = try CleanupV3Logits.fromHeads(heads, count: window.inputIDs.count)
      let windowCount = window.firstTokenPositions.count
      for (local, at) in window.firstTokenPositions.enumerated() {
        let wordIndex = window.wordRange.lowerBound + local
        let margin = min(local, windowCount - 1 - local) + 1
        if margin > margins[wordIndex] {
          logits[wordIndex] = tokenLogits[at]
          margins[wordIndex] = margin
        }
      }
    }

    if margins.contains(0) {
      throw EngineError.missingAtomScores
    }
    return logits
  }

  static func failure(for error: Error) -> CleanupV3Failure {
    switch error {
    case let failure as CleanupV3Failure:
      failure
    case EngineError.deadlineExpired:
      .deadlineExpired
    case let error as CleanupV3Config.ConfigError:
      .bundleInvalid(error.localizedDescription)
    case let error as BpeTokenizer.TokenizerError:
      .bundleInvalid(error.localizedDescription)
    case let error as CleanupV3ModelStore.StoreError:
      .bundleInvalid(error.localizedDescription)
    case let error as CleanupV3Archive.ArchiveError:
      .bundleInvalid(error.localizedDescription)
    case let error as CocoaError:
      .bundleInvalid(error.localizedDescription)
    default:
      .model(error.localizedDescription)
    }
  }
}

/// One request's answer, claimed exactly once by whichever of work, timeout or cancellation
/// finishes first. The losing side keeps running and its result is dropped.
final class CleanupV3RequestGate<Value: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private let cancelledValue: Value
  private var settled = false
  private var settledValue: Value?
  private var waiting: CheckedContinuation<Value, Never>?
  private var tasks: [Task<Void, Never>] = []

  init(settled cancelledValue: Value) {
    self.cancelledValue = cancelledValue
  }

  /// Registers the awaiting continuation; returns the value to resume with when already settled.
  func attach(_ continuation: CheckedContinuation<Value, Never>) -> Value? {
    lock.withLock {
      guard !settled else { return settledValue }
      waiting = continuation
      return nil
    }
  }

  var isSettled: Bool { lock.withLock { settled } }

  func settle(_ value: Value) {
    let (waiter, running): (CheckedContinuation<Value, Never>?, [Task<Void, Never>]) = lock.withLock {
      guard !settled else { return (nil, []) }
      settled = true
      settledValue = value
      let waiter = waiting
      waiting = nil
      let running = tasks
      tasks = []
      return (waiter, running)
    }
    guard let waiter else { return }
    waiter.resume(returning: value)
    for task in running {
      task.cancel()
    }
  }

  func track(_ task: Task<Void, Never>) {
    let cancelled = lock.withLock { () -> Bool in
      if settled { return true }
      tasks.append(task)
      return false
    }
    if cancelled {
      task.cancel()
    }
  }

  /// Cancellation before the request is settled: resume with the fail-open value.
  func cancel() {
    settle(cancelledValue)
  }
}
