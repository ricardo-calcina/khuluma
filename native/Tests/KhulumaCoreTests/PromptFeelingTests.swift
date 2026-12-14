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
