import Accelerate
@preconcurrency import CoreML
@preconcurrency import FluidAudio
import Foundation

/// The lab owns one decoder session per shape. Only the calling actor can
/// use its scratch arrays. All cache outputs belong to just one utterance.
final class NanoBlock {
  /// Difference between the two highest logits. This ranks close calls
  /// for playback only. It is neither a probability nor an edit.
  struct Alternative {
    let token: Int
    let gap: Float

    static func close(to winner: Int, in scores: UnsafeBufferPointer<Float>) -> Self? {
      guard scores.indices.contains(winner), scores.count > 1, let ptr = scores.baseAddress else { return nil }
      var a: Float = -.infinity, b: Float = -.infinity
      var i: vDSP_Length = 0, j: vDSP_Length = 0
      if winner > 0 { vDSP_maxvi(ptr, 1, &a, &i, vDSP_Length(winner)) }
      let next = winner + 1
      if next < scores.count {
        vDSP_maxvi(ptr.advanced(by: next), 1, &b, &j, vDSP_Length(scores.count - next))
      }
      let gap = scores[winner] - max(a, b)
      guard gap.isFinite, (0...1).contains(gap) else { return nil }
      return Self(token: a > b ? Int(i) : next + Int(j), gap: gap)
    }
  }

  struct Result {
    let tokens: [Int]
    let calls: Int
    let nearby: [Int: Alternative]

    /// Map accepted token positions to whitespace-delimited words before
    /// alignment can skip a long identifier or an unpronounceable symbol.
    /// Abstain for unfamiliar tokenisation, including byte fallback.
    func reviewMargins(text: String, vocabulary: [Int: String]) -> [Int: Float] {
      guard !nearby.isEmpty else { return [:] }
      var words = [String](), margins = [Int: Float]()
      func key(_ value: String) -> String { value.lowercased().filter { $0.isLetter || $0.isNumber } }
      for (i, id) in tokens.enumerated() where id > 4 {
        guard let piece = vocabulary[id], !piece.hasPrefix("<0x") else { return [:] }
        if piece.hasPrefix("<|") { continue }
        if piece.hasPrefix("▁") || words.isEmpty {
          if words.last != "" { words.append("") }
        }
        let index = words.count - 1
        words[index] += piece.replacingOccurrences(of: "▁", with: "")
        guard let other = nearby[i], let alt = vocabulary[other.token],
              !alt.hasPrefix("<"), !piece.hasPrefix("<") else { continue }
        let chosen = key(piece), second = key(alt)
        guard !chosen.isEmpty, !second.isEmpty, chosen != second else { continue }
        margins[index] = min(margins[index] ?? .infinity, other.gap)
      }
      if words.last == "" { words.removeLast() }
      guard words.elementsEqual(text.split(whereSeparator: \.isWhitespace), by: { $0 == $1 }) else { return [:] }
      return margins
    }
  }

  private let model: MLModel
  private let width: Int
  private let frames: Int
  private let ids: MLMultiArray
  private let positions: MLMultiArray
  private let attention: MLMultiArray
  private let cross: MLMultiArray
  private let writes: MLMultiArray
  private let keep: MLMultiArray
  private let initial: [String: MLFeatureValue]
  private let prompt: [Int]
  private let masked = Float16(-10_000).bitPattern
  private let one = Float16(1).bitPattern

  init(_ model: MLModel, width: Int, frames: Int) throws {
    self.model = model
    self.width = width
    self.frames = frames
    guard (frames == 224 && width == 32) || (frames == 438 && width == 64) else {
      throw NanoBlockError.invalidModel
    }
    func array(_ shape: [Int], _ type: MLMultiArrayDataType = .float16) throws -> MLMultiArray {
      let a = try MLMultiArray(shape: shape.map(NSNumber.init(value:)), dataType: type)
      guard a.strides.last == 1, a.strides.first?.intValue == a.count else { throw NanoBlockError.invalidModel }
      return a
    }
    ids = try array([1, width], .int32)
    positions = try array([1, width], .int32)
    attention = try array([1, 1, width, 256])
    cross = try array([1, 1, 1, frames])
    writes = try array([1, 1, 256, width])
    keep = try array([1, 1, 256, 1])
    var state: [String: MLFeatureValue] = [:]
    for i in 0..<4 {
      for name in ["k_cache_\(i)", "v_cache_\(i)"] {
        let a = try array([1, 4, 256, 128])
        memset(a.dataPointer, 0, a.count * MemoryLayout<UInt16>.stride)
        state[name] = MLFeatureValue(multiArray: a)
      }
    }
    initial = state
    prompt = try CohereAsrConfig.Model.transcribe2Nano.promptSequence(
      language: CohereAsrConfig.Language(rawValue: "en"), mode: .clean)
  }

