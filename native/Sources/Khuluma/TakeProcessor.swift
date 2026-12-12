import AppKit
import Foundation
import KhulumaCore

/// A stopped take from its audio to how it ended, on the work queue: waits
/// for the settings fetched while it recorded, routes it (Parakeet, Scribe,
/// or kept for later) and keeps the audio of every take that didn't settle.
/// The audio is held in `inFlight` until then, so Quit can save it.
final class TakeProcessor {
  enum Ending {
    /// Transcribed (or tried): show how it went.
    case result(TakeResult)
    case interrupted
    /// Can't be transcribed now; saved to recovered/ if `saved`. `fresh` is
    /// the settings as of now (the model may have arrived), read only when saved.
    case kept(reason: String, saved: Bool, waitingCount: Int,
              fresh: (settings: AppSettings, config: AppConfig)?)
    /// Arrived before initialization finished; saved for recovery if possible.
    case notReady(String)
  }

  private let work: DispatchQueue
  private let inFlight: InFlightTakes
  private let menu: StatusMenu
  /// Saved takes waiting for transcription (safe on any queue).
  var leftoverCount: () -> Int = { 0 }
  var loadResolved: @Sendable () -> (settings: AppSettings, config: AppConfig)
  /// Settings read for a take that differ from the cached ones (main).
  var adopt: (AppConfig, AppSettings) -> Void = { _, _ in }
  /// How the take ended (main).
  var finish: (Ending) -> Void = { _ in }

  init(work: DispatchQueue, inFlight: InFlightTakes, menu: StatusMenu,
       loadResolved: @escaping @Sendable () -> (settings: AppSettings, config: AppConfig)) {
    self.work = work
    self.inFlight = inFlight
    self.menu = menu
    self.loadResolved = loadResolved
  }

  /// Main thread: hands the take to `work`. A take that read different
  /// settings from the cached pair has them adopted.
  func process(samples: [Float], take: Take, recordMs: Int, stopAt: Double,
               pipeline: TakePipeline?, cachedConfig: AppConfig?, cachedSettings: AppSettings) {
    guard let pipeline else {
      keepBeforeReady(samples: samples, take: take, recordMs: recordMs)
      return
    }
    let frontmostAtStop = NSWorkspace.shared.frontmostApplication?.localizedName
    // In memory only until the take ends: Quit saves it from here.
    let inFlight = self.inFlight
    let takeId = inFlight.add(samples: samples, takeId: take.id.uuidString.lowercased())
    work.async { [weak self] in
      // Every path below is synchronous on this queue: the take is over when
      // it returns. A copy Quit saved is deleted only if the take settled.
      var settled = false
      defer {
        if settled {
          take.live?.removeSpool()
          inFlight.finish(takeId)
        } else { inFlight.release(takeId) }
      }
      guard let self else { return }
      // Settings fetched during the recording; usually ready long before
      // stop. Without them the take is kept, not guessed at.
      var fresh: AppConfig?
      var freshSettings: AppSettings?
      var problem: String?
      switch take.settings?.wait(timeout: 20) ?? .unavailable("no settings fetch") {
      case .loaded(let settings, let config):
        freshSettings = settings
        fresh = config
      case .unavailable(let reason): problem = reason
      }
      if let fresh, let freshSettings, fresh != cachedConfig || freshSettings != cachedSettings {
        DispatchQueue.main.async { self.adopt(fresh, freshSettings) }
      }
      // The app history records: "restore" uses the app from recording start;
      // "current" uses whatever is frontmost when processing begins. A
      // retargeted take is delivered to its original app, so it's that one.
      let appName = DeliveryTarget.deliveryApp(pasteTarget: fresh?.inline.pasteTarget, retargeted: take.retargeted,
                                               original: take.originalApp?.localizedName, frontmostAtStop: frontmostAtStop)
      let route = TakeRoute.decide(config: fresh, problem: problem)
      // "Skip silent takes": a take with no voiced audio ends as no speech
      // before transcription, so nothing is transcribed, uploaded or pasted.
      // Never on the keep route: a take that can't be routed waits as before.
      let transcribes: Bool
      if case .keep = route { transcribes = false } else { transcribes = true }
      if take.silenceGate, transcribes {
        let decision = SilenceGate.decide(samples: samples)
        let m = decision.metrics
        if let reason = decision.reason {
          Log.write(String(format: "gate: discarded (%@) dur=%dms voiced=%dms peak=%.1fdBFS floor=%.1fdBFS",
                           reason, m.durationMs, m.voicedMs, m.peakDbfs, m.noiseFloorDbfs))
          take.live?.cancelSession()
          let result = pipeline.discardSilent(take: take, takeId: takeId, sampleCount: samples.count,
                                              recordMs: recordMs, appName: appName, stopAt: stopAt)
          settled = result.settlesAudio
          DispatchQueue.main.async { self.finish(.result(result)) }
          return
        }
        Log.write(String(format: "gate: kept voiced=%dms peak=%.1fdBFS", m.voicedMs, m.peakDbfs))
      }
      let result: TakeResult
      switch route {
      case .keep(let kept):
        // No model yet, unusable settings: the take waits in recovered/.
        // Cancel the session; the spool goes once inFlight.keep succeeds.
        take.live?.cancelSession()
        self.keep(takeId: takeId, recordMs: recordMs, kept: kept, live: take.live)
        return
      case .scribe:
        // ElevenLabs Scribe. A failure keeps the take (saved like any
        // failed one below) and counts nothing.
        take.live?.cancelSession()
        guard let fresh else { return }
        result = pipeline.processWithScribe(samples: samples, take: take, takeId: takeId, recordMs: recordMs,
                                            appName: appName, config: fresh, stopAt: stopAt)
      case .native:
        guard let fresh else { return }
        switch pipeline.processNatively(samples: samples, take: take, takeId: takeId, recordMs: recordMs, appName: appName,
                                        config: fresh, stopAt: stopAt, live: take.live) {
        case .handled(let handled): result = handled
        case .kept(let kept):
          self.keep(takeId: takeId, recordMs: recordMs, kept: kept, live: take.live)
          return
        }
      }
      settled = result.settlesAudio
      self.keepAudioIfUnsettled(result, takeId: takeId, live: take.live)
      DispatchQueue.main.async {
        switch result {
        case .delivered where take.interrupted, .drafted where take.interrupted:
          self.finish(.interrupted)
        default: self.finish(.result(result))
        }
      }
    }
  }

