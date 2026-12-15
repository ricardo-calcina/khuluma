import AppKit
import Foundation
import KhulumaCore
import KhulumaProtocol

/// settings.json for the app: where it lives, how it resolves (the model
/// folder through FluidAudio, the app's own daemon socket), reloads, and every
/// save from Settings. A save writes on the work queue, re-reads the file once
/// and hands the result to `apply` on the main run loop; `SettingsModel` hears
/// how it went. Main thread only, except the `load…` readers.
final class SettingsCoordinator {
  /// The app daemon's socket, resolved and checked once per launch.
  static let daemonSocket = DaemonSocketPath.prepared(support: AppRuntimePaths.support)

  let store = SettingsStore()
  /// The model folders resolve through FluidAudio (its shared caches, and
  /// whether a folder holds a complete model) for both local models.
  let environment: SettingsEnvironment = {
    var environment = SettingsEnvironment.current()
    environment.offersLocalSpeed = true
    environment.defaultModelPath = SpeechModel.defaultPath(version: "v3")
    environment.defaultCohereModelPath = SpeechModel.defaultPath(version: DaemonInfo.cohereModelVersion)
    environment.modelAvailable = { SpeechModel.isComplete($0, version: $1) }
    // An unsafe socket folder: no socket at all (takes find the daemon
    // unreachable and are kept in recovered; the supervisor says why).
    environment.defaultSocketPath = daemonSocket.issue == nil ? daemonSocket.resolved.path : ""
    return environment
  }()

  private let model: SettingsModel
  private let work: DispatchQueue
  /// Settings can be saved only once initialization is done...
  var isReady: () -> Bool = { false }
  /// ...and not while a take records, starts or is processed.
  var isBusy: () -> Bool = { false }
  /// Takes on freshly read settings (main).
  var apply: (AppConfig, AppSettings) -> Void = { _, _ in }

  init(model: SettingsModel, work: DispatchQueue) {
    self.model = model
    self.work = work
  }

  /// Reads the settings as AppConfig; safe on any queue.
  var loadConfig: @Sendable () -> AppConfig {
    let store = store, environment = environment
    return { store.appConfig(environment: environment) }
  }

  /// Reads settings.json once into both raw AppSettings and resolved AppConfig; safe on any queue.
  var loadResolved: @Sendable () -> (settings: AppSettings, config: AppConfig) {
    let store = store, environment = environment
    return { store.resolved(environment: environment) }
  }

  /// Re-reads settings.json off main and applies it. With `feedback`, Settings
  /// shows the reload. Nothing loads until initialization is done.
  func reload(feedback: Bool = false) {
    guard isReady() else {
      if feedback { model.finished(error: "Khuluma is still starting.") }
      return
    }
    if feedback { model.saving = true }
    let load = loadResolved
    work.async { [weak self] in
      // Never fails: an invalid settings.json falls back (see showConfigStatus).
      let resolved = load()
      DispatchQueue.main.async {
        guard let self else { return }
        self.apply(resolved.config, resolved.settings)
        if feedback {
          self.model.finished(confirmation: "Settings reloaded")
        }
      }
    }
  }

  /// Opens settings.json, creating it first if needed.
  func openFile() {
    try? store.ensureFile()
    NSWorkspace.shared.open(store.url)
  }

  /// One change from Settings, in a single write. Refused while starting or
  /// recording. `prepare` runs first on main and returns false to abort (it
  /// reports its own error); `rollback` runs on main if the write fails.
  func save(prepare: () -> Bool = { true }, rollback: @escaping () -> Void = {},
            _ write: @escaping (SettingsStore) throws -> Void) {
    guard isReady() else {
      model.finished(error: "Khuluma is still starting.")
      return
    }
    guard !isBusy() else {
      model.finished(error: "Finish the recording before changing settings.")
      return
    }
    guard prepare() else { return }
    let store = store, load = loadResolved
    work.async { [weak self] in
      let result = Result { try write(store) }.map { _ in load() }
      // .common modes: the menu's Auto-send switch saves while the menu tracks.
      onMainRunLoop {
        guard let self else { return }
        switch result {
        case .success(let resolved):
          self.apply(resolved.config, resolved.settings)
          self.model.finished(error: nil)
        case .failure(let error):
          rollback()
          self.model.finished(error: error.localizedDescription)
        }
      }
    }
  }
}
