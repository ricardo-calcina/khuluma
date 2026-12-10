import Foundation
import Testing
@testable import KhulumaCore

/// Sentence casing after the tagger deletes words (`CleanupCaseRepair`).
@Suite struct CleanupCaseRepairTests {
  private func repair(_ raw: String, _ tagged: String, protected: [String] = []) -> String {
    CleanupCaseRepair.apply(raw: raw, tagged: tagged, protectedTerms: protected)
  }

  // MARK: a survivor that now starts a sentence

  @Test func aDeletedSentenceOpenerHandsItsCapitalToTheNextWord() {
    #expect(repair("He won't get it. Like, he might not.", "He won't get it. he might not.")
      == "He won't get it. He might not.")
    #expect(repair("Do you know what I mean? Like, that's the point.", "Do you know what I mean? that's the point.")
      == "Do you know what I mean? That's the point.")
  }

  @Test func aDeletedStutterAtTheStartOfTheTextHandsOverItsCapital() {
    #expect(repair("So so we ship today.", "we ship today.") == "We ship today.")
    #expect(repair("Um, we ship today.", "we ship today.") == "We ship today.")
  }

  @Test func aLowercaseOpenerGivesNoCapital() {
    #expect(repair("um we ship today.", "we ship today.") == "we ship today.")
    #expect(repair("It is fine. like he said.", "It is fine. he said.") == "It is fine. he said.")
  }

  // MARK: never lowercase after . ? !

  @Test func aWordAfterSentenceEndingPunctuationIsNeverLeftLowercase() {
    #expect(repair("It was fine basically. But we left.", "It was fine basically. but we left.")
      == "It was fine basically. But we left.")
    #expect(repair("Really? Yes it is!", "Really? yes it is!") == "Really? Yes it is!")
  }

  // MARK: an orphaned capital

  @Test func aCapitalLeftMidSentenceAfterADeletedFragmentIsLowercased() {
    #expect(repair("This allows for a. Leveraging the cache is fast.", "This allows for Leveraging the cache is fast.")
      == "This allows for leveraging the cache is fast.")
    #expect(repair("We only actually pay. Cost goes up.", "We only actually pay Cost goes up.")
      == "We only actually pay cost goes up.")
  }

  @Test func anOrphanedCapitalKeepsIAcronymsCamelCaseProtectedTermsAndNames() {
    #expect(repair("We ship it. I think so.", "We ship it I think so.") == "We ship it I think so.")
    #expect(repair("We ship it. I'm sure.", "We ship it I'm sure.") == "We ship it I'm sure.")
    #expect(repair("We ship it. NASA agrees.", "We ship it NASA agrees.") == "We ship it NASA agrees.")
    #expect(repair("We ship it. GitHub agrees.", "We ship it GitHub agrees.") == "We ship it GitHub agrees.")
    #expect(repair("We ship it. Hex agrees.", "We ship it Hex agrees.", protected: ["Hex"]) == "We ship it Hex agrees.")
    // A name the raw text also capitalises mid-sentence.
    #expect(repair("Ask Priya. Priya agrees.", "Ask Priya Priya agrees.") == "Ask Priya Priya agrees.")
  }

  @Test func aCapitalAfterANewLineOrFullStopIsKept() {
    #expect(repair("Ship it. Then stop.", "Ship it. Then stop.") == "Ship it. Then stop.")
    #expect(repair("Ship it. Then stop.", "Ship it\nThen stop.") == "Ship it\nThen stop.")
  }

  @Test func textTheTaggerLeftAloneOrCannotBeAlignedIsReturnedByteForByte() {
    let tagged = "  Ship it.\n\nthen   stop.  "
    #expect(repair("Ship it. then stop.", tagged) == tagged)
    #expect(repair("one two", "completely different words") == "completely different words")
    #expect(repair("", "anything") == "anything")
  }

  @Test func identifiersAndFileNamesAreNeverRecased() {
    #expect(repair("Done. Um, settings.json changed.", "Done. settings.json changed.") == "Done. settings.json changed.")
  }
}
