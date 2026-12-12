import AppKit
import KhulumaCore

/// Dictation settings come from settings.json; app presentation uses private defaults.
final class SettingsModel: ObservableObject {
  @Published private(set) var config: AppConfig?
  @Published private(set) var appTheme: AppTheme
  @Published private(set) var iconTheme: StatusIconTheme
  @Published private(set) var pasteOnlyModifier: PasteOnlyModifier
  @Published private(set) var menuFigures: MenuFigures
  @Published private(set) var menuShowsWeek: Bool
  @Published private(set) var dockIconPreference: DockIconPreference
  /// Hold-to-talk's own shortcut, "" = off (Settings › Dictation).
  @Published private(set) var holdHotkey: String
  /// Re-paste the newest dictation, "" = off (Settings › Recording).
  @Published private(set) var pasteLastHotkey: String
  /// Other audio while recording: off, ducked or muted (Settings › Recording).
  @Published private(set) var audioDucking: AudioDucking
  /// Cancels a recording take, "" = off (Settings › Recording).
  @Published private(set) var cancelHotkey: String
  /// A hold-key double-tap starts a hands-free take. Off by default.
  @Published private(set) var holdDoubleTapLock: Bool
  @Published private(set) var sidebarCollapsed: Bool
  @Published private(set) var voiceEditing: Bool
  @Published private(set) var developerMode: Bool
  @Published private(set) var scratchpadEnabled: Bool
  @Published private(set) var learnCorrections: Bool
  /// Drops takes with no speech before transcription. Off by default.
  @Published private(set) var silenceGate: Bool
  /// Reads on-screen names as spelling hints (local only). Off by default.
  @Published private(set) var screenContextHints: Bool
  /// Smart cleanup's local tagger model: not installed, downloading, ready.
  @Published private(set) var cleanupState: CleanupTaggerModelState = .off
  @Published private(set) var keepAwakeWhileRecording: Bool
  @Published private(set) var showRecordingHUD: Bool
  @Published private(set) var liveTranscription: Bool
  /// Experiments: run the microphone between takes for a 0.5 s pre-roll. Off by default.
  @Published private(set) var keepMicReady: Bool
  /// The chosen input (nil = System Default), as UID and the name it had.
  @Published private(set) var microphone: AudioInput?
  /// Connected inputs, from CoreAudio or sample data in previews.
  @Published private(set) var audioInputs = AudioInputs()
  /// The chosen device the recorder couldn't use (takes use the default).
  @Published private(set) var unusableMicrophoneUID: String?
  @Published var saving = false
  @Published var recording = false
  /// The footer's line: a confirmation clears itself after a moment, an
  /// error stays until a newer status replaces it.
  @Published private(set) var message: String?
  @Published private(set) var failed = false
  /// `message` and `failed`, as state that knows which is a confirmation.
  private var status = TransientStatus()
  /// The pending auto-clear for a confirmation.
  private var statusClear: DispatchWorkItem?
  @Published var loginStatus = LoginItem.status
  /// The Settings tab's page. Kept here so it survives tab switches; not saved.
  @Published var search = ""
  @Published var openDetails: Set<String> = []
  @Published var page: SettingsPage = .recording {
    didSet { clearKeyDrafts(); openDetails.removeAll() }
  }
  /// Where the ElevenLabs key was found (never the key itself).
  @Published private(set) var keySource: ScribeCredential.Source?
  /// What is typed in the API key field; cleared on save.
  @Published var keyDraft = ""
  @Published var cloudKeyDraft = ""
  @Published private(set) var cloudKeyAvailable = false
  @Published private(set) var cloudCleanupEnabled: Bool
  private let cloudCredential = CloudCleanupCredential()
  private var cloudKeyCheck = 0
  var credential = ScribeCredential()
  var onSave: (String, String) -> Void = { _, _ in }
  var onReload: () -> Void = {}
  var onToggleLogin: () -> Void = {}
  var onDockIconPreferenceChange: (DockIconPreference) -> Void = { _ in }
  var onShortcutRecordingChange: (Bool) -> Void = { _ in }
  var onAppThemeChange: (AppTheme) -> Void = { _ in }
  var onIconThemeChange: (StatusIconTheme) -> Void = { _ in }
  /// Runs after the hold-to-talk shortcut changes (re-register it).
  var onHoldHotkeyChange: () -> Void = {}
  var onPasteLastHotkeyChange: () -> Void = {}
  /// Runs after a While-recording preference changes (e.g. hide the HUD).
  var onWhileRecordingChange: () -> Void = {}
  /// Runs after "Keep microphone ready" changes (start or stop the idle engine).
  var onKeepMicReadyChange: () -> Void = {}
  /// Smart cleanup: install the model now, or release it when turned off.
  var onSetSmartCleanup: (Bool) -> Void = { _ in }
  /// Retry a failed tagger model download.
  var onDownloadCleanupModel: () -> Void = {}
  /// Each runs when anything the Microphone row shows changes.
  private var microphoneObservers: [() -> Void] = []
  /// Each runs only when the choice or the connected inputs change (the
  /// recorder), never for its own fallback report, so they can't loop.
  private var microphoneChoiceObservers: [() -> Void] = []
  var onOpenLog: () -> Void = { NSWorkspace.shared.open(Log.fileURL) }
  var onOpenConfig: () -> Void = {}
  /// Shows the window's Vocabulary tab.
  var onManageVocabulary: () -> Void = {}
  var onLoadVocabulary: () throws -> VocabularySnapshot = { throw SettingsModel.NotReady() }
  var onSaveVocabulary: (VocabularySnapshot) throws -> VocabularySnapshot = { _ in throw SettingsModel.NotReady() }
  /// The vocabulary isn't wired up yet (the app is still starting).
  struct NotReady: Error, LocalizedError {
    var errorDescription: String? { "Khuluma is still starting." }
  }

