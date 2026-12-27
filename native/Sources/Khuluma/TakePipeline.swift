import AppKit
import Foundation
import KhulumaCore

/// Transcribes, cleans up, delivers and persists one take: through the app's
/// daemon socket + Swift cleanup (or ElevenLabs Scribe). Runs on the
/// controller's work queue; every call is synchronous and touches no UI.
final class TakePipeline {
  enum NativeRoute {
    case handled(TakeResult)
    /// Nothing visible happened and nothing was counted: the daemon or its
    /// model wasn't ready, or transcription failed. The caller keeps the
    /// take in recovered/ until the supervisor reports ready.
    case kept(KeptTake)
  }

  /// The ElevenLabs Scribe transport (the real network unless a test injects one).
  var scribe = ScribeClient()
  /// The current settings (settings.json).
  let loadConfig: () -> AppConfig
  let persister: TakePersister
  /// Takes whose transcription timed out, for Retry/Discard.
  let timedOut = TimedOutTakes.standard
  /// Smart cleanup's local tagger for a take from a provider, or nil when it
  /// is off. Read once per take, on the work queue.
  var tagger: (String) -> CleanupTaggerStep? = { _ in nil }
  /// The daemon didn't answer: the supervisor should look at it.
  let onUnreachable: () -> Void

  init(persister: TakePersister, loadConfig: @escaping () -> AppConfig, onUnreachable: @escaping () -> Void) {
    self.loadConfig = loadConfig
    self.persister = persister
    self.onUnreachable = onUnreachable
  }

  /// How long a take waits, after WAV prep, for the ping that tags it
  /// warm/cold/contended before sending its own request.
  private static let probeWait: TimeInterval = 0.05

  /// Parakeet runs far faster than real time; allow a cold model load.
  static func timeout(_ transcription: TranscriptionSettings, sampleCount: Int) -> TimeInterval {
    min(transcription.maxTimeout, 30 + 2 * Double(sampleCount) / Double(AudioPrep.sampleRate))
  }

