import Foundation
import Testing
@testable import KhulumaDaemonKit

struct LabWordClockTests {
  private typealias Word = LabRecognizer.Word
  private typealias Mark = NanoRolling.Mark

  private func word(_ text: String, _ ms: Int) -> Word {
    Word(text: text, startMs: ms, endMs: ms + 140, confidence: 0.23)
  }

  @Test func onlyTheTimeOfTheSameWordCanChange() {
    let input = [word("do", 100), word("not", 340), word("ship", 580)]
    let result = LabWordClock.refine(input, sampleCount: 16_000) { chunk, phrase in
      #expect(chunk == 0..<16_000 && phrase == "do not ship")
      return [Mark(text: "do", startMs: 160, endMs: 320), Mark(text: "not", startMs: 400, endMs: 560),
              Mark(text: "ship", startMs: 640, endMs: 960)]
    }
    #expect(result.map(\.text) == input.map(\.text))
    #expect(result.map(\.confidence) == input.map(\.confidence))
    #expect(result.map(\.startMs) == [160, 400, 640])
    #expect(result.map(\.endMs) == [320, 560, 960])
  }

  @Test func repeatedWordOrInconsistentOrderCannotMoveAnotherWord() {
    let input = [word("really", 100), word("really", 340)]
    let a = Mark(text: "really", startMs: 80, endMs: 240)
    let b = Mark(text: "really", startMs: 400, endMs: 640)
    for answer in [[], [a], [b, a], [a, Mark(text: "sorry", startMs: 240, endMs: 400)]] {
      let output = LabWordClock.refine(input, sampleCount: 16_000) { _, _ in answer }
      #expect(output == input)
    }
    let shifted = LabWordClock.refine([input[0]], sampleCount: 16_000) { _, _ in
      [Mark(text: "really", startMs: 750, endMs: 970)]
    }
    #expect(shifted == [input[0]])
  }

  @Test func noWordIsDuplicatedOrLostAtAWindowBoundary() {
    let input = [word("one", 230), word("two", 31_980), word("three", 32_620), word("four", 38_540)]
    var calls = [String]()
    let result = LabWordClock.refine(input, sampleCount: 40 * 16_000) { range, phrase in
      calls.append(phrase)
      if range.lowerBound == 0 {
        return [Mark(text: "one", startMs: 320, endMs: 480),
                Mark(text: "two", startMs: 32_000, endMs: 32_160),
                Mark(text: "three", startMs: 32_640, endMs: 32_800)]
      }
      #expect(range == 480_000..<640_000)
      return [Mark(text: "two", startMs: 1_900, endMs: 2_160),
              Mark(text: "three", startMs: 2_720, endMs: 2_880),
              Mark(text: "four", startMs: 8_640, endMs: 8_880)]
    }
    #expect(calls == ["one two three", "two three four"])
    #expect(result.map(\.startMs) == [320, 32_000, 32_720, 38_640])
    #expect(result.map(\.text) == input.map(\.text))
  }

  @Test func invalidInputAndAnAbsentClockKeepPlaybackUsable() async {
    let words = [word("ready", 120)]
    let timer = LabWordClock(directory: nil)
    let audio = [Float](repeating: 0, count: 16_000)
    let original = await timer.refine(words, audio: audio)
    #expect(original.words == words)
    #expect(original.events == nil)
    for input in [[], [word("bad", -1)], [word("two words", 50)], [word("b", 340), word("a", 100)]] {
      let result = LabWordClock.refine(input, sampleCount: 16_000) { _, _ in
        Issue.record("Should not have called the clock")
        return []
      }
      #expect(result == input)
    }
  }
}
