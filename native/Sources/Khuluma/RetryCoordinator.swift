import AppKit
import Foundation
import KhulumaCore

/// Takes whose transcription timed out (Retry / Paste / Discard in the menu)
/// and the paste-again paths: pasting a retried dictation, and the
/// paste-last-dictation shortcut. Neither paste ever sends. Main thread.
final class RetryCoordinator {
  /// Takes whose transcription timed out, for Retry/Discard.
  private let timedOut = TimedOutTakes.standard
  private let menu: StatusMenu
  private let sounds: SoundPlayer
  private let work: DispatchQueue
  private var retrying = false
  private var retried: RetriedText?
  /// A paste of the retried text is under way.
  private var pastingRetry = false
  /// One re-paste of the last dictation at a time.
  private var pastingLast = false
  /// Retried pastes run here, not behind other takes on `work`: they must
  /// happen while the app the user chose is still in front.
  private let pasteQueue = DispatchQueue(label: "khuluma.paste", qos: .userInitiated)
  /// Serializes timed-out store scans/removals off the main thread.
  private let timedOutQueue = DispatchQueue(label: "khuluma.timedout", qos: .userInitiated)
  private var refreshGeneration = 0
  private var shownEntries: [TimedOutTakes.Entry] = []

  var pipeline: () -> TakePipeline? = { nil }
  /// A take is recording, starting, processing or in flight.
  var takeBusy: () -> Bool = { false }
  /// settings.json `inline.restore_clipboard`, for paste-last.
  var restoreClipboard: () -> Bool = { false }
  var processingStarted: () -> Void = {}
  var finishProcessing: (_ error: String?, _ note: String?) -> Void = { _, _ in }
  var fail: (String) -> Void = { _ in }

  init(menu: StatusMenu, sounds: SoundPlayer, work: DispatchQueue) {
    self.menu = menu
    self.sounds = sounds
    self.work = work
  }

  /// A paste from here is under way.
  var isPasting: Bool { pastingLast || pastingRetry }

  private var pasteIsBusy: Bool { takeBusy() || isPasting }

  // MARK: - Timed-out takes

  /// Shows Retry / Paste / Discard while a timed-out take is kept (expired
  /// ones are handed off to recovered/ here). Runs off the main thread so
  /// clicking the menu bar icon never blocks on WAV reads or recovery handoffs.
  func refresh() {
    refreshGeneration += 1
    let generation = refreshGeneration
    let timedOut = self.timedOut
    timedOutQueue.async { [weak self] in
      let entries = timedOut.all()
      // Main run loop (.common modes): updates the menu even while tracking open.
      onMainRunLoop {
        guard let self, self.refreshGeneration == generation else { return }
        self.show(entries)
      }
    }
  }

  private func show(_ entries: [TimedOutTakes.Entry]) {
    shownEntries = entries
    if let pending = retried, !entries.contains(pending.entry) {
      retried = nil // expired or removed
    }
    let retry = entries.last.flatMap { newest -> String? in
      guard !retrying, retried == nil else { return nil }
      return "Retry timed-out recording (\(newest.info.recordMs / 1000)s"
        + (entries.count > 1 ? ", \(entries.count) kept" : "") + ")"
    }
    let paste = retried.flatMap { pending -> String? in
      guard !retrying, !pastingRetry else { return nil }
      return "Paste retried dictation (\(pending.text.count) chars, doesn't send)"
    }
    let discard = entries.isEmpty || retrying || pastingRetry ? nil
      : (entries.count > 1 ? "Discard \(entries.count) timed-out recordings" : "Discard timed-out recording")
    menu.showTimedOut(retry: retry, paste: paste, discard: discard)
  }

  func discard() {
    let entries = shownEntries
    guard !retrying, !pastingRetry, !entries.isEmpty else { return }
    retried = nil
    refreshGeneration += 1
    show([])
    let timedOut = self.timedOut
    timedOutQueue.async { [weak self] in
      entries.forEach(timedOut.remove)
      Log.write("retry: discarded \(entries.count) timed-out recording(s)")
      onMainRunLoop { self?.refresh() }
    }
  }

  /// Transcribes the newest timed-out take again. Nothing is pasted until
  /// the user chooses "Paste retried dictation" in the app they want it in:
  /// by now, focus may be anywhere.
  func retry() {
    guard let entry = shownEntries.last, let pipeline = pipeline(), !retrying, retried == nil else { return }
    retrying = true
    show(shownEntries)
    processingStarted()
    work.async { [weak self] in
      guard let self else { return }
      // A refresh may already have handed this entry off to recovery.
      let stillKept = self.timedOutQueue.sync { FileManager.default.fileExists(atPath: entry.wav.path) }
      guard stillKept else {
        DispatchQueue.main.async {
          self.retrying = false
          self.finishProcessing(nil, nil)
          self.refresh()
        }
        return
      }
      let outcome = pipeline.retranscribe(entry)
      DispatchQueue.main.async {
        self.retrying = false
        switch outcome {
        case .ready(let result):
          self.retried = result
          Log.write("retry: transcribed a timed-out recording (\(result.text.count) chars); waiting for Paste")
          self.sounds.play(.stop)
          self.finishProcessing(nil, "Retried dictation ready: choose Paste in the menu")
        case .noSpeech:
          self.finishProcessing(nil, "No speech detected")
        case .failed(let message):
          self.sounds.play(.error)
          if let notice = PermissionPolicy.notice(forFailure: message) { self.menu.showPermission(notice) }
          self.finishProcessing(message, nil)
        }
        self.refresh()
      }
    }
  }

