import Foundation
import KhulumaProtocol

/// The app's settings, stored as `settings.json` in the app folder
/// (`AppRuntimePaths.support`). Every field has a default, so a missing key
/// means "default". Unknown keys in the file are kept by `SettingsStore`.
public struct AppSettings: Codable, Equatable, Sendable {
  public static let schemaVersion = 1
  public static let fileName = "settings.json"
  public static let soundEvents = ["start", "stop", "process", "error", "cancel"]
  /// The transcription providers `transcription.provider` accepts: two that
  /// run on this Mac (through khulumad) and the cloud one.
  public static let providers = ["parakeet", "cohere", "elevenlabs"]

  public struct Sound: Codable, Equatable, Sendable {
    public var enabled = true
    /// "" = the bundled default `<event>.wav`; else an absolute path (a
    /// leading `~` expands to the home folder).
    public var path = ""
    public init(enabled: Bool = true, path: String = "") { self.enabled = enabled; self.path = path }
    public init(from d: Decoder) throws {
      let c = try d.container(keyedBy: CodingKeys.self)
      enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
      path = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
    }
  }

  public struct Sounds: Codable, Equatable, Sendable {
    /// The master switch.
    public var enabled = true
    public var events: [String: Sound] = Dictionary(uniqueKeysWithValues: AppSettings.soundEvents.map { ($0, Sound()) })
    public init() {}

    public func sound(_ event: String) -> Sound { events[event] ?? Sound() }

    struct Key: CodingKey {
      var stringValue: String
      var intValue: Int? { nil }
      init(stringValue: String) { self.stringValue = stringValue }
      init?(intValue: Int) { nil }
    }

    public init(from d: Decoder) throws {
      let c = try d.container(keyedBy: Key.self)
      enabled = try c.decodeIfPresent(Bool.self, forKey: Key(stringValue: "enabled")) ?? true
      for event in AppSettings.soundEvents {
        events[event] = try c.decodeIfPresent(Sound.self, forKey: Key(stringValue: event)) ?? Sound()
      }
    }

    public func encode(to e: Encoder) throws {
      var c = e.container(keyedBy: Key.self)
      try c.encode(enabled, forKey: Key(stringValue: "enabled"))
      for event in AppSettings.soundEvents { try c.encode(sound(event), forKey: Key(stringValue: event)) }
    }
  }

  /// Each omitted choice inherits its global setting independently.
  public struct AppRule: Codable, Equatable, Sendable {
    public var bundleID: String
    public var name: String
    public var autosend: Bool?
    public var spokenFormatting: Bool?
    public init(bundleID: String, name: String, autosend: Bool? = nil, spokenFormatting: Bool? = nil) {
      self.bundleID = bundleID
      self.name = name
      self.autosend = autosend
      self.spokenFormatting = spokenFormatting
    }
    enum CodingKeys: String, CodingKey {
      case bundleID = "bundle_id"
      case name, autosend
      case spokenFormatting = "spoken_formatting"
    }
  }

  /// Rules with a real, unique bundle id (case-insensitive), capped at 100.
  public static func sanitizedAppRules(_ rules: [AppRule]) -> [AppRule] {
    var seen = Set<String>()
    var out: [AppRule] = []
    for rule in rules where !rule.bundleID.isEmpty {
      guard seen.insert(rule.bundleID.lowercased()).inserted else { continue }
      out.append(rule)
      if out.count == 100 { break }
    }
    return out
  }

  public struct Inline: Codable, Equatable, Sendable {
    public var autosend = true
    /// enter, ctrl_j or cmd_enter.
    public var sendMode = "enter"
    /// current, restore or locked.
    public var pasteTarget = "current"
    public var processSound = true
    public var activateDelayMs = 90
    public var sendDelayMs = 35
    /// Put back what was on the clipboard after a successful paste.
    public var restoreClipboard = false
    /// Per-app auto-send rules, matching the pasted-into app's bundle id.
    public var appRules: [AppRule] = []
    public init() {}

