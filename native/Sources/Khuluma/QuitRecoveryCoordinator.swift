import AppKit
import Foundation
import KhulumaCore

/// Quit and recovery: the audio of every take that hasn't settled, and
/// turning saved audio back into history.
///
/// Quit never discards a dictation. A take still recording is saved to disk
/// at once, then transcribed into history and onto the clipboard (never
/// pasted or sent: the app in front at quit time, e.g. the terminal running a
/// rebuild, is not where it was meant to go). Takes already stopped (queued
/// or being transcribed) are saved to disk too, then finish as usual; each
/// one that settles drops its saved copy. They and persistence get up to
/// 30 s; whatever doesn't finish is recovered at the next launch (saved
/// audio, spooled records). Before replying, every take's audio is checked
/// to be on disk (`finishQuitting`).
///
/// Main thread, except where a method says it runs on `work`.
final class QuitRecoveryCoordinator {
  /// Takes saved at quit (or kept when they couldn't be transcribed).
  let recovered = RecoveredTakes.standard
  /// Stopped takes until they end (queued or being transcribed): Quit saves
  /// their audio, in case the drain runs out before they finish.
  let inFlight = InFlightTakes(store: .standard)
  private let quitLock = NSLock()
  private var isQuitting = false
  /// Set once Quit has begun: the hotkey no longer starts new takes.
  var quitting: Bool { quitLock.withLock { isQuitting } }

  private let work: DispatchQueue
  private let menu: StatusMenu
  /// Every take stopped for Quit whose audio couldn't be written yet.
  private var unsaved: [UnsavedTake] = []
  private var recoveryRunning = false
  /// Only spool files present at launch belong to recovery.
  private var launchSpoolNames: [String] = []
  /// Asked for while a recovery pass was running: one more pass after it.
  private var recoveryRerun = false

  var pipeline: () -> TakePipeline? = { nil }
  var daemon: () -> DaemonProcess? = { nil }
  var config: () -> AppConfig? = { nil }
  /// Stops the idle microphone for Quit (true) or restores it after a cancelled Quit (false).
  var setRecorderQuitting: (Bool) -> Void = { _ in }
  /// Ends the take still recording, if any, and returns it with its audio.
  var stopActiveTake: () -> (take: Take, samples: [Float])? = { nil }
  var fail: (String) -> Void = { _ in }
  /// Every saved take of this pass is in history: whatever the menu said about
  /// them ("… (recording saved)") is no longer true.
  var onRecoveredAll: () -> Void = {}

  init(work: DispatchQueue, menu: StatusMenu) {
    self.work = work
    self.menu = menu
  }

  // MARK: - Quit

