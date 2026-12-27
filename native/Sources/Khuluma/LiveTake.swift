import Foundation
import KhulumaCore

/// Mutable box for values captured inside @Sendable closures (Swift 5 target
/// but keep the pattern explicit).
final class SpansBox: @unchecked Sendable {
  var value: [[Int]]?
}

/// One take's "transcribe while recording" side-band: the disk spool, the
/// segmenter session and the 250 ms timer that feeds both from the recorder.
/// Everything runs on its own serial queue; the audio thread is never
/// touched (samples come from `AudioRecorder.samples(from:)`).
final class LiveTake: @unchecked Sendable {
  let session: LiveSession
  /// The settings (transcription tuple + model path) the session was built
  /// with: process() compares them to the fresh config's before trusting the
  /// prefix.
  let transcription: TranscriptionSettings
  let modelPath: String
  private let writer: LiveSpool.Writer?
  private let queue = DispatchQueue(label: "khuluma.live")
  private let recorder: AudioRecorder
  private var timer: DispatchSourceTimer?
  /// Samples spooled and fed so far — only ever read and written on `queue`.
  private var fed = 0
  private var spoolFailed = false

  init(session: LiveSession, writer: LiveSpool.Writer?,
       transcription: TranscriptionSettings, modelPath: String, recorder: AudioRecorder) {
    self.session = session
    self.writer = writer
    self.transcription = transcription
    self.modelPath = modelPath
    self.recorder = recorder
  }

  /// Start the 250 ms feed timer on the live queue.
  func start() {
    queue.async { [weak self] in
      guard let self else { return }
      let timer = DispatchSource.makeTimerSource(queue: queue)
      timer.schedule(deadline: .now() + 0.25, repeating: .milliseconds(250))
      timer.setEventHandler { [weak self] in self?.pull() }
      self.timer = timer
      timer.resume()
    }
  }

  /// New samples since the last pull: spool then feed.
  private func pull() {
    let new = recorder.samples(from: fed)
    guard !new.isEmpty else { return }
    fed += new.count
    feed(new)
  }

  private func spool(_ samples: [Float]) {
    if let writer, !spoolFailed, !writer.append(samples) {
      spoolFailed = true
      Log.write("live: recording spool write failed; crash recovery is incomplete and capture continues in memory")
    }
  }

  private func feed(_ samples: [Float]) {
    spool(samples)
    session.feed(samples)
  }

  /// Stop the timer, then flush the tail the timer had not yet pulled to the
  /// crash-recovery spool: `allSamples[fed...]`, decided here on the live
  /// queue after the timer is dead so nothing is spooled twice. Does not feed
  /// the segmenter after stop: cutting a segment once recording has ended can
  /// only force an extra segment pass plus a final-pass overlap instead of
  /// transcribing the open tail once. Synchronous; returns after the spool is
  /// fully written.
  func stop(allSamples: [Float]) {
    queue.sync {
      timer?.cancel()
      timer = nil
      let remaining = Array(allSamples.dropFirst(fed))
      if !remaining.isEmpty {
        fed += remaining.count
        spool(remaining)
      }
      // Keep ownership through transcription or handoff. A second launch
      // must not recover a take still being processed by this instance.
    }
  }

  /// Drop the spool file and cancel the session (cancel/discard routes).
  func discard() {
    queue.sync {
      timer?.cancel()
      timer = nil
      session.cancel()
      writer?.remove()
    }
  }

  /// Cancel the session but leave the spool: used when the take's audio is
  /// about to be saved elsewhere, and the spool goes only once that save
  /// has succeeded.
  func cancelSession() {
    queue.sync {
      timer?.cancel()
      timer = nil
      session.cancel()
      // Keep ownership through transcription or handoff. A second launch
      // must not recover a take still being processed by this instance.
    }
  }

  /// The take settled or its audio went to recovered/: the spool's job is
  /// done. (Session is finished/cancelled by the caller.)
  func removeSpool() {
    writer?.remove()
  }
}

extension LiveTake {
  /// "Transcribe while recording" for one take, started: spool to disk and
  /// feed the segmenter on a 250 ms timer while the take runs. A spool that
  /// can't be opened only means capture continues in memory.
  static func start(takeId: String, transcription: TranscriptionSettings, modelPath: String,
                    recorder: AudioRecorder) -> LiveTake {
    var segmentSettings = transcription
    // Segments are mid-take; a diverging tail pass there would waste a call
    // for no mergeable benefit. The take's final open segment keeps tail
    // rescue in processNatively.
    segmentSettings.tailRescue = false
    let segmenterConfig = PauseSegmenter.Config.live(provider: transcription.provider)
    let settings = segmentSettings
    let client = DaemonClient(socketPath: settings.socketPath)
    let session = LiveSession(config: segmenterConfig) { samples in
      let started = ContinuousClock.now
      let spans = SpansBox()
      let result = try NativeTranscriber(settings: settings).transcribeTimed(
        samples: samples,
        pcmPasses: { pcm, _ in
          let pass = try client.transcribePass(
            samples: pcm, language: settings.language, flow: "inline-live",
            modelPath: modelPath, modelVersion: settings.modelVersion,
            timeout: TakePipeline.timeout(settings, sampleCount: samples.count))
          spans.value = pass.wordSpansMs
          return pass
        },
        wavFallback: { wav, _ in
          let pass = try client.transcribePass(
            wav: wav, language: settings.language, flow: "inline-live",
            modelPath: modelPath, modelVersion: settings.modelVersion,
            timeout: TakePipeline.timeout(settings, sampleCount: samples.count))
          spans.value = pass.wordSpansMs
          return pass
        }
      )
      let elapsed = started.duration(to: ContinuousClock.now)
      return .init(text: result.transcript, wordSpansMs: spans.value,
                   asrMs: Int(elapsed.components.seconds * 1000)
                     + Int(elapsed.components.attoseconds / 1_000_000_000_000_000))
    }
    var writer: LiveSpool.Writer?
    do {
      writer = try LiveSpool.standard.open(takeId: takeId)
    } catch {
      writer = nil
      Log.write("live: could not open the recording spool: \(error.localizedDescription); capture continues in memory")
    }
    let live = LiveTake(session: session, writer: writer, transcription: transcription, modelPath: modelPath,
                        recorder: recorder)
    live.start()
    return live
  }
}