    enum CodingKeys: String, CodingKey {
      case autosend
      case sendMode = "send_mode"
      case pasteTarget = "paste_target"
      case processSound = "process_sound"
      case activateDelayMs = "activate_delay_ms"
      case sendDelayMs = "send_delay_ms"
      case restoreClipboard = "restore_clipboard"
      case appRules = "app_rules"
    }

    public init(from d: Decoder) throws {
      let c = try d.container(keyedBy: CodingKeys.self)
      autosend = try c.decodeIfPresent(Bool.self, forKey: .autosend) ?? true
      sendMode = AppSettings.normalizedSendMode(try c.decodeIfPresent(String.self, forKey: .sendMode) ?? "enter")
      pasteTarget = AppSettings.normalizedPasteTarget(try c.decodeIfPresent(String.self, forKey: .pasteTarget) ?? "current")
      processSound = try c.decodeIfPresent(Bool.self, forKey: .processSound) ?? true
      activateDelayMs = DeliveryDelay.clamped(try c.decodeIfPresent(Int.self, forKey: .activateDelayMs) ?? 90)
      sendDelayMs = DeliveryDelay.clamped(try c.decodeIfPresent(Int.self, forKey: .sendDelayMs) ?? 35)
      restoreClipboard = try c.decodeIfPresent(Bool.self, forKey: .restoreClipboard) ?? false
      appRules = AppSettings.sanitizedAppRules(try c.decodeIfPresent([AppRule].self, forKey: .appRules) ?? [])
    }
  }

  public struct Cleanup: Codable, Equatable, Sendable {
    /// Filler removal (`[clean] enabled`).
    public var enabled = false
    /// 0-5 (`[clean] repeats_level`).
    public var repeatsLevel = 1
    /// Vocabulary corrections.
    public var vocabulary = true
    public var britishSpelling = true
    /// Spoken "new line" / "new paragraph" become breaks (app-only).
    public var spokenFormatting = false
    /// Smart cleanup: every take through the on-device tagger (app-only).
    public var smartCleanup = false
    public var parakeetRestarts = false
    public init() {}

    enum CodingKeys: String, CodingKey {
      case enabled
      case repeatsLevel = "repeats_level"
      case vocabulary
      case britishSpelling = "british_spelling"
      case spokenFormatting = "spoken_formatting"
      case smartCleanup = "smart_cleanup"
      case parakeetRestarts = "parakeet_restarts"
    }

    public init(from d: Decoder) throws {
      let c = try d.container(keyedBy: CodingKeys.self)
      enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
      repeatsLevel = try c.decodeIfPresent(Int.self, forKey: .repeatsLevel) ?? 1
      guard (0...5).contains(repeatsLevel) else {
        throw DecodingError.dataCorruptedError(forKey: .repeatsLevel, in: c, debugDescription: "repeats_level must be 0-5")
      }
      vocabulary = try c.decodeIfPresent(Bool.self, forKey: .vocabulary) ?? true
      britishSpelling = try c.decodeIfPresent(Bool.self, forKey: .britishSpelling) ?? true
      spokenFormatting = try c.decodeIfPresent(Bool.self, forKey: .spokenFormatting) ?? false
      smartCleanup = try c.decodeIfPresent(Bool.self, forKey: .smartCleanup) ?? false
      parakeetRestarts = try c.decodeIfPresent(Bool.self, forKey: .parakeetRestarts) ?? false
    }
  }

  public struct Transcription: Codable, Equatable, Sendable {
    /// parakeet or elevenlabs or cohere.
    public var provider = "parakeet"
    /// auto or an ISO 639 code.
    public var language = "en"
    public var scribeTagAudioEvents = true
    /// Use prepared, local-only speech models in the persistent daemon.
    public var fastLocalModels = false
    /// "" = FluidAudio's shared cache (downloaded on first run). Used only
    /// when this folder exists.
    public var modelPath = ""
    /// "", v2 or v3 ("" = from the model folder's name). Ignored when the
    /// provider is Cohere, whose model is always `cohere-2-nano`.
    public var modelVersion = ""
    public init() {}