  /// Pin the external app when Paste is chosen, not when Retry started.
  /// The recording is dropped only once the paste went through.
  func pasteRetried(lastExternal: NSRunningApplication?, activateDelayMs: Int) {
    guard !pasteIsBusy else {
      Log.write("paste-retry: ignored while a take or paste is in flight")
      return
    }
    guard let pending = retried, let pipeline = pipeline() else { return }
    guard let front = NSWorkspace.shared.frontmostApplication,
          let chosen = DeliveryTarget.original(frontmost: front, lastExternal: lastExternal,
                                               isSelf: { $0.processIdentifier == getpid() }),
          !chosen.isTerminated else {
      fail("didn't paste: bring the destination app to the front and choose Paste again")
      return
    }
    let selectedFromPID = front.processIdentifier
    let targetPID = chosen.processIdentifier
    pastingRetry = true
    refresh()
    let delivery = Delivery(autosend: false, sendMode: "enter", pasteTarget: "current", activateDelayMs: 0, sendDelayMs: 0)
    pasteQueue.async { [weak self] in
      defer {
        DispatchQueue.main.async {
          self?.pastingRetry = false
          self?.refresh()
        }
      }
      // Let the menu close so the paste reaches the app underneath.
      usleep(200_000)
      // Check and request activation in the same main-thread turn. Once
      // we yield, Deliverer may only paste if the pinned PID has focus.
      let focus = DispatchQueue.main.sync { () -> DeliveryTarget.RetryFocus in
        guard !chosen.isTerminated else { return .cancel }
        let action = DeliveryTarget.retryFocus(
          frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier,
          selectedFromPID: selectedFromPID, targetPID: targetPID, ownPID: getpid())
        if action == .activate { _ = chosen.activate() }
        return action
      }
      switch focus {
      case .cancel:
        DispatchQueue.main.async { self?.fail("didn't paste: the destination changed; choose Paste again") }
        return
      case .activate: usleep(DeliveryDelay.microseconds(activateDelayMs))
      case .ready: break
      }
      do {
        let target = try Deliverer.perform(DeliveryPlan.steps(text: pending.text, delivery: delivery, hasOriginalApp: false),
                                           originalApp: nil, currentPID: targetPID)
        var spooled = true
        if var record = pending.record {
          let deliveredDate = Date()
          record.app = target
          record.delivered = true
          record.deliveredAtMs = Int(deliveredDate.timeIntervalSince1970 * 1000)
          record.deliveredLocalDate = LocalDate.string(for: deliveredDate)
          spooled = pipeline.persister.persist(record)
        }
        // The recording goes only once the record is durably spooled.
        if spooled {
          pipeline.timedOut.remove(pending.entry)
        } else {
          Log.write("retry: pasted, but the record could not be spooled; the recording is kept")
        }
        Log.write("retry: pasted a retried dictation (\(pending.text.count) chars, target=\(target ?? "-"))")
        DispatchQueue.main.async {
          self?.retried = nil
          self?.refresh()
        }
      } catch {
        DispatchQueue.main.async {
          self?.sounds.play(.error)
          self?.fail("paste failed (the text is on the clipboard; the recording is kept): \(error.localizedDescription)")
        }
      }
    }
  }

  // MARK: - Paste last dictation

  /// Re-pastes the newest history entry without sending or recording usage.
  func pasteLast() {
    guard !pasteIsBusy else {
      Log.write("paste-last: ignored while a take or paste is in flight")
      return
    }
    pastingLast = true
    // Khuluma never takes focus, so this is the app the user chose Paste in.
    let chosen = NSWorkspace.shared.frontmostApplication
    let delivery = Delivery(autosend: false, sendMode: "enter", pasteTarget: "current",
                            activateDelayMs: 0, sendDelayMs: 0, restoreClipboard: restoreClipboard())
    let directory = AppRuntimePaths.support.appendingPathComponent("history", isDirectory: true)
    pasteQueue.async { [weak self] in
      defer {
        DispatchQueue.main.async { self?.pastingLast = false }
      }
      guard let item = DictationHistory.latest(directory: directory) else {
        DispatchQueue.main.async { self?.fail("no dictation to paste yet") }
        return
      }
      // Let the shortcut's own modifiers come up so Cmd-V isn't combined
      // with them (Cmd-Opt-V is paste-and-match-style in some apps).
      for _ in 0..<60 {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        if flags.intersection([.maskShift, .maskControl, .maskAlternate, .maskCommand]).isEmpty { break }
        usleep(10_000)
      }
      let front = DispatchQueue.main.sync { NSWorkspace.shared.frontmostApplication }
      guard front?.processIdentifier == chosen?.processIdentifier else {
        DispatchQueue.main.async {
          self?.fail("didn't paste: \(front?.localizedName ?? "another app") came to the front")
        }
        return
      }
      do {
        let target = try Deliverer.perform(
          DeliveryPlan.steps(text: item.text, delivery: delivery, hasOriginalApp: false),
          originalApp: nil, currentPID: chosen?.processIdentifier)
        Log.write("paste-last: pasted \(item.text.count) chars, target=\(target ?? "-")")
      } catch {
        DispatchQueue.main.async { self?.fail("didn't paste: \(error.localizedDescription)") }
      }
    }
  }
}
