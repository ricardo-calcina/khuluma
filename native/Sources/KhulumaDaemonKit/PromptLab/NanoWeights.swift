import Accelerate
@preconcurrency import CoreML
import Foundation

/// Fixed-shape numeric weights shared by the lab's optional predictors.
/// Only the caller specifies dimensions. The first four bytes are the format tag.
struct NanoWeights {
  let data: Data
  var position = 4

  static func file(_ url: URL, size: ClosedRange<Int>) -> Data? {
    guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
          values.isRegularFile == true, values.isSymbolicLink == false,
          let count = values.fileSize, size.contains(count) else { return nil }
    return try? Data(contentsOf: url, options: .mappedIfSafe)
  }

  static func input(_ array: MLMultiArray, frames: Int, mean: [Float], scale: [Float]) -> [Float]? {
    let width = mean.count
    guard (1...438).contains(frames), width > 0, width == scale.count, array.dataType == .float16,
          array.shape.count == 3, array.shape[0] == 1, array.shape[1].intValue >= frames,
          array.shape[2].intValue == width, array.strides[1].intValue == width,
          array.strides[2] == 1 else { return nil }
    let raw = array.dataPointer.assumingMemoryBound(to: Float16.self)
    var x = [Float](repeating: 0, count: frames * width)
    for i in 0..<frames {
      let at = i * width
      for j in 0..<width {
        let value = Float(raw[at+j])
        guard value.isFinite else { return nil }
        x[at+j] = min(6, max(-6, (value - mean[j]) * scale[j]))
      }
    }
    return x
  }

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

  mutating func linear(_ n: Int, _ m: Int) throws -> NanoLinear {
    let values = try floats(n * m)
    var matrix = [Float](repeating: 0, count: values.count)
    vDSP_mtrans(values, 1, &matrix, 1, vDSP_Length(n), vDSP_Length(m))
    return NanoLinear(rows: n, cols: m, weight: matrix, bias: try floats(m))
  }
}

struct NanoLinear {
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
