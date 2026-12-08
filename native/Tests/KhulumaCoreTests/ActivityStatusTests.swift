import Testing
@testable import KhulumaCore

/// The menu-bar status through a take's life, as the controller drives it.
struct ActivityStatusTests {
  @Test func aTakeGoesRecordingProcessingReady() {
    var status = ActivityStatus()
    #expect(status.phase == .ready && status.title == "Ready" && status.symbol == "mic")
    status.recordingStarted()
    #expect(status.phase == .recording && status.title == "Recording…" && status.symbol == "mic.fill")
    status.processingStarted()
    #expect(status.phase == .processing && status.processing == 1 && status.title == "Processing…")
    status.processingFinished(error: nil, recording: false)
    #expect(status.phase == .ready && status.processing == 0)
  }

  @Test func aRecordingStartedWhileProcessingStaysShownUntilItEnds() {
    var status = ActivityStatus()
    status.recordingStarted()
    status.processingStarted()
    status.recordingStarted()
    // The first take finishes while the second is still recording.
    status.processingFinished(error: nil, recording: true)
    #expect(status.phase == .recording && status.processing == 0)
  }

  @Test func overlappingTakesAreCounted() {
    var status = ActivityStatus()
    status.processingStarted()
    status.processingStarted()
    #expect(status.title == "Processing (2)…")
    status.processingFinished(error: nil, recording: false)
    #expect(status.phase == .processing && status.title == "Processing…")
    status.processingFinished(error: nil, recording: false)
    #expect(status.phase == .ready)
  }

  @Test func cancelReturnsToWhateverElseIsGoingOn() {
    var idle = ActivityStatus()
    idle.recordingStarted()
    idle.recordingCancelled()
    #expect(idle.phase == .ready)

    var busy = ActivityStatus()
    busy.processingStarted()
    busy.recordingStarted()
    busy.recordingCancelled()
    #expect(busy.phase == .processing && busy.processing == 1)
  }

  @Test func anErrorStaysUntilReplacedOrCleared() {
    var status = ActivityStatus()
    status.processingStarted()
    status.processingFinished(error: "transcription timed out after 30s", recording: false)
    #expect(status.phase == .error("transcription timed out after 30s"))
    #expect(status.title == "Error: transcription timed out after 30s" && status.symbol == "exclamationmark.triangle")
    #expect(status.processing == 0)
    status.recordingStarted()
    #expect(status.phase == .recording)
    status.failed("no audio captured (microphone permission?)")
    let cleared = status.clearError()
    #expect(cleared && status.phase == .ready)
    let clearedAgain = status.clearError()
    #expect(!clearedAgain)
  }

  @Test func aFailedTakeShowsItsErrorWhileOthersContinue() {
    var status = ActivityStatus()
    status.processingStarted()
    status.processingStarted()
    status.recordingStarted()
    status.processingFinished(error: "paste failed", recording: true)
    #expect(status.phase == .error("paste failed") && status.processing == 1)
    status.processingFinished(error: nil, recording: true)
    #expect(status.phase == .recording && status.processing == 0)
  }

  @Test func clearingAnErrorKeepsTakesInProgressVisible() {
    var status = ActivityStatus()
    status.processingStarted()
    status.failed("cannot read settings: timed out")
    status.clearError()
    #expect(status.phase == .processing)
  }

  @Test func aNotReadyErrorClearsOnceTheModelIsReady() {
    var status = ActivityStatus()
    status.processingStarted()
    status.processingFinished(error: "Speech model still downloading (recording saved)", recording: false)
    #expect(status.phase == .error("Speech model still downloading (recording saved)"))
    let cleared = status.clearError(matching: RecoverableStatusError.isNotReady)
    #expect(cleared && status.phase == .ready)
    // A second ready notification has nothing left to clear.
    let again = status.clearError(matching: RecoverableStatusError.isNotReady)
    #expect(!again)
  }

  @Test func clearingANotReadyErrorKeepsTakesInProgressVisible() {
    var status = ActivityStatus()
    status.processingStarted()
    status.failed("daemon not running yet (recording saved)")
    let cleared = status.clearError(matching: RecoverableStatusError.isNotReady)
    #expect(cleared)
    #expect(status.phase == .processing && status.processing == 1)
  }

  @Test func aPermissionErrorSurvivesAReadyModel() {
    var status = ActivityStatus()
    status.failed("no audio captured (microphone permission?)")
    #expect(!RecoverableStatusError.isNotReady("no audio captured (microphone permission?)"))
    #expect(!RecoverableStatusError.isResolvedByRecovery("no audio captured (microphone permission?)"))
    let cleared = status.clearError(matching: RecoverableStatusError.isNotReady)
    #expect(!cleared)
    #expect(status.phase == .error("no audio captured (microphone permission?)"))
  }

  @Test func everyNotReadyMessageIsRecognisedAndNothingElseIs() {
    for message in ["speech model still downloading",
                    "Speech model still downloading (recording saved)",
                    "speech model still loading",
                    "daemon not running yet",
                    "daemon not answering",
                    "transcription failed (daemon unreachable)",
                    "transcription failed (daemon protocol error)",
                    "transcription failed (daemon error 7)",
                    "transcription failed (daemon timed out)",
                    "Khuluma was still starting; recording saved"] {
      #expect(RecoverableStatusError.isNotReady(message), "\(message)")
      #expect(RecoverableStatusError.isResolvedByRecovery(message), "\(message)")
    }
    for message in ["no audio captured (microphone permission?)",
                    "microphone access is off",
                    "paste failed",
                    "transcription timed out after 30s",
                    "cannot read settings: timed out",
                    "unsupported transcription provider",
                    "transcription settings missing"] {
      #expect(!RecoverableStatusError.isNotReady(message), "\(message)")
    }
  }

  @Test func aSavedTakeResolvesAnErrorThatAReadyDaemonWouldNot() {
    // Saved to recovered/ for a reason a ready daemon alone doesn't fix: the
    // error goes when recovery has transcribed it into history.
    let message = "Unsupported transcription provider (recording saved)"
    #expect(!RecoverableStatusError.isNotReady(message))
    #expect(RecoverableStatusError.isResolvedByRecovery(message))
    // Held in memory instead of saved: nothing recovers it, so it stays.
    #expect(!RecoverableStatusError.isResolvedByRecovery("Settings unavailable (recording kept until Quit)"))
    var status = ActivityStatus()
    status.failed(message)
    let cleared = status.clearError(matching: RecoverableStatusError.isResolvedByRecovery)
    #expect(cleared)
    #expect(status.phase == .ready)
  }

  @Test func finishingNeverCountsBelowZero() {
    var status = ActivityStatus()
    status.processingFinished(error: nil, recording: false)
    #expect(status.processing == 0 && status.phase == .ready)
  }
}
