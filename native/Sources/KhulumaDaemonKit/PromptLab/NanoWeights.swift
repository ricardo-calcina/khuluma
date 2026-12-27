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

  static func float16ToFloat(_ src: UnsafePointer<Float16>, count: Int) -> [Float] {
    guard count > 0 else { return [] }
    return [Float](unsafeUninitializedCapacity: count) { dst, initializedCount in
      var source = vImage_Buffer(
        data: UnsafeMutableRawPointer(mutating: src),
        height: 1,
        width: vImagePixelCount(count),
        rowBytes: count * MemoryLayout<Float16>.stride
      )
      var destination = vImage_Buffer(
        data: dst.baseAddress!,
        height: 1,
        width: vImagePixelCount(count),
        rowBytes: count * MemoryLayout<Float>.stride
      )
      if vImageConvert_Planar16FtoPlanarF(&source, &destination, 0) != kvImageNoError {
        for i in 0..<count { dst[i] = Float(src[i]) }
      }
      initializedCount = count
    }
  }

  static func input(_ array: MLMultiArray, frames: Int, mean: [Float], scale: [Float]) -> [Float]? {
    let width = mean.count
    guard (1...438).contains(frames), width > 0, width == scale.count, array.dataType == .float16,
          array.shape.count == 3, array.shape[0] == 1, array.shape[1].intValue >= frames,
          array.shape[2].intValue == width, array.strides[1].intValue == width,
          array.strides[2] == 1 else { return nil }
    let count = frames * width
    let raw = array.dataPointer.assumingMemoryBound(to: Float16.self)
    var x = float16ToFloat(raw, count: count)
    // Finite Float16 values satisfy |v| <= 65504, so v^2 <= 4.29e9 and the sum
    // of squares stays well within Float32 while propagating any NaN or ±Inf.
    if count <= 2_000_000 {
      var ssq: Float = 0
      vDSP_svesq(x, 1, &ssq, vDSP_Length(count))
      guard ssq.isFinite else { return nil }
    } else {
      guard x.allSatisfy(\.isFinite) else { return nil }
    }
    x.withUnsafeMutableBufferPointer { buf in
      mean.withUnsafeBufferPointer { meanBuf in
        scale.withUnsafeBufferPointer { scaleBuf in
          let base = buf.baseAddress!
          let meanPtr = meanBuf.baseAddress!
          let scalePtr = scaleBuf.baseAddress!
          let n = vDSP_Length(width)
          for i in 0..<frames {
            let row = base.advanced(by: i * width)
            // vDSP_vsub computes C = A - B (mean is subtracted from row).
            vDSP_vsub(meanPtr, 1, row, 1, row, 1, n)
            vDSP_vmul(row, 1, scalePtr, 1, row, 1, n)
          }
          var low: Float = -6
          var high: Float = 6
          vDSP_vclip(base, 1, &low, &high, base, 1, vDSP_Length(count))
        }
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
    return NanoLinear(rows: n, cols: m, weight: values, bias: try floats(m))
  }
}

struct NanoLinear {
  /// `rows` is the input feature width (`K`); `cols` is the output width (`N`).
  /// `weight` is stored row-major as `[cols, rows]` (PyTorch `nn.Linear` layout)
  /// so `cblas_sgemm` multiplies `data × weight^T` directly without a load-time transpose.
  let rows, cols: Int
  let weight, bias: [Float]

  func run(_ data: [Float], frames: Int) -> [Float] {
    guard frames > 0, cols > 0, rows > 0 else { return [] }
    let total = frames * cols
    let biasBytes = cols * MemoryLayout<Float>.stride
    var result = [Float](unsafeUninitializedCapacity: total) { dst, initializedCount in
      let outBase = dst.baseAddress!
      bias.withUnsafeBufferPointer { biasBuf in
        let biasBase = biasBuf.baseAddress!
        for t in 0..<frames {
          memcpy(outBase.advanced(by: t * cols), biasBase, biasBytes)
        }
      }
      initializedCount = total
    }
    // AMX-accelerated GEMM with beta = 1.0 fuses the bias addition into C = A * B^T + bias.
    cblas_sgemm(
      CblasRowMajor, CblasNoTrans, CblasTrans,
      Int32(frames), Int32(cols), Int32(rows),
      1.0,
      data, Int32(rows),
      weight, Int32(rows),
      1.0,
      &result, Int32(cols)
    )
    return result
  }
}
