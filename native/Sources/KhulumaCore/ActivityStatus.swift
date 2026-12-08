import Foundation

/// What the menu-bar icon and status line show: a recording, takes being
/// processed, or the last error. The controller drives it; kept here so its
/// transitions are testable without AppKit.
public struct ActivityStatus: Equatable, Sendable {
  public enum Phase: Equatable, Sendable {
    case ready, recording, processing, error(String)
  }

  public private(set) var phase: Phase = .ready
  /// Takes (and retries) handed to processing that haven't finished yet.
  public private(set) var processing = 0

  public init() {}

  public mutating func recordingStarted() {
    phase = .recording
  }

  /// A take (or a retry) went to processing.
  public mutating func processingStarted() {
    processing += 1
    phase = .processing
  }

  /// The recording was discarded: back to whatever else is going on.
  public mutating func recordingCancelled() {
    phase = processing > 0 ? .processing : .ready
  }

  /// A take handed to processing is done. An error stays on screen until
  /// something else replaces it; otherwise a recording started since wins.
  public mutating func processingFinished(error: String?, recording: Bool) {
    processing = max(0, processing - 1)
    if let error {
      phase = .error(error)
    } else if recording {
      phase = .recording
    } else {
      phase = processing > 0 ? .processing : .ready
    }
  }

  public mutating func failed(_ message: String) {
    phase = .error(message)
  }

  /// Settings that apply cleanly clear a shown error. Returns whether there
  /// was one.
  @discardableResult
  public mutating func clearError() -> Bool {
    guard case .error = phase else { return false }
    phase = processing > 0 ? .processing : .ready
    return true
  }

  /// Clears a shown error only when `shouldClear` says it resolves on its
  /// own (a ready daemon, a recovered take), so an unrelated one stays.
  /// Returns whether the error was cleared.
  @discardableResult
  public mutating func clearError(matching shouldClear: (String) -> Bool) -> Bool {
    guard case .error(let message) = phase, shouldClear(message) else { return false }
    phase = processing > 0 ? .processing : .ready
    return true
  }

  /// SF Symbol for the menu-bar icon.
  public var symbol: String {
    switch phase {
    case .ready: return "mic"
    case .recording: return "mic.fill"
    case .processing: return "waveform"
    case .error: return "exclamationmark.triangle"
    }
  }

  /// The menu's first line.
  public var title: String {
    switch phase {
    case .ready: return "Ready"
    case .recording: return "Recording…"
    case .processing: return processing > 1 ? "Processing (\(processing))…" : "Processing…"
    case .error(let message): return "Error: \(message)"
    }
  }
}

/// Errors that resolve themselves. A take kept because the model or daemon
/// wasn't ready is transcribed once they are, so its menu error must go too.
/// Conditions the user fixes (microphone access, unreadable settings) never
/// match: a ready daemon must not wipe them.
public enum RecoverableStatusError {
  /// What the app shows while the daemon or its model isn't ready yet: the
  /// supervisor's ready notification (and the finished model download)
  /// resolves each of these.
  static let notReadyMarkers = [
    TranscriptionSettings.modelMissing,
    "speech model still loading",
    "daemon not running yet",
    "daemon not answering",
    // Every `KeptTake.afterNativeFailure` reason: the take is retried when
    // the supervisor next reports ready.
    "transcription failed (daemon",
    // A take finished before settings were loaded (it is transcribed then).
    "was still starting",
  ]

  /// A kept take that really was written to recovered/ says so in its error.
  public static let savedMarker = "(recording saved)"

  /// The daemon or its model wasn't ready: a ready notification clears it.
  public static func isNotReady(_ message: String) -> Bool {
    let lowered = message.lowercased()
    return notReadyMarkers.contains { lowered.contains($0.lowercased()) }
  }

  /// The error was about a take that has since been transcribed into history.
  public static func isResolvedByRecovery(_ message: String) -> Bool {
    isNotReady(message) || message.lowercased().contains(savedMarker)
  }
}
