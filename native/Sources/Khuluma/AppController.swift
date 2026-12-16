import AppKit
import Foundation
import KhulumaCore

/// Menu-bar app: hotkey → chime + capture → transcription and cleanup →
/// paste/send. Owns the recording take and the applied settings, and wires
/// the collaborators that own the rest: `HotkeyCoordinator` (every shortcut),
/// `SettingsCoordinator` (settings.json reloads and saves),
/// `QuitRecoveryCoordinator` (Quit's save and drain, recovered takes),
/// `DaemonCoordinator` (khulumad, its supervisor, the model download),
/// `TakeProcessor` (a stopped take until it ends, via `TakePipeline`),
/// `RetryCoordinator` (timed-out takes, paste-last) and `StatusMenu`.
final class AppController: NSObject, NSApplicationDelegate {
  /// If no audio has arrived this long after the engine started, chime
  /// anyway (and log it) rather than leave the press unanswered.
  private static let chimeFallback: TimeInterval = 0.75

  private lazy var menu = MainActor.assumeIsolated { StatusMenu(stats: statsModel, settings: settingsModel) }
  private lazy var statsModel = MainActor.assumeIsolated {
    let store = settingsFile.store
    return StatsModel {
      // Read fresh each time, so a reload or a hand edit of settings.json counts.
      StatsModel.Source(typingWPM: store.load().settings.history.typingWpm)
    }
  }
  private lazy var settingsModel = MainActor.assumeIsolated { SettingsModel() }
  private let recorder = AudioRecorder()
  private var audioWindow: AudioExperimentWindow?
  /// Keeps Settings' input list current; nil until launch.
  private var inputMonitor: AudioInputMonitor?
  private let sounds = SoundPlayer()
  /// Every global shortcut (toggle, hold-to-talk, paste-last, and the
  /// while-recording cancel and paste-without-sending).
  private let hotkeys = HotkeyCoordinator()
  /// settings.json: resolving, reloading and saving it.
  private lazy var settingsFile = SettingsCoordinator(model: settingsModel, work: work)
  /// Quit's save and drain, and recovery of saved takes.
  private lazy var quit = QuitRecoveryCoordinator(work: work, menu: menu)
  /// A stopped take on the work queue, until it ends.
  private lazy var processor = TakeProcessor(work: work, inFlight: quit.inFlight, menu: menu,
                                             loadResolved: settingsFile.loadResolved)
  /// Timed-out takes (Retry / Paste / Discard) and paste-last-dictation.
  private lazy var retries = RetryCoordinator(menu: menu, sounds: sounds, work: work)
  /// While-recording extras: the output mute and the idle-sleep block.
  private let environment = RecordingEnvironment()
  /// The on-screen recording indicator (off unless Settings turns it on).
  private let hud = RecordingHUD()
  /// One start at a time.
  private let starter = TakeStarter()
  /// Set once the import has run: transcription, delivery and persistence of takes.
  private var pipeline: TakePipeline?
  private var config: AppConfig?
  /// Latest raw settings paired with `config`, kept on main so `apply(_:settings:)`
  /// and settings providers never re-read settings.json synchronously on main.
  private var loadedSettings = AppSettings()
  private var take: Take?
  private var status = ActivityStatus() { didSet { refreshStatus() } }
  private let work = DispatchQueue(label: "khuluma.work", qos: .userInitiated)
  private let settingsQueue = DispatchQueue(label: "khuluma.settings", qos: .userInitiated, attributes: .concurrent)
  /// The bundled khulumad, its supervisor and the first-run model download.
  private lazy var engine = DaemonCoordinator(menu: menu)
  /// Smart cleanup's on-device tagger: its model download and resident weights.
  private let cleanupTagger = CleanupTaggerService()
  /// The last active app other than Khuluma: a take started with Khuluma in
  /// front is meant for it.
  private var lastExternalApp: NSRunningApplication?
  /// Made on first open, then reused.
  private var statsWindow: StatsWindowController?
  /// Finder's Local and Cloud transcription services.
  private var quickAction: QuickActionService?

  /// A take is recording or its microphone is starting.
  private var recordingOrStarting: Bool { take != nil || starter.isStarting || audioWindow != nil }

