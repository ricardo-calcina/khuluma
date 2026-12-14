import Foundation
import Testing
@testable import KhulumaCore

struct PromptSpellingsTests {
  private func rule(_ a: String = "trela", _ b: String = "trello") -> String {
    let source = PromptSpellings.digest(a)
    let term = PromptSpellings.digest(b)
    return #"{"source":"\#(source)","term":"\#(term)","length":\#(a.count)}"#
  }

  private func model(_ rules: String) -> PromptSpellings? {
    PromptSpellings(data: Data(#"{"version":1,"rules":[\#(rules)]}"#.utf8))
  }

  @Test func theSameApprovedSpellingIsRequiredInTheCurrentTake() throws {
    let trained = try #require(model(rule()))
    let text = "Keep Trello. Write to Trela, then open trela."
    let fixed = trained.apply(text, vocabulary: ["Trello"])
    #expect(fixed.text == "Keep Trello. Write to Trello, then open Trello.")
    #expect(fixed.edits == 2)
    #expect(trained.apply(text, vocabulary: ["Other"]).edits == 0)
    #expect(trained.apply(text, vocabulary: ["Trello", "Trela"]).edits == 0)
    #expect(trained.apply(text, vocabulary: ["Trello"], protecting: ["Trela Jones"]).edits == 0)
    for protected in [
      "Keep Trela.", "Trello. Fix trela.swift", "Trello. Edit some_trela", "Trello. Say “Trela”.",
      "Trello. Update 'Trela' today.", "Trello. Look at Trela’s timings.", "Trello. Open /docs/Trela.",
    ] {
      #expect(trained.apply(protected, vocabulary: ["Trello"]).edits == 0)
    }
  }

  @Test func malformedConflictingOrRiskyAliasesCannotChangeText() throws {
    #expect(model("") == nil)
    #expect(model(rule() + "," + rule()) == nil)
    #expect(model(rule("trello", "trello")) == nil)
    #expect(model(rule("foo", "food")) == nil)
    #expect(PromptSpellings(data: Data(repeating: 0, count: 4097)) == nil)
    let danger = try #require(model(rule("never", "neve")))
    #expect(danger.apply("Tell Neve never to send.", vocabulary: ["Neve"]).edits == 0)
    let instruction = try #require(model(rule("waits", "wait")))
    #expect(instruction.apply("Wait here while she waits.", vocabulary: ["Wait"]).edits == 0)
  }
}