    enum CodingKeys: String, CodingKey {
      case provider, language
      case scribeTagAudioEvents = "scribe_tag_audio_events"
      case fastLocalModels = "fast_local_models"
      case modelPath = "model_path"
      case modelVersion = "model_version"
    }

    public init(from d: Decoder) throws {
      let c = try d.container(keyedBy: CodingKeys.self)
      provider = try c.decodeIfPresent(String.self, forKey: .provider) ?? "parakeet"
      guard AppSettings.providers.contains(provider) else {
        throw DecodingError.dataCorruptedError(forKey: .provider, in: c, debugDescription: "provider must be parakeet, cohere or elevenlabs")
      }
      language = try c.decodeIfPresent(String.self, forKey: .language) ?? "en"
      scribeTagAudioEvents = try c.decodeIfPresent(Bool.self, forKey: .scribeTagAudioEvents) ?? true
      fastLocalModels = try c.decodeIfPresent(Bool.self, forKey: .fastLocalModels) ?? false
      modelPath = try c.decodeIfPresent(String.self, forKey: .modelPath) ?? ""
      modelVersion = try c.decodeIfPresent(String.self, forKey: .modelVersion) ?? ""
    }
  }

  public struct Debug: Codable, Equatable, Sendable {
    public var keepLogs = false
    public init() {}
    enum CodingKeys: String, CodingKey { case keepLogs = "keep_logs" }
    public init(from d: Decoder) throws {
      let c = try d.container(keyedBy: CodingKeys.self)
      keepLogs = try c.decodeIfPresent(Bool.self, forKey: .keepLogs) ?? false
    }
  }

  public struct History: Codable, Equatable, Sendable {
    /// Days of history; 0 keeps it forever (HistoryRetention).
    public var retentionDays = 7
    /// Days archived WAVs are kept (only while keep_logs is on); 0 = off.
    public var audioRetentionDays = 2
    /// Assumed typing pace for time-saved estimates.
    public var typingWpm = 40
    public init() {}

    enum CodingKeys: String, CodingKey {
      case retentionDays = "retention_days"
      case audioRetentionDays = "audio_retention_days"
      case typingWpm = "typing_wpm"
    }

    public init(from d: Decoder) throws {
      let c = try d.container(keyedBy: CodingKeys.self)
      retentionDays = try c.decodeIfPresent(Int.self, forKey: .retentionDays) ?? 7
      audioRetentionDays = try c.decodeIfPresent(Int.self, forKey: .audioRetentionDays) ?? 2
      typingWpm = try c.decodeIfPresent(Int.self, forKey: .typingWpm) ?? 40
      if typingWpm <= 0 { typingWpm = 40 }
    }
  }

  /// The on-screen recording indicator: which edge it sits on, whether it
  /// shows the elapsed time, how it draws the voice and which colours it
  /// burns with. Every key defaults, and an unreadable value falls back to the
  /// default rather than failing the whole file, so a settings.json written by
  /// a newer build still loads.
  public struct HUD: Codable, Equatable, Sendable {
    public var position: HUDPosition = .bottom
    public var showTimer = true
    public var holidayThemes = false
    public var style: HUDStyle = .bars
    public var palette: HUDPalette = .ember
    public var border: HUDBorder = .outer
    public var borderColour = HUDBorder.terracotta
    public var transcribingStyle: HUDTranscribingStyle = .roundFace
    public var transcribingCasing: HUDTranscribingCasing = .title
    public var cancelStyle: HUDCancelStyle = .pulseX
    public var noSpeechStyle: HUDNoSpeechStyle = .flatline
    public init(position: HUDPosition = .bottom, showTimer: Bool = true,
                holidayThemes: Bool = false, style: HUDStyle = .bars, palette: HUDPalette = .ember,
                transcribingStyle: HUDTranscribingStyle = .roundFace,
                transcribingCasing: HUDTranscribingCasing = .title,
                cancelStyle: HUDCancelStyle = .pulseX,
                noSpeechStyle: HUDNoSpeechStyle = .flatline) {
      self.position = position
      self.showTimer = showTimer
      self.holidayThemes = holidayThemes
      self.style = style
      self.palette = palette
      self.transcribingStyle = transcribingStyle
      self.transcribingCasing = transcribingCasing
      self.cancelStyle = cancelStyle
      self.noSpeechStyle = noSpeechStyle
    }

