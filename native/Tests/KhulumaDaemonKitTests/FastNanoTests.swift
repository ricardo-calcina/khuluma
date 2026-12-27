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

  @Test func nanoWeightsInputMatchesScalarNormalizationAndRejectsNonFinite() throws {
    let frames = 3, width = 5
    let array = try MLMultiArray(shape: [1, NSNumber(value: frames), NSNumber(value: width)], dataType: .float16)
    let raw = array.dataPointer.assumingMemoryBound(to: Float16.self)
    let source: [Float16] = [
      -20, -1, 0, 2.5, 40,
      0.5, 1.25, -3.5, 0.125, -15,
      10, -10, 0.25, -0.75, 3,
    ]
    for (i, v) in source.enumerated() { raw[i] = v }
    let mean: [Float] = [1.0, -0.5, 0.25, 0.5, -2.0]
    let scale: [Float] = [0.5, 2.0, 4.0, 1.5, 0.25]

    let actual = try #require(NanoWeights.input(array, frames: frames, mean: mean, scale: scale))
    var expected = [Float](repeating: 0, count: frames * width)
    for i in 0..<frames {
      for j in 0..<width {
        let v = (Float(source[i * width + j]) - mean[j]) * scale[j]
        expected[i * width + j] = min(6, max(-6, v))
      }
    }
    for i in expected.indices {
      #expect(abs(actual[i] - expected[i]) < 1e-5)
    }

    // Any NaN or ±Inf (including both +Inf and -Inf together) must be rejected.
    for bad: [Float16] in [[.nan], [.infinity], [-.infinity], [.infinity, -.infinity]] {
      for (i, v) in source.enumerated() { raw[i] = v }
      for (offset, v) in bad.enumerated() { raw[frames * width - 1 - offset] = v }
      #expect(NanoWeights.input(array, frames: frames, mean: mean, scale: scale) == nil)
    }
  }

  @Test func nanoLinearMatchesScalarReferenceForAsymmetricShapes() {
    let frames = 5, rows = 7, cols = 11
    let data = (0..<(frames * rows)).map { Float(($0 * 13) % 19 - 9) * 0.25 }
    // Weight is stored row-major as [cols, rows] (PyTorch nn.Linear layout).
    let weight = (0..<(cols * rows)).map { Float(($0 * 7) % 17 - 8) * 0.125 }
    let bias = (0..<cols).map { Float($0 - 5) * 0.3 }
    let layer = NanoLinear(rows: rows, cols: cols, weight: weight, bias: bias)
    let actual = layer.run(data, frames: frames)

    var expected = [Float](repeating: 0, count: frames * cols)
    for t in 0..<frames {
      for j in 0..<cols {
        var sum = bias[j]
        for k in 0..<rows { sum += data[t * rows + k] * weight[j * rows + k] }
        expected[t * cols + j] = sum
      }
    }
    #expect(actual.count == expected.count)
    for i in expected.indices {
      #expect(abs(actual[i] - expected[i]) < 1e-4)
    }
  }

  @Test func nanoHeadPredictMatchesScalarForwardPass() throws {
    let inputSize = 1024, hidden = 16, count = 6, frames = 4
    let labels: [Int32] = [0, -1, 10, 20, 30, 40]
    let mean = (0..<inputSize).map { Float($0 % 7 - 3) * 0.1 }
    let scale = (0..<inputSize).map { 0.5 + Float($0 % 5) * 0.1 }
    let liftW = (0..<(hidden * inputSize)).map { Float(($0 * 11) % 23 - 11) * 0.01 }
    let liftB = (0..<hidden).map { Float($0 - 8) * 0.05 }
    let gain = (0..<hidden).map { 0.8 + Float($0 % 4) * 0.1 }
    let offset = (0..<hidden).map { Float($0 % 3 - 1) * 0.05 }
    let mixW = (0..<(hidden * 3 * hidden)).map { Float(($0 * 5) % 19 - 9) * 0.02 }
    let mixB = (0..<hidden).map { Float($0 % 5 - 2) * 0.03 }
    let outW = (0..<(count * hidden)).map { Float(($0 * 17) % 29 - 14) * 0.15 }
    let outB: [Float] = [-0.2, 0.1, 0.3, -0.1, 0.4, 0.0]

    var blob = Data("KHD1".utf8)
    func appendInts(_ values: [Int32]) { values.withUnsafeBytes { blob.append(contentsOf: $0) } }
    func appendFloats(_ values: [Float]) { values.withUnsafeBytes { blob.append(contentsOf: $0) } }
    appendInts([Int32(inputSize), Int32(hidden), Int32(count), 1])
    appendInts(labels)
    appendFloats(mean)
    appendFloats(scale)
    appendFloats(liftW)
    appendFloats(liftB)
    appendFloats(gain)
    appendFloats(offset)
    appendFloats(mixW)
    appendFloats(mixB)
    appendFloats(outW)
    appendFloats(outB)

    let head = try NanoHead(data: blob)
    let hiddenStates = try MLMultiArray(shape: [1, NSNumber(value: frames), NSNumber(value: inputSize)], dataType: .float16)
    let ptr = hiddenStates.dataPointer.assumingMemoryBound(to: Float16.self)
    for i in 0..<(frames * inputSize) {
      ptr[i] = Float16(Float((i * 31 + (i / inputSize) * 101) % 41 - 20) * 0.125)
    }

    // Independent scalar reference forward pass.
    var x = [Float](repeating: 0, count: frames * inputSize)
    for t in 0..<frames {
      for j in 0..<inputSize {
        x[t * inputSize + j] = min(6, max(-6, (Float(ptr[t * inputSize + j]) - mean[j]) * scale[j]))
      }
    }
    func matmul(_ a: [Float], _ w: [Float], _ b: [Float], _ inW: Int, _ outW: Int) -> [Float] {
      var out = [Float](repeating: 0, count: frames * outW)
      for t in 0..<frames {
        for j in 0..<outW {
          var s = b[j]
          for k in 0..<inW { s += a[t * inW + k] * w[j * inW + k] }
          out[t * outW + j] = s
        }
      }
      return out
    }
    func scalarGelu(_ v: Float) -> Float { v * 0.5 * (1 + erff(v * 0.7071067812)) }
    var a = matmul(x, liftW, liftB, inputSize, hidden)
    for t in 0..<frames {
      let at = t * hidden
      let m = a[at..<(at + hidden)].reduce(0, +) / Float(hidden)
      let sq = a[at..<(at + hidden)].reduce(0) { $0 + ($1 - m) * ($1 - m) }
      let inv = 1 / sqrt(sq / Float(hidden) + 1e-5)
      for j in 0..<hidden { a[at + j] = (a[at + j] - m) * inv * gain[j] + offset[j] }
    }
    let b = a.map(scalarGelu)
    var neighbors = [Float](repeating: 0, count: frames * 3 * hidden)
    for t in 0..<frames {
      for tap in 0..<3 where (0..<frames).contains(t + tap - 1) {
        for j in 0..<hidden { neighbors[(3 * t + tap) * hidden + j] = b[(t + tap - 1) * hidden + j] }
      }
    }
    let residual = matmul(neighbors, mixW, mixB, 3 * hidden, hidden)
    for i in a.indices { a[i] = scalarGelu(a[i] + residual[i]) }
    let logits = matmul(a, outW, outB, hidden, count)
    var expected = [Int]()
    var last = -1
    for t in 0..<frames {
      let row = logits[(t * count)..<((t + 1) * count)]
      let winner = row.enumerated().max(by: { $0.element < $1.element })!.offset
      let label = Int(labels[winner])
      if label > 0 && last != label { expected.append(label) }
      last = label
    }

    #expect(head.predict(hiddenStates: hiddenStates, frames: frames) == expected)
  }
}