  func shouldTerminate() -> NSApplication.TerminateReply {
    guard !quitting else { return .terminateLater }
    quitLock.withLock { isQuitting = true }
    Log.write("quit: requested; saving recordings and draining")
    // The idle microphone stops as quit begins; every cancelled path below restores it.
    setRecorderQuitting(true)
    let active = stopActiveTake()
    let priorUnsaved = unsaved
    unsaved.removeAll()
    let config = self.config()
    let recovered = self.recovered
    let inFlight = self.inFlight
    // Disk writes and daemon teardown run off main so Quit never stalls the UI.
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      guard let self else {
        onMainRunLoop { NSApp.reply(toApplicationShouldTerminate: true) }
        return
      }
      var pending = priorUnsaved
      if let active {
        let activeTake = active.take, activeSamples = active.samples
        // Flush the live spool (so a failed save below still leaves complete
        // audio on disk), then cancel the session: Quit doesn't wait on it.
        activeTake.live?.stop(allSamples: activeSamples)
        activeTake.live?.session.cancel()
        if activeSamples.isEmpty {
          activeTake.live?.removeSpool()
        } else {
          pending.append(UnsavedTake(samples: activeSamples, takeId: activeTake.id.uuidString.lowercased(),
                                     startedEpochMs: activeTake.startedEpochMs, startupMs: activeTake.startupMs,
                                     app: activeTake.originalApp?.localizedName, live: activeTake.live))
        }
      }
      var stillUnsaved: [UnsavedTake] = []
      for pendingTake in pending {
        do {
          let url = try recovered.save(samples: pendingTake.samples, takeId: pendingTake.takeId)
          // The recovered copy exists: the spool can go.
          pendingTake.live?.removeSpool()
          Log.write("quit: saved a recording (\(pendingTake.samples.count / AudioPrep.sampleRate)s) to \(url.lastPathComponent)")
          // Only the newest take goes onto the clipboard.
          let copy = pendingTake.takeId == pending.last?.takeId
          self.work.async { [weak self] in
            self?.recover(url: url, samples: pendingTake.samples, takeId: pendingTake.takeId,
                          startedEpochMs: pendingTake.startedEpochMs, startupMs: pendingTake.startupMs,
                          app: pendingTake.app, config: config, copy: copy)
          }
        } catch {
          Log.write("quit: could not save a recording: \(error.localizedDescription)")
          stillUnsaved.append(pendingTake)
        }
      }
      if !stillUnsaved.isEmpty {
        // Couldn't write the audio: stay open rather than lose a take. Only
        // the explicit "Discard … and quit" menu item gives it up.
        onMainRunLoop {
          self.unsaved.append(contentsOf: stillUnsaved)
          self.cancelQuit(failedCount: self.unsaved.count)
        }
        return
      }
      Self.saveInFlightForQuit(inFlight)
      let held = inFlight.held
      guard held == 0 else {
        // Takes already over whose audio still can't be written: as above.
        onMainRunLoop { self.cancelQuit(failedCount: held) }
        return
      }
      onMainRunLoop {
        self.showDiscardUnsaved()
        self.drainBeforeQuitting()
      }
    }
    return .terminateLater
  }

  /// The "Discard … and quit" menu item.
  func discardUnsavedAndQuit() {
    guard !quitting else { return }
    Log.write("quit: discarding \(unsaved.count + inFlight.held) unsaved recording(s) at the user's request")
    unsaved.removeAll()
    inFlight.discardHeld()
    menu.showDiscardUnsaved(nil)
    NSApp.terminate(nil)
  }

  /// Offers "Discard … and quit" for every take whose audio is only in memory.
  private func showDiscardUnsaved() {
    let count = unsaved.count + inFlight.held
    menu.showDiscardUnsaved(count == 0 ? nil : "Discard \(count) unsaved recording\(count == 1 ? "" : "s") and quit")
  }

  /// Cancels an in-progress Quit when audio couldn't be persisted to disk.
  private func cancelQuit(failedCount: Int) {
    quitLock.withLock { isQuitting = false }
    NSApp.reply(toApplicationShouldTerminate: false)
    setRecorderQuitting(false)
    showDiscardUnsaved()
    fail("couldn't save \(failedCount) recording\(failedCount == 1 ? "" : "s") for quitting; Quit retries")
  }

  /// Writes the audio of takes still queued or being transcribed. One that
  /// can't be written isn't lost yet: it may still finish in the drain, and
  /// `finishQuitting` tries again before replying. Runs off main.
  private static func saveInFlightForQuit(_ inFlight: InFlightTakes) {
    guard inFlight.count > 0 else { return }
    let (saved, failed) = inFlight.saveAll()
    Log.write("quit: saved \(saved) take(s) still being transcribed to recovered/ (each copy goes once its take settles)"
              + (failed > 0 ? "; \(failed) couldn't be written yet" : ""))
  }

  private func drainBeforeQuitting() {
    // Whichever comes first, the drain or the 30 s timeout, decides; the
    // other finds the semaphore taken and does nothing.
    let replied = DispatchSemaphore(value: 1)
    let decide: @Sendable (Bool) -> Void = { [weak self] drained in
      guard replied.wait(timeout: .now()) == .success else { return }
      guard let self else {
        onMainRunLoop { NSApp.reply(toApplicationShouldTerminate: true) }
        return
      }
      self.finishQuitting(drained: drained)
    }
    let persistQueue = pipeline()?.persister.queue
    work.async {
      guard let persistQueue else { return decide(true) }
      persistQueue.async { decide(true) }
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + 30) { decide(false) }
  }

  /// The last check before quitting: every take's audio must be on disk.
  /// Takes Quit couldn't write are tried again: those still running, and
  /// those that ended meanwhile (`inFlight` holds their audio). If any still
  /// can't be written, Khuluma stays open rather than lose them.
  /// Runs disk writes and `daemon?.stop(timeout: 2)` off main, then replies
  /// on the main run loop.
  private func finishQuitting(drained: Bool) {
    let inFlight = self.inFlight
    let daemon = self.daemon()
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let failed = inFlight.saveAll().failed
      guard failed == 0 else {
        onMainRunLoop { self?.cancelQuit(failedCount: failed) }
        return
      }
      if !drained {
        Log.write("quit: pending work did not finish within 30s; quitting (saved audio and spooled takes are recovered at next launch)")
      }
      // SIGTERM our khulumad; it drains in-flight work itself. Waits ≤ 2 s.
      daemon?.stop(timeout: 2)
      Log.write("quit: done" + (drained ? "" : " (after the 30s limit)"))
      // Replies go through the main run loop, not the main dispatch queue:
      // while AppKit waits for the reply it may be inside a main-queue drain
      // (e.g. terminate called from a dispatch callout), where main.async
      // blocks would never run.
      onMainRunLoop { NSApp.reply(toApplicationShouldTerminate: true) }
    }
  }

  // MARK: - Recovery

  /// Called at launch before a hotkey can start a new spool. Lists names only.
  func snapshotLiveSpool() {
    launchSpoolNames = LiveSpool.standard.snapshotNames()
  }

  /// Runs on `work`. See `TakePipeline.recover`.
  private func recover(url: URL, samples: [Float], takeId: String, startedEpochMs: Int?, startupMs: Int,
                       app: String?, config: AppConfig?, copy: Bool) {
    guard let pipeline = pipeline() else {
      Log.write("recover: \(url.lastPathComponent) kept for later (native pipeline unavailable)")
      return
    }
    pipeline.recover(url: url, samples: samples, takeId: takeId, startedEpochMs: startedEpochMs,
                     startupMs: startupMs, app: app, config: config, copy: copy, store: recovered)
  }

  /// Takes saved at a previous quit that didn't finish: transcribe them into
  /// history (no clipboard: it may hold something newer) and say so.
  func recoverLeftovers(config: AppConfig) {
    // While quitting, saved takes are already queued or still in flight.
    guard !quitting else { return }
    guard !recoveryRunning else {
      recoveryRerun = true
      return
    }
    let spoolNames = launchSpoolNames
    launchSpoolNames = []
    recoveryRunning = true
    work.async { [weak self] in
      guard let self else { return }
      defer { DispatchQueue.main.async { self.finishRecoveryPass() } }
      // Once per launch: spool files left by an interrupted recording become
      // ordinary recovered takes (de-duplicated by take id).
      if !spoolNames.isEmpty {
        let count = LiveSpool.standard.recoverAll(into: self.recovered, only: spoolNames)
        if count > 0 { Log.write("live: recovered \(count) interrupted recording(s)") }
      }
      guard !self.quitting else { return }
      let leftovers = self.leftoverTakes()
      guard !leftovers.isEmpty else { return }
      // ElevenLabs: try the configured route even when the key isn't visible
      // to the app (a zshrc key); a failure keeps the take in recovered.
      guard config.nativePipelineBlocker == nil || config.transcription.provider == "elevenlabs" else {
        // Can't transcribe natively with these settings: say so, and retry
        // whenever usable settings arrive.
        let count = leftovers.count
        DispatchQueue.main.async {
          self.menu.showRecovered("Saved dictations waiting (\(count)): Show in Finder", action: true)
        }
        return
      }
      for url in leftovers {
        guard !self.quitting else { return }
        guard let samples = try? RecoveredTakes.samples(at: url) else {
          Log.write("recover: \(url.lastPathComponent) is unreadable; leaving it in place")
          continue
        }
        guard !self.quitting else { return }
        self.recover(url: url, samples: samples, takeId: RecoveredTakes.takeId(of: url), startedEpochMs: nil,
                     startupMs: 0, app: nil, config: config, copy: false)
      }
      guard !self.quitting else { return }
      let remaining = self.leftoverTakes().count
      let done = leftovers.count - remaining
      DispatchQueue.main.async {
        if remaining > 0 {
          self.menu.showRecovered("Saved dictations waiting (\(remaining)): Show in Finder", action: true)
        } else if done > 0 {
          // History is its own tab, so the notice points there, and clears
          // itself: it asks nothing of the user.
          self.menu.showRecovered(
            "Recovered \(done) dictation\(done == 1 ? "" : "s") into history (see History)", action: false)
          self.onRecoveredAll()
        }
      }
    }
  }

  private func finishRecoveryPass() {
    recoveryRunning = false
    if recoveryRerun {
      recoveryRerun = false
      if let config = config() { recoverLeftovers(config: config) }
    }
  }

  /// Saved takes waiting for transcription: not the copies of takes still
  /// in flight (after a Quit that couldn't finish), which finish on their own.
  /// Safe on any queue.
  func leftoverTakes() -> [URL] {
    let saved = recovered.all()
    let inFlightIds = inFlight.activeIds()
    let inFlightCopies = inFlight.savedFiles()
    return saved.filter { !inFlightIds.contains(RecoveredTakes.takeId(of: $0)) && !inFlightCopies.contains($0) }
  }

  /// Reveals the saved takes in Finder.
  func showRecoveredInFinder() {
    NSWorkspace.shared.activateFileViewerSelecting(recovered.all())
  }
}
