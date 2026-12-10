// Ported from anomalyco/hex (MIT License),
// ios/HEXMobile/CleanupV3/CleanupV3Engine.swift (Core ML bridge), dev @ 25604a4dbf566393253c96e5c40076bfb2849bc5.
// Copyright (c) 2026 Christopher Langton.
// Permission is hereby granted, free of charge, to any person obtaining a copy of this software
// and associated documentation files (the "Software"), to deal in the Software without
// restriction, including without limitation the rights to use, copy, modify, merge, publish,
// distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the
// Software is furnished to do so, subject to the following conditions: the above copyright
// notice and this permission notice shall be included in all copies or substantial portions of
// the Software. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A
// PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE
// LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
// OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS
// IN THE SOFTWARE.

import CoreML
import Foundation

/// The emission seam under the schema-3 runtime: one unpadded window of BPE ids in, the five
/// flat named heads out. Tests inject deterministic emissions, so they decode without Core ML.
protocol CleanupV3WindowBackend: Sendable {
  /// Every head flattened in `CleanupV3Config.outputs` order, each `inputIDs.count * width`.
  func heads(inputIDs: [Int32]) throws -> [[Float]]
}

/// Hex's Core ML bridge: `[1,T]` int32 inputs, `.cpuOnly`, five `[1,T,width]` outputs read
/// row-major through their strides.
///
/// One model lives for the lifetime of the engine's serial queue, which is the only thread that
/// calls `heads`; `@unchecked` keeps that confinement out of the type system.
final class CleanupV3CoreMLBackend: CleanupV3WindowBackend, @unchecked Sendable {
  enum BackendError: Error, Equatable, LocalizedError {
    case emptyInput
    case badOutputShape(String)

    var errorDescription: String? {
      switch self {
      case .emptyInput:
        "the cleanup v3 model was given no words"
      case .badOutputShape(let name):
        "the cleanup v3 model's \(name) has the wrong shape"
      }
    }
  }

  private let model: MLModel

  init(compiledModelURL: URL) throws {
    let configuration = MLModelConfiguration()
    // Weight-only INT8 ModernBERT/GeGLU agrees with the trainer only on CPU: 44% of
    // fixtures on GPU/ANE versus 100% on CPU_ONLY. This is a correctness lock, not a preference.
    configuration.computeUnits = .cpuOnly
    self.model = try MLModel(contentsOf: compiledModelURL, configuration: configuration)
  }

  func heads(inputIDs: [Int32]) throws -> [[Float]] {
    let count = inputIDs.count
    guard count > 0 else { throw BackendError.emptyInput }

    let ids = try MLMultiArray(shape: [1, NSNumber(value: count)], dataType: .int32)
    let mask = try MLMultiArray(shape: [1, NSNumber(value: count)], dataType: .int32)
    ids.withUnsafeMutableBufferPointer(ofType: Int32.self) { buffer, strides in
      let step = strides[1]
      for position in 0..<count {
        buffer[position * step] = inputIDs[position]
      }
    }
    mask.withUnsafeMutableBufferPointer(ofType: Int32.self) { buffer, strides in
      let step = strides[1]
      for position in 0..<count {
        buffer[position * step] = 1
      }
    }

    let input = try MLDictionaryFeatureProvider(dictionary: [
      "input_ids": MLFeatureValue(multiArray: ids),
      "attention_mask": MLFeatureValue(multiArray: mask),
    ])
    let output = try model.prediction(from: input)

    return try zip(CleanupV3Config.outputs, CleanupV3Config.widths).map { name, width in
      try Self.readHeadFlat(output, name: name, length: count, classes: width)
    }
  }

  private static func readHeadFlat(
    _ output: MLFeatureProvider,
    name: String,
    length: Int,
    classes: Int
  ) throws -> [Float] {
    guard let scores = output.featureValue(for: name)?.multiArrayValue,
          scores.shape.count == 3,
          scores.shape[0].intValue == 1,
          scores.shape[1].intValue == length,
          scores.shape[2].intValue == classes else {
      throw BackendError.badOutputShape(name)
    }
    let rowStride = scores.strides[1].intValue
    let classStride = scores.strides[2].intValue
    var flat = [Float](repeating: 0, count: length * classes)
    if scores.dataType == .float32 {
      scores.withUnsafeBufferPointer(ofType: Float.self) { buffer in
        for row in 0..<length {
          let dstBase = row * classes
          let srcBase = row * rowStride
          for col in 0..<classes {
            flat[dstBase + col] = buffer[srcBase + col * classStride]
          }
        }
      }
    } else {
      for row in 0..<length {
        let dstBase = row * classes
        for col in 0..<classes {
          flat[dstBase + col] = scores[[0, NSNumber(value: row), NSNumber(value: col)]].floatValue
        }
      }
    }
    return flat
  }
}
