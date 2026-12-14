import Foundation
@preconcurrency import CoreML
import FluidAudio

/// A short subgraph of the encoder with only the ninth block exposed.
/// Used for aligning an existing transcript, after it is visible.
private final class WordClock {
  private let encoder: MLModel
  private let timer: NanoTiming
  private let vocal: VocalHead?
  var hasVocalHead: Bool { vocal != nil }
  private let mel = CohereMelFrontend()
  private let features: MLMultiArray
  private let length: MLMultiArray
  private let input: MLDictionaryFeatureProvider
  private let cols = 3500

  static func load(graph: URL, table: URL) async throws -> sending WordClock {
    guard NanoModelFiles.matches(graph, "model.mil", "50f48ffa041e82349445ec5950fc63e33123d2254da011938539836a20c5edca"),
          NanoModelFiles.matches(graph, "coremldata.bin", "b4ff96e821e7d1c019f4b539a30a8d889cf14483e4c48f2072466f494dfa5b6c"),
          NanoModelFiles.matches(graph, "weights/weight.bin", "86010447b8208dc3543294c49b335bf970e99891f1000d75443616312dd52fea")
    else { throw NanoBlockError.invalidModel }
    let config = MLModelConfiguration()
    config.computeUnits = .cpuAndNeuralEngine
    let encoder = try await MLModel.load(contentsOf: graph, configuration: config)
    try Task.checkCancellation()
    return try Self(encoder: encoder, table: table)
  }

  private init(encoder: MLModel, table: URL) throws {
    self.encoder = encoder
    timer = try NanoTiming(directory: table)
    vocal = VocalHead.load(in: table)
    features = try MLMultiArray(shape: [1, 128, NSNumber(value: cols)], dataType: .float32)
    guard features.strides[1].intValue == cols, features.strides[2] == 1 else { throw NanoBlockError.invalidModel }
    length = try MLMultiArray(shape: [1], dataType: .int32)
    input = try MLDictionaryFeatureProvider(dictionary: [
      "input_features": MLFeatureValue(multiArray: features), "feature_length": MLFeatureValue(multiArray: length),
    ])
  }

  func align(_ audio: [Float], text: String) throws -> (marks: [NanoRolling.Mark], events: [VocalEvent]) {
    guard (160...560_000).contains(audio.count) else { throw NanoBlockError.invalidModel }
    return try autoreleasepool {
      let pointer = features.dataPointer.assumingMemoryBound(to: Float.self)
      let n = mel.computeInto(audio: audio, dest: pointer)
      length[0] = NSNumber(value: n)
      let result = try encoder.prediction(from: input)
      guard let layer = result.featureValue(for: "x_143_cast_fp16")?.multiArrayValue else {
        throw NanoBlockError.invalidModel
      }
      let frames = CohereAsrConfig.Model.transcribe2Nano.encoderValidFrames(featureLength: n, encoderSeqLen: 438)
      let marks = timer.locate(text: text, layer: layer, frames: frames, durationMs: audio.count / 16)
      let events = vocal?.events(layer: layer, frames: frames, durationMs: audio.count / 16) ?? []
      return (marks, events)
    }
  }
}

/// Isolated from the recogniser. This actor never produces or modifies
/// words. It only improves the positions used by replay and delivery cues.
package actor LabWordClock {
  typealias Word = LabRecognizer.Word
  private let directory: URL?
  private var model: WordClock?
  private var loading = false
  private var disabled = false

  package init(directory: URL?) {
    self.directory = directory
  }

  package func release() { model = nil }

  package func refine(
    _ words: [LabRecognizer.Word], audio: [Float]
  ) async -> (words: [LabRecognizer.Word], events: [VocalEvent]?) {
    guard let directory, !disabled, !loading, !words.isEmpty,
          audio.count >= 8000, audio.count <= 601 * 16_000, !Task.isCancelled else { return (words, nil) }
    do {
      if model == nil {
        loading = true
        defer { loading = false }
        let graph = directory.appendingPathComponent("clock-438.mlmodelc")
        model = try await WordClock.load(graph: graph, table: directory)
      }
      guard let model else { return (words, nil) }
      var events: [VocalEvent] = []
      let refined = try Self.refine(words, sampleCount: audio.count) { range, phrase in
        try Task.checkCancellation()
        let result = try model.align(Array(audio[range]), text: phrase)
        let start = range.lowerBound / 16
        VocalEvent.stitch(result.events, into: &events, offsetMs: start, cutMs: start == 0 ? 0 : start + 2_500)
        return result.marks
      }
      return (refined, model.hasVocalHead ? events : nil)
    } catch {
      if !Task.isCancelled { disabled = true }
      return (words, nil)
    }
  }

  /// Parakeet supplies the words, their order and approximate positions.
  /// Align the complete phrase with five seconds of overlap and let the
  /// window with more context own each word. Skip suspect alignments.
  static func refine(
    _ words: [Word], sampleCount: Int, align: (Range<Int>, String) throws -> [NanoRolling.Mark]
  ) rethrows -> [Word] {
    guard !words.isEmpty, words.count <= 5_000, (8000...(601 * 16_000)).contains(sampleCount),
          words.allSatisfy({ $0.startMs >= 0 && $0.startMs < $0.endMs && $0.endMs <= 602_000
            && !$0.text.isEmpty && $0.text.utf8.count <= 256 && !$0.text.contains(where: \.isWhitespace) }),
          zip(words, words.dropFirst()).allSatisfy({ $0.startMs <= $1.startMs }) else { return words }
    let width = 560_000, hop = 480_000
    var updated = words
    var first = 0, start = 0
    while start < sampleCount {
      let end = min(start + width, sampleCount)
      let lower = start == 0 ? 0 : start + (width - hop) / 2
      let upper = end == sampleCount ? end : end - (width - hop) / 2
      while first < words.count && words[first].endMs * 16 <= start { first += 1 }
      var last = first
      while last < words.count && words[last].startMs * 16 < end { last += 1 }
      if first < last && last - first <= 300 {
        let group = words[first..<last]
        let marks = try align(start..<end, group.map(\.text).joined(separator: " "))
        // Keep the original rough timings for any incomplete match. In
        // particular, no shift to a neighbouring repeated word is allowed.
        if marks.count == group.count, zip(group, marks).allSatisfy({ $0.text == $1.text }) {
          for (i, mark) in marks.enumerated() {
            let j = first + i, word = words[j]
            let centre = 8 * (word.startMs + word.endMs)
            guard lower <= centre, centre < upper, mark.startMs >= 0,
                  mark.endMs > mark.startMs, mark.endMs <= (end - start) / 16 else { continue }
            let a = start / 16 + mark.startMs, b = start / 16 + mark.endMs
            guard abs((a + b) - (word.startMs + word.endMs)) <= 1_000 else { continue }
            updated[j] = Word(text: word.text, startMs: a, endMs: b, confidence: word.confidence)
          }
        }
      }
      if end == sampleCount { break }
      start += hop
    }
    // If partial replacement introduced a backwards step near a seam,
    // keep original timing instead of replaying the wrong word.
    guard zip(updated, updated.dropFirst()).allSatisfy({ $0.startMs <= $1.startMs }) else { return words }
    return updated
  }
}
