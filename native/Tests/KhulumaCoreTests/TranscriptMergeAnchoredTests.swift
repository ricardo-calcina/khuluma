import Testing
@testable import KhulumaCore

/// TranscriptMerge.mergeTailAnchored: the tail may extend the full
/// transcript anchored on a shared run, but it can never repeat it.
struct TranscriptMergeAnchoredTests {
  private func merge(_ full: String, _ tail: String) -> String {
    TranscriptMerge.mergeTailAnchored(full: full, tail: tail)
  }

  @Test func anIdenticalEndingKeepsFullByteForByte() {
    let full = "so  the plan is to ship it, today."
    #expect(merge(full, "to ship it today") == full)
  }

  @Test func extraTailWordsAreAppendedOnce() {
    #expect(merge("I went to the shop", "to the shop today early")
      == "I went to the shop today early")
  }

  @Test func oneWordDifferentMidTailKeepsFull() {
    #expect(merge("I said going to the shop today", "I said going to a shop today")
      == "I said going to the shop today")
  }

  @Test func aDifferentLastWordAtEqualLengthKeepsFull() {
    #expect(merge("the big cat sat", "the big cat stood") == "the big cat sat")
  }

  @Test func noSharedRunOfThreeKeepsFull() {
    // The old merge appended the tail here; the anchored one must not.
    #expect(merge("alpha beta gamma delta", "xyz different words entirely")
      == "alpha beta gamma delta")
  }

  @Test func punctuationAndCaseStillMatch() {
    let full = "Okay, so that's it."
    #expect(merge(full, "okay so that's it") == full)
  }

  @Test func aTailThatLostWordsKeepsFull() {
    #expect(merge("we should leave now please", "we should leave")
      == "we should leave now please")
  }

  @Test func aMatchInsideTheLastEightyTokensWorks() {
    let filler = (1...100).map { "w\($0)" }.joined(separator: " ")
    let full = filler + " the red car drove off"
    #expect(merge(full, "the red car drove off slowly")
      == filler + " the red car drove off slowly")
  }

  @Test func aMatchOnlyEarlierThanTheLastEightyIsIgnored() {
    let filler = (1...100).map { "w\($0)" }.joined(separator: " ")
    let full = "alpha bravo charlie " + filler
    #expect(merge(full, "alpha bravo charlie delta") == full)
  }

  @Test func aBlankTailKeepsFull() {
    #expect(merge("the plan", "  \n ") == "the plan")
  }

  // MARK: Echoes of the anchor's last word

  @Test func anEchoedLastWordIsNotAppended() {
    let full = "I know where it came from."
    #expect(merge(full, "where it came from from.") == full)
  }

  @Test func repeatedEchoesOfTheLastWordAreNotAppended() {
    let full = "I know where it came from."
    #expect(merge(full, "where it came from from from.") == full)
  }

  @Test func anEchoedLastWordWithNewSpeechIsAppended() {
    let full = "I know where it came from."
    // The guarded echo must not block real rescued speech after it.
    #expect(merge(full, "where it came from from yesterday")
      == "I know where it came from. from yesterday")
  }

  @Test func newSpeechAfterTheAnchorIsAppended() {
    let full = "I know where it came from."
    let merged = merge(full, "where it came from yesterday")
    #expect(merged == "I know where it came from. yesterday")
  }

  @Test func anEchoIsBlockedOnlyWhenNothingButTheEchoFollows() {
    // Genuine rescued speech that happens to repeat a different word extends.
    #expect(merge("we went to the beach", "to the beach beach ball games")
      == "we went to the beach beach ball games")
  }
}
