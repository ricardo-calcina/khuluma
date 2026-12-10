// Ported from anomalyco/hex (MIT License): the caller-side policy around
// CleanupV3Engine (per-request deadline, fail-open, idle unloading).
// Copyright (c) 2026 Christopher Langton. See CleanupV3Engine.swift for the
// full permission notice.

import Foundation

/// The app's synchronous handle on the local tagger: a take's cleanup runs on
/// the work queue, so `tag` blocks that thread (never the main thread) for at
/// most the per-take deadline. Every failure returns the untagged text and one
/// log line with the reason, so a missing or slow model can't cost a take.
public final class CleanupV3Tagger: @unchecked Sendable {
  public typealias Log = @Sendable (String) -> Void

  private let engine: CleanupV3Engine
  private let log: Log

  /// - Parameters:
  ///   - modelDirectory: the installed bundle's folder, for example
  ///     `~/Library/Application Support/Khuluma/models/cleanup-v3`.
  ///   - idleInterval: release the weights after this long unused (8 GB Macs
  ///     need the memory back); nil keeps them resident.
  ///   - log: where one line per take is reported (the app's log).
  public init(
    modelDirectory: URL,
    idleInterval: Duration? = CleanupV3Engine.defaultIdleInterval,
    log: @escaping Log = { _ in }
  ) {
    self.engine = CleanupV3Engine(modelDirectory: modelDirectory, idleInterval: idleInterval, verbatim: true)
    self.log = log
  }

  init(engine: CleanupV3Engine, log: @escaping Log = { _ in }) {
    self.engine = engine
    self.log = log
  }

  /// A complete, pinned bundle is on disk (or a test bundle was injected).
  public var isInstalled: Bool { engine.isInstalled }

  /// The weights are resident: the next take gets the warm deadline.
  public var isLoaded: Bool { engine.isLoaded }

  /// Starts loading the model off the caller's thread; the next take is warm.
  public func prepare() { engine.prepare() }

  /// Loads and warms the weights, blocking. Returns how long it took, or nil
  /// when the model could not be loaded (the reason is logged).
  @discardableResult
  public func load() -> Double? {
    guard engine.isInstalled else {
      log("cleanup: tagger unavailable (the model is not installed)")
      return nil
    }
    let started = ContinuousClock.now
    let failure = Self.block { [engine] in await engine.load() }
    let latencyMs = Self.milliseconds(from: started, to: ContinuousClock.now)
    if let failure {
      log("cleanup: tagger unavailable (\(failure.errorDescription ?? "failed"))")
      return nil
    }
    return latencyMs
  }

  /// Releases the weights now (the setting was turned off).
  public func unload() { engine.unload() }

  /// Tags one take. Blocks the calling thread for no longer than the per-take
  /// deadline: 350 ms warm, 1 s cold (load included).
  public func tag(_ request: CleanupTaggerRequest) -> CleanupTaggerReply {
    guard engine.isInstalled else {
      log("cleanup: tagger unavailable (the model is not installed); kept the text as transcribed")
      return .untagged(request.text, .unavailable)
    }
    let wasLoaded = engine.isLoaded
    let deadline = CleanupTaggerBudget.deadline(loaded: wasLoaded)
    let started = ContinuousClock.now
    let result = Self.block { [engine] in
      await engine.clean(
        request.text,
        asr: request.asr.v3Family,
        protectedTerms: request.protectedTerms,
        style: .prose,
        deadline: deadline
      )
    }
    let latencyMs = Self.milliseconds(from: started, to: ContinuousClock.now)

    guard let failure = result.failure else {
      return CleanupTaggerReply(text: result.text, outcome: .ok, latencyMs: latencyMs)
    }
    let outcome = Self.outcome(for: failure)
    // A cold deadline is nearly always the load: let it finish so the next
    // take runs warm instead of paying for it again.
    if !wasLoaded { engine.prepare() }
    log("cleanup: tagger \(outcome.rawValue) after \(Int(latencyMs.rounded())) ms "
        + "(\(failure.errorDescription ?? "failed"))"
        + (wasLoaded ? "; kept the text as transcribed" : "; loading the model in the background"))
    return .untagged(request.text, outcome, latencyMs: latencyMs)
  }

  /// Whole-millisecond latency from one instant to another.
  static func milliseconds(from start: ContinuousClock.Instant, to end: ContinuousClock.Instant) -> Double {
    let elapsed = start.duration(to: end)
    return Double(elapsed.components.seconds) * 1000
      + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000
  }

  static func outcome(for failure: CleanupV3Failure) -> CleanupTaggerOutcome {
    switch failure {
    case .deadlineExpired: .timeout
    case .notInstalled, .bundleInvalid: .unavailable
    case .cancelled, .model: .failed
    }
  }

  /// Bridges the engine's async call into the caller's thread.
  private static func block<T: Sendable>(_ body: @escaping @Sendable () async -> T) -> T {
    let box = ResultBox<T>()
    let done = DispatchSemaphore(value: 0)
    Task.detached(priority: .userInitiated) {
      let result = await body()
      box.set(result)
      done.signal()
    }
    done.wait()
    return box.get()
  }
}

private final class ResultBox<T: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  /// One element once set; an array keeps an optional `T` unambiguous.
  private var result: [T] = []

  func set(_ value: T) {
    lock.withLock { result = [value] }
  }

  func get() -> T {
    lock.withLock { result[0] }
  }
}
