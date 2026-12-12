import AppKit
import Foundation
import KhulumaCore

/// ElevenLabs Scribe takes: `ScribeRoute` transcribes and
/// cleans up; this delivers and persists exactly as a Parakeet take does.
extension TakePipeline {
  /// A failure keeps the take (the caller saves the recording) and counts
  /// nothing: no record is persisted.
  func processWithScribe(samples: [Float], take: Take, takeId: String, recordMs: Int, appName: String?,
                         config: AppConfig, stopAt: Double) -> TakeResult {
    guard let (transcription, cleanup) = config.scribe else { return .failed("ElevenLabs Scribe is not selected") }
    // One identity: the in-flight audio's id is the record's take_id, so a
    // recovered copy of an already-recorded take is recognised.
    let startedAt = monotonicMs()
    func logTake(_ outcome: String, endedAt: Double? = nil, _ extra: (inout TakeLog) -> Void = { _ in }) {
      var line = TakeLog()
      line.add("path", "scribe")
      line.add("model", transcription.modelLabel)
      line.add("outcome", outcome)
      line.add("record", recordMs)
      line.add("total", ms: (endedAt ?? monotonicMs()) - stopAt)
      line.add("queue", ms: startedAt - stopAt)
      extra(&line)
      Log.write(line.line)
    }
    var route = ScribeRoute(client: scribe, cleanup: cleanup, language: transcription.language,
                            tagAudioEvents: transcription.scribeTagAudioEvents, keepWAV: transcription.keepLogs,
                            tagger: tagger(transcription.provider))
    // The tagger's part of the take log line (set before the request runs).
    let taggerReport = TaggerReportBox()
    route.onTagger = { taggerReport.set($0) }
    var heard = ""
    lazy var destination = take.destination(config)
    switch route.run(samples: samples, takeId: takeId, app: appName, recordMs: recordMs,
                     startupMs: take.startupMs, startedAtMs: take.startedEpochMs, voiceEditing: take.voiceEditing,
                     resolveCleanup: { destination.cleanup }, onTranscript: { heard = $0 }) {
    case .failed(let message):
      // Fixed wording only: never the key or a response body.
      logTake("failed") { $0.add("error", "scribe") }
      return .failed(message)
    case .noSpeech(var record):
      record.totalMs = recordMs + Int(monotonicMs() - stopAt)
      logTake(record.status) { line in
        line.add("asr", ms: Double(record.transcribeMs))
        line.add("tagger", taggerReport.report.outcome.rawValue)
        line.add("tagger_ms", ms: taggerReport.report.latencyMs)
      }
      let saved = persister.persist(record)
      return record.status == "voice_cleared" ? .cleared(recorded: saved) : .noSpeech
    case .text(let cleaned, let record):
      return deliverAndPersist(
        text: cleaned, heard: heard, record: record, take: take, destination: destination, recordMs: recordMs, stopAt: stopAt,
        cleanedAt: monotonicMs(),
        log: { outcome, endedAt, extra in
          logTake(outcome, endedAt: endedAt) { line in
            line.add("asr", ms: Double(record.transcribeMs))
            line.add("tagger", taggerReport.report.outcome.rawValue)
            line.add("tagger_ms", ms: taggerReport.report.latencyMs)
            extra(&line)
          }
        })
    }
  }

  /// A saved take into history through Scribe (status "recovered": no usage,
  /// nothing pasted). The audio stays unless the record is durable.
  func recoverWithScribe(url: URL, samples: [Float], takeId: String, startedEpochMs: Int?, startupMs: Int,
                         app: String?, copy: Bool, store: RecoveredTakes, config: AppConfig) {
    guard let (transcription, cleanup) = config.scribe else { return }
    var route = ScribeRoute(client: scribe, cleanup: cleanup, language: transcription.language,
                            tagAudioEvents: transcription.scribeTagAudioEvents, keepWAV: transcription.keepLogs,
                            tagger: tagger(transcription.provider))
    // The tagger's part of the take log line (set before the request runs).
    let taggerReport = TaggerReportBox()
    route.onTagger = { taggerReport.set($0) }
    switch route.run(samples: samples, takeId: takeId, status: "recovered", app: app,
                     recordMs: samples.count * 1000 / AudioPrep.sampleRate, startupMs: startupMs,
                     startedAtMs: startedEpochMs) {
    case .failed(let message):
      Log.write("recover: \(url.lastPathComponent) kept for later: \(message)")
    case .noSpeech(let record):
      if persister.persist(record) {
        store.remove(url)
        Log.write("recover: \(url.lastPathComponent) had no speech")
      }
    case .text(let text, let record):
      if copy {
        Deliverer.copyToClipboard(text)
      }
      if persister.persist(record) {
        store.remove(url)
        Log.write("recover: \(url.lastPathComponent) saved to history using ElevenLabs Scribe (\(text.count) chars)"
                  + (copy ? ", copied to the clipboard" : "") + " " + taggerReport.logFragment)
      } else {
        Log.write("recover: \(url.lastPathComponent) kept: its record could not be spooled")
      }
    }
  }

  /// Retry of a kept take through Scribe. Nothing is pasted here.
  func retranscribeWithScribe(_ entry: TimedOutTakes.Entry, config: AppConfig) -> RetryOutcome {
    guard let (transcription, cleanup) = config.scribe else { return .failed("retry: ElevenLabs Scribe is not selected") }
    let info = entry.info
    let samples: [Float]
    do {
      samples = try RecoveredTakes.samples(at: entry.wav)
    } catch {
      return .failed("retry: the kept recording is unreadable")
    }
    var route = ScribeRoute(client: scribe, cleanup: cleanup, language: transcription.language,
                            tagAudioEvents: transcription.scribeTagAudioEvents, keepWAV: transcription.keepLogs,
                            tagger: tagger(transcription.provider))
    // The tagger's part of the take log line (set before the request runs).
    let taggerReport = TaggerReportBox()
    route.onTagger = { taggerReport.set($0) }
    // The timed-out take's own id, stable across retries: a failed-transcription record
    // doesn't count as recorded, and a retry that was already saved is skipped in `retranscribe`.
    switch route.run(samples: samples, takeId: info.takeId, app: info.app,
                     recordMs: info.recordMs, startupMs: info.startupMs, startedAtMs: info.startedAtMs) {
    case .failed(let message):
      return .failed("retry failed (recording kept): \(message)")
    case .noSpeech(let record):
      persister.persist(record)
      timedOut.remove(entry)
      return .noSpeech
    case .text(let text, let record):
      Log.write("retry: Scribe text ready (\(text.count) chars) \(taggerReport.logFragment)")
      return .ready(RetriedText(entry: entry, text: text, record: record))
    }
  }
}

/// The tagger's report for one Scribe take, written by the route and read by
/// the take log after it returns.
final class TaggerReportBox: @unchecked Sendable {
  private let lock = NSLock()
  private var stored = CleanupTaggerReport.off

  func set(_ report: CleanupTaggerReport) {
    lock.withLock { stored = report }
  }

  var report: CleanupTaggerReport {
    lock.withLock { stored }
  }

  /// `tagger=ok tagger_ms=12`, the same keys as the take line.
  var logFragment: String {
    let report = report
    return "tagger=\(report.outcome.rawValue) tagger_ms=\(Int(report.latencyMs.rounded()))"
  }
}
