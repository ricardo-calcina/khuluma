import Accelerate
@preconcurrency import CoreML
import Foundation

/// A private auxiliary token predictor trained on frozen encoder outputs.
/// Stores token IDs and weights locally. Its guesses never reach the editor
/// or a log. NanoBlock is the only source of prompt tokens.
struct NanoHead {
  private static let maximumSize = 80 << 20

  static func load(from url: URL) -> Self? {
    guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
          values.isRegularFile == true, values.isSymbolicLink == false,
          let size = values.fileSize, (20...maximumSize).contains(size),
          let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
    return try? Self(data: data)
  }

  private let inputSize = 1024
  private let hidden: Int
  private let labels: [Int]
  private let mean: [Float]
  private let scale: [Float]
  private let lift: Linear
  private let gain: [Float]
  private let offset: [Float]
  private let mix: Linear?
  private let classify: Linear

  private struct Reader {
    let data: Data
    var position = 4

    mutating func int() throws -> Int {
      guard position <= data.count - 4 else { throw NanoBlockError.invalidModel }
      defer { position += 4 }
      return data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: position, as: Int32.self)) }
    }

    mutating func floats(_ count: Int) throws -> [Float] {
      guard count <= (data.count - position) / 4 else { throw NanoBlockError.invalidModel }
      let array: [Float] = data.withUnsafeBytes { bytes in
        let numbers = bytes.bindMemory(to: Float.self)
        return Array(numbers[(position / 4)..<(position / 4 + count)])
      }
      guard array.allSatisfy({ $0.isFinite && abs($0) < 1e7 }) else { throw NanoBlockError.invalidModel }
      position += count * 4
      return array
    }

    mutating func linear(_ n: Int, _ m: Int) throws -> Linear {
      let values = try floats(n * m)
      var matrix = [Float](repeating: 0, count: values.count)
      vDSP_mtrans(values, 1, &matrix, 1, vDSP_Length(n), vDSP_Length(m))
      return Linear(rows: n, cols: m, weight: matrix, bias: try floats(m))
    }
  }

  private struct Linear {
    let rows, cols: Int
    let weight, bias: [Float]
    func run(_ data: [Float], frames: Int) -> [Float] {
      var result = [Float](repeating: 0, count: frames * cols)
      vDSP_mmul(data, 1, weight, 1, &result, 1, vDSP_Length(frames), vDSP_Length(cols), vDSP_Length(rows))
      for t in 0..<frames {
        let start = t * cols
        for i in 0..<cols { result[start+i] += bias[i] }
      }
      return result
    }
  }

  init(data: Data) throws {
    guard data.count >= 20, data.count <= Self.maximumSize, data.prefix(4) == Data("KHD1".utf8) else {
      throw NanoBlockError.invalidModel
    }
    var reader = Reader(data: data)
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
    guard (1...438).contains(frames), hiddenStates.dataType == .float16, hiddenStates.shape.count == 3,
          hiddenStates.shape[0] == 1, hiddenStates.shape[1].intValue >= frames,
          hiddenStates.shape[2].intValue == inputSize, hiddenStates.strides[1].intValue == inputSize,
          hiddenStates.strides[2] == 1 else { return [] }
    let raw = hiddenStates.dataPointer.assumingMemoryBound(to: Float16.self)
    var input = [Float](repeating: 0, count: frames * inputSize)
    for i in 0..<frames {
      let at = i * inputSize
      for j in 0..<inputSize {
        input[at+j] = min(6, max(-6, (Float(raw[at+j]) - mean[j]) * scale[j]))
      }
    }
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
