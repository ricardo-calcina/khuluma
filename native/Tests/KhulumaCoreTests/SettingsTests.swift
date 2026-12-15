import Foundation
import Testing
@testable import KhulumaCore

/// settings.json: resolution against golden AppConfig fixtures, fallback,
/// validation, unknown and retired keys.
@Suite struct SettingsTests {
  @Test func preparedModelsOptInOnlyForDefaultDailyModels() throws {
    let home = "/private/home"
    var env = SettingsEnvironment(
      appFolder: URL(fileURLWithPath: home), home: home,
      defaultSocketPath: "/socket", keyAvailable: false,
      fileExists: { _ in true }, directoryExists: { _ in true })
    env.modelAvailable = { path, version in
      version == "cohere-2-nano" ? path == "/q8" : path != "/q8"
    }
    env.defaultModelPath = "/v3"
    env.defaultCohereModelPath = "/q8"
    var settings = AppSettings()
    settings.inline.sendDelayMs = 300
    settings.transcription.modelPath = "/v3"
    settings.transcription.modelVersion = "v3"
    settings.transcription.provider = "cohere"
    settings.transcription.language = "en"
    func current() -> AppConfig { AppConfig(settings: settings, environment: env) }
    #expect(!settings.transcription.fastLocalModels)
    let enable = try SettingsStore.validate("transcription.fast_local_models", "true",
                                            directoryExists: { _ in true }, home: home)
    enable(&settings)
    let restored = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
    #expect(restored.transcription.fastLocalModels)
    #expect(current().transcription.localModelVersion == "cohere-2-nano")
    env.offersLocalSpeed = true
    #expect(current().transcription.localModelVersion == "cohere-2-nano-fast")
    #expect(current().transcription.modelPath == home + "/models/Speech-v1")
    #expect(current().inline.sendDelayMs == 300)
    #expect(!current().transcription.tailRescue)
    for language in ["auto", "fr", ""] {
      settings.transcription.language = language
      #expect(current().transcription.localModelVersion == "cohere-2-nano")
    }
    settings.transcription.provider = "parakeet"
    #expect(current().transcription.localModelVersion == "ultra")
    #expect(current().transcription.modelPath?.hasSuffix("/Speech-v1/Parakeet-Ultra") == true)
    #expect(current().transcription.tailRescue)
    settings.transcription.modelPath = "/explicit"
    #expect(current().transcription.localModelVersion == "v3")
    #expect(current().transcription.modelPath == "/explicit")
    settings.transcription.modelPath = "/v3"
    settings.transcription.fastLocalModels = false
    #expect(current().transcription.localModelVersion == "v3")
    settings.transcription.fastLocalModels = true
    env.fileExists = { _ in false }
    env.directoryExists = { _ in false }
    #expect(current().transcription.localSpeed == nil)
    #expect(current().transcription.localModelVersion == "v3")
    settings.transcription.provider = "cohere"
    settings.transcription.language = "en"
    // Even a missing pack with a usable q8 must not switch the selection.
    #expect(current().transcription.localModelVersion == "cohere-2-nano-fast")
    #expect(current().transcription.localSpeed?.enabled == true)
    settings.transcription.fastLocalModels = false
    #expect(current().transcription.localModelVersion == "cohere-2-nano")
    #expect(current().transcription.modelPath == "/q8")
    settings.transcription.fastLocalModels = true
    env.defaultCohereModelPath = nil
    #expect(current().transcription.modelPath == home + "/models/Speech-v1")
    #expect(current().transcription.localModelVersion == "cohere-2-nano-fast")
    settings.transcription.modelPath = "/q8"
    #expect(current().transcription.localModelVersion == "cohere-2-nano")
  }

  static let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  static let fixtures = repoRoot.appendingPathComponent("tests/fixtures/settings")

  /// A temp root: user sounds, a bundled-sounds folder and a custom model.
  struct Root {
    let url: URL
    init() throws {
      url = FileManager.default.temporaryDirectory.appendingPathComponent("khuluma-settings-\(UUID().uuidString)")
      let fm = FileManager.default
      for dir in ["config", "bundled", "sounds", "models/parakeet-custom-v2", "app"] {
        try fm.createDirectory(at: url.appendingPathComponent(dir), withIntermediateDirectories: true)
      }
      for file in ["sounds/start.wav", "sounds/process.wav", "bundled/error.wav"] {
        try Data().write(to: url.appendingPathComponent(file))
      }
    }
    var path: String { url.path }

    /// The app folder is `config/`; the bundled sounds are `bundled/`.
    func environment() -> SettingsEnvironment {
      SettingsEnvironment(appFolder: url.appendingPathComponent("config"), home: path + "/home",
                          bundledSoundsDir: path + "/bundled",
                          defaultSocketPath: path + "/config/khulumad.sock",
                          keyAvailable: false)
    }

