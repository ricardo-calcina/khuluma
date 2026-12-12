import Foundation

/// "Transcribe while recording": feeds PauseSegmenter as capture arrives and
/// transcribes each finished segment on a serial queue in the background, so
/// at stop only the still-open tail is left. Bounds the audio held for live
/// recognition. State is guarded by `lock`. The transcribe closure
/// runs on `queue`, one segment at a time.
public final class LiveSession: @unchecked Sendable {
  public struct SegmentResult: Sendable {
    public var text: String
    public var wordSpansMs: [[Int]]?
    /// Wall ms the pass took.
    public var asrMs: Int
    public init(text: String, wordSpansMs: [[Int]]?, asrMs: Int) {
      self.text = text
      self.wordSpansMs = wordSpansMs
      self.asrMs = asrMs
    }
  }

  /// The finished segments at `finish`: the take's audio up to the last cut.
  public struct Prefix: Sendable, Equatable {
    /// The last cut; the caller transcribes `samples[coveredSamples...]`.
    public let coveredSamples: Int
    public let parts: [LiveTranscript.Part]
    public let segments: Int
    public let forced: Int
    /// Sum of the segments' asrMs.
    public let asrMs: Int
  }

  public enum Fallback: String, Error, Sendable {
    case none_cut = "no_cut"
    case failed, backlog
    case timed_out = "timeout"
    case cancelled
  }

  private struct Segment: Sendable {
    let start: Int
    let samples: [Float]
    let forced: Bool
  }

  private let queue: DispatchQueue
  private let lock = NSLock()
  private let transcribe: @Sendable (_ samples: [Float]) throws -> SegmentResult
  private var segmenter: PauseSegmenter
  // Count running and queued copies. The recorder and recovery spool are
  // independent, so abandoning live recognition never truncates the take.
  private var pendingSamples = 0
  private static let pendingLimit = 60 * AudioPrep.sampleRate
  /// Samples since the last cut.
  private var open: [Float] = []
  private var fed = 0
  /// No more feed or work once finishing/cancelled.
  private var done = false
  private var failure: Fallback?
  private var cancelled = false
  private var parts: [LiveTranscript.Part] = []
  private var segments = 0
  private var forced = 0
  private var asrMs = 0

  public convenience init(config: PauseSegmenter.Config,
                          transcribe: @escaping @Sendable (_ samples: [Float]) throws -> SegmentResult) {
    self.init(config: config, queue: DispatchQueue(label: "khuluma.live"), transcribe: transcribe)
  }

  init(config: PauseSegmenter.Config, queue: DispatchQueue,
       transcribe: @escaping @Sendable (_ samples: [Float]) throws -> SegmentResult) {
    self.queue = queue
    self.segmenter = PauseSegmenter(config: config)
    self.transcribe = transcribe
  }

  /// Samples fed so far.
  public var samplesFed: Int {
    lock.withLock { fed }
  }

  /// New 16 kHz samples, in capture order, from one thread at a time. Each
  /// cut queues a segment transcription and drops its samples.
  public func feed(_ samples: [Float]) {
    lock.lock()
    defer { lock.unlock() }
    guard !done, failure == nil else { return }
    open.append(contentsOf: samples)
    fed += samples.count
    for cut in segmenter.feed(samples) {
      let start = fed - open.count
      let count = cut.sample - start
      guard count > 0, count <= open.count else { continue }
      guard count <= Self.pendingLimit - pendingSamples else {
        failure = .backlog
        open = []
        return
      }
      pendingSamples += count
      enqueue(Segment(start: start, samples: Array(open[..<count]), forced: cut.forced))
      open.removeFirst(count)
    }
  }

  private func enqueue(_ segment: Segment) {
    let transcribe = self.transcribe
    queue.async { [self] in
      lock.lock()
      // `done` (finish was called) must not skip segments already queued:
      // finish() waits on exactly these running to completion.
      if failure != nil || cancelled {
        lock.unlock()
        return
      }
      segments += 1
      if segment.forced { forced += 1 }
      lock.unlock()
      do {
        let result = try transcribe(segment.samples)
        lock.lock()
        pendingSamples -= segment.samples.count
        if !cancelled && failure == nil {
          parts.append(.init(text: result.text, wordSpansMs: result.wordSpansMs,
                             startMs: segment.start * 1000 / AudioPrep.sampleRate))
          asrMs += result.asrMs
        }
        lock.unlock()
      } catch {
        lock.lock()
        if failure == nil { failure = .failed }
        lock.unlock()
      }
    }
  }

  /// How long `finish` waits for the queued segments at stop. Cohere's
  /// segments are longer and slower (a cold warmup lands in the first one),
  /// so timing out there would throw the prefix away for nothing.
  public static func finishTimeout(provider: String) -> TimeInterval {
    provider == "cohere" ? 60 : 15
  }

  /// Waits up to `timeout` for the queued segments. `.success` only when at
  /// least one cut exists and every segment transcribed; otherwise the
  /// reason. Afterwards the session accepts nothing more.
  public func finish(timeout: TimeInterval) -> Result<Prefix, Fallback> {
    lock.lock()
    done = true
    if cancelled {
      lock.unlock()
      return .failure(.cancelled)
    }
    if let failure {
      lock.unlock()
      return .failure(failure)
    }
    lock.unlock()
    let reached = DispatchSemaphore(value: 0)
    queue.async { reached.signal() }
    guard reached.wait(timeout: .now() + timeout) == .success else {
      cancel()
      return .failure(.timed_out)
    }
    lock.lock()
    defer { lock.unlock() }
    if cancelled { return .failure(.cancelled) }
    if let failure { return .failure(failure) }
    guard segments > 0 else { return .failure(.none_cut) }
    return .success(Prefix(coveredSamples: fed - open.count, parts: parts,
                           segments: segments, forced: forced, asrMs: asrMs))
  }

  /// Drops queued work; a segment already running may finish but is ignored.
  public func cancel() {
    lock.lock()
    cancelled = true
    done = true
    lock.unlock()
  }
}
