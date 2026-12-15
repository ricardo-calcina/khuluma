import Foundation
import Testing
@testable import KhulumaCore

@Suite struct AgentEditCommandTests {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

  private func run(_ args: String...) throws -> String {
    try AgentEditCommand.run(args, folder: folder)
  }

  private func object(_ output: String) throws -> [String: Any] {
    let value = try JSONSerialization.jsonObject(with: Data(output.utf8))
    return try #require(value as? [String: Any])
  }

  @Test func finderOpensSecondarySettings() {
    for query in ["menu figures", "last 7 days"] {
      #expect(SettingTopic.find(query).first?.page == "Theme")
      #expect(SettingTopic.find(query).first?.card == "Menu bar")
      #expect(SettingTopic.find(query).first?.disclosure == nil)
    }
    #expect(SettingTopic.find("typing speed").first?.card == "Stats")
    #expect(SettingTopic.find("elapsed time").first?.page == "Indicator")
  }

  @Test func finderMatchesTheActualAllowlistAndProtectsPrivateControls() throws {
    let list = try object(run("settings", "list", "--json"))
    let keys = SettingTopic.all.compactMap(\.key)
    #expect(Set(keys) == Set(list.keys))
    #expect(keys.count == list.count)
    #expect(Set(SettingTopic.all.map(\.id)).count == SettingTopic.all.count)
    #expect(SettingTopic.find("clipboard").first?.key == "inline.restore_clipboard")
    #expect(SettingTopic.find("auto-send").first?.title == "Auto-send")
    #expect(SettingTopic.find("dictation undo").first?.key == "text.sentence_undo")
    #expect(SettingTopic.find("clipboard restore").first?.key == "inline.restore_clipboard")
    #expect(SettingTopic.find("auto send").allSatisfy { $0.key == nil })
    #expect(try run("settings", "find", "ElevenLabs key", "--json").contains(#""writable":false"#))
    #expect(try run("settings", "find", "unknown-option", "--json") == "[]")
    #expect(!FileManager.default.fileExists(atPath: folder.path))
  }

  @Test func previewsValidateWithoutPersistingOrReloading() throws {
    let args = ["settings", "preview", "cleanup.level", "strong", "--json"]
    #expect(!AgentEditCommand.mutation(args))
    let result = try object(AgentEditCommand.run(args, folder: folder))
    #expect(result["cleanup.repeats_level"] as? Int == 5)
    #expect(throws: (any Error).self) { try run("settings", "preview", "hud.position", "middle") }
    #expect(throws: (any Error).self) { try run("settings", "preview", "inline.autosend", "true") }
    #expect(!FileManager.default.fileExists(atPath: folder.path))
  }