    enum CodingKeys: String, CodingKey {
      case position
      case showTimer = "show_timer"
      case holidayThemes = "holiday_themes"
      case style
      case palette
      case border
      case borderColour = "border_colour"
      case transcribingStyle = "transcribing_style"
      case transcribingCasing = "transcribing_casing"
      case cancelStyle = "cancel_style"
      case noSpeechStyle = "no_speech_style"
    }

    public init(from d: Decoder) throws {
      let c = try d.container(keyedBy: CodingKeys.self)
      // A missing, unknown or oddly typed value reads as the default.
      let storedPosition = (try? c.decodeIfPresent(String.self, forKey: .position)) ?? nil
      position = storedPosition.flatMap(HUDPosition.init(rawValue:)) ?? .bottom
      showTimer = ((try? c.decodeIfPresent(Bool.self, forKey: .showTimer)) ?? nil) ?? true
      holidayThemes = (try? c.decode(Bool.self, forKey: .holidayThemes)) ?? false
      let storedStyle = (try? c.decodeIfPresent(String.self, forKey: .style)) ?? nil
      style = storedStyle.flatMap(HUDStyle.init(rawValue:)) ?? .bars
      border = (try? c.decode(HUDBorder.self, forKey: .border)) ?? .outer
      borderColour = (try? c.decode(String.self, forKey: .borderColour)).flatMap(HUDBorder.hex) ?? HUDBorder.terracotta
      let storedPalette = (try? c.decodeIfPresent(String.self, forKey: .palette)) ?? nil
      palette = storedPalette.flatMap(HUDPalette.init(rawValue:)) ?? .ember
      let storedTranscribingStyle = (try? c.decodeIfPresent(String.self, forKey: .transcribingStyle)) ?? nil
      let storedCasing = (try? c.decodeIfPresent(String.self, forKey: .transcribingCasing)) ?? nil
      transcribingStyle = storedTranscribingStyle.flatMap(HUDTranscribingStyle.init(rawValue:)) ?? .roundFace
      transcribingCasing = storedCasing.flatMap(HUDTranscribingCasing.init(rawValue:)) ?? .title
      let storedCancel = (try? c.decodeIfPresent(String.self, forKey: .cancelStyle)) ?? nil
      cancelStyle = storedCancel.flatMap(HUDCancelStyle.init(rawValue:)) ?? .pulseX
      let storedNoSpeech = (try? c.decodeIfPresent(String.self, forKey: .noSpeechStyle)) ?? nil
      noSpeechStyle = storedNoSpeech.flatMap(HUDNoSpeechStyle.init(rawValue:)) ?? .flatline
    }
  }

  public var schemaVersion = AppSettings.schemaVersion
  public var hotkey = "ctrl+option+space"
  public var sounds = Sounds()
  public var inline = Inline()
  public var cleanup = Cleanup()
  public var transcription = Transcription()
  public var debug = Debug()
  public var history = History()
  public var hud = HUD()

  public init() {}

  enum CodingKeys: String, CodingKey {
    case schemaVersion = "schema_version"
    case hotkey, sounds, inline, cleanup, transcription, debug, history, hud
  }