  func decode(hidden: MLMultiArray, valid: Int, draft: [Int], review: Bool = false) throws -> Result {
    guard (1...frames).contains(valid), hidden.dataType == .float16,
          hidden.shape.map(\.intValue) == [1, frames, 1024] else { throw NanoBlockError.invalidModel }
    let crossMask = cross.dataPointer.assumingMemoryBound(to: UInt16.self)
    for i in 0..<frames { crossMask[i] = i < valid ? 0 : masked }
    var inputs = initial
    inputs["input_id"] = MLFeatureValue(multiArray: ids)
    inputs["position_id"] = MLFeatureValue(multiArray: positions)
    inputs["attention_mask"] = MLFeatureValue(multiArray: attention)
    inputs["cross_attention_mask"] = MLFeatureValue(multiArray: cross)
    inputs["encoder_hidden_states"] = MLFeatureValue(multiArray: hidden)
    inputs["write_slots"] = MLFeatureValue(multiArray: writes)
    inputs["keep_slots"] = MLFeatureValue(multiArray: keep)
    var search = NanoDraft(prompt: prompt, eos: CohereAsrConfig.SpecialTokens.eosToken, guesses: draft)
    var calls = 0
    var nearby: [Int: Alternative] = [:]
    while search.consumed < 256 && !search.finished {
      try Task.checkCancellation()
      let block = search.inputs(width: width)
      let count = min(width, 256 - search.consumed)
      try autoreleasepool {
        try fill(block: block, start: search.consumed, count: count)
        let output = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: inputs))
        guard let logits = output.featureValue(for: "logits")?.multiArrayValue,
              logits.dataType == .float32, logits.shape.map(\.intValue) == [width, 16_384],
              logits.strides[0] == 16_384, logits.strides[1] == 1 else { throw NanoBlockError.invalidModel }
        var predicted: [Int] = []
        let ptr = logits.dataPointer.assumingMemoryBound(to: Float.self)
        for j in 0..<count {
          var index: vDSP_Length = 0
          var maximum: Float = 0
          vDSP_maxvi(ptr.advanced(by: j * 16_384), 1, &maximum, &index, 16_384)
          guard maximum.isFinite, index < 16_384 else { throw NanoBlockError.invalidModel }
          predicted.append(Int(index))
        }
        let first = max(0, prompt.count - search.consumed - 1)
        let previous = search.tokens.count
        search.accept(predicted, for: block, available: count)
        if review {
          // Never inspect the scores of prompt tokens or rejected guesses.
          for i in previous..<search.tokens.count {
            let row = first + i - previous
            guard row < count, predicted[row] == search.tokens[i] else { continue }
            let scores = UnsafeBufferPointer(start: ptr.advanced(by: row * 16_384), count: 16_384)
            if let candidate = Alternative.close(to: predicted[row], in: scores) { nearby[i] = candidate }
          }
        }
        if !search.finished, search.consumed < 256 {
          for name in initial.keys {
            guard let value = output.featureValue(for: name + "_out"), let array = value.multiArrayValue,
                  array.dataType == .float16, array.shape == [1, 4, 256, 128] else { throw NanoBlockError.invalidModel }
            inputs[name] = value
          }
        }
      }
      calls += 1
    }
    return Result(tokens: search.tokens, calls: calls, nearby: nearby)
  }

  /// Preserve just the confirmed prefix. Rejected cache rows are erased
  /// and each new query can see only the inputs up to its own position.
  /// Pad a last partial block without ever addressing a 257th position.
  private func fill(block: [Int], start: Int, count: Int) throws {
    guard block.count == width, block.allSatisfy({ (0..<16_384).contains($0) }) else {
      throw NanoBlockError.invalidModel
    }
    let id = ids.dataPointer.assumingMemoryBound(to: Int32.self)
    let pos = positions.dataPointer.assumingMemoryBound(to: Int32.self)
    let mask = attention.dataPointer.assumingMemoryBound(to: UInt16.self)
    let write = writes.dataPointer.assumingMemoryBound(to: UInt16.self)
    let preserve = keep.dataPointer.assumingMemoryBound(to: UInt16.self)
    memset(write, 0, writes.count * MemoryLayout<UInt16>.stride)
    for i in 0..<256 { preserve[i] = i < start ? one : 0 }
    for j in 0..<width {
      let position = min(255, start + j)
      id[j] = Int32(block[j])
      pos[j] = Int32(position)
      if j < count { write[position * width + j] = one }
      for i in 0..<256 { mask[j * 256 + i] = i <= position ? 0 : masked }
    }
  }
}

enum NanoBlockError: Error { case invalidModel }
