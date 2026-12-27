import Foundation

/// Encodes mono Float32 samples (-1...1) as 16-bit PCM WAV, the format the
/// CLI's transcription pipeline expects from its own ffmpeg capture.
public enum WAVEncoder {
  public static func encode(samples: [Float], sampleRate: Int = 16_000) -> Data {
    encode(pcm: pcm16(samples), sampleRate: sampleRate)
  }

  /// Float32 (-1...1) → 16-bit PCM, as written to the WAV.
  public static func pcm16(_ samples: [Float]) -> [Int16] {
    let count = samples.count
    guard count > 0 else { return [] }
    return [Int16](unsafeUninitializedCapacity: count) { dst, initializedCount in
      samples.withUnsafeBufferPointer { src in
        let srcBase = src.baseAddress!
        let dstBase = dst.baseAddress!
        let rawSrc = UnsafeRawPointer(srcBase)
        let rawDst = UnsafeMutableRawPointer(dstBase)
        let zero = SIMD8<Float>(repeating: 0)
        let low = SIMD8<Float>(repeating: -1)
        let high = SIMD8<Float>(repeating: 1)
        let scale = SIMD8<Float>(repeating: 32767)
        let vecCount = count / 8
        for v in 0..<vecCount {
          let x = rawSrc.loadUnaligned(fromByteOffset: v * 32, as: SIMD8<Float>.self)
          // For any finite Float, x - x == 0; for NaN and ±Inf, x - x is NaN.
          let finite = (x - x) .== zero
          let clean = zero.replacing(with: x, where: finite)
          let clamped = clean.clamped(lowerBound: low, upperBound: high)
          let rounded = (clamped * scale).rounded(.toNearestOrAwayFromZero)
          rawDst.storeBytes(of: SIMD8<Int16>(rounded), toByteOffset: v * 16, as: SIMD8<Int16>.self)
        }
        for i in (vecCount * 8)..<count {
          let sample = srcBase[i]
          let clamped = max(-1, min(1, sample.isFinite ? sample : 0))
          dstBase[i] = Int16((clamped * 32767).rounded())
        }
      }
      initializedCount = count
    }
  }

  public static func encode(pcm: [Int16], sampleRate: Int = 16_000) -> Data {
    let channels = 1
    let bitsPerSample = 16
    let byteRate = sampleRate * channels * bitsPerSample / 8
    let blockAlign = channels * bitsPerSample / 8
    let dataSize = pcm.count * blockAlign

    var data = Data(capacity: 44 + dataSize)
    data.append(contentsOf: Array("RIFF".utf8))
    data.appendLE(UInt32(36 + dataSize))
    data.append(contentsOf: Array("WAVE".utf8))
    data.append(contentsOf: Array("fmt ".utf8))
    data.appendLE(UInt32(16))              // fmt chunk size
    data.appendLE(UInt16(1))               // PCM
    data.appendLE(UInt16(channels))
    data.appendLE(UInt32(sampleRate))
    data.appendLE(UInt32(byteRate))
    data.appendLE(UInt16(blockAlign))
    data.appendLE(UInt16(bitsPerSample))
    data.append(contentsOf: Array("data".utf8))
    data.appendLE(UInt32(dataSize))

    pcm.withUnsafeBufferPointer { buffer in
      // WAV is little-endian, like every Apple Silicon/Intel Mac.
      guard let base = buffer.baseAddress else { return }
      data.append(UnsafeBufferPointer(start: UnsafeRawPointer(base)
        .assumingMemoryBound(to: UInt8.self), count: buffer.count * 2))
    }
    return data
  }
}

extension Data {
  mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
    var little = value.littleEndian
    Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
  }
}