  /// The native path: transcribe through the daemon socket, clean up in
  /// Swift, deliver, then persist in the background.
  func processNatively(samples: [Float], take: Take, takeId: String, recordMs: Int, appName: String?,
                       config: AppConfig, stopAt: Double, live: LiveTake? = nil) -> NativeRoute {
    guard let native = config.native else {
      return .kept(KeptTake(reason: "transcription settings missing", category: "settings_missing"))
    }
    let (transcription, _, modelPath) = native
    let startedAt = monotonicMs()

    let client = DaemonClient(socketPath: transcription.socketPath)
    let modelVersion = transcription.modelVersion ?? "v3"
    let probe = TakeProbe { client.status(timeout: DaemonSupervisor.probeTimeout) }
    let probeState = { probe.state(waiting: Self.probeWait, modelPath: modelPath, modelVersion: modelVersion) }
    // The take's one log line: transcript-free, for tools/khuluma-report.sh.
    func logTake(_ outcome: String, endedAt: Double, transcribed: NativeTranscriber.Result? = nil,
                 _ extra: (inout TakeLog) -> Void = { _ in }) {
      var line = TakeLog()
      line.add("path", "native")
      line.add("model", transcription.modelLabel)
      line.add("outcome", outcome)
      line.add("state", probeState().rawValue)
      line.add("record", recordMs)
      line.add("total", ms: endedAt - stopAt)
      line.add("queue", ms: startedAt - stopAt)
      if let timings = transcribed?.timings {
        line.add("prep", ms: timings.prepMs)
        line.add("probe", ms: probe.waitedMs)
        if let full = timings.pass("inline") {
          // The probe wait happens inside the first pass's timing.
          line.add("full", ms: full.elapsedMs - probe.waitedMs)
          line.add("full_daemon", full.daemonMs)
        }
        line.add("tail_window", transcribed?.tailRescueMs)
        if let tail = timings.pass("inline-tail") {
          line.add("tail", ms: tail.elapsedMs)
          line.add("tail_daemon", tail.daemonMs)
        }
        if transcribed?.tailRescueFailed == true { line.add("tail_failed", 1) }
      }
      if let livePrefix {
        line.add("live", "on")
        line.add("live_segments", livePrefix.segments)
        line.add("live_forced", livePrefix.forced)
        line.add("live_covered", livePrefix.coveredSamples * 1000 / AudioPrep.sampleRate)
        line.add("live_asr", livePrefix.asrMs)
        line.add("live_context", finalContextMs)
        line.add("live_window", finalWindow?.rawValue)
        line.add("live_tail", (samples.count - livePrefix.coveredSamples) * 1000 / AudioPrep.sampleRate)
        if finalFallback { line.add("live_final", "tail_only") }
      } else if live != nil {
        line.add("live", "fallback")
        if let liveReason { line.add("live_reason", liveReason) }
      }
      extra(&line)
      Log.write(line.line)
    }
    let timeout = Self.timeout(transcription, sampleCount: samples.count)
    var record = TakeRecord(takeId: takeId, status: "ok", delivered: false)
    record.app = appName
    record.model = transcription.modelLabel
    record.recordMs = recordMs
    record.startupMs = take.startupMs
    record.startedAtMs = take.startedEpochMs
    record.captureWavMs = AudioPrep.ffprobeDurationMs(sampleCount: samples.count)
    record.captureWavBytes = 44 + 2 * samples.count

    // "Transcribe while recording": the segments finished during capture
    // are already transcribed; only the still-open tail needs a pass, then
    // the texts are joined. Trusted only when the settings it was built
    // with still match.
    var livePrefix: LiveSession.Prefix?
    var liveReason: String?
    var finalWindow: LiveTranscript.FinalPass.Window?
    var finalContextMs: Int?
    var finalFallback = false
    if let live {
      if live.transcription != transcription || live.modelPath != modelPath {
        liveReason = "settings_changed"
        live.session.cancel()
      } else {
        switch live.session.finish(timeout: LiveSession.finishTimeout(provider: transcription.provider)) {
        case .success(let prefix):
          if prefix.coveredSamples <= samples.count {
            livePrefix = prefix
          } else {
            liveReason = LiveSession.Fallback.none_cut.rawValue
          }
        case .failure(let reason):
          liveReason = reason.rawValue
        }
      }
    }

    let transcribed: NativeTranscriber.Result
    do {
      if let livePrefix {
        // The open tail, transcribed with already-covered audio before it
        // (LiveTranscript.FinalPass) and merged on the words they share.
        let covered = livePrefix.coveredSamples
        let coveredMs = covered * 1000 / AudioPrep.sampleRate
        let prefix = LiveTranscript.join(livePrefix.parts)
        // The window pass skips tail rescue: its short re-pass over the last
        // seconds is exactly the kind of clip that invents an ending.
        var windowSettings = transcription
        windowSettings.tailRescue = false
        func pass(from: Int, spans: SpansBox, settings: TranscriptionSettings) throws -> NativeTranscriber.Result {
          try NativeTranscriber(settings: settings).transcribeTimed(
            samples: Array(samples[from...]),
            pcmPasses: { pcm, flow in
              // Tag the take before its own request can count as contention.
              if flow == "inline" { _ = probeState() }
              let pass = try client.transcribePass(
                samples: pcm, language: transcription.language, flow: flow,
                modelPath: modelPath, modelVersion: transcription.modelVersion, timeout: timeout)
              if flow == "inline" { spans.value = pass.wordSpansMs }
              return pass
            },
            wavFallback: { wav, flow in
              if flow == "inline" { _ = probeState() }
              let pass = try client.transcribePass(
                wav: wav, language: transcription.language, flow: flow,
                modelPath: modelPath, modelVersion: transcription.modelVersion, timeout: timeout)
              if flow == "inline" { spans.value = pass.wordSpansMs }
              return pass
            }
          )
        }
        if covered < samples.count {
          let windowSpans = SpansBox()
          let final = try LiveTranscript.FinalPass.recognize(
            provider: transcription.provider, covered: covered, total: samples.count,
            prefix: prefix.text, forced: livePrefix.forced > 0
          ) { try pass(from: $0, spans: windowSpans, settings: windowSettings) }
          finalWindow = final.window
          let windowStartMs = final.start * 1000 / AudioPrep.sampleRate
          var result = final.result
          finalContextMs = coveredMs - windowStartMs
          var spans: [[Int]]?
          if let merged = final.merged {
            result.transcript = merged
            // Speech time: the prefix's spans, plus the window's after the cut.
            spans = prefix.wordSpansMs.flatMap { prefixSpans in
              windowSpans.value.map { window in
                prefixSpans + window.filter { $0.count >= 2 }
                  .map { [$0[0] + windowStartMs, $0[1] + windowStartMs] }
                  .filter { $0[0] >= coveredMs }
              }
            }
          } else {
            // No shared words: the tail on its own, as before.
            finalFallback = true
            let tailSpans = SpansBox()
            let prior = result.timings
            result = try pass(from: covered, spans: tailSpans, settings: transcription)
            result.timings.prepMs += prior.prepMs
            result.timings.passes += prior.passes
            let joined = LiveTranscript.join(livePrefix.parts + [
              .init(text: result.transcript, wordSpansMs: tailSpans.value, startMs: coveredMs)])
            result.transcript = joined.text
            spans = joined.wordSpansMs
          }
          result.speechMs = spans.flatMap { SpeechTime.speechMs(spans: $0) }
          transcribed = result
        } else {
          transcribed = NativeTranscriber.Result(
            transcript: prefix.text, captureSamples: samples.count, paddedSamples: samples.count,
            speechMs: prefix.wordSpansMs.flatMap { SpeechTime.speechMs(spans: $0) })
        }
      } else {
        transcribed = try NativeTranscriber(settings: transcription, keepWAV: transcription.keepLogs).transcribeTimed(
          samples: samples,
          pcmPasses: { pcm, flow in
            // Tag the take before its own request can count as contention.
            if flow == "inline" { _ = probeState() }
            return try client.transcribePass(
              samples: pcm, language: transcription.language, flow: flow, modelPath: modelPath,
              modelVersion: transcription.modelVersion, timeout: timeout)
          },
          wavFallback: { wav, flow in
            if flow == "inline" { _ = probeState() }
            return try client.transcribePass(
              wav: wav, language: transcription.language, flow: flow, modelPath: modelPath,
              modelVersion: transcription.modelVersion, timeout: timeout)
          }
        )
      }
    } catch let failure as NativeTranscriber.Failure {
      if let reason = DaemonReadiness.notReadyReason(
        failure.underlying, modelPath: modelPath, modelVersion: transcription.modelVersion ?? "v3",
        statusAfter: { client.status(timeout: 1) }) {
        if let kept = failure.keptWAV { try? FileManager.default.removeItem(at: kept) }
        Log.write("pipeline: daemon not ready (\(reason): \(failure.underlying.localizedDescription)); keeping the take until it is")
        onUnreachable()
        return .kept(KeptTake(reason: reason, category: "daemon_not_ready"))
      }
      if case DaemonClient.ClientError.timedOut(let seconds) = failure.underlying {
        // No automatic retry (it would wait on the same daemon again): keep
        // the audio for an hour for Retry/Discard.
        record.status = "transcribe_failed"
        record.wavPath = failure.keptWAV?.path
        record.transcribeMs = Int(monotonicMs() - startedAt)
        record.totalMs = recordMs + Int(monotonicMs() - stopAt)
        persister.persist(record)
        let status = client.status(timeout: 1)
        Log.write("pipeline: transcription timed out after \(Int(seconds))s; daemon "
                  + (status.map { "still answers pings (generation \($0.generation ?? "?"), \($0.activeRequests ?? -1) in flight)" }
                     ?? "does not answer pings"))
        let saved: Bool
        do {
          try timedOut.save(samples: samples, info: TimedOutTakes.Info(
            takeId: takeId, app: appName, recordMs: recordMs, startupMs: take.startupMs,
            startedAtMs: take.startedEpochMs, generation: status?.generation))
          saved = true
        } catch {
          saved = false
          Log.write("pipeline: could not keep the timed-out take for Retry: \(error.localizedDescription)")
        }
        logTake("timed_out", endedAt: monotonicMs()) { line in
          line.add("asr", ms: monotonicMs() - startedAt)
          line.add("kept", saved ? 1 : 0)
        }
        return .handled(.timedOut("transcription timed out after \(Int(seconds))s" + (saved ? " (Retry in the menu)" : ""),
                                  kept: saved))
      }
      if let kept = failure.keptWAV { try? FileManager.default.removeItem(at: kept) }
      Log.write("pipeline: transcription failed (\(failure.underlying.localizedDescription)); keeping the take")
      return .kept(KeptTake.afterNativeFailure(failure.underlying))
    } catch {
      Log.write("pipeline: transcription failed (\(error.localizedDescription)); keeping the take")
      return .kept(KeptTake.afterNativeFailure(error))
    }
    let transcribedAt = monotonicMs()
    record.transcribeMs = Int(transcribedAt - startedAt)
    record.wavPath = transcribed.keptWAV?.path
    record.speechMs = transcribed.speechMs.map { min($0, recordMs) }
    if transcribed.tailRescueFailed {
      Log.write("pipeline: tail rescue pass failed; kept the full transcript")
    }

    let destination = take.destination(config)
    let cleanup = destination.cleanup
    let taggedCleanup = TextPipeline(settings: cleanup, tagger: tagger(transcription.provider))
      .processDictation(transcript: transcribed.transcript, voiceEditing: take.voiceEditing, record: &record,
                        transcription: transcription, developerMode: take.developerMode)
    let outcome = taggedCleanup.outcome
    let cleanedAt = monotonicMs()
    record.cleanMs = Int(cleanedAt - transcribedAt)

    switch outcome {
    case .noSpeech:
      record.totalMs = recordMs + Int(monotonicMs() - stopAt)
      logTake(record.status, endedAt: monotonicMs(), transcribed: transcribed) { line in
        line.add("asr", ms: transcribedAt - startedAt)
        line.add("clean", ms: cleanedAt - transcribedAt)
        line.add("tagger", taggedCleanup.tagger.outcome.rawValue)
        line.add("tagger_ms", ms: taggedCleanup.tagger.latencyMs)
      }
      let saved = persister.persist(record)
      return .handled(record.status == "voice_cleared" ? .cleared(recorded: saved) : .noSpeech)
    case .text(_, let cleaned):
      let delivered = deliverAndPersist(
        text: cleaned, heard: transcribed.transcript, record: record, take: take, destination: destination, recordMs: recordMs, stopAt: stopAt,
        cleanedAt: cleanedAt,
        beforePersist: { record in
          // Live transcription kept no WAV of its own: the debug archive is the
          // whole take, padded exactly as NativeTranscriber would have written it.
          guard livePrefix != nil, transcription.keepLogs else { return }
          let wav = AppRuntimePaths.temporary.appendingPathComponent("khuluma-\(UUID().uuidString).wav")
          let pcm = AudioPrep.padded(WAVEncoder.pcm16(samples), tailPadMs: transcription.tailPad ?? 0)
          try? WAVEncoder.encode(pcm: pcm).write(to: wav)
          record.wavPath = wav.path
        },
        log: { outcome, endedAt, extra in
          logTake(outcome, endedAt: endedAt, transcribed: transcribed) { line in
            line.add("asr", ms: transcribedAt - startedAt)
            line.add("clean", ms: cleanedAt - transcribedAt)
            line.add("tagger", taggedCleanup.tagger.outcome.rawValue)
            line.add("tagger_ms", ms: taggedCleanup.tagger.latencyMs)
            extra(&line)
          }
        })
      return .handled(delivered)
    }
  }

