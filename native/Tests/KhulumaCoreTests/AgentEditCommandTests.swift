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
    let all = try object(run("settings", "list", "--json"))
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
