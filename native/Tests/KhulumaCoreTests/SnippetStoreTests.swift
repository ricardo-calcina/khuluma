import Foundation
import KhulumaCore
import KhulumaTestSupport
import Testing

@Suite(TestFixtures())
struct SnippetStoreTests {
  private var store: SnippetStore { SnippetStore(root: TestFixtures.root) }
  private let signature = VoiceSnippet(trigger: " My   Signature ", body: "  Best,\nSam\n\nInsert another.\n")

  @Test func onlyACompleteCommandPastesLiteralText() throws {
    try store.save([signature], replacing: [])
    #expect(store.expand("  INSERT\tmy Signature!  ") == signature.body)
    #expect(store.expand("Insert my signature.") == signature.body)
    for text in ["my signature", "insert", "insert my", "insert my signature please",
                 "Please insert my signature.", "insert my, signature.", "insert my signatures"] {
      #expect(store.expand(text) == nil)
    }
  }

  @Test func privateEditsAndDeletionRejectStaleWrites() throws {
    #expect(try store.load().isEmpty)
    try store.save([signature], replacing: [])
    let file = TestFixtures.root.appendingPathComponent("snippets.json")
    let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
    #expect(attrs[.posixPermissions] as? Int == 0o600)
    let edited = VoiceSnippet(trigger: "sign off", body: "Regards,\nPat")
    try store.save([edited], replacing: [signature])
    #expect(throws: DataFiles.Failure.self) { try store.save([], replacing: [signature]) }
    #expect(store.expand("insert my signature") == nil)
    #expect(store.expand("insert sign off") == edited.body)
    try store.save([], replacing: [edited])
    #expect(store.expand("insert sign off") == nil)
  }

  @Test func invalidEditsLeaveSavedSnippetsAlone() throws {
    try store.save([signature], replacing: [])
    for invalid in [VoiceSnippet(trigger: "my signature", body: "duplicate"),
                    VoiceSnippet(trigger: "   ", body: "blank trigger"),
                    VoiceSnippet(trigger: "address.", body: "terminal punctuation"),
                    VoiceSnippet(trigger: "address", body: " \n\t")] {
      #expect(throws: DataFiles.Failure.self) {
        try store.save([signature, invalid], replacing: [signature])
      }
    }
    #expect(try store.load() == [signature])
  }

  @Test func invalidFileCannotExpandOrBeOverwritten() throws {
    let file = TestFixtures.root.appendingPathComponent("snippets.json")
    let malformed = Data("not JSON".utf8)
    try malformed.write(to: file)
    #expect(store.expand("insert my signature") == nil)
    #expect(throws: (any Error).self) { try store.save([signature], replacing: []) }
    #expect(try Data(contentsOf: file) == malformed)
  }

  @Test func rejectsSymbolicLinks() throws {
    let file = TestFixtures.root.appendingPathComponent("snippets.json")
    let other = TestFixtures.root.appendingPathComponent("other")
    try JSONEncoder().encode([signature]).write(to: other)
    try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
    #expect(store.expand("insert my signature") == nil)
    #expect(throws: DataFiles.Failure.self) { try store.save([], replacing: [signature]) }
  }
}