  /// "Skip silent takes" dropped the take before transcription: the same
  /// ending, record and history handling as a transcript with no speech
  /// (status no_speech, nothing pasted, the audio settled).
  func discardSilent(take: Take, takeId: String, sampleCount: Int, recordMs: Int, appName: String?,
                     stopAt: Double) -> TakeResult {
    var record = TakeRecord(takeId: takeId, status: "no_speech", delivered: false)
    record.app = appName
    record.recordMs = recordMs
    record.startupMs = take.startupMs
    record.startedAtMs = take.startedEpochMs
    record.captureWavMs = AudioPrep.ffprobeDurationMs(sampleCount: sampleCount)
    record.captureWavBytes = 44 + 2 * sampleCount
    record.totalMs = recordMs + Int(monotonicMs() - stopAt)
    var line = TakeLog()
    line.add("path", "gate")
    line.add("outcome", "no_speech")
    line.add("record", recordMs)
    line.add("total", ms: monotonicMs() - stopAt)
    Log.write(line.line)
    persister.persist(record)
    return .noSpeech
  }

  /// The tail every route shares once it has text: deliver to the resolved
  /// target app, stamp the record (paste_failed, or delivered
  /// with its timestamps) and persist it. `log` writes the take's line for
  /// the outcome, ended at the given time, adding the route's own fields
  /// before `extra`'s; `beforePersist` lets a route amend a delivered record.
  func deliverAndPersist(text local: String, heard: String, record: TakeRecord, take: Take, destination: Take.Destination,
                         recordMs: Int, stopAt: Double, cleanedAt: Double,
                         beforePersist: (inout TakeRecord) -> Void = { _ in },
                         log: (_ outcome: String, _ endedAt: Double, _ extra: (inout TakeLog) -> Void) -> Void)
    -> TakeResult {
    var record = record
    let output = DictationOutput(
      heard: heard, local: local, developerMode: take.developerMode,
      snippet: SnippetStore().expand,
      hints: { take.hints?.apply(to: $0) ?? $0 })
    let text = output.text
    let delivery = output.allowsAutoSend ? destination.delivery : destination.delivery.withoutSending()
    let deliveryStart = monotonicMs()
    record.cleanMs += Int(deliveryStart - cleanedAt)
    record.text = text
    if take.scratchpadEnabled {
      record.status = "scratchpad"
      record.totalMs = recordMs + Int(deliveryStart - stopAt)
      beforePersist(&record)
      let saved = persister.persist(record)
      DispatchQueue.main.sync {
        ScratchpadController.shared.append(text, target: take.originalApp, delivery: delivery)
      }
      log("scratchpad", monotonicMs()) { $0.add("chars", text.count) }
      return .drafted(recorded: saved)
    }
    let target: String?
    var waits = 0
    var posts = DeliveryPosts()
    var submitted = false
    do {
      if take.capturePolicy != nil || StartingRoute.needsCapture(delivery.pasteTarget) {
        guard take.capturePolicy == delivery.pasteTarget else { throw StartingTarget.unavailableError }
      }
      let delivery = take.startingPlan == .restoreApp ? delivery.restoringOriginalApp() : delivery
      let learn = take.learnCorrections && output.allowsAutoSend && !delivery.autosend
      func paste() throws -> String? {
        let original = take.originalApp
        let focused = delivery.pasteTarget == "restore" && original?.isTerminated == false
          && original?.processIdentifier == destination.currentPID && original?.isActive == true
        let steps = DeliveryPlan.steps(text: text, delivery: delivery, hasOriginalApp: original != nil,
                                       originalAlreadyFocused: focused)
        waits = DeliveryPlan.waitMs(steps)
        return try Deliverer.perform(steps, originalApp: take.originalApp, currentPID: destination.currentPID,
                                     learnFrom: learn ? text : nil, startingTarget: take.startingTarget) { step, time in
          posts.record(step, at: time)
        }
      }
      switch take.startingPlan {
      case .unavailable:
        throw StartingTarget.unavailableError
      case .exact:
        guard let anchor = take.startingTarget else { throw StartingTarget.unavailableError }
        CorrectionLearner.cancel()
        target = try anchor.deliver(text, autoSend: delivery.autosend,
                                    onSubmitted: { submitted = true }, foreground: paste)
      case .restoreApp:
        guard let app = take.originalApp, !app.isTerminated else { throw StartingTarget.unavailableError }
        target = try paste()
      case .ordinary:
        target = try paste()
      }
    } catch {
      let failedAt = monotonicMs()
      record.status = "paste_failed"
      record.pasteMs = Int(failedAt - deliveryStart)
      record.totalMs = recordMs + Int(failedAt - stopAt)
      log("paste_failed", failedAt) { $0.add("error", Self.errorCategory(error)) }
      return .pasteFailed(error.localizedDescription, recorded: persister.persist(record))
    }
    let deliveredAt = monotonicMs()
    let deliveredDate = Date()
    record.delivered = true
    record.deliveredAtMs = Int(deliveredDate.timeIntervalSince1970 * 1000)
    record.deliveredLocalDate = LocalDate.string(for: deliveredDate)
    record.pasteMs = Int(deliveredAt - deliveryStart)
    record.totalMs = recordMs + Int(deliveredAt - stopAt)
    beforePersist(&record)
    log("delivered", deliveredAt) { line in
      line.add("deliver", ms: deliveredAt - deliveryStart)
      line.add("waits", waits)
      posts.log(to: &line, stoppedAt: stopAt)
      line.add("chars", text.count)
      line.add("target", target ?? "-")
      if let rule = destination.rule { line.add("rule", rule) }
    }
    return .delivered(recorded: persister.persist(record), sent: posts.didSend || submitted)
  }

  /// A fixed error category for the take log: never the message.
  private static func errorCategory(_ error: Error) -> String {
    let error = error as NSError
    if error.domain == "Khuluma" {
      switch error.code {
      case 2: return "accessibility_missing"
      case 5: return "postevent_missing"
      case 3: return "no_paste_key"
      case 4: return "target_is_self"
      default: return "app_\(error.code)"
      }
    }
    return "other"
  }
}