    /// A fixture's expected AppConfig, at this root.
    func expected(_ name: String) throws -> AppConfig {
      let text = try String(contentsOf: SettingsTests.fixtures.appendingPathComponent("\(name).app-config.json"), encoding: .utf8)
      return try JSONDecoder().decode(AppConfig.self, from: Data(text.replacingOccurrences(of: "@ROOT@", with: path).utf8))
    }

    func cleanup() { try? FileManager.default.removeItem(at: url) }
  }

  func settings(_ name: String, root: Root) throws -> AppSettings {
    let text = try String(contentsOf: Self.fixtures.appendingPathComponent("\(name)/settings.json"), encoding: .utf8)
    return try SettingsStore.decode(Data(text.replacingOccurrences(of: "@ROOT@", with: root.path).utf8))
  }

  @Test func defaultsEqualEmptyConfig() throws {
    let root = try Root(); defer { root.cleanup() }
    let expected = try root.expected("defaults")
    let config = AppConfig(settings: AppSettings(), environment: root.environment())
    #expect(config == expected)
    // And a settings.json with nothing but the schema version reads as the defaults.
    #expect(try SettingsStore.decode(Data(#"{"schema_version":1}"#.utf8)) == AppSettings())
  }

  @Test(arguments: ["full", "cloud"])
  func settingsResolveToTheGoldenConfig(_ name: String) throws {
    let root = try Root(); defer { root.cleanup() }
    let expected = try root.expected(name)
    let settings = try settings(name, root: root)
    let config = AppConfig(settings: settings, environment: root.environment())
    #expect(config == expected)
    // Round trip through settings.json keeps it.
    let store = SettingsStore(folder: root.url.appendingPathComponent("app"))
    try store.save(settings)
    #expect(store.load().settings == settings)
  }

  @Test func cleanupPresetsRoundTripWithoutChangingOtherSettings() throws {
    let root = try Root(); defer { root.cleanup() }
    let store = SettingsStore(folder: root.url.appendingPathComponent("app"))
    var expected = store.load().settings
    expected.cleanup.smartCleanup = true
    expected.cleanup.spokenFormatting = true
    expected.cleanup.britishSpelling = false
    expected.cleanup.vocabulary = false
    try store.save(expected)

    let presets: [(CleanupLevel, Int?)] = [(.light, 0), (.balanced, 1), (.strong, 5), (.off, nil)]
    for (level, repeats) in presets {
      #expect(level.repeatsLevel == repeats)
      expected.cleanup.enabled = level != .off
      if let repeats { expected.cleanup.repeatsLevel = repeats }
      try store.set("clean.level", value: level.rawValue)
      let saved = store.load().settings
      #expect(saved == expected)
      #expect(CleanupLevel(enabled: saved.cleanup.enabled, repeatsLevel: String(saved.cleanup.repeatsLevel)) == level)
    }
  }

  @Test func customRepeatChoicesSurviveInvalidPresetAndTurningOff() throws {
    let root = try Root(); defer { root.cleanup() }
    let store = SettingsStore(folder: root.url.appendingPathComponent("app"))
    for repeats in 2...4 {
      try store.set("clean.enabled", value: "true")
      let custom = try store.set("clean.repeats_level", value: String(repeats))
      #expect(CleanupLevel(enabled: true, repeatsLevel: String(repeats)) == nil)
      #expect(throws: SettingsStore.InvalidSetting.self) { try store.set("clean.level", value: "custom") }
      #expect(store.load().settings == custom)
      let disabled = try store.set("clean.level", value: "off")
      #expect(!disabled.cleanup.enabled)
      #expect(disabled.cleanup.repeatsLevel == repeats)
    }
  }

