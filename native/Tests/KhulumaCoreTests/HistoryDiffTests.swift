import Testing
@testable import KhulumaCore

struct HistoryDiffTests {
  @Test func replacementsPreserveOriginalRanges() throws {
    let raw = "👋  hello um friend\nhello"
    let cleaned = "👋  Hello, friend\nhello!"
    let diff = try #require(HistoryDiff(raw: raw, cleaned: cleaned))
    #expect(diff.removed == ["hello", "um", "hello"])
    #expect(diff.added == ["Hello,", "hello!"])
    #expect(diff.removed.last?.endIndex == raw.endIndex)
    #expect(diff.added.last?.endIndex == cleaned.endIndex)
  }

  @Test func repeatedWordsAndWhitespace() throws {
    let diff = try #require(HistoryDiff(raw: "go go now", cleaned: "go now"))
    #expect(diff.removed == ["go"])
    #expect(diff.added.isEmpty)
    let spaces = try #require(HistoryDiff(raw: "one two", cleaned: "one\n two"))
    #expect(spaces.removed.isEmpty && spaces.added.isEmpty)
  }

  @Test func longInputsSkipHighlighting() {
    #expect(HistoryDiff(raw: String(repeating: "a ", count: 513), cleaned: "a") == nil)
    #expect(HistoryDiff(raw: "a", cleaned: String(repeating: "b", count: 32_769)) == nil)
  }
}
