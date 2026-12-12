import Foundation
import Testing
@testable import KhulumaCore

struct AgentReadCommandTests {
  private struct Fixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var support: URL { root.appendingPathComponent("support") }
    var logs: URL { root.appendingPathComponent("logs") }

    func write(_ name: String, _ content: String) throws {
      let file = root.appendingPathComponent(name)
      try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data(content.utf8).write(to: file)
    }

    func run(_ args: [String]) throws -> String {
      try AgentReadCommand.run(args, support: support, logs: logs)
    }

    func json(_ args: [String]) throws -> [String: Any] {
      let result = try run(args + ["--json"])
      return try #require(JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any])
    }

    func clean() { try? FileManager.default.removeItem(at: root) }
  }

  @Test func emptySnapshotsNeverPrepareFolders() throws {
    let f = Fixture()
    defer { f.clean() }
    for command in ["status", "history", "stats", "logs"] {
      let response = try f.json([command])
      #expect(response["command"] as? String == command)
      #expect(try !f.run([command]).isEmpty)
    }
    #expect(!FileManager.default.fileExists(atPath: f.root.path))
  }

  @Test func settingsAndQueuesStayUntouched() throws {
    let f = Fixture()
    defer { f.clean() }
    try f.write("support/settings.json", #"{"transcription":{"provider":"cohere"},"history":{"typing_wpm":60}}"#)
    try f.write("support/pending/test.json", "broken")
    try f.write("support/recovered/test.wav", "")
    try f.write("support/usage.json", """
      {"schema_version":1,"delivered_dictations":{"count":3},"processed_words":60,
       "recording_duration_ms":30000,"full_elapsed_duration_ms":40000,"extra":"secret"}
      """)
    let status = try f.json(["status"])
    #expect(status["provider"] as? String == "cohere")
    #expect(status["pending"] as? Int == 1)
    #expect(status["recovered"] as? Int == 1)
    #expect(status["daemon"] as? String == "unreachable")
    let stats = try f.json(["stats"])
    let lifetime = try #require(stats["lifetime"] as? [String: Int])
    #expect(lifetime["dictations"] == 3)
    #expect(lifetime["wpm"] == 120)
    #expect(lifetime["estimated_saved_ms"] == 20000)
    #expect(try !f.run(["stats", "--json"]).contains("secret"))
    #expect(FileManager.default.fileExists(atPath: f.support.appendingPathComponent("pending/test.json").path))
    let names = try FileManager.default.contentsOfDirectory(atPath: f.support.path)
    #expect(Set(names) == ["settings.json", "pending", "recovered", "usage.json"])
  }

  @Test func historyFiltersBeforeLimitAndRequiresOptInForText() throws {
    let f = Fixture()
    defer { f.clean() }
    try f.write("support/history/2.json", #"{"timestamp":"2026-10-02T12:00:00Z","app":"Notes","raw":"unrelated"}"#)
    try f.write("support/history/1.json", """
      {"timestamp":"2026-10-01T12:00:00Z","app":"Mail","model":"cohere","processed":"Café details","raw":"private"}
      """)
    let args = ["history", "--limit", "1", "--search", "CAFE", "--app", "mail", "--model", "Cohere 2.0 Nano"]
    let response = try f.json(args)
    let rows = try #require(response["items"] as? [[String: Any]])
    #expect(rows.count == 1)
    #expect(rows.first?["id"] as? String == "1.json")
    #expect(rows.first?["text"] == nil)
    #expect(try !f.run(args).contains("details"))
    #expect(try !f.run(args + ["--json"]).contains("private"))
    #expect(try f.run(args + ["--text"]).contains("Café details"))
    #expect(try f.json(["history", "--app", "Calendar"])["matches"] as? Int == 0)
  }

  @Test func logTailKeepsOnlyKnownFields() throws {
    let f = Fixture()
    defer { f.clean() }
    try f.write("logs/app.log", """
      [2026-10-01T12:00:00.000Z] launch: secret
      [2026-10-01T12:00:01.000Z] error: /private/secret
      [2026-10-01T12:00:02.000Z] take: outcome=delivered target=secret total=511 error=secret
      """)
    let args = ["logs", "--limit", "2"]
    let response = try f.json(args)
    #expect(response["lines"] as? [String] == [
      "[2026-10-01T12:00:01.000Z] error:",
      "[2026-10-01T12:00:02.000Z] take: outcome=delivered total=511",
    ])
    #expect(try !f.run(args).contains("secret"))
  }

  @Test func rejectsBadOptionsAndRedirectedInputs() throws {
    let f = Fixture()
    defer { f.clean() }
    for args in [["history", "--limit", "101"], ["logs", "--limit", "0"], ["history", "--app"],
                 ["stats", "--text"], ["status", "--json", "--json"], ["history", "--search", "--text"]] {
      #expect(throws: DataFiles.Failure.self) { try f.run(args) }
    }
    try f.write("logs/target", "secret")
    try FileManager.default.createSymbolicLink(at: f.logs.appendingPathComponent("app.log"),
                                               withDestinationURL: f.logs.appendingPathComponent("target"))
    #expect(throws: DataFiles.Failure.self) { try f.run(["logs"]) }
  }
}
