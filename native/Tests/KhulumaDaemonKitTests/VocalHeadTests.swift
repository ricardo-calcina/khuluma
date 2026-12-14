import CoreML
import Foundation
import Testing
@testable import KhulumaDaemonKit

struct VocalHeadTests {
  private func weights() -> Data {
    var data = Data("KHG1".utf8)
    var xyz = [Float](repeating: 0, count: 106_664)
    for i in 768..<1536 { xyz[i] = 1 }
    xyz[xyz.count - 6] = 10  // Very high bias for class 2 (laughter).
    xyz.withUnsafeBytes { data.append(contentsOf: $0) }
    return data
  }

  @Test func malformedOrNonFiniteParametersCannotSuggestAnything() {
    var blob = weights()
    #expect(throws: NanoBlockError.self) { try VocalHead(data: Data(blob.dropLast())) }
    #expect(throws: NanoBlockError.self) { try VocalHead(data: blob + Data([0])) }
    blob[1] = 0
    #expect(throws: NanoBlockError.self) { try VocalHead(data: blob) }
    blob = weights()
    blob.replaceSubrange(4..<8, with: [0, 0, 128, 127])
    #expect(throws: NanoBlockError.self) { try VocalHead(data: blob) }
    blob = weights()
    blob.replaceSubrange(3076..<3080, with: [0, 0, 0, 0])
    #expect(throws: NanoBlockError.self) { try VocalHead(data: blob) }
  }

  @Test func onlyRealFramesOfAContiguousFiniteLayerAreUsed() throws {
    let head = try VocalHead(data: weights())
    let layer = try MLMultiArray(shape: [1, 224, 768], dataType: .float16)
    memset(layer.dataPointer, 0, layer.count * 2)
    layer.dataPointer.assumingMemoryBound(to: Float16.self)[768 * 6] = .nan
    #expect(head.events(layer: layer, frames: 6, durationMs: 450) ==
            [VocalEvent(kind: .laugh, startMs: 0, endMs: 450)])
    for n in [0, 3, 7, 225, 439] {
      #expect(head.events(layer: layer, frames: n, durationMs: 1000).isEmpty)
    }
    let wrong = try MLMultiArray(shape: [1, 224, 768], dataType: .float32)
    #expect(head.events(layer: wrong, frames: 6, durationMs: 450).isEmpty)
    let narrow = try MLMultiArray(shape: [1, 224, 767], dataType: .float16)
    #expect(head.events(layer: narrow, frames: 6, durationMs: 450).isEmpty)
  }

  @Test func spikesDoNotCountAndOneBreathGetsOneSuggestion() {
    let four: [Float] = [1, 1, 1, 1]
    #expect(VocalHead.regions(four, kind: .sigh, durationMs: 5_000).isEmpty)
    #expect(VocalHead.regions([1, 1, 0.85, 1], kind: .laugh, durationMs: 5_000).isEmpty)
    let scores = [0] + four + [0, 0, 0] + four + [0, 0, 0, 0] + four
    #expect(VocalHead.regions(scores, kind: .laugh, durationMs: 1_572) ==
            [VocalEvent(kind: .laugh, startMs: 80, endMs: 960),
             VocalEvent(kind: .laugh, startMs: 1_280, endMs: 1_572)])
  }

  @Test func previewsOnlyKeepEventsTheFinalWindowOwns() {
    let laugh = VocalEvent(kind: .laugh, startMs: 32_180, endMs: 32_760)
    let discard = VocalEvent(kind: .sigh, startMs: 33_100, endMs: 33_500)
    let audio = [Float](repeating: 0, count: 36 * 16_000)
    var stream = NanoRolling()
    _ = stream.read(audio, final: false, vocabulary: [:]) { window, _ in
      NanoRolling.Window(tokens: [], events: window.count == 560_000 ? [laugh, discard] : [discard])
    }
    let pass = stream.read(audio, final: true, vocabulary: [:]) { _, _ in
      NanoRolling.Window(tokens: [], events: [
        VocalEvent(kind: .sigh, startMs: 300, endMs: 700),
        VocalEvent(kind: .laugh, startMs: 2_300, endMs: 2_800),
        VocalEvent(kind: .sigh, startMs: 4_000, endMs: 4_400),
      ])
    }
    #expect(pass.hits == 1 && pass.misses == 1)
    #expect(pass.events == [
      VocalEvent(kind: .laugh, startMs: 32_180, endMs: 32_800),
      VocalEvent(kind: .sigh, startMs: 34_000, endMs: 34_400),
    ])
  }
}