  func applicationDidFinishLaunching(_ notification: Notification) {
    quit.snapshotLiveSpool()
    // A previous run that crashed mid-take may have left the output muted.
    environment.restoreAfterLaunch()
    hud.level = { [weak self] in self?.recorder.takeLevel() ?? 0 }
    connectCoordinators()
    connectMenu()
    registerQuickAction()
    menu.install()
    MainActor.assumeIsolated {
      AppMainMenu.install { [weak self] in self?.showStats(settings: true) }
      settingsModel.dockIconPreference.apply(windowIsOpen: false)
    }
    let info = Bundle.main.infoDictionary ?? [:]
    Log.write("launch: Khuluma \(info["CFBundleShortVersionString"] as? String ?? "dev")"
              + " (build \(info["CFBundleVersion"] as? String ?? "-"), commit \(info["KhulumaGitCommit"] as? String ?? "-"))"
              + ", start at login \(LoginItem.text(LoginItem.status))")

    let settings = settingsModel
    recorder.preferredInput = { settings.microphone }
    recorder.onFallbackChange = { settings.reportMicrophoneFallback($0) }
    recorder.prepare()
    recorder.onConfigurationChange = { [weak self] in self?.handleDeviceChange() }
    inputMonitor = AudioInputMonitor { settings.adoptAudioInputs($0) }
    // A new choice, or the chosen device coming and going, rebuilds the
    // engine while idle; during a take it waits for the take to end.
    settings.observeMicrophoneChoice { [weak self] in self?.recorder.inputChoiceChanged() }
    // Advanced › Experiments › Keep microphone ready: the idle engine follows the setting, and
    // stops for sleep (restarting on wake while still on).
    settings.onKeepMicReadyChange = { [weak self] in
      self?.recorder.setKeepReady(settings.keepMicReady, reason: settings.keepMicReady ? "setting on" : "setting off")
    }
    let workspace = NSWorkspace.shared.notificationCenter
    workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
      self?.recorder.setAsleep(true)
    }
    workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
      self?.recorder.setAsleep(false)
      // nil until initialization finishes; it warms itself at launch.
      self?.engine.trigger(.wake)
    }
    AudioRecorder.requestPermission { [weak self] granted in
      guard let self else { return }
      if granted {
        if settings.keepMicReady { self.recorder.setKeepReady(true, reason: "launch") }
        Permissions.requestPasteAccess()
      } else {
        Log.write("permission: microphone denied")
      }
      self.refreshPermissions()
    }

    // An unreadable vocabulary file doesn't hold takes back: they are
    // cleaned without it, and the log says so on every take until it's fixed.
    TextPipeline.reportInvalidVocabulary = { error in
      Log.write("vocabulary: vocabulary.json is invalid, cleaning without it (fix it in Vocabulary): \(error.localizedDescription)")
    }
    TimedOutTakes.report = { Log.write($0) }
    // After launch returns, so the menu is up before the daemon and settings work.
    DispatchQueue.main.async { [weak self] in
      guard let self, !self.quit.quitting else { return }
      self.finishInitialization()
    }
  }

  /// Serves the Quick Action; macOS launches the app for it if needed. Its
  /// files wait until initialization (the import) is done and while a take
  /// is recording or in flight.
  private func registerQuickAction() {
    let load = settingsFile.loadConfig
    let service = QuickActionService(loadConfig: { load() })
    service.dictationBusy = { [weak self] in
      guard let self, !self.quit.quitting else { return false }
      return self.pipeline == nil || self.recordingOrStarting || self.quit.inFlight.count > 0
    }
    service.localDaemon = { [weak self] in self?.engine.daemon }
    service.prepareLocalModel = { [weak self] version in self?.engine.prepareLocalModel(version: version) }
    quickAction = service
    // Isolated windows may use local files without registering system-wide Services.
    guard !AppRuntimePaths.isolated else { return }
    NSApp.servicesProvider = service
    NSUpdateDynamicServices()
  }

  // A notification carries no commands or values. Only re-read our own local files.
  @objc private func helperDidWrite(_ notification: Notification) {
    DispatchQueue.main.async { [weak self] in
      guard let self, !self.quit.quitting else { return }
      self.settingsModel.reloadHelperPreferences()
      self.settingsFile.reload()
      self.statsWindow?.refreshCleanVocabulary()
    }
  }

  private func finishInitialization() {
    // History reloads only when a take adds an entry, not on every status change.
    let persister = TakePersister { [weak self] in
      DispatchQueue.main.async { self?.statsWindow?.refreshHistoryIfShowing() }
    }
    let pipeline = TakePipeline(persister: persister, loadConfig: settingsFile.loadConfig) { [weak self] in
      self?.engine.trigger(.unreachable)
    }
    // Smart cleanup: the take's provider decides the tagger's ASR family; nil
    // (off) means the pipeline never calls the model.
    pipeline.tagger = { [weak self] provider in self?.cleanupTagger.step(provider: provider) }
    self.pipeline = pipeline
    // The app's own daemon on its own socket.
    engine.start()
    trackExternalApps()
    if !AppRuntimePaths.isolated {
      DistributedNotificationCenter.default().addObserver(
        self, selector: #selector(helperDidWrite), name: FileTranscribeCommand.reloadNotification, object: nil)
    }
    settingsFile.reload()
    pipeline.persister.replayLeftovers()
    retries.refresh()
    // `-KhulumaOpenStats YES`: open Stats at launch (for checking the window).
    if AppRuntimePaths.defaults.bool(forKey: "KhulumaOpenStats") {
      showStats()
    }
  }

  /// Wires the coordinators to the state they read and the UI they report to.
  private func connectCoordinators() {
    hotkeys.actions = .init(
      toggle: { [weak self] in self?.toggle() },
      holdPressed: { [weak self] in self?.holdPressed() },
      holdReleased: { [weak self] in self?.holdReleased() },
      cancel: { [weak self] in self?.cancelRecording() },
      pasteOnly: { [weak self] in self?.stopRecording(pasteOnly: true) },
      pasteLast: { [weak self] in self?.retries.pasteLast() })
    hotkeys.isBusy = { [weak self] in self?.recordingOrStarting ?? false }
    let settings = settingsModel
    hotkeys.holdText = { settings.holdHotkey }
    hotkeys.pasteLastText = { settings.pasteLastHotkey }
    hotkeys.cancelText = { settings.cancelHotkey }
    hotkeys.fail = { [weak self] in self?.fail($0) }

    settingsFile.isReady = { [weak self] in self?.pipeline != nil }
    settingsFile.isBusy = { [weak self] in
      guard let self else { return true }
      return self.recordingOrStarting || self.status.processing > 0
    }
    settingsFile.apply = { [weak self] config, settings in self?.apply(config, settings: settings) }
    cleanupTagger.onState = { [weak self] state in self?.settingsModel.adoptCleanupState(state) }
    settingsModel.onSetSmartCleanup = { [weak self] on in self?.cleanupTagger.apply(enabled: on) }
    settingsModel.onDownloadCleanupModel = { [weak self] in self?.cleanupTagger.startDownload() }

    quit.pipeline = { [weak self] in self?.pipeline }
    quit.daemon = { [weak self] in self?.engine.daemon }

    engine.provider = { [weak self] in self?.config?.transcription.provider }
    engine.onModelReady = { [weak self] in
      guard let self else { return }
      // The download the last take was kept for is over: its menu error goes.
      self.clearNotReadyError()
      self.settingsFile.reload()
      if let config = self.config { self.quit.recoverLeftovers(config: config) }
    }
    engine.onReady = { [weak self] in
      guard let self else { return }
      // Warm and holding the model: a not-ready error can't still be true.
      self.clearNotReadyError()
      guard let config = self.config else { return }
      self.quit.recoverLeftovers(config: config)
    }
    quit.config = { [weak self] in self?.config }
    quit.setRecorderQuitting = { [weak self] quitting in
      guard let self else { return }
      self.recorder.setQuitting(quitting)
      if !quitting { self.hotkeys.applyPending() }
    }
    quit.stopActiveTake = { [weak self] in self?.stopForQuit() }
    quit.fail = { [weak self] in self?.fail($0) }
    quit.onRecoveredAll = { [weak self] in self?.clearRecoveredError() }

    processor.leftoverCount = { [weak self] in self?.quit.leftoverTakes().count ?? 0 }
    processor.adopt = { [weak self] config, settings in self?.adopt(config, settings: settings) }
    processor.finish = { [weak self] in self?.finish($0) }

    retries.pipeline = { [weak self] in self?.pipeline }
    retries.takeBusy = { [weak self] in
      guard let self else { return true }
      return self.recordingOrStarting || self.status.processing > 0 || self.quit.inFlight.activeCount > 0
    }
    retries.restoreClipboard = { [weak self] in self?.config?.inline.restoreClipboard ?? false }
    retries.processingStarted = { [weak self] in self?.status.processingStarted() }
    retries.finishProcessing = { [weak self] error, note in self?.finishProcessing(error: error, note: note) }
    retries.fail = { [weak self] in self?.fail($0) }
  }

  private func connectMenu() {
    menu.onCancelRecording = { [weak self] in self?.cancelRecording() }
    menu.onRetryTimedOut = { [weak self] in self?.retries.retry() }
    menu.onPasteRetried = { [weak self] in
      guard let self else { return }
      self.retries.pasteRetried(lastExternal: self.lastExternalApp,
                               activateDelayMs: self.config?.inline.activateDelayMs ?? 90)
    }
    menu.onDiscardTimedOut = { [weak self] in self?.retries.discard() }
    menu.onDiscardUnsaved = { [weak self] in self?.quit.discardUnsavedAndQuit() }
    menu.onShowRecovered = { [weak self] in self?.quit.showRecoveredInFinder() }
    menu.onShowStats = { [weak self] in self?.showStats() }
    menu.onShowSettings = { [weak self] in self?.showStats(settings: true) }
    settingsModel.onReload = { [weak self] in self?.settingsFile.reload(feedback: true) }
    settingsModel.onAudioExperiment = { [weak self] kind in
      MainActor.assumeIsolated { self?.recordExperiment(kind) }
    }
    settingsModel.onOpenConfig = { [weak self] in self?.settingsFile.openFile() }
    settingsModel.onToggleLogin = { [weak self] in self?.toggleStartAtLogin() }
    settingsModel.onDockIconPreferenceChange = { [weak self] preference in
      guard let self else { return }
      MainActor.assumeIsolated {
        let window = self.statsWindow?.window
        preference.apply(windowIsOpen: window?.isVisible == true || window?.isMiniaturized == true)
      }
    }
    settingsModel.onSave = { [weak self] key, value in self?.saveSetting(key, value: value) }
    settingsModel.onSaveSound = { [weak self] event, path, enabled in
      self?.settingsFile.save { _ = try $0.setSound(event: event, path: path, enabled: enabled) }
    }
    settingsModel.onSaveAppRules = { [weak self] rules in
      self?.settingsFile.save { _ = try $0.setAppRules(rules) }
    }
    // The Sounds and History pages read the cached raw settings paired with
    // the latest reload (no main-thread disk reads), expanding `~` as the resolver does.
    let env = settingsFile.environment
    settingsModel.soundsProvider = { [weak self] in self?.loadedSettings.sounds ?? AppSettings.Sounds() }
    settingsModel.historyProvider = { [weak self] in self?.loadedSettings.history ?? AppSettings.History() }
    settingsModel.hudProvider = { [weak self] in self?.loadedSettings.hud ?? AppSettings.HUD() }
    settingsModel.expandSoundPath = { env.expand($0) }
    let vocabulary = VocabularyStore(root: AppRuntimePaths.support)
    settingsModel.onLoadVocabulary = { try vocabulary.show() }
    settingsModel.onSaveVocabulary = { try vocabulary.save($0) }
    settingsModel.onValidateVocabulary = { try vocabulary.validate($0) }
    settingsModel.onLoadRecentDictations = {
      RecentDictations.raw(history: AppRuntimePaths.support.appendingPathComponent("history", isDirectory: true))
    }
    settingsModel.onShortcutRecordingChange = { [weak self] recording in
      guard let self else { return }
      self.hotkeys.suspendForRecording(recording, restoreToggle: self.pipeline == nil ? nil : self.config?.hotkey ?? "")
    }
    settingsModel.onHoldHotkeyChange = { [weak self] in self?.hotkeys.syncAlwaysOnKeys() }
    settingsModel.onPasteLastHotkeyChange = { [weak self] in self?.hotkeys.syncAlwaysOnKeys() }
    settingsModel.onWhileRecordingChange = { [weak self] in self?.refreshStatus() }
    menu.onWillOpen = { [weak self] in
      self?.refreshPermissions()
      self?.retries.refresh()
      self?.menu.showLogin(LoginItem.status)
    }
  }

  private func refreshPermissions() {
    let microphone = Permissions.microphoneStatus
    menu.showPermission(Permissions.setupNotice(microphone: microphone))
    guard case .error = status.phase else { return }
    status.clearError { message in
      (message == PermissionPolicy.pendingMicrophone && microphone != .notDetermined)
        || (message == PermissionPolicy.deniedMicrophone && microphone == .authorized)
    }
  }

  // MARK: - Quit

  /// Clicking the Dock icon brings the window back.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag { showStats() }
    return true
  }

  /// See `QuitRecoveryCoordinator`: Quit never discards a dictation.
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard MainActor.assumeIsolated({ ScratchpadController.shared.confirmQuit() }) else { return .terminateCancel }
    guard MainActor.assumeIsolated({ audioWindow?.confirmQuit() ?? true }) else { return .terminateCancel }
    return quit.shouldTerminate()
  }

  /// Last chance to put the output back and drop the wake block; `end` is
  /// idempotent, so the take paths that already called it do nothing here.
  func applicationWillTerminate(_ notification: Notification) {
    DistributedNotificationCenter.default().removeObserver(self, name: FileTranscribeCommand.reloadNotification, object: nil)
    T3Capture.shutdown()
    environment.end()
    recorder.setQuitting(true)
  }

  /// Ends the take still recording for Quit and hands over its audio.
  private func stopForQuit() -> (take: Take, samples: [Float])? {
    guard let take else { return nil }
    take.chime.cancel()
    environment.end()
    hotkeys.unbindTakeKeys()
    let samples = recorder.stop()
    self.take = nil
    drainPendingSoundReload()
    status.recordingCancelled()
    return (take, samples)
  }

  // MARK: - Recording

  @MainActor
  private func recordExperiment(_ kind: AudioExperiment) {
    if let audioWindow { audioWindow.bringForward(); return }
    guard !recordingOrStarting, status.processing == 0, quit.inFlight.activeCount == 0, canStart(),
          !recorder.isRecording else { NSSound.beep(); return }
    switch starter.start(capture: { try recorder.start(metering: false) }) {
    case .started:
      audioWindow = AudioExperimentWindow(kind: kind, recorder: recorder, config: config, stopped: { [weak self] in
        self?.status.recordingCancelled()
      }, closed: { [weak self] in
        guard let self else { return }
        self.audioWindow = nil
        self.refreshStatus()
        self.hotkeys.applyPending()
        self.drainPendingSoundReload()
      })
      status.recordingStarted()
    case .failed(let error): fail("Could not start recording: \(error.localizedDescription)")
    case .busy: NSSound.beep()
    }
  }

  private func toggle() {
    let hotkeyAt = monotonicMs()
    if take == nil {
      guard canStart() else { return }
      startRecording(hotkeyAt: hotkeyAt, mode: .toggle)
    } else if take?.mode == .hold {
      // The hold key's release may have been swallowed; the toggle press
      // finishes the take rather than leaving it recording.
      Log.write("toggle: finished a hold-to-talk take")
      stopRecording()
    } else {
      stopRecording()
    }
  }

  /// The shared start gate for the toggle and hold keys.
  private func canStart() -> Bool {
    if let audioWindow {
      MainActor.assumeIsolated { audioWindow.bringForward() }
      return false
    }
    guard !quit.quitting else { return false }
    guard !settingsModel.saving else { return false }
    guard !starter.isStarting else {
      Log.write("start: ignored a press while the microphone was still starting")
      return false
    }
    // A denied microphone still delivers buffers, of silence: don't start.
    let microphone = Permissions.microphoneStatus
    if let blocker = PermissionPolicy.recordingBlocker(for: microphone) {
      Log.write("start: refused, microphone access not granted")
      sounds.play(.error)
      menu.showPermission(microphone == .denied ? PermissionPolicy.microphoneNotice : nil)
      fail(blocker)
      return false
    }
    menu.clearPermission(.microphone)
    return true
  }

  /// When the last hold-key tap was discarded, for double-tap lock.
  private var lastHoldTapReleaseMs: Double?

  /// The hold key went down. A press during a toggle take is ignored; a
  /// second press of a hold take means its release was lost (or the take is
  /// locked), so finish it. A press soon after a discarded tap, with
  /// double-tap lock on, starts a locked take.
  private func holdPressed() {
    let hotkeyAt = monotonicMs()
    if let take {
      if take.mode == .hold {
        Log.write(take.locked ? "hold: pressed, finishing the locked take" : "hold: pressed again, finishing the take")
        stopRecording()
      }
      return
    }
    let locked = HoldPolicy.lockOnPress(lockEnabled: settingsModel.holdDoubleTapLock, nowMs: hotkeyAt,
                                        lastTapReleaseMs: lastHoldTapReleaseMs)
    lastHoldTapReleaseMs = nil
    guard canStart() else { return }
    Log.write(locked ? "hold: double-tap, locked" : "hold: pressed, starting a hold-to-talk take")
    startRecording(hotkeyAt: hotkeyAt, mode: .hold, locked: locked)
  }

  /// The hold key came up. Ignored unless the take in progress is a hold
  /// take; a tap discards it, a hold finishes it after a short tail.
  private func holdReleased() {
    guard let take, take.mode == .hold else { return }
    let releasedAt = monotonicMs()
    let heldMs = Int(releasedAt - take.hotkeyAt)
    // A locked take keeps recording when the key comes up.
    guard let action = HoldPolicy.onRelease(heldMs: heldMs, locked: take.locked) else { return }
    switch action {
    case .discard:
      lastHoldTapReleaseMs = releasedAt
      hotkeys.unbindTakeKeys()
      _ = recorder.stop()
      take.live?.discard()
      self.take = nil
      drainPendingSoundReload()
      environment.end()
      // The chime never played: nothing sounded, so stay silent. If it did,
      // say the take was discarded.
      if !take.chime.fire() { sounds.play(.cancel) }
      status.recordingCancelled()
      Log.write("hold: released after \(heldMs)ms, discarded")
      hotkeys.applyPending()
    case .finish(let tailMs):
      Log.write("hold: released after \(heldMs)ms, finishing in \(tailMs)ms")
      let id = take.id
      DispatchQueue.main.asyncAfter(deadline: .now() + Double(tailMs) / 1000) { [weak self] in
        // A cancel or a device-change stop in between ends this take; there
        // must be no second stop on whatever take is current then.
        guard let self, self.take?.id == id else { return }
        self.stopRecording()
      }
    }
  }

  private func startRecording(hotkeyAt: Double, mode: TakeMode, locked: Bool = false) {
    // Includes the permission check, before target lookup or engine work.
    let gateMs = monotonicMs() - hotkeyAt
    // A discarded hold tap never carries over a take into a double-tap.
    lastHoldTapReleaseMs = nil
    // The chime is the cue to speak, so it plays only once the first audio
    // buffer has arrived: words spoken at the chime are always captured.
    // (It used to play before the engine started, ~120 ms before capture.)
    let chime = OneShot()
    let takeID = UUID()
    let sounds = self.sounds
    let environment = self.environment
    // Mute or duck other audio only after the start chime, so it stays
    // audible. Without a loaded start sound it happens when the take starts.
    let ducking = settingsModel.audioDucking
    let muteDelay = ducking != .off ? sounds.duration(.start) : nil
    let playChime: (String) -> Void = { how in
      guard chime.fire() else { return }
      sounds.play(.start) { playMs in
        Log.write(String(format: "start: chime %@, hotkey→chime ≈ %.1fms (play() %.1fms)",
                         how, monotonicMs() - hotkeyAt, playMs))
      }
      if let muteDelay {
        DispatchQueue.main.asyncAfter(deadline: .now() + muteDelay + 0.05) {
          environment.apply(ducking, takeID: takeID)
        }
      }
    }
    let frontmost = NSWorkspace.shared.frontmostApplication
    let original = DeliveryTarget.original(
      frontmost: frontmost,
      lastExternal: lastExternalApp.flatMap { $0.isTerminated ? nil : $0 },
      isSelf: { $0.processIdentifier == getpid() })
    let retargeted = frontmost?.processIdentifier == getpid() && original != nil
    let target = settingsModel.scratchpadEnabled ? nil : config?.inline.pasteTarget
    let plan = StartingRoute.plan(target: target, bundleID: frontmost?.bundleIdentifier)
    let anchor: StartingTarget? = plan == .exact ? StartingTarget.capture(frontmost) : nil
    let metering = settingsModel.showRecordingHUD && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let outcome = starter.start(capture: {
      try recorder.start(metering: metering, onFirstAudio: { playChime("at first audio") })
    })
    switch outcome {
    case .started(let engineMs):
      let startedAt = monotonicMs()
      take = Take(
        id: takeID,
        mode: mode,
        hotkeyAt: hotkeyAt,
        startedAt: startedAt,
        startedEpochMs: Int(Date().timeIntervalSince1970 * 1000),
        startupMs: Int((startedAt - hotkeyAt).rounded()),
        originalApp: original,
        retargeted: retargeted,
        settings: SettingsFetch(queue: settingsQueue, load: settingsFile.loadResolved),
        chime: chime
      )
      take?.startingTarget = anchor
      take?.capturePolicy = StartingRoute.needsCapture(target) ? target : nil
      take?.startingPlan = plan
      take?.locked = locked
      take?.voiceEditing = settingsModel.voiceEditing
      take?.developerMode = settingsModel.developerMode
      take?.scratchpadEnabled = settingsModel.scratchpadEnabled
      take?.learnCorrections = settingsModel.learnCorrections
      take?.silenceGate = settingsModel.silenceGate
      if settingsModel.screenContextHints || settingsModel.screenWords {
        take?.hints = ScreenContext.start(pid: original?.processIdentifier,
                                          wholeWindow: settingsModel.screenWords)
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + Self.chimeFallback) {
        playChime("with no audio yet after \(Int(Self.chimeFallback * 1000))ms")
      }
      environment.begin(takeID: takeID, keepAwake: settingsModel.keepAwakeWhileRecording)
      // "Transcribe while recording": spool to disk and feed the segmenter
      // on a 250 ms timer while the take runs. Local models (Parakeet and
      // Cohere) only, opt-in.
      if settingsModel.liveTranscription, config?.transcription.isLocalProvider == true,
         let native = config?.native {
        take?.live = LiveTake.start(takeId: takeID.uuidString.lowercased(), transcription: native.transcription,
                                    modelPath: native.modelPath, recorder: recorder)
      }
      // No start sound loaded: mute or duck now rather than after the chime.
      if ducking != .off && muteDelay == nil {
        environment.apply(ducking, takeID: takeID)
      }
      status.recordingStarted()
      hotkeys.bindTakeKeys(mode: mode, pasteOnlyModifier: settingsModel.pasteOnlyModifier)
      Log.write(String(format: "start: engine.start %.1fms, hotkey→capturing %.1fms, app=%@, input=%@, hotkey→gate %.1fms",
                       engineMs, startedAt - hotkeyAt, original?.localizedName ?? "-", recorder.inputName, gateMs)
                + (recorder.prerollSamples > 0 ? " preroll_ms=\(recorder.prerollSamples / 16)" : ""))
      // While you speak: make sure the daemon is up with the model loaded
      // (a ping when it is; a start or model load when it isn't).
      engine.trigger(.recordingStart)
    case .busy:
      Log.write("start: ignored a press while the microphone was still starting")
    case .failed(let error):
      chime.cancel()
      sounds.play(.error)
      fail("could not start recording: \(error.localizedDescription)")
    }
  }

  private func stopRecording(pasteOnly: Bool = false, interrupted: Bool = false) {
    guard var take else { return }
    // "Stop → delivered" starts here, before the engine is torn down.
    let stopAt = monotonicMs()
    take.chime.cancel()
    environment.end()
    hotkeys.unbindTakeKeys()
    if pasteOnly {
      take.pasteOnly = true
      Log.write("stop: paste only, this take will not be sent")
    }
    // Warm the tagger while the take transcribes: the cleanup step gets the
    // warm deadline instead of paying for the load.
    cleanupTagger.warmUp()
    let firstBuffer = recorder.firstBufferTime
    let samples = recorder.stop()
    // Conversion can fail while the final buffers drain during a manual stop.
    take.interrupted = interrupted || recorder.lastStopConversionFailed
    // Stop the live timer and flush the unspooled tail to the crash-recovery
    // spool without cutting a new segment after stop.
    take.live?.stop(allSamples: samples)
    let engineStopMs = monotonicMs() - stopAt
    self.take = nil
    drainPendingSoundReload()
    let recordMs = Int((stopAt - take.startedAt).rounded())
    if let firstBuffer {
      Log.write(String(format: "stop: record %dms, hotkey→first audio %.1fms, samples %d, capture stop %.1fms",
                       recordMs, firstBuffer - take.hotkeyAt, samples.count, engineStopMs))
    }
    guard !samples.isEmpty else {
      take.live?.discard()
      hotkeys.applyPending()
      sounds.play(.error)
      var line = TakeLog()
      line.add("path", "none")
      line.add("outcome", "no_audio")
      line.add("record", recordMs)
      Log.write(line.line)
      fail("No audio captured. Check the Microphone selection and try again.")
      return
    }
    hotkeys.applyPending()
    if config?.inline.processSound ?? true {
      sounds.play(.process)
    }
    status.processingStarted()
    processor.process(samples: samples, take: take, recordMs: recordMs, stopAt: stopAt,
                      pipeline: pipeline, cachedConfig: config, cachedSettings: loadedSettings)
  }

  private func cancelRecording() {
    if let audioWindow, recorder.isRecording {
      MainActor.assumeIsolated { audioWindow.close() }
      return
    }
    guard let take else { return }
    take.chime.cancel()
    environment.end()
    hotkeys.unbindTakeKeys()
    _ = recorder.stop()
    take.live?.discard()
    self.take = nil
    drainPendingSoundReload()
    sounds.play(.cancel)
    status.recordingCancelled()
    // The pill's own goodbye: a bright X (or the chosen glyph) for ~1 s.
    hud.showOutcome(.cancelled)
    Log.write("cancel: recording discarded")
    hotkeys.applyPending()
  }

  private func handleDeviceChange() {
    if let audioWindow {
      MainActor.assumeIsolated { audioWindow.stop(interrupted: true) }
      return
    }
    guard take != nil else { return }
    // An input interruption isn't a request to submit an unfinished prompt.
    Log.write("audio: input interrupted mid-recording; stopping without sending")
    stopRecording(interrupted: true)
  }

  // MARK: - Processing

  /// Shows how a take ended.
  private func finish(_ ending: TakeProcessor.Ending) {
    switch ending {
    case .interrupted:
      sounds.play(.error)
      finishProcessing(error: "Recording stopped early. Review the partial text before sending.")
    case .result(.cleared):
      sounds.play(.stop)
      finishProcessing(error: nil, note: "Voice edit left nothing to paste")
    case .result(.drafted):
      sounds.play(.stop)
      finishProcessing(error: nil, note: "Added to Scratchpad")
    case .result(.delivered(_, let sent)):
      sounds.play(.stop)
      menu.clearPermission(.keyboard)
      // A dictation just landed, so a "Recovered N into history" notice has
      // been superseded (and this take's own error clears below).
      menu.clearRecoveredNotice()
      finishProcessing(error: nil)
      if sent, status.phase == .ready { hud.showOutcome(.sent) }
    case .result(.noSpeech):
      finishProcessing(error: nil, note: "No speech detected")
      // The indicator says so itself (a settling flatline, an ellipsis or the
      // words), whether the silence gate skipped the take or the transcriber
      // heard nothing in it.
      hud.showOutcome(.noSpeech)
    case .result(.failed(let message)), .result(.pasteFailed(let message, _)):
      sounds.play(.error)
      if let notice = PermissionPolicy.notice(forFailure: message) { menu.showPermission(notice) }
      finishProcessing(error: message)
    case .result(.timedOut(let message, _)):
      sounds.play(.error)
      retries.refresh()
      finishProcessing(error: message)
    case .kept(let reason, let saved, let waitingCount, let fresh):
      if saved {
        menu.showRecovered("Saved dictations waiting (\(waitingCount)): Show in Finder", action: true)
      }
      if let fresh {
        switch KeptTakeFollowUp.decide(settingsChanged: fresh.config != config, supervisorReady: engine.isReady) {
        case .applySettings: apply(fresh.config, settings: fresh.settings)
        case .recoverNow: quit.recoverLeftovers(config: fresh.config)
        case .waitForReady: break
        }
      }
      sounds.play(.error)
      let shown = reason.prefix(1).uppercased() + reason.dropFirst()
      finishProcessing(error: shown + (saved ? " (recording saved)" : " (recording kept until Quit)"))
    case .notReady(let message):
      finishProcessing(error: message)
    }
  }

  private func finishProcessing(error: String?, note: String? = nil) {
    if let error {
      Log.write("error: \(error)")
    } else if let note {
      Log.write("note: \(note)")
    }
    status.processingFinished(error: error, recording: take != nil)
  }

  private func fail(_ message: String) {
    Log.write("error: \(message)")
    status.failed(message)
  }

  /// A ready daemon (or the finished model download) resolves the error a
  /// kept take left in the menu. Other errors (microphone access, paste) stay:
  /// only `RecoverableStatusError` decides.
  private func clearNotReadyError() {
    guard status.clearError(matching: RecoverableStatusError.isNotReady) else { return }
    Log.write("status: cleared the not-ready error now that dictation is ready")
  }

  /// Saved takes are in history now, so "… (recording saved)" is no longer true.
  private func clearRecoveredError() {
    guard status.clearError(matching: RecoverableStatusError.isResolvedByRecovery) else { return }
    Log.write("status: cleared the saved-recording error now that recovery transcribed it")
  }

  // Pin the calendar to the start of the take, including when a settings
  // reload or a lock gesture redraws the indicator after midnight.
  private func recordingStyle(_ hud: AppSettings.HUD) -> HUDStyle {
    guard let take, hud.holidayThemes else { return hud.style }
    return hud.recordingStyle(on: Date(timeIntervalSince1970: Double(take.startedEpochMs) / 1000))
  }

  private func refreshStatus() {
    hud.update(phase: status.phase, recordingStartedAt: take?.startedAt,
               enabled: settingsModel.showRecordingHUD && audioWindow == nil,
               position: settingsModel.hud.position, showTimer: settingsModel.hud.showTimer,
               style: recordingStyle(settingsModel.hud), palette: settingsModel.hud.palette,
               finish: PillFinish(settingsModel.hud),
               transcribingStyle: settingsModel.hud.transcribingStyle,
               transcribingCasing: settingsModel.hud.transcribingCasing,
               cancelStyle: settingsModel.hud.cancelStyle,
               noSpeechStyle: settingsModel.hud.noSpeechStyle,
               locked: take?.locked ?? false)
    menu.show(status, recording: take != nil || (audioWindow != nil && recorder.isRecording))
    settingsModel.recording = recordingOrStarting || status.processing > 0
  }

  // MARK: - Settings

  /// History retention for the persister, from the already-loaded settings.json.
  private func adoptPersistence(_ config: AppConfig, history: AppSettings.History) {
    // A typing-speed edit changes the estimate without writing the usage ledger.
    if settingsModel.history.typingWpm != history.typingWpm {
      MainActor.assumeIsolated { statsModel.reload() }
    }
    pipeline?.persister.adopt(config, history: history)
  }

  /// Logged once: an isolated run ignoring a model folder in real data.
  private var warnedForbiddenModel = false

  private func apply(_ config: AppConfig, settings: AppSettings) {
    if !warnedForbiddenModel {
      let configured = settings.transcription.modelPath
      let environment = settingsFile.environment
      if !configured.isEmpty, environment.isForbiddenModelPath(environment.expand(configured)) {
        warnedForbiddenModel = true
        Log.write("settings: isolated run ignores model_path \(configured) (real data); using the isolated default")
      }
    }
    let firstSettings = self.config == nil
    let hudChanged = loadedSettings.hud != settings.hud
    self.config = config
    prepareTarget(config)
    self.loadedSettings = settings
    adoptPersistence(config, history: settings.history)
    settingsModel.adopt(config)
    reloadSounds(from: config)
    showConfigStatus(config)
    // Register hotkeys before kicking off supervision/recovery so dictation is ready immediately.
    do {
      let spec = try HotkeySpec.parse(config.hotkey)
      Log.write("settings: hotkey \(spec.display), settings.json (\(config.config.source)), pipeline "
                + (config.nativePipelineBlocker.map { "takes kept (\($0))" } ?? "ready"))
      hotkeys.adoptToggle(spec) { status.clearError() }
    } catch {
      fail("hotkey \"\(config.hotkey)\": \(error)")
      hotkeys.adoptInvalidToggle()
    }
    cleanupTagger.apply(enabled: settings.cleanup.smartCleanup)
    engine.configure(config, trigger: firstSettings ? .launch : .settings)
    quit.recoverLeftovers(config: config)
    // A new edge, timer, style, palette or casing applies to the capsule already
    // on screen; a hidden or already dismissed one stays down.
    if hudChanged {
      hud.configure(position: settings.hud.position, showTimer: settings.hud.showTimer,
                    style: recordingStyle(settings.hud), palette: settings.hud.palette,
                    finish: PillFinish(settings.hud),
                    transcribingStyle: settings.hud.transcribingStyle,
                    transcribingCasing: settings.hud.transcribingCasing,
                    cancelStyle: settings.hud.cancelStyle,
                    noSpeechStyle: settings.hud.noSpeechStyle)
    }
  }

  /// Takes on settings read for a take: everything except re-registering an
  /// unchanged hotkey, which could drop a press while recording.
  private func adopt(_ fresh: AppConfig, settings: AppSettings) {
    guard fresh != config || settings != loadedSettings else { return }
    if fresh.hotkey != config?.hotkey {
      apply(fresh, settings: settings)
      return
    }
    let pipelineChanged = fresh.nativePipelineBlocker != config?.nativePipelineBlocker
    let hudChanged = settings.hud != loadedSettings.hud
    if fresh.config != config?.config { showConfigStatus(fresh) }
    config = fresh
    prepareTarget(fresh)
    loadedSettings = settings
    adoptPersistence(fresh, history: settings.history)
    settingsModel.adopt(fresh)
    engine.configure(fresh, trigger: .settings)
    reloadSounds(from: fresh)
    quit.recoverLeftovers(config: fresh)
    if pipelineChanged {
      Log.write("settings: pipeline " + (fresh.nativePipelineBlocker.map { "takes kept (\($0))" } ?? "ready"))
    }
    if hudChanged {
      hud.configure(position: settings.hud.position, showTimer: settings.hud.showTimer,
                    style: recordingStyle(settings.hud), palette: settings.hud.palette,
                    finish: PillFinish(settings.hud),
                    transcribingStyle: settings.hud.transcribingStyle,
                    transcribingCasing: settings.hud.transcribingCasing,
                    cancelStyle: settings.hud.cancelStyle,
                    noSpeechStyle: settings.hud.noSpeechStyle)
    }
  }

  /// Warns in the menu (and log) while settings.json doesn't parse.
  private func showConfigStatus(_ config: AppConfig) {
    let status = config.config
    guard let error = status.error else {
      menu.showConfigWarning(nil)
      return
    }
    let using = status.source == "last_good"
      ? "using the last valid settings"
      : "using defaults, paste without sending"
    let what = "settings.json invalid"
    menu.showConfigWarning("⚠︎ \(what): \(using)")
    Log.write("settings: \(what) (\(error)); \(using)")
  }

  // MARK: - Other

  private func toggleStartAtLogin() {
    do {
      try LoginItem.toggle()
      Log.write("login: start at login \(LoginItem.text(LoginItem.status))")
      settingsModel.showConfirmation("Start at Login: \(LoginItem.text(LoginItem.status))")
    } catch {
      Log.write("login: could not change start at login: \(error.localizedDescription)")
      fail("could not change Start at Login: \(error.localizedDescription)")
      settingsModel.finished(error: error.localizedDescription)
    }
    menu.showLogin(LoginItem.status)
  }

  private func prepareTarget(_ config: AppConfig) {
    guard StartingRoute.needsCapture(config.inline.pasteTarget), !AppRuntimePaths.isolated else {
      T3Capture.shutdown()
      return
    }
    if let app = NSWorkspace.shared.frontmostApplication { T3Capture.warm(app) }
  }

  /// Remembers the last active app other than Khuluma (see `startRecording`).
  private func trackExternalApps() {
    if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid() {
      lastExternalApp = front
    }
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] note in
      guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
            app.processIdentifier != getpid() else { return }
      self?.lastExternalApp = app
      if StartingRoute.needsCapture(self?.config?.inline.pasteTarget), !AppRuntimePaths.isolated {
        T3Capture.warm(app)
      }
    }
  }

  private func showStats(settings: Bool = false) {
    MainActor.assumeIsolated {
      // The window is open: a completion notice about History has been acted on.
      menu.clearRecoveredNotice()
      let window = statsWindow ?? StatsWindowController(
        model: statsModel, settings: settingsModel)
      statsWindow = window
      // History is on screen with the notice: the notice has done its job.
      window.onShowHistory = { [weak self] in self?.menu.clearRecoveredNotice() }
      window.historyModel.fileService = quickAction
      window.historyModel.retentionProvider = { [weak self] in
        self?.loadedSettings.history.retentionDays ?? 7
      }
      // Captured here, read off main; rewired on each show.
      let pipeline = self.pipeline
      window.historyModel.transcribeAgain = { wav in
        pipeline?.transcribeAgain(wav) ?? .failed("Khuluma is still starting")
      }
      settingsModel.loginStatus = LoginItem.status
      window.show(settings: settings)
    }
  }

  /// Sounds are preloaded, so a file replaced in the folder under the same
  /// name is only picked up by reloading — never while a take is recording
  /// (the players are swapped under the take's feet); it happens at take end.
  private var soundsReloadPending = false

  private func reloadSounds(from config: AppConfig) {
    guard take == nil else {
      soundsReloadPending = true
      return
    }
    sounds.load(from: config)
    soundsReloadPending = false
  }

  /// A deferred reload (or a file changed while the app was inactive).
  private func drainPendingSoundReload() {
    guard soundsReloadPending, let config else { return }
    reloadSounds(from: config)
  }

  func applicationDidBecomeActive(_ notification: Notification) {
    if let config { reloadSounds(from: config) }
  }

  /// One key from Settings. A new toggle shortcut is bound before it is
  /// saved (and the old one restored if the save fails); it can't take over
  /// the hold-to-talk or paste-last key.
  private func saveSetting(_ key: String, value: String) {
    var previousToggle: HotkeySpec?
    settingsFile.save(prepare: {
      guard key == "app.hotkey" else { return true }
      if let conflict = hotkeys.toggleConflict(value) {
        settingsModel.finished(error: conflict)
        return false
      }
      do {
        previousToggle = try hotkeys.bindToggleForSave(value, configured: config?.hotkey)
        return true
      } catch {
        settingsModel.finished(error: error.localizedDescription)
        return false
      }
    }, rollback: { [weak self] in
      if let previousToggle { self?.hotkeys.registerToggle(previousToggle) }
    }) { _ = try $0.set(key, value: value) }
  }
}

/// Runs `work` once on the main thread from the run loop, in the common
/// modes (AppKit adds its modal-panel mode, used while it waits for a
/// terminate reply), never from inside a main-queue drain.
func onMainRunLoop(_ work: @escaping () -> Void) {
  let main = CFRunLoopGetMain()
  CFRunLoopPerformBlock(main, CFRunLoopMode.commonModes.rawValue, work)
  CFRunLoopWakeUp(main)
}
