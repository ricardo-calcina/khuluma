import CoreML
import Foundation
import Testing
@testable import KhulumaDaemonKit

struct FastNanoTests {
  @Test func theRunnerUpMayBeOnEitherSideOfTheChosenToken() {
    func close(_ scores: [Float], winner: Int) -> NanoBlock.Alternative? {
      scores.withUnsafeBufferPointer { NanoBlock.Alternative.close(to: winner, in: $0) }
    }
    #expect(close([4, 3, -1], winner: 0)?.token == 1)
    #expect(close([3, 1, 3.5], winner: 2)?.token == 0)
    #expect(close([-2, -0.5, -0.75, -1], winner: 1)?.gap == 0.25)
    #expect(close([2, 2], winner: 0)?.gap == 0)
    #expect(close([4, 2.99], winner: 0) == nil)
    #expect(close([4, 3], winner: 1) == nil)
    #expect(close([1, .infinity], winner: 1) == nil)
    #expect(close([1], winner: 0) == nil)
    #expect(close([1, 2], winner: 2) == nil)
  }

  @Test func onlyLexicalCompetitorsMarkTheExactWord() {
    let vocabulary = [
      5: "▁Try", 6: "▁re", 7: "view", 8: "ing", 9: ".", 10: "▁try", 11: "!",
      12: "write", 13: "ed", 14: "▁", 15: "<0x30>", 16: "<|end|>",
    ]
    let result = NanoBlock.Result(
      tokens: [5, 6, 7, 8, 9, 14, 14, 5], calls: 1, nearby: [
        0: .init(token: 10, gap: 0), 2: .init(token: 12, gap: 0.7), 3: .init(token: 13, gap: 0.2),
        4: .init(token: 11, gap: 0), 7: .init(token: 16, gap: 0),
      ])
    #expect(result.reviewMargins(text: "Try reviewing. Try", vocabulary: vocabulary) == [1: 0.2])
    #expect(result.reviewMargins(text: "Try Try reviewing.", vocabulary: vocabulary).isEmpty)
    let bytes = NanoBlock.Result(tokens: [15, 7], calls: 1, nearby: [1: .init(token: 12, gap: 0.2)])
    #expect(bytes.reviewMargins(text: "0view", vocabulary: vocabulary).isEmpty)
  }

  private let prompt = [8, 7, 4, 5, 12, 13]

  @Test func theFirstDisagreementInvalidatesTheRestOfABlock() {
    var stream = NanoDraft(prompt: prompt, eos: 3, guesses: [22, 23, 24, 25])
    let block = stream.inputs(width: 10)
    #expect(block == prompt + [22, 23, 24, 25])
    // Every prompt position before its last has bogus predictions. The
    // decoder changes the second word to 46. Nothing after it can be used.
    var touched: [Int] = []
    stream.accept(for: block, available: 10) { row, position in
      touched.append(row)
      #expect(position == touched.count - 1)
      return [3, 3, 3, 3, 3, 22, 46, 99, 3, 88][row]
    }
    #expect(touched == [5, 6])
    #expect(!stream.finished && stream.tokens == [22, 46])
    #expect(stream.consumed == 7)
    #expect(stream.inputs(width: 4) == [46, 24, 25, 3])
    touched = []
    stream.accept(for: stream.inputs(width: 4), available: 4) { row, _ in
      touched.append(row)
      return [24, 25, 3, 8][row]
    }
    #expect(touched == [0, 1, 2])
    #expect(stream.finished && stream.tokens == [22, 46, 24, 25])
  }

  @Test func everyDraftLengthAndErrorPatternStillProducesTheGreedySequence() {
    // A toy next-token model depends on the whole prefix. The speculative
    // predictions after a false guess will be plausible but wrong.
    func step(_ history: [Int]) -> Int {
      5 + history.reduce(0, { ($0 * 59 + $1 * 13) % 421 })
    }
    let eos = 3
    for length in [0, 1, 5, 10, 11, 39, 126, 247, 250, 251, 252, 310] {
      var reference: [Int] = []
      for _ in 0..<length { reference.append(step(prompt + reference)) }
      for width in [8, 32, 64] {
        for draft in [
          reference, Array(reference.dropFirst(2)), [], Array(reference.reversed()),
          reference.enumerated().map { $0.offset % 7 == 0 ? 4 : $0.element },
        ] {
          var search = NanoDraft(prompt: prompt, eos: eos, guesses: draft)
          var blocks = 0
          while !search.finished && search.consumed < 256 && blocks < 256 {
            let block = search.inputs(width: width)
            var history = Array((prompt + search.tokens).prefix(search.consumed))
            var predictions = [Int]()
            for token in block {
              history.append(token)
              predictions.append(history.count >= length + prompt.count ? eos : step(history))
            }
            search.accept(for: block, available: 256 - search.consumed) { i, _ in predictions[i] }
            blocks += 1
          }
          #expect(search.tokens == Array(reference.prefix(251)))
          #expect(search.consumed == min(length + prompt.count, 256))
          #expect(search.finished == (length <= 250))
        }
      }
    }
  }

  @Test func extraAndMissingDraftTokensCanBeSkipped() {
    let draft = [1, 2, 3, 4, 6, 7, 8]
    #expect(NanoDraft.resync([2, 3, 4], in: draft, expected: 3) == 4)
    #expect(NanoDraft.resync([1, 2, 3], in: draft, expected: 5) == 3)
    #expect(NanoDraft.extend([1, 2, 3, 4, 900], using: draft) == draft)
    #expect(NanoDraft.extend([1, 2, 3], using: [3, 4, 5]) == [1, 2, 3])
    #expect(NanoDraft.extend([], using: draft) == draft)
  }

