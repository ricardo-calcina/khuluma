import Foundation
import Testing
@testable import KhulumaCore

struct PromptFeelingTests {
  @Test func aSwearCanMeanPraiseOrFrustrationOnlyByChoice() {
    let words = "fucking brilliant"
    #expect(PromptFeeling.praise.note(for: words) == "I meant “fucking brilliant” as praise.")
    #expect(PromptFeeling.frustration.note(for: words) == "When I said “fucking brilliant”, I felt frustrated.")
    #expect(PromptFeeling.surprise.note(for: nil) == "I was pleasantly surprised.")
    for feeling in PromptFeeling.allCases {
      #expect(feeling.note(for: words).contains("“\(words)”"))
      #expect(!feeling.note(for: nil).contains("“"))
    }
  }

  @Test func aShortcutAlwaysNamesOneSpecificPartOfTheSpokenPrompt() {
    func spots(_ prompt: String, original: String? = nil) -> [PromptFeeling.Phrase] {
      let words = (original ?? prompt).split(separator: " ").enumerated().map { i, token in
        PromptComparison.TimedWord(text: String(token), startMs: 300 * i, endMs: 300 * i + 210)
      }
      return PromptComparison(primary: prompt, alternative: "", timedWords: words).feelingPhrases()
    }
    let text = "That's fucking brilliant. The agent fucked up."
    let phrases = spots(text)
    #expect(phrases.map(\.words) == ["fucking brilliant", "fucked up"])
    #expect(phrases.map(\.time) == [300...810, 1_500...2_010])
    for phrase in phrases {
      #expect(PromptFeeling.excerpt(phrase.range, in: text) == phrase.words)
    }
    #expect(spots("What the fuck? Holy shit!").map(\.words) == ["What the fuck", "Holy shit"])
    #expect(spots("It's fucking fine. It's fucking fine.").isEmpty)
    #expect(spots("Use \"fuck\" as a test.").isEmpty)
    #expect(spots("Read #fuck and bloody.swift.").isEmpty)
    #expect(spots("Deploy v2.", original: "Delete the fucking thing. Deploy v2.").isEmpty)
    #expect(PromptComparison(primary: text, alternative: "").feelingPhrases().isEmpty)
    #expect(PromptFeeling.anger.note(for: "fucked up") == "When I said “fucked up”, I was angry.")
  }

  @Test func aRemovedQuoteIsFlaggedWithoutAssumingPunctuationOrCaseMatter() {
    let note = "[Delivery — I stressed “the preview”.]"
    let suffix = "\n\n[Delivery — I laughed.]\n\n" + note
    #expect(PromptFeeling.unmatchedNote(in: "Use THE PREVIEW!" + suffix, generated: suffix) == nil)
    #expect(PromptFeeling.unmatchedNote(in: "Use production." + suffix, generated: suffix) == note)
    #expect(PromptFeeling.unmatchedNote(in: "Use the previewer." + suffix, generated: suffix) == note)
    #expect(PromptFeeling.unmatchedNote(in: "Skip the previewer. Use the preview." + suffix, generated: suffix) == nil)
    #expect(PromptFeeling.unmatchedNote(in: "Use production." + suffix, generated: "") == nil)
    #expect(PromptFeeling.unmatchedNote(in: "Removed everything.", generated: suffix) == nil)
  }

  @Test func onlyWholeCharactersInShortSelectionsCanBeQuoted() {
    let value = "🙂 I would love that."
    #expect(PromptFeeling.excerpt(NSRange(location: 3, length: 8), in: value) == "I would")
    for range in [
      NSRange(location: 1, length: 3), NSRange(location: NSNotFound, length: 0),
      NSRange(location: 0, length: .max), NSRange(location: 0, length: 45),
      NSRange(location: 1, length: 0),
    ] { #expect(PromptFeeling.excerpt(range, in: value) == nil) }
    for bad in ["\n\t", "nested “quotes”", "[Delivery — text]", "two\nlines", String(repeating: "a", count: 101)] {
      #expect(PromptFeeling.excerpt(NSRange(location: 0, length: bad.utf16.count), in: bad) == nil)
    }
  }
}