  public init(from d: Decoder) throws {
    let c = try d.container(keyedBy: CodingKeys.self)
    schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? AppSettings.schemaVersion
    guard schemaVersion == AppSettings.schemaVersion else {
      throw DecodingError.dataCorruptedError(forKey: .schemaVersion, in: c,
                                             debugDescription: "schema_version \(schemaVersion) is not \(AppSettings.schemaVersion)")
    }
    hotkey = try c.decodeIfPresent(String.self, forKey: .hotkey) ?? "ctrl+option+space"
    sounds = try c.decodeIfPresent(Sounds.self, forKey: .sounds) ?? Sounds()
    inline = try c.decodeIfPresent(Inline.self, forKey: .inline) ?? Inline()
    cleanup = try c.decodeIfPresent(Cleanup.self, forKey: .cleanup) ?? Cleanup()
    transcription = try c.decodeIfPresent(Transcription.self, forKey: .transcription) ?? Transcription()
    debug = try c.decodeIfPresent(Debug.self, forKey: .debug) ?? Debug()
    history = try c.decodeIfPresent(History.self, forKey: .history) ?? History()
    hud = ((try? c.decodeIfPresent(HUD.self, forKey: .hud)) ?? nil) ?? HUD()
  }

  /// `normalize_inline_send_mode`.
  public static func normalizedSendMode(_ value: String) -> String {
    switch value {
    case "ctrl_j", "ctrl-j", "ctrlj", "ctrl+j": return "ctrl_j"
    case "cmd_enter", "cmd-enter", "cmdenter", "cmd+enter": return "cmd_enter"
    default: return "enter"
    }
  }

  /// Unknown values keep the original restore-app behavior.
  public static func normalizedPasteTarget(_ value: String) -> String {
    switch value {
    case "current", "locked", "t3": return value
    default: return "restore"
    }
  }

  /// The hotkey rule of `khuluma app-settings set app.hotkey`: one key plus
  /// at least one modifier, or a bare F1-F20.
  public static func isValidHotkey(_ value: String) -> Bool {
    let parts = value.split(separator: "+", omittingEmptySubsequences: false)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    let modifiers: Set<String> = ["ctrl", "control", "⌃", "option", "opt", "alt", "⌥", "shift", "⇧", "cmd", "command", "⌘"]
    var keys = Set("abcdefghijklmnopqrstuvwxyz0123456789`-=[]\\;',./".map(String.init))
    keys.formUnion(["grave", "space", "return", "enter", "tab", "escape", "esc", "delete", "backspace", "left", "right", "down", "up"])
    let functions = Set((1...20).map { "f\($0)" })
    let pressed = parts.filter { !modifiers.contains($0) }
    guard pressed.count == 1 else { return false }
    return functions.contains(pressed[0]) || (keys.contains(pressed[0]) && parts.count > 1)
  }
}

// MARK: - Resolving settings into the app's AppConfig