  /// The configured `audio.sounds` section, refreshed when a config is
  /// adopted — never read from disk on the render path.
  @Published private(set) var configuredSounds = AppSettings.Sounds()
  /// How `configuredSounds` is obtained (the store, once per adopt).
  var soundsProvider: () -> AppSettings.Sounds = { AppSettings.Sounds() }
  func refreshConfiguredSounds() { configuredSounds = soundsProvider() }
  /// settings.json `history` (retention), refreshed when a config is adopted.
  @Published private(set) var history = AppSettings.History()
  var historyProvider: () -> AppSettings.History = { AppSettings.History() }
  /// settings.json `hud`: the indicator's edge and its timer, refreshed when
  /// a config is adopted.
  @Published private(set) var hud = AppSettings.HUD()
  var hudProvider: () -> AppSettings.HUD = { AppSettings.HUD() }
  /// `~` expansion, as the sound resolver applies it.
  var expandSoundPath: (String) -> String = { $0 }
  /// Sets an event's path and enabled in one write (wired in AppController).
  var onSaveSound: (_ event: String, _ path: String, _ enabled: Bool) -> Void = { _, _, _ in }
  /// Writes the whole per-app rule list in one write.
  var onSaveAppRules: ([AppSettings.AppRule]) -> Void = { _ in }
  /// The per-app rules, from the resolved config.
  var appRules: [AppSettings.AppRule] { config?.inline.appRules ?? [] }
  func saveAppRules(_ rules: [AppSettings.AppRule]) {
    guard editable else { return }
    saving = true
    clearStatusMessage()
    onSaveAppRules(rules)
  }
  /// Where the user's own sound files live (`<support>/sounds`).
  var soundsDirectory: URL { SoundLibrary.standard.directory }
  /// Plays a row's selected sound once, independent of the master switch.
  let soundPreview = SoundPreview()
  /// The configured sound for an event, as the page needs it.
  func configuredSound(_ event: String) -> AppSettings.Sound { configuredSounds.sound(event) }
  func saveSound(event: String, path: String, enabled: Bool) {
    guard editable else { return }
    saving = true
    clearStatusMessage()
    onSaveSound(event, path, enabled)
  }
  var onValidateVocabulary: (Data) throws -> VocabularySheet = { try VocabularySheet.decode($0) }
  var onLoadRecentDictations: () throws -> [String] = { [] }
  var preview = false

