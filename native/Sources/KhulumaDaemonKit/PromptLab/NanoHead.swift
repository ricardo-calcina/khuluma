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
    data.withUnsafeMutableBufferPointer { buf in
      guard let base = buf.baseAddress else { return }
      for i in 0..<buf.count {
        let v = base[i]
        base[i] = v * 0.5 * (1 + erff(v * 0.7071067812))
      }
    }
  }

  func predict(hiddenStates: MLMultiArray, frames: Int) -> [Int] {
    guard let input = NanoWeights.input(hiddenStates, frames: frames, mean: mean, scale: scale) else { return [] }
    var a = lift.run(input, frames: frames)
    a.withUnsafeMutableBufferPointer { buf in
      gain.withUnsafeBufferPointer { gainBuf in
        offset.withUnsafeBufferPointer { offsetBuf in
          let base = buf.baseAddress!
          let gPtr = gainBuf.baseAddress!
          let oPtr = offsetBuf.baseAddress!
          let n = vDSP_Length(hidden)
          let invHidden = 1 / Float(hidden)
          for i in 0..<frames {
            let row = base.advanced(by: i * hidden)
            var mean: Float = 0
            vDSP_meanv(row, 1, &mean, n)
            var negMean = -mean
            vDSP_vsadd(row, 1, &negMean, row, 1, n)
            var squared: Float = 0
            vDSP_svesq(row, 1, &squared, n)
            var s = 1 / sqrt(squared * invHidden + 1e-5)
            vDSP_vsmul(row, 1, &s, row, 1, n)
            vDSP_vma(row, 1, gPtr, 1, oPtr, 1, row, 1, n)
          }
        }
      }
    }
    if let mix {
      var b = a
      Self.gelu(&b)
      var neighbors = [Float](repeating: 0, count: 3 * a.count)
      let rowBytes = hidden * MemoryLayout<Float>.stride
      b.withUnsafeBufferPointer { src in
        neighbors.withUnsafeMutableBufferPointer { dst in
          let sBase = src.baseAddress!
          let dBase = dst.baseAddress!
          for i in 0..<frames {
            for tap in 0..<3 where (0..<frames).contains(i + tap - 1) {
              memcpy(
                dBase.advanced(by: (3 * i + tap) * hidden),
                sBase.advanced(by: (i + tap - 1) * hidden),
                rowBytes
              )
            }
          }
        }
      }
      let residual = mix.run(neighbors, frames: frames)
      vDSP_vadd(a, 1, residual, 1, &a, 1, vDSP_Length(a.count))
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
