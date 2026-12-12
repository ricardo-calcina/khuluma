import Foundation
@testable import KhulumaCore
import KhulumaTestSupport
import Testing

@Suite(TestFixtures())
struct T3SenderTests {
  private let environment = UUID().uuidString.lowercased()
  private let thread = UUID().uuidString.lowercased()
  private var route: String { "t3code://app/#/\(environment)/\(thread)" }
  private var root: URL { TestFixtures.root }

  @Test func onlyAnExactConversationRouteIsAccepted() throws {
    let address = try #require(T3Address(URL(string: route)!))
    #expect(address.threadID == thread && address.environmentID == environment)
    for invalid in [route + "/extra", route + "?edit", "t3code://app/#/\(thread)", "https://app/#/\(environment)/\(thread)",
                    "t3code://app/#/\(environment)/draft"] {
      #expect(T3Address(URL(string: invalid)!) == nil)
    }
  }

  @Test func acceptsOnlyCanonicalAgentLaunchedChats() throws {
    let root = "t3code://app/#/\(environment)/"
    let id = "mcp:launch:" + String(repeating: "a0", count: 32)
    for valid in [id, id.replacingOccurrences(of: ":", with: "%3A")] {
      let url = try #require(URL(string: root + valid))
      #expect(T3Address(url)?.threadID == id)
    }
    for invalid in [String(id.dropLast()), id + "a", id + "?x", id + "/draft",
                    id.replacingOccurrences(of: "a0", with: "zz"), "mcp:other:" + id] {
      let url = try #require(URL(string: root + invalid))
      #expect(T3Address(url) == nil)
    }
  }

  private func fixture() throws -> T3Address {
    for name in ["userdata", "bin"] {
      try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
    }
    try Data(environment.utf8).write(to: root.appendingPathComponent("userdata/environment-id"))
    let cli = root.appendingPathComponent("bin/t3")
    let script = """
    #!/bin/sh
    set -eu
    cd "$T3CODE_HOME"
    [ "$1" = thread ] && [ "$3" = "\(thread)" ] || exit 1
    case "$2" in
      show) [ "$4" = --messages ] && [ "$5" = 0 ] || exit 1
            touch checked
            cat state ;;
      send) [ "$4" = - ] || exit 1
            cat >> received
            cat receipt ;;
      *) exit 1 ;;
    esac
    if [ -f "fail-$2" ]; then exit 1; fi
    """
    try Data(script.utf8).write(to: cli)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
    return try #require(T3Address(URL(string: route)!))
  }

  private var ready: String {
    """
    {"thread":{"threadId":"\(thread)","status":"completed","pendingRequestCount":0,"archived":false,"settled":false,"snoozed":false}}
    """
  }

  @Test func noSubmissionIfThreadIsUnsafeOrUnknown() throws {
    let target = try fixture()
    for state in [ready.replacingOccurrences(of: "completed", with: "running"),
                  ready.replacingOccurrences(of: ":0", with: ":1"),
                  ready.replacingOccurrences(of: "false", with: "true"),
                  ready.replacingOccurrences(of: thread, with: UUID().uuidString), "{}"] {
      try Data(state.utf8).write(to: root.appendingPathComponent("state"))
      #expect(throws: (any Error).self) { try T3Sender.send("test", to: target, root: root) { true } }
    }
    try Data(ready.utf8).write(to: root.appendingPathComponent("state"))
    try Data("another".utf8).write(to: root.appendingPathComponent("userdata/environment-id"))
    #expect(throws: (any Error).self) { try T3Sender.send("test", to: target, root: root) { true } }
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("received").path))
  }

  @Test(arguments: ["show", "send"])
  func cliFailureOverridesValidOutputWithoutRetry(command: String) throws {
    let target = try fixture()
    try Data(ready.utf8).write(to: root.appendingPathComponent("state"))
    let receipt = "{\"threadId\":\"\(thread)\",\"delivery\":\"started\"}"
    try Data(receipt.utf8).write(to: root.appendingPathComponent("receipt"))
    try Data().write(to: root.appendingPathComponent("fail-\(command)"))
    #expect(throws: (any Error).self) { try T3Sender.send("test", to: target, root: root) { true } }
    let received = root.appendingPathComponent("received")
    if command == "show" {
      #expect(!FileManager.default.fileExists(atPath: received.path))
    } else {
      #expect(try Data(contentsOf: received) == Data("test".utf8))
    }
  }

  @Test func localEnvironmentChangedDuringLookup() throws {
    let target = try fixture()
    let environmentFile = root.appendingPathComponent("userdata/environment-id")
    try Data(ready.utf8).write(to: root.appendingPathComponent("state"))
    #expect(throws: (any Error).self) {
      try T3Sender.send("test", to: target, root: root) {
        try? Data("another".utf8).write(to: environmentFile)
        return true
      }
    }
    #expect(try String(contentsOf: environmentFile, encoding: .utf8) == "another")
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("received").path))
  }

  @Test func composerChangedWhileCheckingIdleThread() throws {
    let target = try fixture()
    try Data(ready.utf8).write(to: root.appendingPathComponent("state"))
    var rechecked = false
    #expect(throws: (any Error).self) {
      try T3Sender.send("test", to: target, root: root) {
        rechecked = FileManager.default.fileExists(atPath: root.appendingPathComponent("checked").path)
        return false
      }
    }
    #expect(rechecked)
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("received").path))
  }

  @Test(arguments: [true, false]) func exactInputAndNoRetry(confirmed: Bool) throws {
    let target = try fixture()
    let text = String(repeating: "🪄 $HOME 'feedback'\n", count: 5000)
    try Data(ready.utf8).write(to: root.appendingPathComponent("state"))
    let receipt = confirmed ? "{\"threadId\":\"\(thread)\",\"delivery\":\"started\"}" : "{}"
    try Data(receipt.utf8).write(to: root.appendingPathComponent("receipt"))
    if confirmed {
      try T3Sender.send(text, to: target, root: root) { true }
    } else {
      #expect(throws: (any Error).self) { try T3Sender.send(text, to: target, root: root) { true } }
    }
    #expect(try Data(contentsOf: root.appendingPathComponent("received")) == Data(text.utf8))
  }
}