/// What the settings resolve against on this Mac: folders and the key check.
/// Injected so tests never touch real folders.
public struct SettingsEnvironment: Sendable {
  /// The app folder: vocabulary.json and usage.json live here.
  public var appFolder: URL
  /// `$HOME`, for `~` in paths.
  public var home: String
  /// The app's bundled default sounds (`Khuluma.app/Contents/Resources/sounds`),
  /// nil when not running from a bundle (swift test, dev runs).
  public var bundledSoundsDir: String?
  /// The daemon socket when the settings name none.
  public var defaultSocketPath: String
  /// FluidAudio's default cache folder for Parakeet v3 (the app sets it from
  /// FluidAudio's own API; nil in tests unless set).
  public var defaultModelPath: String?
  /// FluidAudio's default cache folder for Cohere Transcribe 2.0 Nano (the
  /// `q8/` folder; nil in tests unless set).
  public var defaultCohereModelPath: String?
  /// Only the app's SettingsCoordinator opts into prepared models. Keep
  /// file transcription and simulation on their standard model paths.
  public var offersLocalSpeed = false
  /// Isolated runs: a configured model folder here is real data (e.g.
  /// FluidAudio's shared cache) and is ignored in favour of the isolated default.
  public var isForbiddenModelPath: @Sendable (String) -> Bool = { _ in false }
  /// A complete model of this version ("v2"/"v3") is in this folder (the
  /// app checks the files FluidAudio loads for that version).
  public var modelAvailable: @Sendable (_ path: String, _ version: String) -> Bool = { path, _ in
    SettingsEnvironment.isDirectory(path)
  }
  public var keyAvailable: Bool
  /// Looks the ElevenLabs key up afresh at each settings load (Keychain, then
  /// shell settings); presence only. Overrides `keyAvailable` when set.
  public var keyCheck: (@Sendable () -> Bool)?
  public var fileExists: @Sendable (String) -> Bool
  public var directoryExists: @Sendable (String) -> Bool

  public init(appFolder: URL, home: String, bundledSoundsDir: String? = nil,
              defaultSocketPath: String, keyAvailable: Bool,
              fileExists: @escaping @Sendable (String) -> Bool = SettingsEnvironment.isRegularFile,
              directoryExists: @escaping @Sendable (String) -> Bool = SettingsEnvironment.isDirectory) {
    self.appFolder = appFolder
    self.home = home
    self.bundledSoundsDir = bundledSoundsDir
    self.defaultSocketPath = defaultSocketPath
    self.keyAvailable = keyAvailable
    self.fileExists = fileExists
    self.directoryExists = directoryExists
  }

  public static let isRegularFile: @Sendable (String) -> Bool = { path in
    var dir: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && !dir.boolValue
  }

  public static let isDirectory: @Sendable (String) -> Bool = { path in
    var dir: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
  }

  /// This Mac: the app folder, the bundled sounds and the app's own daemon socket.
  public static func current(environment: [String: String] = ProcessInfo.processInfo.environment,
                             home: URL = FileManager.default.homeDirectoryForCurrentUser,
                             appFolder: URL = AppRuntimePaths.support) -> SettingsEnvironment {
    var result = SettingsEnvironment(
      appFolder: appFolder, home: home.path,
      bundledSoundsDir: Bundle.main.resourceURL?.appendingPathComponent("sounds", isDirectory: true).path,
      defaultSocketPath: DaemonSocketPath.resolve(support: appFolder).path,
      // Presence only: the Keychain, then the environment and zshrc, at
      // each settings load (`keyCheck`).
      keyAvailable: false)
    result.keyCheck = { ScribeCredential(environment: environment, home: home).isAvailable }
    if AppRuntimePaths.isIsolated(environment: environment) {
      result.isForbiddenModelPath = { AppRuntimePaths.isRealData($0, home: home) }
    }
    return result
  }

  /// A leading `~` becomes `$HOME`.
  public func expand(_ path: String) -> String {
    path.hasPrefix("~") ? home + path.dropFirst() : path
  }

  /// `<bundled>/<name>` when it exists.
  func bundledSound(_ name: String) -> String? {
    guard let dir = bundledSoundsDir, !dir.isEmpty, !name.isEmpty, !name.contains("/") else { return nil }
    let path = dir + "/" + name
    return fileExists(path) ? path : nil
  }
}

extension AppSettings {
  /// The sound file for an event, and only if it exists; nil is silent.
  /// No path set: the bundled `sounds/<event>.wav`. A path set (usually a
  /// file in the app's sounds folder, `SoundLibrary`): that file, `~` expanded.
  public func soundPath(_ event: String, in env: SettingsEnvironment) -> String? {
    let configured = sounds.sound(event).path
    if configured.isEmpty { return env.bundledSound(event + ".wav") }
    let path = env.expand(configured)
    return env.fileExists(path) ? path : nil
  }

