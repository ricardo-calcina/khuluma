import Foundation
import Testing
@testable import KhulumaCore

/// LiveTranscript.FinalPass: the stop-time pass reaches back into covered
/// audio and only ever extends the prefix at shared words.
struct LiveFinalPassTests {
  private let rate = 16_000
  private func start(covered: Double, total: Double, maxWindowMs: Int? = nil) -> Int {
    LiveTranscript.FinalPass.windowStart(coveredSamples: Int(covered * Double(rate)),
                                         totalSamples: Int(total * Double(rate)), sampleRate: rate,
                                         maxWindowMs: maxWindowMs)
  }

  @Test func cohereShortensOnlyReliableOverlaps() {
    let prefix = "Please send the final report on Thursday morning."
    func check(_ first: String, _ seconds: [Int], provider: String = "cohere",
               forced: Bool = false, tail: Int = 2) {
      var starts = [Int]()
      let final = LiveTranscript.FinalPass.recognize(provider: provider, covered: 30 * rate,
        total: (30 + tail) * rate, prefix: prefix, forced: forced) { start in
        starts.append(start / rate)
        return .init(transcript: starts.count == 1 ? first : prefix + " Keep the green logo.")
      }
      #expect(starts == seconds)
      let expected: LiveTranscript.FinalPass.Window = seconds.count > 1 ? .retry :
        (seconds == [17] || tail == 12 ? .normal : .short)
      #expect(final.window == expected)
      #expect(final.merged == prefix + " Keep the green logo.")
    }
    let good = "final report on Thursday morning. Keep the green logo."
    check(good, [24])
    check(good, [26], tail: 6)
    check(good, [26], tail: 12)
    check(good, [17], provider: "parakeet")
    check(good, [17], forced: true)
    for weak in ["", prefix, "on Thursday morning. Keep the green logo.", good + " " + good,
                 "Please send the final report on Friday."] {
      check(weak, [24, 17])
    }
  }

