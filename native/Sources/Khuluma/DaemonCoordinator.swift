import Foundation
import KhulumaCore

/// The app's own speech engine: the bundled khulumad on its own socket, the
/// supervisor that keeps it warm with the model loaded, and the first-run
/// model download, with their state in the menu. Main thread.
final class DaemonCoordinator {
  /// The bundled khulumad this app runs (stopped on quit); nil until `start`.
  private(set) var daemon: DaemonProcess?
  /// Keeps the daemon warm; nil until `start`.
  private var supervisor: DaemonSupervisor?
  /// One provisioner per model version: switching provider must not abandon
  /// a download in flight (its cross-process lock would never be released).
  private var provisioners: [String: ModelProvisioner] = [:]
  /// First-run model download, for whichever local model is in use.
  private var models: ModelProvisioner?
  /// The model version `models` provisions (nil until the first request).
  private var provisioningVersion: String?
  /// Why supervision is off, as last logged ("" = on).
  private var supervisionNote: String?
  private var supervisedTarget: DaemonSupervisor.Target?
  private let menu: StatusMenu

  /// The dictation provider in the current settings (nil before the first load).
  var provider: () -> String? = { nil }
  /// The model is in for Parakeet dictation: re-read settings (so
  /// supervision starts) and retry saved takes.
  var onModelReady: () -> Void = {}
  /// The daemon is ready: retry saved takes that failed while it was down or loading.
  var onReady: () -> Void = {}

  init(menu: StatusMenu) {
    self.menu = menu
  }

  /// Whether the supervisor last found the daemon ready.
  var isReady: Bool { supervisor?.currentState.isReady == true }

  /// Asks the supervisor to check on the daemon now.
  func trigger(_ trigger: DaemonSupervisor.Trigger) {
    supervisor?.trigger(trigger)
  }

  /// Downloads the local model for `version` if it isn't there (FluidAudio's
  /// cache), without blocking takes. Switching model (Parakeet ↔ Cohere)
  /// points the menu at that model's provisioner; the other one carries on if
  /// it was mid-download.
  func prepareLocalModel(version: String) {
    let provisioner = provisioners[version] ?? {
      let created = ModelProvisioner(environment: SpeechModel.environment(version: version)) { [weak self] state in
        // The run loop, not main.async: the menu may be open, showing progress.
        onMainRunLoop { self?.showModelState(state, version: version) }
      }
      provisioners[version] = created
      return created
    }()
    models = provisioner
    provisioningVersion = version
    provisioner.ensure(configured: nil, fallback: SpeechModel.defaultPath(version: version))
  }

  /// Sets up the daemon, the model download and supervision (no daemon
  /// starts until supervision is configured with a target).
  func start() {
    let schedule: @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void = { delay, work in
      DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: work)
    }
    let (socket, socketIssue) = SettingsCoordinator.daemonSocket
    if socket.isFallback {
      Log.write("daemon: the app folder's path is too long for a socket; using \(socket.path)")
    }
    let refusal = socketIssue.map { "unsafe socket folder: \($0)" }
    if let refusal { Log.write("daemon: \(refusal); not starting or connecting") }
    let daemon = DaemonProcess(
      binary: DaemonProcess.locateBinary(), socketPath: socket.path, support: AppRuntimePaths.support,
      logDirectory: AppRuntimePaths.logs, environment: .live(schedule: schedule), refusal: refusal,
      log: { Log.write($0) })
    self.daemon = daemon
    // A restarted daemon has no model loaded: warm it now, not on the next take.
    daemon.onRestart = { [weak self] in
      DispatchQueue.main.async { self?.supervisor?.trigger(.restarted) }
    }
    var supervision = DaemonSupervisor.Environment(
      probe: { path, timeout in DaemonClient(socketPath: path).status(timeout: timeout) },
      warmup: DaemonSupervisor.ownedWarmup(process: daemon),
      schedule: schedule)
    supervision.adopt = { _ = daemon.ensureRunning() }
    supervisor = DaemonSupervisor(
      environment: supervision,
      onChange: { [weak self] state, line in
        Log.write("supervisor: \(line)")
        onMainRunLoop { self?.showDaemonState(state) }
      })
  }

  /// Points the supervisor at the configured daemon and model (or turns it
  /// off), checking right away when that target changed.
  func configure(_ config: AppConfig, trigger: DaemonSupervisor.Trigger) {
    let target = DaemonSupervisor.Target(config: config)
    let note = config.supervisionBlocker ?? ""
    if note != supervisionNote {
      Log.write("supervisor: " + (note.isEmpty ? "keeping the daemon warm" : "off (\(note))"))
      supervisionNote = note
    }
    if config.transcription.isLocalProvider {
      // No model yet: get it (FluidAudio's cache), without blocking takes.
      // With one resolved there is nothing to download, so nothing may keep
      // showing (or later finish) as this provider's progress.
      if config.transcription.modelPath == nil {
        prepareLocalModel(version: config.transcription.localModelVersion)
      } else {
        provisioningVersion = nil
        models = nil
      }
    } else {
      // Cloud dictation: any local model's progress must leave the menu now,
      // not when a download nobody is waiting for happens to finish.
      provisioningVersion = nil
      models = nil
      menu.showDaemon(nil)
    }
    guard target != supervisedTarget else { return }
    supervisedTarget = target
    supervisor?.configure(target)
    if target == nil {
      menu.showDaemon(models?.currentState.menuTitle)
    } else {
      supervisor?.trigger(trigger)
    }
  }

  /// Download progress in the menu; once the model is in, settings are
  /// re-resolved so supervision starts, and saved takes are retried.
  private func showModelState(_ state: ModelProvisioner.State, version: String) {
    // A download for a model we have since switched away from still finishes;
    // its progress must not drive the menu or a retry of the wrong takes.
    guard provisioningVersion == version else { return }
    switch state {
    case .present(let path):
      Log.write("model: ready at \(path)")
      menu.showDaemon(nil)
      // A Local Finder request can provision the local model while dictation
      // uses Scribe. That request must not trigger cloud recovery of old
      // dictation.
      guard provider() != "elevenlabs" else { return }
      onModelReady()
    case .downloading:
      if supervisedTarget == nil { menu.showDaemon(state.menuTitle) }
    case .failed(let reason):
      Log.write("model: download failed: \(reason)")
      if supervisedTarget == nil { menu.showDaemon(state.menuTitle) }
    case .unknown:
      break
    }
  }

  /// The model the menu names ("Parakeet" or "Cohere").
  private var localModelName: String { provider() == "cohere" ? "Cohere" : "Parakeet" }

  private func showDaemonState(_ state: DaemonSupervisor.State) {
    guard provider() != "elevenlabs" else { menu.showDaemon(nil); return }
    switch state {
    case .unknown:
      menu.showDaemon(models?.currentState.menuTitle)
    case .ready:
      menu.showDaemon(nil)
      onReady()
    case .warming(let reason):
      menu.showDaemon("\(localModelName): warming up (\(reason))")
    case .unavailable(let reason):
      menu.showDaemon("\(localModelName): unavailable (\(reason))")
    }
  }
}