  /// Eligible local accelerators. Preserve explicit custom models, even
  /// when the settings screen is showing another provider.
  func localSpeed(in env: SettingsEnvironment) -> TranscriptionSettings.LocalSpeed? {
    guard env.offersLocalSpeed else { return nil }
    let folder = env.appFolder.appendingPathComponent("models/" + DaemonInfo.speechPack)
    let configured = env.expand(transcription.modelPath)
    let standard = configured.isEmpty || configured == env.defaultModelPath
    // Keep the selection and its off switch if the pack disappears. A
    // damaged or missing Fast model must never silently select standard Nano.
    let selected = transcription.fastLocalModels && transcription.provider == "cohere"
      && transcription.language == "en"
    let nano = standard && (selected || (env.fileExists(folder.appendingPathComponent("lean.bin").path)
      && env.fileExists(folder.appendingPathComponent("verify-64-438.mlmodelc/model.mil").path)))
    let ultraPath = folder.appendingPathComponent(DaemonInfo.ultraFolder).path
    let ultra = standard && transcription.modelVersion != "v2"
      && env.directoryExists(ultraPath) && env.modelAvailable(ultraPath, DaemonInfo.ultraVersion)
    guard nano || ultra else { return nil }
    return .init(enabled: transcription.fastLocalModels, nano: nano, ultra: ultra)
  }

  /// `resolve_swift_parakeet_model_path`.
  public func resolvedModelPath(in env: SettingsEnvironment) -> String? {
    resolvedModel(in: env)?.path
  }

  /// The model folder and its version, resolved together: the settings'
  /// folder (with the settings' version, if any) if it holds a model, else
  /// `defaultModelPath` (FluidAudio's shared cache, or the isolated run's
  /// own folder, see `AppRuntimePaths.defaultModelDirectory`), always v3 (an
  /// explicit v2 meant for the missing folder doesn't carry over).
  ///
  /// With the Cohere provider both folders are the Cohere ones and the
  /// version is always `cohere-2-nano`.
  public func resolvedModel(in env: SettingsEnvironment) -> (path: String, version: String)? {
    if transcription.provider == "cohere" { return resolvedCohereModel(in: env) }
    if !transcription.modelPath.isEmpty, !env.isForbiddenModelPath(env.expand(transcription.modelPath)) {
      let configured = env.expand(transcription.modelPath)
      // Checked as the version it resolves to (an explicit v2 in a custom
      // folder name is still v2).
      let version = AppSettings.modelVersion(explicit: transcription.modelVersion, modelPath: configured)
      if env.modelAvailable(configured, version) { return (configured, version) }
    }
    if let fallback = env.defaultModelPath, env.modelAvailable(fallback, "v3") { return (fallback, "v3") }
    return nil
  }

  /// Cohere Transcribe 2.0 Nano: the settings' folder if it holds a `q8/`
  /// export, else FluidAudio's Cohere cache. Its version label never depends
  /// on the folder name (there is one Cohere model).
  func resolvedCohereModel(in env: SettingsEnvironment) -> (path: String, version: String)? {
    let version = DaemonInfo.cohereModelVersion
    if !transcription.modelPath.isEmpty, !env.isForbiddenModelPath(env.expand(transcription.modelPath)) {
      let configured = env.expand(transcription.modelPath)
      if env.modelAvailable(configured, version) { return (configured, version) }
    }
    if let fallback = env.defaultCohereModelPath, env.modelAvailable(fallback, version) {
      return (fallback, version)
    }
    return nil
  }



  /// `resolve_swift_parakeet_model_version`.
  public static func modelVersion(explicit: String, modelPath: String) -> String {
    let v = explicit.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    if v == "v2" || v == "v3" { return v }
    let base = (modelPath as NSString).lastPathComponent
    if base.contains("v2") || base.contains("V2") { return "v2" }
    return "v3"
  }
}

