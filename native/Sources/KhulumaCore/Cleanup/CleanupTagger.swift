import Foundation

/// Which recognizer produced a take, in the local tagger's own vocabulary: the
/// `<asr:parakeet>` and `<asr:qwen3>` prefix tokens. Only two families are used
/// (contract, "Export two inputs and five named outputs"): Parakeet is its own
/// unpunctuated policy, and Cohere and ElevenLabs Scribe share the punctuated
/// `qwen3` policy.
public enum CleanupTaggerASR: String, CaseIterable, Equatable, Sendable {
  case parakeet
  case qwen3

  /// The transcription provider from settings.json (`parakeet`, `cohere` or
  /// `elevenlabs`). Anything unrecognised takes the conservative punctuated
  /// policy, which only edits punctuation the transcript already has.
  public init(provider: String) {
    switch provider.lowercased() {
    case "parakeet": self = .parakeet
    default: self = .qwen3
    }
  }

  /// The model label a history record carries (`parakeet-tdt-0.6b-v3`,
  /// `cohere-transcribe-2.0-nano`, `scribe_v2`), for the offline evaluation.
  public init(modelLabel: String?) {
    let label = (modelLabel ?? "").lowercased()
    self = label.contains("parakeet") ? .parakeet : .qwen3
  }

  /// The runtime's family, whose `name` is the prefix token's suffix.
  var v3Family: CleanupV3AsrFamily {
    switch self {
    case .parakeet: .parakeet
    case .qwen3: .qwen3
    }
  }
}

/// One transcript handed to the local tagger.
public struct CleanupTaggerRequest: Equatable, Sendable {
  /// The text after the pipeline's first pass (`cleanRaw`), never History's
  /// raw transcript: the tagger may only change what gets pasted.
  public let text: String
  public let asr: CleanupTaggerASR
  /// Brand and word spellings from vocabulary.json, plus the phrases another
  /// cleanup step owns, which the tagger must not delete.
  public let protectedTerms: [String]

  public init(text: String, asr: CleanupTaggerASR, protectedTerms: [String] = []) {
    self.text = text
    self.asr = asr
    self.protectedTerms = protectedTerms
  }
}

/// What the tagger did with one take, as the `take:` log line reports it.
public enum CleanupTaggerOutcome: String, Equatable, Sendable {
  /// The model ran to completion (the text may still be unchanged).
  case ok
  /// The per-take deadline passed; the take kept its untagged text.
  case timeout
  /// No usable model: not installed, or the bundle is invalid.
  case unavailable
  /// The model threw; the take kept its untagged text.
  case failed
  /// Smart cleanup is off: the tagger never ran.
  case off
}

/// The tagger's answer for one take. `text` is always safe to paste: on any
/// failure it is the request's text, byte for byte.
public struct CleanupTaggerReply: Equatable, Sendable {
  public let text: String
  public let outcome: CleanupTaggerOutcome
  public let latencyMs: Double

  public init(text: String, outcome: CleanupTaggerOutcome, latencyMs: Double) {
    self.text = text
    self.outcome = outcome
    self.latencyMs = latencyMs
  }

  /// Fail open: the untagged text, with the reason.
  public static func untagged(_ text: String, _ outcome: CleanupTaggerOutcome, latencyMs: Double = 0) -> Self {
    CleanupTaggerReply(text: text, outcome: outcome, latencyMs: latencyMs)
  }
}

/// The tagger's part of one cleaned take, for the `take:` log line.
public struct CleanupTaggerReport: Equatable, Sendable {
  public let outcome: CleanupTaggerOutcome
  public let latencyMs: Double

  public init(outcome: CleanupTaggerOutcome, latencyMs: Double) {
    self.outcome = outcome
    self.latencyMs = latencyMs
  }

  /// Smart cleanup off (or no tagger wired up): nothing ran.
  public static let off = CleanupTaggerReport(outcome: .off, latencyMs: 0)
}

/// The tagger as the pipeline sees it: which recognizer this take came from,
/// and how to run the model. KhulumaCore stays free of Core ML here; the app
/// (and the evaluation command) inject the real engine.
public struct CleanupTaggerStep: Sendable {
  public let asr: CleanupTaggerASR
  public let run: @Sendable (CleanupTaggerRequest) -> CleanupTaggerReply

  public init(asr: CleanupTaggerASR, run: @escaping @Sendable (CleanupTaggerRequest) -> CleanupTaggerReply) {
    self.asr = asr
    self.run = run
  }
}

/// The hard per-take deadline: a warm model must answer inside the pause after
/// a dictation, and a cold one also pays for its one-time load.
public enum CleanupTaggerBudget {
  public static let warm: Duration = .milliseconds(350)
  public static let cold: Duration = .seconds(1)

  public static func deadline(loaded: Bool) -> Duration {
    loaded ? warm : cold
  }
}

/// One take's outcome plus the tagger's part of it, so a route can log
/// `tagger=` and `tagger_ms=` without re-running anything.
public struct TaggedCleanup: Equatable, Sendable {
  public let outcome: CleanupOutcome
  public let tagger: CleanupTaggerReport

  public init(outcome: CleanupOutcome, tagger: CleanupTaggerReport) {
    self.outcome = outcome
    self.tagger = tagger
  }

  /// The delivered text after spoken breaks and spoken times.
  public func formatted(_ settings: CleanupSettings) -> CleanupOutcome {
    outcome.formatted(settings)
  }
}

/// The local tagger's model lifecycle, as Settings shows it.
public enum CleanupTaggerModelState: Equatable, Sendable {
  /// Smart cleanup is off.
  case off
  /// On, but the ~29 MB bundle is not on disk yet.
  case notInstalled
  /// Downloading; `fraction` is nil until the transfer reports a size.
  case downloading(fraction: Double?)
  /// Downloaded; checking the pinned SHA-256 and unpacking.
  case verifying
  /// Installed and usable (the weights may still be cold).
  case ready
  /// The download failed; `reason` is what Settings shows beside Retry.
  case failed(String)

  public var isReady: Bool { self == .ready }
}
