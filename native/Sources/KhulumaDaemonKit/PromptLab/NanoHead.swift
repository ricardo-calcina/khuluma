import Accelerate
@preconcurrency import CoreML
import Foundation

/// A private auxiliary token predictor trained on frozen encoder outputs.
/// Stores token IDs and weights locally. Its guesses never reach the editor
/// or a log. NanoBlock is the only source of prompt tokens.
struct NanoHead {
  private static let maximumSize = 80 << 20

  static func load(from url: URL) -> Self? {
    guard let data = NanoWeights.file(url, size: 20...maximumSize) else { return nil }
    return try? Self(data: data)
  }

  private let inputSize = 1024
  private let hidden: Int
  private let labels: [Int]
  private let mean: [Float]
  private let scale: [Float]
  private let lift: NanoLinear
  private let gain: [Float]
  private let offset: [Float]
  private let mix: NanoLinear?
  private let classify: NanoLinear

  init(data: Data) throws {
    guard data.count >= 20, data.count <= Self.maximumSize, data.prefix(4) == Data("KHD1".utf8) else {
      throw NanoBlockError.invalidModel
    }
    var reader = NanoWeights(data: data)
    let input = try reader.int()
    hidden = try reader.int()
    let count = try reader.int()
    let context = try reader.int()
    guard input == 1024, (16...512).contains(hidden), (3...16_385).contains(count),
          context == 0 || context == 1 else { throw NanoBlockError.invalidModel }
    labels = try (0..<count).map { _ in try reader.int() }
    guard labels[0] == 0, labels[1] == -1, labels.dropFirst(2).allSatisfy({ (1..<16_384).contains($0) })
    else { throw NanoBlockError.invalidModel }
    mean = try reader.floats(input)
    scale = try reader.floats(input)
    lift = try reader.linear(input, hidden)
    gain = try reader.floats(hidden)
    offset = try reader.floats(hidden)
    mix = context == 1 ? try reader.linear(3*hidden, hidden) : nil
    classify = try reader.linear(hidden, count)
    guard reader.position == data.count else { throw NanoBlockError.invalidModel }
  }

  private static func gelu(_ data: inout [Float]) {
    for i in data.indices { data[i] *= 0.5 * (1 + erff(data[i] * 0.7071067812)) }
  }

  func predict(hiddenStates: MLMultiArray, frames: Int) -> [Int] {
    guard let input = NanoWeights.input(hiddenStates, frames: frames, mean: mean, scale: scale) else { return [] }
    var a = lift.run(input, frames: frames)
    for i in 0..<frames {
      let at = i * hidden
      var sum: Float = 0
      for j in 0..<hidden { sum += a[at+j] }
      let mean = sum / Float(hidden)
      var squared: Float = 0
      for j in 0..<hidden {
        let diff = a[at+j] - mean
        squared += diff * diff
      }
      let s = 1 / sqrt(squared / Float(hidden) + 1e-5)
      for j in 0..<hidden { a[at+j] = (a[at+j] - mean) * s * gain[j] + offset[j] }
    }
    if let mix {
      var b = a
      Self.gelu(&b)
      var neighbors = [Float](repeating: 0, count: 3 * a.count)
      for i in 0..<frames {
        for tap in 0..<3 where (0..<frames).contains(i + tap - 1) {
          let source = (i + tap - 1) * hidden
          let dest = (3 * i + tap) * hidden
          for j in 0..<hidden { neighbors[dest+j] = b[source+j] }
        }
      }
      let residual = mix.run(neighbors, frames: frames)
      for i in a.indices { a[i] += residual[i] }
    }
    Self.gelu(&a)
    let y = classify.run(a, frames: frames)
    var guesses = [Int]()
    y.withUnsafeBufferPointer { buffer in
      guard let ptr = buffer.baseAddress else { return }
      var last = -1
      for i in 0..<frames {
        var idx: vDSP_Length = 0
        var score: Float = 0
        vDSP_maxvi(ptr.advanced(by: i*labels.count), 1, &score, &idx, vDSP_Length(labels.count))
        guard score.isFinite, idx < labels.count else { guesses.removeAll(); return }
        let label = labels[Int(idx)]
        if label > 0 && last != label { guesses.append(label) }
        last = label
      }
    }
    return guesses
  }
}