  @Test func invalidFileFallsBackToLastGoodThenDefaults() throws {
    let root = try Root(); defer { root.cleanup() }
    let store = SettingsStore(folder: root.url.appendingPathComponent("app"))
    #expect(store.load().status == .init(error: nil, source: "file"))
    try store.set("inline.autosend", value: "false")
    var loaded = store.load()
    #expect(loaded.settings.inline.autosend == false)
    #expect(FileManager.default.fileExists(atPath: store.lastGoodURL.path))

    try Data("{ half".utf8).write(to: store.url)
    loaded = store.load()
    #expect(loaded.status.source == "last_good" && loaded.status.error != nil)
    #expect(loaded.settings.inline.autosend == false)
    #expect(throws: SettingsStore.InvalidSetting.self) { try store.set("inline.autosend", value: "true") }

    try FileManager.default.removeItem(at: store.lastGoodURL)
    try Data(#"{"schema_version":1,"cleanup":{"repeats_level":9}}"#.utf8).write(to: store.url)
    loaded = store.load()
    #expect(loaded.status.source == "defaults")
    let config = AppConfig(settings: loaded.settings, status: loaded.status, environment: root.environment())
    #expect(config.usingFallbackDefaults)
    #expect(config.inline.autosend == false && config.delivery.autosend == false)
  }

  @Test func setValidation() throws {
    let root = try Root(); defer { root.cleanup() }
    let store = SettingsStore(folder: root.url.appendingPathComponent("app"))
    let good: [(String, String)] = [
      ("transcription.provider", "elevenlabs"), ("transcription.language", "auto"), ("transcription.language", "deu"),
      ("swift_parakeet.model_version", ""), ("swift_parakeet.model_version", "v2"),
      ("swift_parakeet.model_path", root.path + "/models/parakeet-custom-v2"), ("swift_parakeet.model_path", ""),
      ("debug.keep_logs", "1"), ("inline.autosend", "false"), ("audio.sounds.enabled", "0"), ("clean.enabled", "true"),
      ("clean.repeats_level", "3"), ("clean.repeats_level", "5"), ("app.hotkey", "ctrl+option+space"), ("app.hotkey", "F20"), ("app.hotkey", "⌘+⇧+k"),
    ]
    for (key, value) in good { #expect(throws: Never.self) { try store.set(key, value: value) } }
    let bad: [(String, String)] = [
      ("transcription.provider", "whisper"), ("transcription.language", "EN"), ("transcription.language", "english"),
      ("swift_parakeet.model_version", "v4"), ("swift_parakeet.model_path", root.path + "/nope"),
      ("swift_parakeet.model_path", "a\nb"), ("debug.keep_logs", "yes"), ("clean.repeats_level", "6"),
      ("clean.repeats_level", "01"), ("app.hotkey", "space"), ("app.hotkey", "F21"), ("app.hotkey", "ctrl+a+b"),
      ("app.hotkey", "hyper+a"), ("history.retention_days", "-1"), ("history.audio_retention_days", "x"),
    ]
    for (key, value) in bad {
      #expect(throws: SettingsStore.InvalidSetting.self, "\(key)=\(value)") { try store.set(key, value: value) }
    }
    let s = store.load().settings
    #expect(s.transcription.provider == "elevenlabs" && s.hotkey == "⌘+⇧+k" && s.cleanup.repeatsLevel == 5)
  }

  @Test func dictationAndTypingSettingsRoundTrip() throws {
    let root = try Root(); defer { root.cleanup() }
    let store = SettingsStore(folder: root.url.appendingPathComponent("app"))
    try DataFiles.ensureDirectory(store.folder)
    try Data(#"{"schema_version":1,"inline":{"autosend":false,"future":[1,2]},"cleanup":{"smart_cleanup":true},"history":{"retention_days":14}}"#.utf8)
      .write(to: store.url)

    for mode in ["enter", "ctrl_j", "cmd_enter"] {
      #expect(try store.set("inline.send_mode", value: mode).inline.sendMode == mode)
    }
    #expect(store.load().settings.inline.pasteTarget == "current")
    for target in ["current", "locked", "t3", "restore"] {
      #expect(try store.set("inline.paste_target", value: target).inline.pasteTarget == target)
      #expect(store.load().settings.inline.pasteTarget == target)
    }
    try store.set("cleanup.british_spelling", value: "false")
    try store.set("cleanup.vocabulary", value: "0")
    let saved = try store.set("history.typing_wpm", value: "75")
    #expect(saved.inline.sendMode == "cmd_enter" && saved.inline.pasteTarget == "restore")
    #expect(!saved.cleanup.britishSpelling && !saved.cleanup.vocabulary)
    #expect(saved.history.typingWpm == 75)
    #expect(!saved.inline.autosend && saved.cleanup.smartCleanup && saved.history.retentionDays == 14)
    #expect(store.load().settings == saved)

    let object = try JSONSerialization.jsonObject(with: Data(contentsOf: store.url)) as! [String: Any]
    let inline = object["inline"] as! [String: Any]
    let cleanup = object["cleanup"] as! [String: Any]
    let history = object["history"] as! [String: Any]
    #expect(inline["send_mode"] as? String == "cmd_enter")
    #expect(inline["paste_target"] as? String == "restore")
    #expect(inline["future"] as? [Int] == [1, 2])
    #expect(cleanup["british_spelling"] as? Bool == false)
    #expect(cleanup["vocabulary"] as? Bool == false)
    #expect(history["typing_wpm"] as? Int == 75)
  }

  @Test func dictationAndTypingSettingsRejectInvalidValues() throws {
    let root = try Root(); defer { root.cleanup() }
    let store = SettingsStore(folder: root.url.appendingPathComponent("app"))
    try store.ensureFile()
    let original = try Data(contentsOf: store.url)
    let bad: [(String, String)] = [
      ("inline.send_mode", "ctrl+j"), ("inline.send_mode", "Cmd_Enter"), ("inline.send_mode", "enter "),
      ("inline.paste_target", "origin"), ("inline.paste_target", "Restore"), ("inline.paste_target", ""),
      ("inline.paste_target", "Locked"), ("inline.paste_target", "locked "),
      ("cleanup.british_spelling", "yes"), ("cleanup.vocabulary", "2"),
      ("history.typing_wpm", "0"), ("history.typing_wpm", "-1"), ("history.typing_wpm", "42.5"),
      ("history.typing_wpm", "75 "), ("history.typing_wpm", String(Int.max) + "0"),
    ]
    for (key, value) in bad {
      #expect(throws: SettingsStore.InvalidSetting.self, "\(key)=\(value)") {
        try store.set(key, value: value)
      }
    }
    #expect(try Data(contentsOf: store.url) == original)
  }

  @Test func unknownKeysSurviveWrites() throws {
    let root = try Root(); defer { root.cleanup() }
    let store = SettingsStore(folder: root.url.appendingPathComponent("app"))
    try DataFiles.ensureDirectory(store.folder)
    try Data(#"{"schema_version":1,"agent_note":"hi","inline":{"autosend":true,"future":[1,2]}}"#.utf8).write(to: store.url)
    try store.set("inline.autosend", value: "false")
    let object = try JSONSerialization.jsonObject(with: Data(contentsOf: store.url)) as! [String: Any]
    #expect(object["agent_note"] as? String == "hi")
    let inline = object["inline"] as! [String: Any]
    #expect(inline["future"] as? [Int] == [1, 2])
    #expect(inline["autosend"] as? Bool == false)
  }

  @Test func unreadableSettingsAreNeverOverwritten() throws {
    let root = try Root(); defer { root.cleanup() }
    let store = SettingsStore(folder: root.url.appendingPathComponent("app"))
    // A directory where the file should be: a read error, not "missing".
    try FileManager.default.createDirectory(at: store.url, withIntermediateDirectories: true)
    #expect(store.load().status.error != nil)
    #expect(throws: SettingsStore.InvalidSetting.self) { try store.set("inline.autosend", value: "false") }
    var dir: ObjCBool = false
    #expect(FileManager.default.fileExists(atPath: store.url.path, isDirectory: &dir) && dir.boolValue)
  }


  @Test func retiredKeysStillLoadAndGoOnTheNextWrite() throws {
    let root = try Root(); defer { root.cleanup() }
    let store = SettingsStore(folder: root.url.appendingPathComponent("app"))
    try DataFiles.ensureDirectory(store.folder)
    try Data(#"{"schema_version":1,"import_warning":"old","app":{"supervise_daemon":false},"transcription":{"socket_path":"/old.sock","language":"fr"}}"#.utf8)
      .write(to: store.url)
    let loaded = store.load()
    #expect(loaded.status == .init(error: nil, source: "file"))
    #expect(loaded.settings.transcription.language == "fr")
    try store.set("inline.autosend", value: "false")
    let object = try JSONSerialization.jsonObject(with: Data(contentsOf: store.url)) as! [String: Any]
    #expect(object["import_warning"] == nil)
    #expect(object["app"] == nil)
    let transcription = object["transcription"] as! [String: Any]
    #expect(transcription["socket_path"] == nil && transcription["language"] as? String == "fr")
  }

  @Test func deliveryDelaysAreClampedToASafeRange() throws {
    let huge = try SettingsStore.decode(Data(#"{"schema_version":1,"inline":{"activate_delay_ms":9223372036854775807,"send_delay_ms":-5}}"#.utf8))
    #expect(huge.inline.activateDelayMs == 10_000)
    #expect(huge.inline.sendDelayMs == 0)
    let normal = try SettingsStore.decode(Data(#"{"schema_version":1,"inline":{"activate_delay_ms":120,"send_delay_ms":35}}"#.utf8))
    #expect(normal.inline.activateDelayMs == 120 && normal.inline.sendDelayMs == 35)
    // And again just before usleep, whatever the step carries.
    #expect(DeliveryDelay.microseconds(Int.max) == 10_000_000)
    #expect(DeliveryDelay.microseconds(Int.min) == 0)
    #expect(DeliveryDelay.microseconds(35) == 35_000)
  }

  @Test func soundsResolveToTheConfiguredFileElseTheBundledDefault() throws {
    let root = try Root(); defer { root.cleanup() }
    var settings = AppSettings()
    settings.sounds.events["start"] = .init(enabled: true, path: root.path + "/sounds/start.wav")
    settings.sounds.events["stop"] = .init(enabled: true, path: "~/gone.wav")
    let config = AppConfig(settings: settings, environment: root.environment())
    #expect(config.sounds["start"]?.path == root.path + "/sounds/start.wav")
    #expect(config.sounds["stop"]?.path == nil && config.sounds["stop"]?.enabled == false)
    #expect(config.sounds["error"]?.path == root.path + "/bundled/error.wav")
    #expect(config.sounds["process"]?.path == nil)
  }

  // MARK: The on-screen indicator's settings

  @Test func hudDefaultsAndBackwardCompatibleDecoding() throws {
    // Every existing settings.json (no `hud` at all) still reads the defaults.
    let plain = try SettingsStore.decode(Data(#"{"schema_version":1,"hotkey":"cmd+k"}"#.utf8))
    #expect(plain.hud == AppSettings.HUD())
    #expect(!plain.hud.holidayThemes)
    let malformed = try SettingsStore.decode(Data(#"{"schema_version":1,"hud":{"holiday_themes":"yes","style":"hearth"}}"#.utf8))
    #expect(malformed.hud == AppSettings.HUD(style: .hearth))
    #expect(plain.hud.position == .bottom && plain.hud.showTimer && plain.hud.style == .bars)
    // The transcribing pill reads as a sentence unless told otherwise.
    #expect(plain.hud.transcribingCasing == .title)

    // A partial section takes the default for the key it leaves out.
    let partial = try SettingsStore.decode(Data(#"{"schema_version":1,"hud":{"position":"left"}}"#.utf8))
    #expect(partial.hud.position == .left && partial.hud.showTimer && partial.hud.style == .bars)
    let timerOff = try SettingsStore.decode(Data(#"{"schema_version":1,"hud":{"show_timer":false}}"#.utf8))
    #expect(timerOff.hud.position == .bottom && timerOff.hud.showTimer == false)
    let styleOnly = try SettingsStore.decode(Data(#"{"schema_version":1,"hud":{"style":"oscilloscope"}}"#.utf8))
    #expect(styleOnly.hud == AppSettings.HUD(style: .oscilloscope))

    // Unknown, wrongly typed and wrongly shaped values fall back cleanly.
    for json in [#""hud":{"position":"sideways","show_timer":"no","style":"dots"}"#,
                 #""hud":{"position":3,"show_timer":1,"style":2}"#,
                 #""hud":{"style":[]}"#,
                 #""hud":"left""#,
                 #""hud":null"#] {
      let decoded = try SettingsStore.decode(Data("{\"schema_version\":1,\(json)}".utf8))
      #expect(decoded.hud == AppSettings.HUD(), "\(json)")
    }

    // Mixed validity: a bad value only costs that key, not its neighbours.
    let mixed = try SettingsStore.decode(Data(#"{"schema_version":1,"hud":{"position":"sideways","show_timer":false,"style":"yarn_cat"}}"#.utf8))
    #expect(mixed.hud == AppSettings.HUD(position: .bottom, showTimer: false, style: .yarnCat))
    let mixedTyped = try SettingsStore.decode(Data(#"{"schema_version":1,"hud":{"position":7,"show_timer":false,"style":7}}"#.utf8))
    #expect(mixedTyped.hud == AppSettings.HUD(position: .bottom, showTimer: false))
    let mixedStyle = try SettingsStore.decode(Data(#"{"schema_version":1,"hud":{"position":"right","show_timer":true,"style":"Sideways"}}"#.utf8))
    #expect(mixedStyle.hud == AppSettings.HUD(position: .right, showTimer: true))
  }

  @Test func hudRoundTripsThroughSettingsJSON() throws {
    let root = try Root(); defer { root.cleanup() }
    let store = SettingsStore(folder: root.url.appendingPathComponent("app"))
    var settings = AppSettings()
    settings.hud = AppSettings.HUD(position: .right, showTimer: false, style: .yarnCat,
                                   palette: .monochrome, transcribingCasing: .uppercase)
    try store.save(settings)
    #expect(store.load().settings.hud == AppSettings.HUD(position: .right, showTimer: false,
                                                         style: .yarnCat,
                                                         palette: .monochrome,
                                                         transcribingCasing: .uppercase))
    // The file carries the documented keys.
    let object = try JSONSerialization.jsonObject(with: Data(contentsOf: store.url)) as! [String: Any]
    let hud = object["hud"] as! [String: Any]
    #expect(hud["position"] as? String == "right")
    #expect(hud["show_timer"] as? Bool == false)
    #expect(hud["style"] as? String == "yarn_cat")
    #expect(hud["palette"] as? String == "monochrome")
    #expect(hud["transcribing_casing"] as? String == "uppercase")
  }

  /// The colour palette decodes leniently like the style: a missing key, an
  /// unknown name or no `hud` at all falls back to Ember, and a bad value only
  /// costs its own key.
  @Test func hudPaletteDecodesLeniently() throws {
    let plain = try SettingsStore.decode(Data(#"{"schema_version":1}"#.utf8))
    #expect(plain.hud.palette == .ember)
    let noPalette = try SettingsStore.decode(Data(#"{"schema_version":1,"hud":{"style":"oscilloscope"}}"#.utf8))
    #expect(noPalette.hud.palette == .ember)
    let unknown = try SettingsStore.decode(Data(#"{"schema_version":1,"hud":{"palette":"sepia"}}"#.utf8))
    #expect(unknown.hud.palette == .ember)
    let mono = try SettingsStore.decode(Data(#"{"schema_version":1,"hud":{"palette":"monochrome"}}"#.utf8))
    #expect(mono.hud.palette == .monochrome)
    // A bad palette doesn't cost its neighbours, and vice versa.
    let mixed = try SettingsStore.decode(Data(#"{"schema_version":1,"hud":{"style":"oscilloscope","palette":"Monochrome"}}"#.utf8))
    #expect(mixed.hud == AppSettings.HUD(style: .oscilloscope))
    let typed = try SettingsStore.decode(Data(#"{"schema_version":1,"hud":{"style":"bars","palette":2}}"#.utf8))
    #expect(typed.hud == AppSettings.HUD())
    // And it round-trips through Codable, key included.
    let stored = AppSettings.HUD(palette: .monochrome)
    let data = try JSONEncoder().encode(stored)
    #expect(try JSONDecoder().decode(AppSettings.HUD.self, from: data) == stored)
  }

  /// The transcribing label decodes like the rest of `hud`: a missing key, an
  /// unknown name or a wrongly typed one reads as the calm default, and a bad
  /// value only costs its own key.
  @Test func hudTranscribingCasingDecodesLeniently() throws {
    // The setting's own shape: two clean titles and their file values.
    #expect(HUDTranscribingCasing.allCases == [.title, .uppercase])
    #expect(HUDTranscribingCasing.title.title == "Title case")
    #expect(HUDTranscribingCasing.uppercase.title == "All caps")
    #expect(HUDTranscribingCasing.title.rawValue == "title")
    #expect(HUDTranscribingCasing.uppercase.rawValue == "uppercase")

    let plain = try SettingsStore.decode(Data(#"{"schema_version":1}"#.utf8))
    #expect(plain.hud.transcribingCasing == .title)
    let noCasing = try SettingsStore.decode(Data(#"{"schema_version":1,"hud":{"style":"oscilloscope"}}"#.utf8))
    #expect(noCasing.hud.transcribingCasing == .title)
    let unknown = try SettingsStore.decode(Data(#"{"schema_version":1,"hud":{"transcribing_casing":"lowercase"}}"#.utf8))
    #expect(unknown.hud.transcribingCasing == .title)
    let typed = try SettingsStore.decode(Data(#"{"schema_version":1,"hud":{"transcribing_casing":2}}"#.utf8))
    #expect(typed.hud.transcribingCasing == .title)
    let caps = try SettingsStore.decode(Data(#"{"schema_version":1,"hud":{"transcribing_casing":"uppercase"}}"#.utf8))
    #expect(caps.hud.transcribingCasing == .uppercase)
    // A bad casing doesn't cost its neighbours, and a bad neighbour doesn't
    // cost the casing.
    let mixed = try SettingsStore.decode(Data(#"{"schema_version":1,"hud":{"palette":"sepia","transcribing_casing":"uppercase"}}"#.utf8))
    #expect(mixed.hud == AppSettings.HUD(transcribingCasing: .uppercase))
    let mixedCasing = try SettingsStore.decode(Data(#"{"schema_version":1,"hud":{"palette":"monochrome","transcribing_casing":"Title"}}"#.utf8))
    #expect(mixedCasing.hud == AppSettings.HUD(palette: .monochrome))
    // And it round-trips through Codable, key included.
    let stored = AppSettings.HUD(transcribingCasing: .uppercase)
    let data = try JSONEncoder().encode(stored)
    #expect(try JSONDecoder().decode(AppSettings.HUD.self, from: data) == stored)
  }

  @Test func sendDelayControl() throws {
    let root = try Root(); defer { root.cleanup() }
    let store = SettingsStore(folder: root.url.appendingPathComponent("app"))
    for ms in [150, 175, 1000, 300] {
      try store.set("inline.send_delay_ms", value: String(ms))
      #expect(store.load().settings.inline.sendDelayMs == ms)
    }
    for value in ["125", "155", "1025", "bad"] {
      #expect(throws: (any Error).self) { try store.set("inline.send_delay_ms", value: value) }
    }
    #expect(store.load().settings.inline.sendDelayMs == 300)
  }

  @Test func borderFallbackAndHolidayPalette() throws {
    let json = #"{"border":"unknown","border_colour":"FFEEFG","palette":"monochrome"}"#
    let hud = try JSONDecoder().decode(AppSettings.HUD.self, from: Data(json.utf8))
    #expect(hud.border == .outer && hud.borderColour == "#E8643E")
    #expect(hud.palette == .monochrome)
    #expect(HUDStyle.oscilloscope.artworkPalette(hud.palette) == .monochrome)
    for scene in HUDStyle.holidays { #expect(scene.artworkPalette(hud.palette) == .ember) }
  }

  @Test func hudSettingValidation() throws {
    let root = try Root(); defer { root.cleanup() }
    let store = SettingsStore(folder: root.url.appendingPathComponent("app"))
    #expect(store.load().settings.hud.transcribingStyle == .roundFace)
    for style in HUDTranscribingStyle.allCases {
      try store.set("hud.transcribing_style", value: style.rawValue)
      #expect(store.load().settings.hud.transcribingStyle == style)
    }
    for position in HUDPosition.allCases {
      #expect(throws: Never.self) { try store.set("hud.position", value: position.rawValue) }
      #expect(store.load().settings.hud.position == position)
    }
    for value in ["true", "1", "false", "0"] {
      #expect(throws: Never.self) { try store.set("hud.show_timer", value: value) }
      #expect(store.load().settings.hud.showTimer == (value == "true" || value == "1"))
    }
    for style in HUDStyle.allCases {
      #expect(throws: Never.self) { try store.set("hud.style", value: style.rawValue) }
      #expect(store.load().settings.hud.style == style)
    }
    #expect(store.load().settings.hud.border == .outer)
    #expect(store.load().settings.hud.borderColour == "#E8643E")
    for edge in HUDBorder.allCases {
      try store.set("hud.border", value: edge.rawValue)
      #expect(store.load().settings.hud.border == edge)
    }
    try store.set("hud.border_colour", value: "abc123")
    #expect(store.load().settings.hud.borderColour == "#ABC123")
    for palette in HUDPalette.allCases {
      #expect(throws: Never.self) { try store.set("hud.palette", value: palette.rawValue) }
      #expect(store.load().settings.hud.palette == palette)
    }
    for casing in HUDTranscribingCasing.allCases {
      #expect(throws: Never.self) {
        try store.set("hud.transcribing_casing", value: casing.rawValue)
      }
      #expect(store.load().settings.hud.transcribingCasing == casing)
    }
    try store.set("hud.holiday_themes", value: "true")
    #expect(store.load().settings.hud.holidayThemes)
    try store.set("hud.holiday_themes", value: "false")
    #expect(!store.load().settings.hud.holidayThemes)
    // The refusal checks below use a known style, independent of menu order.
    try store.set("hud.transcribing_style", value: "round_face")
    try store.set("hud.style", value: HUDStyle.yarnCat.rawValue)
    let bad: [(String, String)] = [
      ("hud.holiday_themes", "yes"), ("hud.position", "centre"), ("hud.position", "Bottom"), ("hud.position", ""),
      ("hud.position", "left "), ("hud.show_timer", "yes"), ("hud.show_timer", ""),
      ("hud.style", "Bars"), ("hud.style", "yarn cat"), ("hud.style", "yarnCat"),
      ("hud.style", "oscilloscope "), ("hud.style", ""),
      ("hud.border", "neon"), ("hud.border_colour", "#xyz123"), ("hud.border_colour", "fff"),
      ("hud.palette", "Monochrome"), ("hud.palette", "mono"), ("hud.palette", "ember "),
      ("hud.palette", ""),
      ("hud.transcribing_style", "mouth"), ("hud.transcribing_style", ""),
      ("hud.transcribing_casing", "Title case"), ("hud.transcribing_casing", "Title"),
      ("hud.transcribing_casing", "caps"), ("hud.transcribing_casing", "Uppercase"),
      ("hud.transcribing_casing", "uppercase "), ("hud.transcribing_casing", ""),
    ]
    for (key, value) in bad {
      #expect(throws: SettingsStore.InvalidSetting.self, "\(key)=\(value)") {
        try store.set(key, value: value)
      }
    }
    // The refusals changed nothing: the last valid palette was monochrome and
    // the last valid casing was uppercase.
    var expected = AppSettings.HUD(position: .right, showTimer: false, style: .yarnCat,
                                   palette: .monochrome, transcribingCasing: .uppercase)
    expected.border = .recessed
    expected.borderColour = "#ABC123"
    #expect(store.load().settings.hud == expected)
  }

  // MARK: Cohere Transcribe 2.0 Nano

  /// The provider settings accept Cohere, and only the three known providers
  /// (a typo must not silently become a cloud setting).
  @Test func cohereIsAValidProvider() throws {
    let root = try Root(); defer { root.cleanup() }
    let store = SettingsStore(folder: root.url.appendingPathComponent("app"))
    #expect(throws: Never.self) { try store.set("transcription.provider", value: "cohere") }
    #expect(store.load().settings.transcription.provider == "cohere")
    #expect(throws: SettingsStore.InvalidSetting.self) { try store.set("transcription.provider", value: "whisper") }
    #expect(AppSettings.providers == ["parakeet", "cohere", "elevenlabs"])
    // A settings.json naming an unknown provider is still an error, not a
    // quiet fall back to Parakeet.
    #expect(throws: DecodingError.self) {
      try SettingsStore.decode(Data(#"{"schema_version":1,"transcription":{"provider":"whisper"}}"#.utf8))
    }
    #expect(try SettingsStore.decode(Data(#"{"schema_version":1,"transcription":{"provider":"cohere"}}"#.utf8))
      .transcription.provider == "cohere")
  }

  /// Cohere resolves FluidAudio's Cohere cache (or a configured `q8/`
  /// folder), always as `cohere-2-nano`; Parakeet's resolution is untouched.
  @Test func cohereResolvesItsOwnModelAndVersion() throws {
    let root = try Root(); defer { root.cleanup() }
    let cohere = root.url.appendingPathComponent("models/cohere-transcribe-2.0-nano/q8")
    try FileManager.default.createDirectory(at: cohere, withIntermediateDirectories: true)
    var env = root.environment()
    env.defaultModelPath = root.path + "/models/parakeet-custom-v2"
    env.defaultCohereModelPath = cohere.path
    env.modelAvailable = { path, _ in SettingsEnvironment.isDirectory(path) }

    var settings = AppSettings()
    settings.transcription.provider = "cohere"
    #expect(settings.resolvedModel(in: env)?.path == cohere.path)
    #expect(settings.resolvedModel(in: env)?.version == "cohere-2-nano")

    // An explicit folder wins when it holds the export, whatever
    // model_version says (Cohere has one model).
    let own = root.url.appendingPathComponent("models/own-cohere")
    try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
    settings.transcription.modelPath = own.path
    settings.transcription.modelVersion = "v2"
    #expect(settings.resolvedModel(in: env)?.path == own.path)
    #expect(settings.resolvedModel(in: env)?.version == "cohere-2-nano")

    // No Cohere folder anywhere: unresolved, even with Parakeet's cache there.
    env.defaultCohereModelPath = root.path + "/models/missing-cohere"
    settings.transcription.modelPath = ""
    #expect(settings.resolvedModel(in: env) == nil)

    // And with Parakeet selected the Cohere cache is irrelevant; its default
    // cache is the Parakeet one, always read as v3 (an explicit v2 meant for
    // the missing folder doesn't carry over).
    settings.transcription.provider = "parakeet"
    #expect(settings.resolvedModel(in: env)?.path == root.path + "/models/parakeet-custom-v2")
    #expect(settings.resolvedModel(in: env)?.version == "v3")
  }

  /// Cohere dictation runs on this Mac: same daemon, same take route as
  /// Parakeet, no key, no upload.
  @Test func cohereConfigRoutesToTheLocalDaemon() throws {
    let root = try Root(); defer { root.cleanup() }
    let cohere = root.url.appendingPathComponent("models/cohere-transcribe-2.0-nano/q8")
    try FileManager.default.createDirectory(at: cohere, withIntermediateDirectories: true)
    var env = root.environment()
    env.defaultCohereModelPath = cohere.path
    env.modelAvailable = { path, _ in SettingsEnvironment.isDirectory(path) }

    var settings = AppSettings()
    settings.transcription.provider = "cohere"
    let config = AppConfig(settings: settings, environment: env)
    #expect(config.supervisionBlocker == nil)
    #expect(config.native?.modelPath == cohere.path)
    #expect(config.nativePipelineBlocker == nil)
    #expect(config.scribe == nil)
    #expect(config.transcription.modelVersion == "cohere-2-nano")
    #expect(config.transcription.provider == "cohere")
    #expect(config.transcription.isLocalProvider)
    #expect(config.transcription.modelLabel == "cohere-transcribe-2.0-nano")
    #expect(TakeRoute.decide(config: config) == .native)
    // The supervisor keeps that daemon warm with the Cohere folder and version.
    let target = DaemonSupervisor.Target(config: config)
    #expect(target?.modelPath == cohere.path)
    #expect(target?.modelVersion == "cohere-2-nano")

    // Without its model the take is kept on this Mac, not sent anywhere.
    env.defaultCohereModelPath = root.path + "/models/missing"
    let waiting = AppConfig(settings: settings, environment: env)
    #expect(waiting.supervisionBlocker == TranscriptionSettings.modelMissing)
    #expect(waiting.native == nil)
    #expect(TakeRoute.decide(config: waiting)
            == .keep(KeptTake(reason: TranscriptionSettings.modelMissing, category: "model_missing")))
  }

  /// Which providers run on this Mac: the live transcription opt-in and the
  /// take route both key off this.
  @Test func localProvidersAreParakeetAndCohere() {
    #expect(TranscriptionSettings.isLocalProvider("parakeet"))
    #expect(TranscriptionSettings.isLocalProvider("cohere"))
    #expect(!TranscriptionSettings.isLocalProvider("elevenlabs"))
    #expect(!TranscriptionSettings.isLocalProvider("unknown"))
  }

  /// Cohere takes get one model pass: the 8 s tail rescue is Parakeet's.
  @Test func cohereSkipsTheTailRescuePass() throws {
    let root = try Root(); defer { root.cleanup() }
    var settings = AppSettings()
    settings.transcription.provider = "parakeet"
    #expect(AppConfig(settings: settings, environment: root.environment()).transcription.tailRescue)
    settings.transcription.provider = "cohere"
    let cohere = AppConfig(settings: settings, environment: root.environment())
    #expect(cohere.transcription.provider == "cohere")
    #expect(!cohere.transcription.tailRescue)
  }

  /// Scribe keeps its key requirement and its own route now that a second
  /// local provider exists.
  @Test func elevenLabsStaysTheCloudProvider() throws {
    let root = try Root(); defer { root.cleanup() }
    var settings = AppSettings()
    settings.transcription.provider = "elevenlabs"
    let config = AppConfig(settings: settings, environment: root.environment())
    #expect(!config.transcription.isLocalProvider)
    #expect(config.supervisionBlocker == "cloud transcription selected")
    #expect(config.native == nil && config.scribe != nil)
    #expect(TakeRoute.decide(config: config) == .scribe)
  }
}