  private let defaults: UserDefaults
  private let isolated: Bool
  private static let appThemeKey = "appTheme"
  private static let iconThemeKey = "statusIconTheme"
  private static let pasteOnlyModifierKey = "pasteOnlyModifier"
  private static let menuFiguresKey = "menuFigures"
  private static let menuShowsWeekKey = "menuShowsWeek"
  private static let microphoneUIDKey = "microphoneUID"
  private static let microphoneNameKey = "microphoneName"
  private static let holdHotkeyKey = "holdHotkey"
  private static let pasteLastHotkeyKey = "pasteLastHotkey"
  /// The older Bool, read only as the fallback for `audioDucking`.
  private static let legacyMuteKey = "muteWhileRecording"
  private static let audioDuckingKey = "audioDucking"
  private static let cancelHotkeyKey = "cancelHotkey"
  private static let holdDoubleTapLockKey = "holdDoubleTapLock"
  private static let silenceGateKey = "silenceGate"
  private static let screenContextHintsKey = "screenContextHints"
  private static let keepAwakeWhileRecordingKey = "keepAwakeWhileRecording"
  private static let showRecordingHUDKey = "showRecordingHUD"
  private static let liveTranscriptionKey = "liveTranscription"
  private static let keepMicReadyKey = "keepMicReady"

  init(defaults: UserDefaults = AppRuntimePaths.defaults, isolated: Bool = AppRuntimePaths.isolated) {
    self.defaults = defaults
    self.isolated = isolated
    cloudCleanupEnabled = CloudCleanupPreference.isEnabled(in: defaults, isolated: isolated)
    appTheme = AppTheme(storedValue: defaults.string(forKey: Self.appThemeKey))
    iconTheme = StatusIconTheme(storedValue: defaults.string(forKey: Self.iconThemeKey))
    pasteOnlyModifier = PasteOnlyModifier(storedValue: defaults.string(forKey: Self.pasteOnlyModifierKey))
    menuFigures = MenuFigures(storedValue: defaults.string(forKey: Self.menuFiguresKey))
    menuShowsWeek = defaults.object(forKey: Self.menuShowsWeekKey) as? Bool ?? true
    dockIconPreference = DockIconPreference(defaults: defaults)
    holdHotkey = defaults.string(forKey: Self.holdHotkeyKey) ?? ""
    pasteLastHotkey = defaults.string(forKey: Self.pasteLastHotkeyKey) ?? ""
    audioDucking = AudioDucking.stored(defaults.string(forKey: Self.audioDuckingKey),
                                       legacyMute: defaults.bool(forKey: Self.legacyMuteKey))
    cancelHotkey = defaults.string(forKey: Self.cancelHotkeyKey) ?? ""
    holdDoubleTapLock = defaults.bool(forKey: Self.holdDoubleTapLockKey)
    sidebarCollapsed = defaults.bool(forKey: "sidebarCollapsed")
    voiceEditing = defaults.bool(forKey: "voiceEditing")
    developerMode = defaults.bool(forKey: "developerMode")
    scratchpadEnabled = defaults.bool(forKey: "scratchpadEnabled")
    learnCorrections = defaults.bool(forKey: "learnCorrections")
    silenceGate = defaults.bool(forKey: Self.silenceGateKey)
    screenContextHints = defaults.bool(forKey: Self.screenContextHintsKey)
    keepAwakeWhileRecording = defaults.bool(forKey: Self.keepAwakeWhileRecordingKey)
    showRecordingHUD = defaults.bool(forKey: Self.showRecordingHUDKey)
    liveTranscription = defaults.bool(forKey: Self.liveTranscriptionKey)
    keepMicReady = defaults.bool(forKey: Self.keepMicReadyKey)
    microphone = defaults.string(forKey: Self.microphoneUIDKey).map {
      AudioInput(uid: $0, name: defaults.string(forKey: Self.microphoneNameKey) ?? "Chosen microphone")
    }
  }

