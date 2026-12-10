import Foundation
import KhulumaCore

/// "Smart cleanup (local tagger)": owns the on-device tagger model — its
/// download, its install folder and its resident weights — and hands the take
/// pipeline the step to run.
///
/// Settings changes it on the main thread while the take pipeline reads it on
/// its work queue, so the setting, the model state, the download and the one
/// resident tagger all live behind `lock`. `onState` is still delivered on the
/// main thread, which is where Settings reads it.
final class CleanupTaggerService: @unchecked Sendable {
  /// `<support>/models/cleanup-v3`, so a worktree or test instance with the
  /// private support override uses its own copy.
  let directory: URL

  /// Where one line per take (and per download step) goes.
  var log: @Sendable (String) -> Void = { Log.write($0) }

  /// Called on the main thread whenever `state` changes.
  var onState: (CleanupTaggerModelState) -> Void = { _ in }

  /// Everything below is guarded by `lock`: the take queue and the main thread
  /// both reach it.
  private let lock = NSLock()
  private var enabledStorage = false
  private var stateStorage: CleanupTaggerModelState = .off
  private var download: Task<Void, Never>?
  /// Which download is current: a cancelled one that finishes later must not
  /// clear the slot or publish its result over a newer install.
  private var downloadGeneration = 0
  /// Created once; the model (not the handle) is what unloads.
  private var taggerStorage: CleanupV3Tagger?

  /// Two minutes without a take releases the ~30 MB of weights (8 GB Macs need
  /// the memory back); the next take pays the cold load inside its 1 s budget.
  private static let idleInterval: Duration = .seconds(120)

  init(directory: URL = AppRuntimePaths.cleanupModelDirectory) {
    self.directory = directory
  }

  /// The setting, as settings.json last said.
  var enabled: Bool { lock.withLock { enabledStorage } }

  /// What Settings shows for the model.
  var state: CleanupTaggerModelState { lock.withLock { stateStorage } }

  /// The take pipeline's step for a take from `provider`, or nil when Smart
  /// cleanup is off (the pipeline then never calls the model).
  func step(provider: String) -> CleanupTaggerStep? {
    guard enabled else { return nil }
    let tagger = resident()
    return CleanupTaggerStep(asr: CleanupTaggerASR(provider: provider)) { tagger.tag($0) }
  }

  /// Warms the weights when a take starts, so the take itself is warm.
  func warmUp() {
    guard enabled else { return }
    let tagger = resident()
    guard tagger.isInstalled else { return }
    tagger.prepare()
  }

  /// settings.json changed: turn the model on (installing it first if needed)
  /// or release it at once.
  func apply(enabled: Bool) {
    lock.withLock { enabledStorage = enabled }
    guard enabled else {
      let running = lock.withLock { () -> Task<Void, Never>? in
        defer { download = nil; downloadGeneration += 1 }
        return download
      }
      running?.cancel()
      // Nothing is created here: turning a take-less setting off must not load
      // a model.
      lock.withLock { taggerStorage }?.unload()
      publish(.off)
      return
    }
    let tagger = resident()
    if tagger.isInstalled {
      tagger.prepare()
      publish(.ready)
    } else {
      let running = lock.withLock { download != nil }
      // A download is already running: keep showing it.
      if running {
        publish(state == .off ? .notInstalled : state)
      } else if case .failed = state {
        // Keep the failure (and its Retry) on an unrelated settings reload.
      } else {
        startDownload()
      }
    }
  }

  /// Downloads, verifies and installs the pinned bundle. Safe to call again
  /// after a failure; a running download is not restarted.
  func startDownload() {
    guard enabled else { return }
    let directory = self.directory
    let artifact = CleanupV3ModelStore.pinned
    let partial = artifact.partialURL(destination: directory)
    // Reserve the slot and start the transfer under one lock, so neither a
    // second call nor a concurrent turn-off can slip between them.
    let started = lock.withLock { () -> Bool in
      guard download == nil else { return false }
      downloadGeneration += 1
      let generation = downloadGeneration
      download = Task.detached(priority: .utility) { [weak self] in
        let progress = Task.detached(priority: .utility) { [weak self] in
          while !Task.isCancelled {
            let size = CleanupV3ModelStore.fileSize(of: partial) ?? 0
            self?.reportProgress(size: size, total: artifact.bytes, generation: generation)
            try? await Task.sleep(for: .milliseconds(200))
          }
        }
        defer { progress.cancel() }
        do {
          try await CleanupV3ModelStore.install(destination: directory) { partial in
            try await CleanupV3ModelStore.fetchArchive(to: partial)
          }
          self?.finished(error: nil, generation: generation)
        } catch {
          self?.finished(error: error.localizedDescription, generation: generation)
        }
      }
      return true
    }
    guard started else { return }
    log("cleanup: downloading the tagger model (\(artifact.bytes / 1_048_576) MB)")
    publish(.downloading(fraction: 0))
  }

  // MARK: State

  /// The one tagger, created on first use (cheap: the engine's queue and no
  /// weights until it loads).
  private func resident() -> CleanupV3Tagger {
    lock.withLock {
      if let taggerStorage { return taggerStorage }
      let tagger = CleanupV3Tagger(modelDirectory: directory, idleInterval: Self.idleInterval) {
        [weak self] line in
        self?.log(line)
      }
      taggerStorage = tagger
      return tagger
    }
  }

  /// Called from the progress poller on a background thread.
  private func reportProgress(size: Int64, total: Int64, generation: Int) {
    let next: CleanupTaggerModelState =
      total > 0 && size >= total
      ? .verifying
      : .downloading(fraction: total > 0 ? min(1, Double(size) / Double(total)) : nil)
    // Re-checked on the main thread, after any `finished` or turn-off already
    // queued there, so a late tick cannot overwrite .ready or .off.
    onMain { [weak self] in
      guard let self else { return }
      let live = self.lock.withLock {
        self.downloadGeneration == generation && self.download != nil && self.enabledStorage
      }
      guard live else { return }
      self.publish(next)
    }
  }

  private func finished(error: String?, generation: Int) {
    let directory = self.directory
    onMain { [weak self] in
      guard let self else { return }
      let current = self.lock.withLock { () -> Bool in
        guard self.downloadGeneration == generation else { return false }
        self.download = nil
        return true
      }
      guard current else { return }
      guard self.enabled else {
        self.publish(.off)
        return
      }
      if let error {
        self.log("cleanup: the tagger model could not be installed (\(error))")
        self.publish(.failed(error))
        return
      }
      let tagger = self.resident()
      guard tagger.isInstalled else {
        self.publish(.failed("The downloaded model did not verify."))
        return
      }
      self.log("cleanup: the tagger model is installed (\(directory.path))")
      tagger.prepare()
      self.publish(.ready)
    }
  }

  private func publish(_ next: CleanupTaggerModelState) {
    onMain { [weak self] in
      guard let self else { return }
      let changed = self.lock.withLock { () -> Bool in
        guard self.stateStorage != next else { return false }
        self.stateStorage = next
        return true
      }
      guard changed else { return }
      self.onState(next)
    }
  }

  /// Model state is written on the main thread; the download and the model
  /// are not.
  private func onMain(_ work: @escaping @Sendable () -> Void) {
    if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
  }
}
