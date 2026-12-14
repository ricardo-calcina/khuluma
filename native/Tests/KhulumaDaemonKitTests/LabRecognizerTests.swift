import FluidAudio
import Foundation
import Testing
@testable import KhulumaDaemonKit

struct LabRecognizerTests {
  @Test func quickNanoSkipsMissedCheckpointsButKeepsCompleteWindows() {
    let audio = [Float](repeating: 1, count: 65 * 16_000)
    var plan = NanoRolling()
    let times = [4_500, 11_000, 17_750, 23_500, 29_250, 35_000, 41_000, 47_750, 53_500, 59_250, 65_000]
    for ms in times {
      #expect(plan.nextPreview == ms * 16)
      _ = plan.read(Array(audio.prefix(ms * 16)), final: false, vocabulary: [:]) { _, _ in
        .init(tokens: [9])
      }
    }
    let final = plan.read(audio, final: true, vocabulary: [:]) { _, _ in .init(tokens: []) }
    #expect(final.hits == 2 && final.misses == 0)
    // A busy engine can delay a timer until the next checkpoint is near.
    _ = plan.read(Array(audio.prefix(10_900 * 16)), final: false, vocabulary: [:]) { _, _ in
      .init(tokens: [11])
    }
    #expect(plan.nextPreview == 17_750 * 16)
    _ = plan.read(Array(audio.prefix(34_500 * 16)), final: false, vocabulary: [:]) { _, _ in
      .init(tokens: [11])
    }
    #expect(plan.nextPreview == 35_000 * 16)
  }

  @Test func aPreviewStopsBeforeEvictingTheStartOfLongSpeech() {
    var plan = ParakeetPreview()
    #expect(LabRecognizer.firstPreview(for: .ultra) == 246_400)
    #expect(LabRecognizer.firstPreview(for: .parakeet) == 246_400)
    #expect(LabRecognizer.firstPreview(for: .nano) == 560_000)
    #expect(LabRecognizer.firstPreview(for: .fastNano) == 72_000)
    let first = ParakeetPreview.Stable(count: 1, end: 14.96, text: "First")
    #expect(plan.advance(after: 246_400, stable: first) == 472_320)
    #expect(plan.advance(after: 472_320, stable: first) == 488_320)
    #expect(plan.advance(after: 488_320, stable: nil) == 536_320)
    #expect(plan.advance(after: 6_400_000, stable: .init(count: 31, end: 399, text: "")) == nil)
  }

  @Test func aSlowPreviewNeverSchedulesWorkInThePast() {
    var plan = ParakeetPreview()
    #expect(plan.advance(after: 560_000, stable: .init(count: 1, end: 15, text: "")) == 584_000)
  }

  @Test func unchangedNanoWindowsDecodeOnceIncludingExactBoundaries() throws {
    var cache = NanoRolling(width: 7, hop: 6, previews: [])
    var seen: [[Float]] = []
    func decode(_ a: [Float]) -> [Int] {
      seen.append(a)
      return [Int(a[0])]
    }
    let samples = (1...23).map(Float.init)
    let partial = try cache.read(Array(samples.prefix(6)), final: false, vocabulary: [:], decode: decode)
    #expect(partial.tokens == [])
    #expect(cache.nextPreview == 7)
    #expect(seen.isEmpty)
    for n in [7, 8, 12, 13, 15, 19] {
      let p = try cache.read(Array(samples.prefix(n)), final: false, vocabulary: [:], decode: decode)
      #expect(p.tokens.count == (n - 1) / 6)
    }
    #expect(seen == [Array(samples[0..<7]), Array(samples[6..<13]), Array(samples[12..<19])])
    #expect(cache.nextPreview == 25)
    let equal = try cache.read(Array(samples.prefix(19)), final: true, vocabulary: [:], decode: decode)
    #expect(equal.hits == 3 && equal.misses == 0)
    let last = try cache.read(Array(samples.prefix(20)), final: true, vocabulary: [:], decode: decode)
    #expect(last.tokens == [1, 7, 13, 19])
    #expect(last.hits == 3 && last.misses == 1)
    #expect(seen.last == [19, 20])
  }

  @Test func changedOrShortenedAudioInvalidatesTheEntireNanoPrefix() throws {
    var cache = NanoRolling(width: 7, hop: 6, previews: [])
    var samples = (1...13).map(Float.init)
    _ = try cache.read(samples, final: false, vocabulary: [:]) { [Int($0[0])] }
    samples[0] = 42
    let changed = try cache.read(samples, final: false, vocabulary: [:]) { [Int($0[0])] }
    #expect(changed.hits == 0 && changed.tokens == [42, 7])
    let short = try cache.read([42, 2], final: true, vocabulary: [:]) { [Int($0.count)] }
    #expect(short.hits == 0 && short.tokens == [2])
  }

  @Test func failedPreviewDoesNotPoisonTheFinalNanoPass() throws {
    struct SimulatedError: Error {}
    var cache = NanoRolling(width: 7, hop: 6, previews: [])
    let samples = (1...19).map(Float.init)
    _ = try cache.read(Array(samples.prefix(7)), final: false, vocabulary: [:]) { _ in [1] }
    #expect(throws: SimulatedError.self) {
      try cache.read(samples, final: false, vocabulary: [:]) { a in
        if a[0] == 13 { throw SimulatedError() }
        return [90]
      }
    }
    let last = try cache.read(samples, final: true, vocabulary: [:]) { [Int($0[0])] }
    #expect(last.hits == 1 && last.misses == 2)
    #expect(last.tokens == [1, 7, 13])
  }

  @Test func wordIndicesMatchTheDaemonsSpansAndKeepApostrophes() {
    func t(_ piece: String, _ start: Double, _ end: Double, _ confidence: Float = 1) -> TokenTiming {
      TokenTiming(token: piece, tokenId: 1, startTime: start, endTime: end, confidence: confidence)
    }
    let tokens = [
      t("▁Don", 0, 0.08), t("’", 0.08, 0.2), t("t", 0.2, 0.31, 0.83), t(" ship", 0.4, 3),
      t(".", 1, 1.2), t("▁", 1.3, 1.4), t("É", 1.4, 1.5), t("va", 1.5, 1.6), t("<pad>", 1.6, 3),
    ]
    let words = LabRecognizer.words(tokens)
    #expect(words.map(\.text) == ["Don’t", "ship", "Éva"])
    #expect(words[0].confidence == 0.83)
    #expect(words.map { [$0.startMs, $0.endMs] } == ASREngine.wordSpansMs(tokens))
    #expect(LabRecognizer.words(tokens + [t("▁bad", .nan, 1.2)]).isEmpty)
  }

  @Test func rejectsUnpreparedModelsAndMissingDirectoriesWithoutNetwork() async {
    let recognizer = LabRecognizer(locations: [:], nanoGraphs: .temporaryDirectory)
    await #expect(throws: LabRecognizer.Failure.missingModel) {
      try await recognizer.prepare(.parakeet)
    }
    await #expect(throws: LabRecognizer.Failure.missingModel) {
      try await recognizer.prepare(.fastNano)
    }
    await #expect(throws: LabRecognizer.Failure.notLoaded) {
      try await recognizer.read([0], model: .nano, take: UUID(), final: true)
    }
  }
}