extension AppConfig {
  /// The app's settings as the in-memory model the rest of the app reads.
  /// `status` says where the settings came from.
  public init(settings s: AppSettings, status: ConfigStatus = ConfigStatus(error: nil, source: "file"),
              environment env: SettingsEnvironment) {
    var sounds: [String: Sound] = [:]
    for event in AppSettings.soundEvents {
      let path = s.soundPath(event, in: env)
      let on = s.sounds.enabled && s.sounds.sound(event).enabled
      sounds[event] = Sound(enabled: on && path != nil, path: path)
    }
    // No trustworthy settings (invalid file with no valid copy): never send.
    let autosend = s.inline.autosend && !(status.error != nil && status.source != "last_good")
    let inline = Inline(autosend: autosend, sendMode: s.inline.sendMode, pasteTarget: s.inline.pasteTarget,
                        processSound: s.inline.processSound, activateDelayMs: s.inline.activateDelayMs,
                        sendDelayMs: s.inline.sendDelayMs, restoreClipboard: s.inline.restoreClipboard,
                        appRules: s.inline.appRules)
    let cleanup = CleanupSettings(app: s, configDir: env.appFolder.path)
    let cloud = s.transcription.provider == "elevenlabs"
    let speed = s.localSpeed(in: env)
    let pack = env.appFolder.appendingPathComponent("models/" + DaemonInfo.speechPack)
    let model: (path: String, version: String)?
    if let speed, speed.enabled, speed.nano, s.transcription.provider == "cohere", s.transcription.language == "en" {
      model = (pack.path, DaemonInfo.fastNanoVersion)
    } else if let speed, speed.enabled, speed.ultra, s.transcription.provider == "parakeet" {
      model = (pack.appendingPathComponent(DaemonInfo.ultraFolder).path, DaemonInfo.ultraVersion)
    } else {
      model = s.resolvedModel(in: env)
    }
    let modelPath = model?.path
    let label = cloud ? "scribe_v2" : AppConfig.modelLabel(provider: s.transcription.provider, modelPath: modelPath)
    var transcription = TranscriptionSettings(
      socketPath: env.defaultSocketPath, modelPath: modelPath,
      modelVersion: model?.version,
      modelLabel: model?.version == DaemonInfo.fastNanoVersion ? DaemonInfo.fastNanoName : label,
      language: s.transcription.language, tailPadMs: "500",
      tailRescue: s.transcription.provider != "cohere",
      tailRescueMs: "", tailRescueMinMs: "", keepLogs: s.debug.keepLogs,
      timeoutSeconds: "600", provider: s.transcription.provider,
      keyAvailable: env.keyCheck?() ?? env.keyAvailable, scribeTagAudioEvents: s.transcription.scribeTagAudioEvents)
    transcription.localSpeed = speed
    self.init(schemaVersion: 1, hotkey: s.hotkey, sounds: sounds, soundsEnabled: s.sounds.enabled, inline: inline, cleanup: cleanup,
              transcription: transcription,
              config: status, usage: Usage(summaryPath: env.appFolder.appendingPathComponent("usage.json").path))
  }
}

extension CleanupSettings {
  /// settings.json's `cleanup` section as the pipeline reads it. App-only
  /// options stay nil when off, the way the retired CLI reported them.
  public init(app: AppSettings, configDir: String) {
    self.init(
      configDir: configDir,
      clean: app.cleanup.enabled ? "1" : "0",
      repeatsLevel: String(app.cleanup.repeatsLevel),
      vocabClean: app.cleanup.vocabulary ? "1" : "0",
      britishSpelling: app.cleanup.britishSpelling ? "1" : "0"
    )
    if app.cleanup.spokenFormatting { spokenFormatting = "1" }
    if app.cleanup.smartCleanup { smartCleanup = "1" }
    if app.cleanup.parakeetRestarts { parakeetRestarts = "1" }
  }
}
