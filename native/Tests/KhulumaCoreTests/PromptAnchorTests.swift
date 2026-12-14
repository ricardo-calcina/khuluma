import Foundation
import KhulumaCore
import Testing

struct PromptAnchorTests {
  private func anchor(_ event: ClosedRange<Int>, _ text: String, raw: String? = nil, pause: Bool = false) -> PromptAnchor? {
    let words = (raw ?? text).split(separator: " ").enumerated().map { n, word in
      PromptComparison.TimedWord(text: String(word), startMs: n * 500, endMs: n * 500 + 240)
    }
    let timing = PromptComparison(primary: text, alternative: "", timedWords: words)
    return timing.anchor(for: event, pause: pause)
  }

  @Test func highlightsTheWordsActuallyWithinTheRaisedPassage() throws {
    let text = "🎉 that is fucking brilliant, thank you."
    let match = try #require(anchor(1400...2350, text))
    #expect(match.text == "fucking brilliant")
    #expect(match.position == .during)
    #expect((text as NSString).substring(with: match.range) == match.text)
  }

  @Test func aPauseCanBeHeardBesideAUniquePhrase() throws {
    let text = "Wait. Please keep the old one."
    let first = try #require(anchor(245...480, text, pause: true))
    #expect(first.text == "Please keep the" && first.position == .before)
    let last = try #require(anchor(2800...3600, text, pause: true))
    #expect(last.text == "the old one" && last.position == .after)
  }

  @Test func avoidsStaleOrNonUniqueQuotes() {
    #expect(anchor(5...230, "Yes yes yes.") == nil)
    #expect(anchor(500...1000, "Keep this.", raw: "Keep discarded this.") == nil)
    #expect(anchor(-1...0, "You're right.") == nil)
    #expect(anchor(8000...9000, "Wait.", pause: true) == nil)
  }
}