  var editable: Bool { config != nil && !saving && !recording }
  var provider: String { config?.transcription.provider ?? "parakeet" }
  /// Whether takes run on this Mac (Parakeet or Cohere), so the live
  /// transcription opt-in applies.
  var isLocalProvider: Bool { TranscriptionSettings.isLocalProvider(provider) }
  func adopt(_ config: AppConfig) {
    if self.config?.transcription.provider != config.transcription.provider { clearKeyDrafts() }
    self.config = config
    refreshConfiguredSounds()
    history = historyProvider()
    hud = hudProvider()
    refreshKeySource()
  }

  func clearKeyDrafts() {
    keyDraft = ""
    cloudKeyDraft = ""
  }

  var cloudCleanupAvailable: Bool { !preview && !isolated }

  // Only check the Keychain when the Cloud page opens. A late result
  // must never override a subsequent save or removal.
  func refreshCloudKey() {
    guard cloudCleanupAvailable else { return }
    cloudKeyCheck += 1
    let check = cloudKeyCheck
    let credential = cloudCredential
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let available = credential.read() != nil
      DispatchQueue.main.async {
        guard let self, self.cloudKeyCheck == check else { return }
        self.cloudKeyAvailable = available
      }
    }
  }

  func setCloudCleanup(_ enabled: Bool) {
    guard cloudCleanupAvailable, !enabled || cloudKeyAvailable else { return }
    CloudCleanupPreference.setEnabled(enabled, in: defaults)
    cloudCleanupEnabled = enabled
  }

  func saveCloudKey() {
    guard cloudCleanupAvailable else { return }
    let typed = cloudKeyDraft
    cloudKeyDraft = ""
    // A replacement key also needs fresh consent before first use.
    setCloudCleanup(false)
    do {
      try cloudCredential.save(typed)
      cloudKeyCheck += 1
      cloudKeyAvailable = true
      showConfirmation("OpenAI key saved. Turn on cloud cleanup to use it.")
    } catch {
      showError(error.localizedDescription)
    }
  }

  func removeCloudKey() {
    guard cloudCleanupAvailable else { return }
    cloudKeyDraft = ""
    setCloudCleanup(false)
    do {
      try cloudCredential.remove()
      cloudKeyCheck += 1
      cloudKeyAvailable = false
      showConfirmation("OpenAI key removed")
    } catch {
      showError(error.localizedDescription)
    }
  }

  /// Presence and place only; the key is not kept.
  func refreshKeySource() {
    guard !preview else { return }
    let credential = self.credential
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let source = credential.source
      DispatchQueue.main.async { self?.keySource = source }
    }
  }

  func saveKey() {
    guard !preview else { return }
    let typed = keyDraft
    keyDraft = ""  // cleared whether or not the save works
    do {
      try credential.save(typed)
      refreshKeySource()
      onReload()
    } catch {
      finished(error: error.localizedDescription)
    }
  }

  func removeKey() {
    guard !preview else { return }
    do {
      try credential.removeStored()
      refreshKeySource()
      onReload()
    } catch {
      finished(error: error.localizedDescription)
    }
  }

  func selectAppTheme(_ theme: AppTheme) {
    guard theme != appTheme else { return }
    appTheme = theme
    if !preview || isolated { defaults.set(theme.rawValue, forKey: Self.appThemeKey) }
    onAppThemeChange(theme)
  }

  func selectIconTheme(_ theme: StatusIconTheme) {
    guard iconTheme != theme else { return }
    iconTheme = theme
    // Snapshot previews must not write to the daily app's preferences.
    if !preview || isolated { defaults.set(theme.rawValue, forKey: Self.iconThemeKey) }
    onIconThemeChange(theme)
  }

  /// Read when each take starts, so a change applies from the next take.
  /// The paste-only combination (toggle + modifier) is derived, so refuse a
  /// change whose combo would collide with the paste-last shortcut.
  func selectPasteOnlyModifier(_ modifier: PasteOnlyModifier) {
    if let toggle = try? HotkeySpec.parse(config?.hotkey ?? ""),
       let combo = modifier.stopShortcut(for: toggle),
       let last = try? HotkeySpec.parse(pasteLastHotkey), combo == last {
      showError("\(combo.display) is your paste-last-dictation shortcut; clear it or choose another modifier")
      return
    }
    if let toggle = try? HotkeySpec.parse(config?.hotkey ?? ""),
       let combo = modifier.stopShortcut(for: toggle),
       let cancel = try? HotkeySpec.parse(cancelHotkey), combo == cancel {
      showError("\(combo.display) is your cancel-recording shortcut; clear it or choose another modifier")
      return
    }
    pasteOnlyModifier = modifier
    clearStatusMessage()
    if !preview || isolated { defaults.set(modifier.rawValue, forKey: Self.pasteOnlyModifierKey) }
  }

  func selectMenuFigures(_ figures: MenuFigures) {
    menuFigures = figures
    if !preview || isolated { defaults.set(figures.rawValue, forKey: Self.menuFiguresKey) }
  }

  func setMenuShowsWeek(_ shows: Bool) {
    menuShowsWeek = shows
    if !preview || isolated { defaults.set(shows, forKey: Self.menuShowsWeekKey) }
  }

  func setShowDockIcon(_ on: Bool) {
    let preference: DockIconPreference = on ? .always : .whileWindowOpen
    guard dockIconPreference != preference else { return }
    dockIconPreference = preference
    if !preview || isolated { preference.save(to: defaults) }
    onDockIconPreferenceChange(preference)
  }

  var microphoneChoice: MicrophoneChoice {
    MicrophoneChoice(stored: microphone, inputs: audioInputs, unusableUID: unusableMicrophoneUID)
  }

  func observeMicrophone(_ observer: @escaping () -> Void) { microphoneObservers.append(observer) }
  func observeMicrophoneChoice(_ observer: @escaping () -> Void) { microphoneChoiceObservers.append(observer) }

  /// From the recorder: the chosen device failed (its UID) or works again (nil).
  func reportMicrophoneFallback(_ uid: String?) {
    guard unusableMicrophoneUID != uid else { return }
    unusableMicrophoneUID = uid
    microphoneObservers.forEach { $0() }
  }

  private func microphoneChanged() {
    microphoneChoiceObservers.forEach { $0() }
    microphoneObservers.forEach { $0() }
  }

  /// Nil chooses System Default. Applies from the next take, never mid-take.
  func selectMicrophone(_ input: AudioInput?) {
    // Choosing the same device again retries one that failed.
    guard microphone != input || (input != nil && input?.uid == unusableMicrophoneUID) else { return }
    microphone = input
    if !preview || isolated {
      if let input {
        defaults.set(input.uid, forKey: Self.microphoneUIDKey)
        defaults.set(input.name, forKey: Self.microphoneNameKey)
      } else {
        defaults.removeObject(forKey: Self.microphoneUIDKey)
        defaults.removeObject(forKey: Self.microphoneNameKey)
      }
    }
    microphoneChanged()
  }

  /// Picks by UID from the options shown (connected or the stored one).
  func selectMicrophone(uid: String?) {
    guard let uid else { selectMicrophone(nil); return }
    if let input = audioInputs.devices.first(where: { $0.uid == uid }) ?? (microphone?.uid == uid ? microphone : nil) {
      selectMicrophone(input)
    }
  }

  func adoptAudioInputs(_ inputs: AudioInputs) {
    guard audioInputs != inputs else { return }
    audioInputs = inputs
    // Keep the stored name current while the device is connected.
    if let microphone, let connected = inputs.devices.first(where: { $0.uid == microphone.uid }),
       connected.name != microphone.name {
      self.microphone = connected
      if !preview || isolated { defaults.set(connected.name, forKey: Self.microphoneNameKey) }
    }
    microphoneChanged()
  }

  /// The paste-only shortcut for the current hotkey, if it can be bound.
  var pasteOnlyShortcut: HotkeySpec? {
    (try? HotkeySpec.parse(config?.hotkey ?? "")).flatMap { pasteOnlyModifier.stopShortcut(for: $0) }
  }

  /// "" turns hold-to-talk off. A shortcut that can't be used keeps the old
  /// one and says why in the footer.
  func setHoldHotkey(_ text: String) {
    if !text.isEmpty, let new = try? HotkeySpec.parse(text),
       let last = try? HotkeySpec.parse(pasteLastHotkey), new == last {
      showError("\(last.display) is your paste-last-dictation shortcut; clear it or choose another")
      return
    }
    switch HoldPolicy.hotkey(text, toggle: try? HotkeySpec.parse(config?.hotkey ?? ""), pasteOnly: pasteOnlyShortcut,
                             cancel: try? HotkeySpec.parse(cancelHotkey)) {
    case .refused(let reason):
      showError(reason)
    case .ok:
      holdHotkey = text
      clearStatusMessage()
      if !preview || isolated { defaults.set(text, forKey: Self.holdHotkeyKey) }
      onHoldHotkeyChange()
    }
  }

  /// "" turns the re-paste shortcut off. It can't take over the toggle,
  /// hold-to-talk, paste-only or cancel shortcuts.
  func setPasteLastHotkey(_ text: String) {
    if !text.isEmpty, let new = try? HotkeySpec.parse(text) {
      let clashes: [(HotkeySpec?, String)] = [
        (try? HotkeySpec.parse(config?.hotkey ?? ""), "dictation"),
        (try? HotkeySpec.parse(holdHotkey), "hold-to-talk"),
        (pasteOnlyShortcut, "paste-without-sending"),
        (try? HotkeySpec.parse("ctrl+escape"), "cancel"),
        (try? HotkeySpec.parse(cancelHotkey), "cancel-recording"),
      ]
      for (other, what) in clashes where other == new {
        showError("\(new.display) is your \(what) shortcut; clear it or choose another")
        return
      }
    }
    pasteLastHotkey = text
    clearStatusMessage()
    if !preview || isolated { defaults.set(text, forKey: Self.pasteLastHotkeyKey) }
    onPasteLastHotkeyChange()
  }

  /// "" turns the cancel shortcut off. Bound only while a take records, so
  /// a change applies from the next take. It can't take over another shortcut.
  func setCancelHotkey(_ text: String) {
    switch HoldPolicy.cancelHotkey(text, toggle: try? HotkeySpec.parse(config?.hotkey ?? ""),
                                   hold: try? HotkeySpec.parse(holdHotkey),
                                   pasteLast: try? HotkeySpec.parse(pasteLastHotkey),
                                   pasteOnly: pasteOnlyShortcut) {
    case .refused(let reason):
      showError(reason)
    case .ok:
      cancelHotkey = text
      clearStatusMessage()
      if !preview || isolated { defaults.set(text, forKey: Self.cancelHotkeyKey) }
    }
  }

  /// Read when each hold press starts a take.
  func setHoldDoubleTapLock(_ on: Bool) {
    holdDoubleTapLock = on
    if !preview || isolated { defaults.set(on, forKey: Self.holdDoubleTapLockKey) }
  }

  /// Read when each take starts, so a change applies from the next take.
  func selectAudioDucking(_ mode: AudioDucking) {
    audioDucking = mode
    if !preview || isolated { defaults.set(mode.rawValue, forKey: Self.audioDuckingKey) }
  }

  /// Read when each take starts, so a change applies from the next take.
  func reloadHelperPreferences() {
    defaults.synchronize()
    voiceEditing = defaults.bool(forKey: "voiceEditing")
    liveTranscription = defaults.bool(forKey: Self.liveTranscriptionKey)
    keepAwakeWhileRecording = defaults.bool(forKey: Self.keepAwakeWhileRecordingKey)
    let visible = defaults.bool(forKey: Self.showRecordingHUDKey)
    if visible != showRecordingHUD {
      showRecordingHUD = visible
      onWhileRecordingChange()
    }
  }

  func setVoiceEditing(_ on: Bool) {
    voiceEditing = on
    if !preview || isolated { defaults.set(on, forKey: "voiceEditing") }
  }

  func setSidebarCollapsed(_ on: Bool) {
    sidebarCollapsed = on
    if !preview || isolated { defaults.set(on, forKey: "sidebarCollapsed") }
  }

  func setDeveloperMode(_ on: Bool) {
    developerMode = on
    if !preview || isolated { defaults.set(on, forKey: "developerMode") }
  }

  func setScratchpadEnabled(_ on: Bool) {
    scratchpadEnabled = on
    if !preview || isolated { defaults.set(on, forKey: "scratchpadEnabled") }
  }

  func setLearnCorrections(_ on: Bool) {
    learnCorrections = on
    if !preview || isolated { defaults.set(on, forKey: "learnCorrections") }
    if !on && !preview { CorrectionLearner.cancel(clearSuggestions: true) }
  }

  func setSilenceGate(_ on: Bool) {
    silenceGate = on
    if !preview || isolated { defaults.set(on, forKey: Self.silenceGateKey) }
  }

  /// Read when each take starts, so a change applies from the next take.
  func setScreenContextHints(_ on: Bool) {
    screenContextHints = on
    if !preview || isolated { defaults.set(on, forKey: Self.screenContextHintsKey) }
  }

  /// Smart cleanup as settings.json has it (off when the key is absent).
  var smartCleanup: Bool { config?.cleanup.smartCleanupEnabled ?? false }

  /// Smart cleanup: saved like every other cleanup option, and handed to the
  /// service at once so the model downloads (or is released) now, not at the
  /// next take.
  func setSmartCleanup(_ on: Bool) {
    onSetSmartCleanup(on)
    save("clean.smart_cleanup", on ? "true" : "false")
  }

  /// Retry the tagger model download after a failure.
  func downloadCleanupModel() {
    onDownloadCleanupModel()
  }

  /// The service's model state, for the row's dependent lines.
  func adoptCleanupState(_ state: CleanupTaggerModelState) {
    guard cleanupState != state else { return }
    cleanupState = state
  }

  /// Applied at once: the idle engine starts or stops.
  func setKeepMicReady(_ on: Bool) {
    keepMicReady = on
    if !preview || isolated { defaults.set(on, forKey: Self.keepMicReadyKey) }
    onKeepMicReadyChange()
  }

  func setKeepAwakeWhileRecording(_ on: Bool) {
    keepAwakeWhileRecording = on
    if !preview || isolated { defaults.set(on, forKey: Self.keepAwakeWhileRecordingKey) }
  }

  func setShowRecordingHUD(_ on: Bool) {
    showRecordingHUD = on
    if !preview || isolated { defaults.set(on, forKey: Self.showRecordingHUDKey) }
    onWhileRecordingChange()
  }

  /// Read when each take starts, so a change applies from the next take.
  func setLiveTranscription(_ on: Bool) {
    liveTranscription = on
    if !preview || isolated { defaults.set(on, forKey: Self.liveTranscriptionKey) }
  }

  func save(_ key: String, _ value: String) {
    guard editable else { return }
    saving = true
    clearStatusMessage()
    onSave(key, value)
  }

  /// Ends a save: `error` stays in the footer, otherwise `confirmation` shows
  /// for `TransientStatus.confirmationDuration`.
  func finished(error: String? = nil, confirmation: String = "Settings saved") {
    saving = false
    if let error {
      showError(error)
    } else {
      showConfirmation(confirmation)
    }
  }

  /// Shows a confirmation that clears itself after a moment.
  func showConfirmation(_ text: String) {
    cancelStatusClear()
    status.confirm(text)
    publishStatus()
    scheduleStatusClear()
  }

  /// Shows an error, which stays until a newer status replaces it.
  func showError(_ text: String) {
    cancelStatusClear()
    status.fail(text)
    publishStatus()
  }

  /// Drops the footer's line at once: a save started, or the setting it
  /// complained about now reads right.
  func clearStatusMessage() {
    cancelStatusClear()
    status.clear()
    publishStatus()
  }

  /// Clears the confirmation after its moment, unless a newer status or an
  /// error came first. Main thread only.
  private func scheduleStatusClear() {
    let generation = status.generation
    let clear = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.statusClear = nil
      guard self.status.clearIfCurrent(generation) else { return }
      self.publishStatus()
    }
    statusClear = clear
    DispatchQueue.main.asyncAfter(deadline: .now() + TransientStatus.confirmationDuration, execute: clear)
  }

  /// Stops any pending auto-clear, so a timer started for an older
  /// confirmation can never clear a newer status or error.
  private func cancelStatusClear() {
    statusClear?.cancel()
    statusClear = nil
    status.invalidate()
  }

  private func publishStatus() {
    if message != status.text { message = status.text }
    if failed != status.isError { failed = status.isError }
  }
}