  /// Still starting (the import runs first): never drop the samples. Saved
  /// like a quit's take and transcribed once settings are loaded. The session
  /// is cancelled but the spool stays until the audio is safely in recovered/.
  private func keepBeforeReady(samples: [Float], take: Take, recordMs: Int) {
    take.live?.cancelSession()
    let takeId = inFlight.add(samples: samples, takeId: take.id.uuidString.lowercased())
    let kept: Bool
    do {
      _ = try inFlight.keep(takeId)
      kept = true
      take.live?.removeSpool()
    } catch {
      kept = false
      Log.write("pipeline: could not save the recording yet (held until Quit): \(error.localizedDescription)")
    }
    Self.logKept(recordMs: recordMs, category: "not_ready", kept: kept)
    if kept { menu.showRecovered("Saved recording waiting: Show in Finder", action: true) }
    finish(.notReady("Khuluma was still starting; recording saved" + (kept ? "" : " until Quit")))
  }

  /// Every ending that leaves the audio unsettled (failed, paste failed or
  /// delivered without a spooled record, timed out without a kept copy)
  /// saves the recording for recovery; if that can't be written it is held
  /// until Quit. Runs on `work`.
  private func keepAudioIfUnsettled(_ result: TakeResult, takeId: String, live: LiveTake?) {
    guard result.keepsAudio else { return }
    if (try? inFlight.keep(takeId)) != nil {
      // The audio is safely in recovered/: the spool's job is done.
      live?.removeSpool()
      DispatchQueue.main.async { self.menu.showRecovered("Saved recording waiting: Show in Finder", action: true) }
    } else {
      Log.write("pipeline: unsettled recording held until Quit (could not save audio)")
    }
  }

  /// The take can't be transcribed now (the model is still downloading, the
  /// daemon or model isn't ready, transcription failed, settings unusable):
  /// it is saved to recovered/ and transcribed into history once the
  /// supervisor reports ready, settings change or the app next launches.
  /// Nothing retries it in a loop: a permanent condition just waits. If it
  /// can't be written it stays in memory (held by `inFlight`), and Quit
  /// writes it. Runs on `work`.
  private func keep(takeId: String, recordMs: Int, kept keptTake: KeptTake, live: LiveTake?) {
    let reason = keptTake.reason
    let saved: Bool
    do {
      let url = try inFlight.keep(takeId)
      live?.removeSpool()
      Log.write("pipeline: \(reason); saved the recording to \(url.lastPathComponent)")
      saved = true
    } catch {
      Log.write("pipeline: \(reason); could not save the recording: \(error.localizedDescription)")
      saved = false
    }
    Self.logKept(recordMs: recordMs, category: keptTake.category, kept: saved)
    let waitingCount = saved ? leftoverCount() : 0
    let fresh = saved ? loadResolved() : nil
    DispatchQueue.main.async {
      self.finish(.kept(reason: reason, saved: saved, waitingCount: waitingCount, fresh: fresh))
    }
  }

  /// The take's one log line when it wasn't transcribed.
  private static func logKept(recordMs: Int, category: String, kept: Bool) {
    var line = TakeLog()
    line.add("path", "none")
    line.add("outcome", "failed")
    line.add("record", recordMs)
    line.add("error", category)
    line.add("kept", kept ? 1 : 0)
    Log.write(line.line)
  }
}