  @Test func preferenceWritesUseOnlyTheGivenSuite() throws {
    let suite = "com.ricardo-nth.khuluma.test." + UUID().uuidString
    let prefs = try #require(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    for item in SettingTopic.all {
      guard let key = item.key, let pref = item.preference else { continue }
      for verb in ["preview", "set"] {
        _ = try AgentEditCommand.run(["settings", verb, key, "true"], folder: folder, defaults: prefs)
        #expect(prefs.bool(forKey: pref) == (verb == "set"))
      }
      #expect(try AgentEditCommand.run(["settings", "get", key], folder: folder, defaults: prefs) == key + " = true")
    }
    #expect(!FileManager.default.fileExists(atPath: folder.path))
  }

  @Test func reloadOnlyAfterWrites() {
    #expect(AgentEditCommand.mutation(["settings", "--json", "set", "hud.show_timer", "true"]))
    #expect(AgentEditCommand.mutation(["vocab", "add", "a", "b", "--brand", "--json"]))
    #expect(!AgentEditCommand.mutation(["settings", "get", "hud.position"]))
    #expect(!AgentEditCommand.mutation(["vocab", "--json", "list"]))
  }

  @Test func settingsUseTypedValuesAndKeepUnknownKeysPrivate() throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = SettingsStore(folder: folder)
    #expect(try run("settings", "get", "hud.style") == "hud.style = bars")
    #expect(!FileManager.default.fileExists(atPath: folder.path))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(#"{"custom_secret":"private","inline":{"autosend":false}}"#.utf8).write(to: store.url)
    let listed = try run("settings", "list", "--json")
    #expect(!listed.contains("private"))
    #expect(!listed.contains("autosend"))
    #expect(!FileManager.default.fileExists(atPath: store.lastGoodURL.path))
    let level = try object(run("settings", "set", "cleanup.level", "strong", "--json"))
    #expect(level["cleanup.level"] as? String == "strong")
    let enabled = try object(run("settings", "get", "cleanup.enabled", "--json"))
    #expect(enabled["cleanup.enabled"] as? Bool == true)
    #expect(try run("settings", "find", "cleanup.enabled", "--json").contains(#""key":"cleanup.enabled""#))
    _ = try run("settings", "set", "cleanup.enabled", "false")
    let all = try object(run("settings", "list", "--json"))
    #expect(all["cleanup.enabled"] as? Bool == false)
    #expect(all["cleanup.level"] as? String == "off")
    #expect(all["cleanup.repeats_level"] as? Int == 5)
    #expect(try run("settings", "set", "hud.position", "left") == "hud.position = left")
    let saved = try String(contentsOf: store.url, encoding: .utf8)
    #expect(saved.contains("private"))
    #expect(store.load().settings.inline.autosend == false)
  }

  @Test func invalidOrSensitiveWritesAreRefused() throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    for (key, value) in [("inline.autosend", "true"), ("transcription.provider", "elevenlabs"),
                         ("cleanup.smart_cleanup", "true"), ("history.retention_days", "1"),
                         ("hud.position", "unknown"), ("cleanup.enabled", "yes"),
                         ("cleanup.repeats_level", "6"), ("history.typing_wpm", "0")] {
      #expect(throws: (any Error).self) { try run("settings", "set", key, value) }
    }
    #expect(throws: (any Error).self) { try run("settings", "get", "api_key") }
    #expect(throws: (any Error).self) { try run("settings", "set", "hud.position", "top", "--force") }
    #expect(!FileManager.default.fileExists(atPath: folder.path))
    let store = SettingsStore(folder: folder)
    try store.ensureFile()
    _ = store.load()
    let invalid = Data("{".utf8)
    try invalid.write(to: store.url)
    #expect(throws: (any Error).self) { try run("settings", "set", "hud.position", "top") }
    #expect(throws: (any Error).self) { try run("settings", "list") }
    #expect(try Data(contentsOf: store.url) == invalid)
  }

  @Test func addRulesWithoutReplacingExistingEntries() throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let added = try object(run("vocab", "add", " sample name ", "SampleName", "--brand", "--json"))
    #expect(added["section"] as? String == "brands")
    #expect(added["heard"] as? String == "sample name")
    #expect(try run("vocab", "add", "demo", "Demo").contains("Other words"))
    let store = VocabularyStore(root: folder)
    let before = try store.show()
    #expect(throws: (any Error).self) { try run("vocab", "add", "Sample Name", "Duplicate") }
    #expect(throws: (any Error).self) { try run("vocab", "add", "bad\nline", "Bad") }
    #expect(throws: (any Error).self) { try run("vocab", "add", "foo", "bar", "--replace") }
    #expect(try store.show() == before)
    let listed = try object(run("vocab", "list", "--json"))
    #expect((listed["brands"] as? [[String: String]])?.first?["write"] == "SampleName")
    #expect((listed["words"] as? [[String: String]])?.first?["write"] == "Demo")
    #expect(try run("vocab", "list").contains("sample name → SampleName"))
  }

  @Test func failedExamplesAndInvalidVocabularyStayIntact() throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = VocabularyStore(root: folder)
    var snapshot = try store.show()
    snapshot.document.examples = [.init(said: "private example", expect: "different output")]
    let original = try store.save(snapshot)
    #expect(try !run("vocab", "list", "--json").contains("private example"))
    #expect(throws: (any Error).self) { try run("vocab", "add", "sample", "Sample") }
    #expect(try store.show() == original)
    let url = folder.appendingPathComponent("vocabulary.json")
    let invalid = Data("{}".utf8)
    try invalid.write(to: url)
    #expect(throws: (any Error).self) { try run("vocab", "add", "sample", "Sample") }
    #expect(try Data(contentsOf: url) == invalid)
  }
}