  @Test func shortAcousticTailsNeverTruncateACompleteDraft() {
    let previous = [23, 25, 37, 18, 101]
    let reading = NanoDraft.Source.prefix(previous)
    #expect(reading.guesses { [23, 25, 37, 18] } == previous)
    #expect(reading.guesses { [23, 25, 37, 18, 55] } == previous)
    #expect(reading.guesses { [88, 23, 25, 37, 18, 55] } == previous)
    #expect(reading.guesses { [23, 25, 37, 18, 55, 91] } == [23, 25, 37, 18, 55, 91])
    var called = false
    let exact = NanoDraft.Source.fixed(previous).guesses {
      called = true
      return [23, 25, 37, 18, 55, 91]
    }
    #expect(!called)
    #expect(exact == previous)
  }

  @Test func noPartialWordOrChangedSampleCanBypassFinalRecognition() {
    var plan = NanoRolling(width: 8, hop: 6, previews: [3, 6], minGap: 0)
    let words = [1, 2, 3, 4]
    var seen = [[Int]]()
    func decode(_ samples: [Float], _ guesses: [Int]) -> NanoRolling.Window {
      seen.append(guesses)
      return .init(tokens: [samples.count], calls: 1)
    }
    let wave = (1...14).map(Float.init)
    #expect(plan.nextPreview == 3)
    _ = plan.read(Array(wave.prefix(3)), final: false, vocabulary: [:], decode: decode)
    #expect(plan.nextPreview == 6)
    _ = plan.read(Array(wave.prefix(6)), final: false, vocabulary: [:], decode: decode)
    #expect(plan.nextPreview == 8)
    let partial = plan.read(Array(wave.prefix(11)), final: false, vocabulary: [:], decode: decode)
    #expect(partial.tokens == [8, 5] && partial.misses == 2)
    let full = plan.read(wave, final: true, vocabulary: [:], decode: decode)
    #expect(full.tokens == [8, 8] && full.hits == 1 && full.misses == 1)
    #expect(seen == [[], [3], [6], [], [5]])
    let changed = plan.read([0] + wave.dropFirst(), final: true, vocabulary: [:], decode: decode)
    #expect(changed.hits == 0 && changed.misses == 2)
    #expect(seen.suffix(2) == [[], []])
    _ = plan.read(wave, final: false, vocabulary: [:]) { _, _ in .init(tokens: words) }
    let same = plan.read(wave, final: true, vocabulary: [:], decode: decode)
    #expect(same.hits == 2 && same.misses == 0)
  }

  @Test func aFailedSecondWindowCannotCommitAFailedPreview() throws {
    var cache = NanoRolling(width: 8, hop: 6, previews: [3, 6], minGap: 0)
    let audio = (1...13).map(Float.init)
    var failed = false
    do {
      _ = try cache.read(audio, final: false, vocabulary: [:]) { clip, _ in
        if clip.count < 8 { throw NanoBlockError.invalidModel }
        return .init(tokens: [42])
      }
    } catch { failed = true }
    let reading = cache.read(audio, final: true, vocabulary: [:]) { _, _ in .init(tokens: [12]) }
    #expect(failed && reading.tokens == [12, 12] && reading.hits == 0)
  }

  @Test func eachTimeInAnOverlapBelongsToOneWindow() {
    let width = 32_000, hop = 16_000
    var cache = NanoRolling(width: width, hop: hop)
    let wave = [Float](repeating: 1, count: width + hop)
    let reading = cache.read(wave, final: true, vocabulary: [:]) { _, _ in
      .init(tokens: [1, 2], marks: [
        .init(text: "a", startMs: 0, endMs: 300),
        .init(text: "b", startMs: 700, endMs: 900),
        .init(text: "c", startMs: 1100, endMs: 1400, reviewMargin: 0.125),
        .init(text: "d", startMs: 1700, endMs: 1900),
      ])
    }
    #expect(reading.marks.map(\.startMs) == [0, 700, 1100, 1700, 2100, 2700])
    #expect(reading.marks.compactMap(\.reviewMargin) == [0.125, 0.125])
  }

  @Test func matchingTheSameWordTwiceNeedsAnInterveningBlank() {
    // Column 0 is blank. Repeated labels cannot share a frame, even if
    // the acoustic model would like to skip straight to the second copy.
    let values: [Float] = [0, 2, 0, 3, 8, 1, 1, 4, 3, 0]
    #expect(NanoTiming.path(scores: values, columns: 2, labels: [1, 1], blank: 0) == [0...1, 3...3])
    #expect(NanoTiming.path(scores: [0, 3, 0, 3], columns: 2, labels: [1, 1], blank: 0) == nil)
    #expect(NanoTiming.path(scores: [0, 4, 1, 0, 1, 4], columns: 3, labels: [1, 2], blank: 0)
            == [0...0, 1...1])
    #expect(NanoTiming.path(scores: [.nan, .nan], columns: 2, labels: [1], blank: 0) == nil)
    #expect(NanoTiming.path(scores: values, columns: 2, labels: [3], blank: 0) == nil)
  }

  @Test func missingOrDamagedPrivateDraftsAreRejected() {
    for size in [0, 4, 20, 100, 1000] {
      #expect(throws: NanoBlockError.self) { _ = try NanoHead(data: Data(repeating: 0, count: size)) }
    }
    let invalid = [Int32(1024), Int32.max, 4, 0].withUnsafeBytes { Data($0) }
    #expect(throws: NanoBlockError.self) { _ = try NanoHead(data: Data("KHD1".utf8) + invalid) }
  }
}