  @Test func aShortTailIsWidenedToFifteenSeconds() {
    // 128.7 s take, last cut at 120.8 s: the window starts at 113.7 s.
    #expect(LiveTranscript.FinalPass.windowStart(coveredSamples: 1_932_800, totalSamples: 2_059_200,
                                                 sampleRate: rate) == 1_819_200)
  }

  @Test func aLongTailStillGetsFourSecondsOfContext() {
    #expect(start(covered: 30, total: 55) == 26 * rate)
  }

  @Test func theWindowNeverStartsBeforeTheTake() {
    #expect(start(covered: 12, total: 13) == 0)
  }

  @Test func newTailWordsExtendThePrefixOnce() {
    #expect(LiveTranscript.FinalPass.merge(
      prefix: "the rescan after fixing everything else",
      window: "after fixing everything else would show a more true amount.")
      == "the rescan after fixing everything else would show a more true amount.")
  }

  @Test func aWindowThatAddsNothingKeepsThePrefix() {
    // Trailing silence: the window only repeats covered words.
    let prefix = "make one that is bespoke to that business and industry."
    #expect(LiveTranscript.FinalPass.merge(prefix: prefix, window: "bespoke to that business and industry")
      == prefix)
  }

  @Test func noSharedWordsAsksForTheTailAlone() {
    #expect(LiveTranscript.FinalPass.merge(prefix: "the big cat sat", window: "a dog ran off") == nil)
    #expect(LiveTranscript.FinalPass.merge(prefix: "the big cat sat", window: "") == nil)
  }

  @Test func aPhraseRepeatedInTheTailIsKept() {
    #expect(LiveTranscript.FinalPass.merge(
      prefix: "please send the report",
      window: "please send the report and then please send the report to finance")
      == "please send the report and then please send the report to finance")
  }

  @Test func overlapHeardDifferentlyFallsBackInsteadOfDroppingWords() {
    #expect(LiveTranscript.FinalPass.merge(
      prefix: "the budget is one hundred and twenty five dollars",
      window: "the budget is 125 dollars total") == nil)
  }

  @Test func theWindowMayReHearThePrefixsLastWord() {
    #expect(LiveTranscript.FinalPass.merge(
      prefix: "I will find a way to make this more seemless",
      window: "find a way to make this more seamless for everyone")
      == "I will find a way to make this more seamless for everyone")
  }

  @Test func aWindowMissingThePrefixsLastWordsFallsBack() {
    #expect(LiveTranscript.FinalPass.merge(
      prefix: "show a more true amount of data",
      window: "show a more true amount") == nil)
  }

  @Test func theContextRunBeatsAShorterRepeatLater() {
    #expect(LiveTranscript.FinalPass.merge(
      prefix: "we looked at it and it was fine",
      window: "looked at it and it was fine so it was fine")
      == "we looked at it and it was fine so it was fine")
  }

  @Test func aLongRepeatedPrefixIsNotDuplicated() {
    let prefix = Array(repeating: "please send the report", count: 7).joined(separator: " ")
    #expect(LiveTranscript.FinalPass.merge(prefix: prefix, window: prefix + " to finance")
      == prefix + " to finance")
  }

  /// Live cuts: Cohere gets more, shorter segments so no segment outgrows its
  /// encoder chunk; Parakeet keeps the cuts it had.
  @Test func liveCutsDependOnTheProvider() {
    let cohere = PauseSegmenter.Config.live(provider: "cohere")
    #expect(cohere.minSegmentMs == 18_000)
    #expect(cohere.maxSegmentMs == 24_000)
    #expect(cohere.pauseMs == 500)
    let parakeet = PauseSegmenter.Config.live(provider: "parakeet")
    #expect(parakeet.minSegmentMs == 12_000)
    #expect(parakeet.maxSegmentMs == 30_000)
    #expect(parakeet.pauseMs == 500)
    #expect(PauseSegmenter.Config.live(provider: "unknown") == parakeet)
    #expect(PauseSegmenter.Config.live(provider: "cohere") != parakeet)
  }

  @Test func onlyCohereCapsTheFinalPassWindow() {
    #expect(LiveTranscript.FinalPass.maxWindowMs(provider: "cohere") == 34_500)
    #expect(LiveTranscript.FinalPass.maxWindowMs(provider: "parakeet") == nil)
  }

  @Test func aCohereWindowIsCappedAtThirtyFourAndAHalfSeconds() {
    // A 24 s tail leaves room for the full 4 s context: the window is 28 s.
    #expect(start(covered: 120, total: 144, maxWindowMs: 34_500) == 116 * rate)
    // A 32 s tail clamps the context to 2.5 s: the window is exactly 34.5 s.
    #expect(start(covered: 120, total: 152, maxWindowMs: 34_500) == 120 * rate - 40_000)
    // A 36 s tail leaves no context at all, but the window still starts at
    // the cut: the tail is the window.
    #expect(start(covered: 120, total: 156, maxWindowMs: 34_500) == 120 * rate)
    // Parakeet has no cap: it still reaches back its 4 s.
    #expect(start(covered: 120, total: 156) == 116 * rate)
  }

  /// End to end: 200 s of speech with pauses, cut for Cohere, then the final
  /// pass at stop. No pass is fed more than Cohere's chunk.
  @Test func everyCohereSegmentAndWindowFitsItsChunk() throws {
    let config = PauseSegmenter.Config.live(provider: "cohere")
    var segmenter = PauseSegmenter(config: config)
    let phrase = tone(seconds: 6) + silence(seconds: 0.6)
    var cuts: [PauseSegmenter.Cut] = []
    var totalSamples = 0
    while totalSamples < rate * 200 {
      cuts += segmenter.feed(phrase)
      totalSamples += phrase.count
    }
    #expect(cuts.count >= 6)
    // Every live segment, including the one still open at stop.
    let starts = [0] + cuts.map(\.sample)
    let ends = cuts.map(\.sample) + [totalSamples]
    for (start, end) in zip(starts, ends) {
      let segmentMs = (end - start) * 1000 / rate
      #expect(segmentMs <= config.maxSegmentMs + config.frameMs)
      #expect(segmentMs <= 34_500)
      #expect(segmentMs + 500 <= 35_000)
    }
    // At stop only the last cut is covered, so that tail is the window.
    let covered = try #require(cuts.last?.sample)
    let start = LiveTranscript.FinalPass.windowStart(
      coveredSamples: covered, totalSamples: totalSamples,
      maxWindowMs: LiveTranscript.FinalPass.maxWindowMs(provider: "cohere"))
    let windowMs = (totalSamples - start) * 1000 / rate
    #expect(windowMs <= 34_500)
    #expect(windowMs + 500 <= 35_000)
  }

  /// End to end, no pauses at all: only the 24 s cap cuts, and the take can
  /// stop anywhere — including just before the next forced cut, with a ~23.9 s
  /// open tail. That is the longest window the Cohere final pass can be given.
  @Test func forcedCutsKeepTheCohereTailInsideItsChunk() throws {
    let config = PauseSegmenter.Config.live(provider: "cohere")

    // A long continuous take: every segment is cut at the cap, none longer.
    var segmenter = PauseSegmenter(config: config)
    let long = tone(ms: 200_000)
    let cuts = segmenter.feed(long)
    #expect(!cuts.isEmpty && cuts.allSatisfy(\.forced))
    let starts = [0] + cuts.map(\.sample)
    let ends = cuts.map(\.sample) + [long.count]
    for (start, end) in zip(starts, ends) {
      #expect((end - start) * 1000 / rate <= config.maxSegmentMs + config.frameMs)
    }

    // Stopping just before the next forced cut: 47.8 s of speech with a quiet
    // 100 ms at 23.9 s (where the forced search finds its quietest spot), so
    // the one cut lands at ~23.9 s and the open tail is ~23.9 s long.
    var stopping = tone(ms: 47_800)
    for i in (23_860 * rate / 1000)..<(23_960 * rate / 1000) { stopping[i] *= 0.02 }
    var short = PauseSegmenter(config: config)
    let stopCuts = short.feed(stopping)
    #expect(stopCuts.count == 1 && stopCuts[0].forced)
    let tailMs = (stopping.count - short.openStart) * 1000 / rate
    #expect(tailMs > 23_000)
    #expect(tailMs <= config.maxSegmentMs + config.frameMs)
    let start = LiveTranscript.FinalPass.windowStart(
      coveredSamples: short.openStart, totalSamples: stopping.count,
      maxWindowMs: LiveTranscript.FinalPass.maxWindowMs(provider: "cohere"))
    let windowMs = (stopping.count - start) * 1000 / rate
    #expect(windowMs <= 34_500)
    #expect(windowMs + 500 <= 35_000)
  }

  private func tone(seconds: Int) -> [Float] { tone(ms: seconds * 1_000) }
  private func tone(ms: Int) -> [Float] {
    (0..<(ms * rate / 1000)).map { Float(0.2 * sin(2 * .pi * 440 * Double($0) / Double(rate))) }
  }
  private func silence(seconds: Double) -> [Float] {
    [Float](repeating: 0, count: Int(seconds * Double(rate)))
  }
}
