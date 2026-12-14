@preconcurrency import CoreML
@preconcurrency import FluidAudio
import Foundation

/// One independently warmed 17.92 s graph. The loader hands exclusive
/// ownership of its mutable input buffers to the serialized Nano runner.
final class ShortNanoEncoder: @unchecked Sendable {
  static let frames = 1792
  static let cacheURL = NanoModelFiles.directory.appendingPathComponent("Nano-encoder-1792-v1.mlmodelc", isDirectory: true)

  private let model: MLModel
  private let features: MLMultiArray
  private let length: MLMultiArray
  private let provider: MLDictionaryFeatureProvider

  init(model: MLModel) throws {
    self.model = model
    features = try MLMultiArray(shape: [1, 128, NSNumber(value: Self.frames)], dataType: .float32)
    length = try MLMultiArray(shape: [1], dataType: .int32)
    provider = try MLDictionaryFeatureProvider(dictionary: [
      "input_features": MLFeatureValue(multiArray: features),
      "feature_length": MLFeatureValue(multiArray: length),
    ])
  }

  static func log(_ message: String) {
    try? FileHandle.standardError.write(contentsOf: Data("khulumad: short Nano encoder \(message)\n".utf8))
  }

  static func load(from directory: URL, cache: URL = cacheURL) async -> ShortNanoEncoder? {
    let source = directory.appendingPathComponent(ModelNames.CohereTranscribe.encoderCompiledFile)
    guard FileManager.default.fileExists(atPath: cache.path) else {
      log("absent, using full encoder")
      return nil
    }
    guard NanoModelFiles.matches(source, "model.mil", "2b6bcd7b39131ff3b87268781fdcaa14a8c13cef2fd6cb8b48500e23be20c5b8"),
          NanoModelFiles.matches(cache, "model.mil", "57cff29cbc2085fa2c5be5e2f1e6919695af881b164bdc6280f59a6ae51e1cb4"),
          NanoModelFiles.matches(cache, "coremldata.bin", "e5eb8a808c1181150b1cb0f00217dc1a0388eff4a44c44a38fa88e418769770f"),
          NanoModelFiles.matches(source, "weights/weight.bin", "6c7432dab450c7ada136c3b7efaceaac68cbddfba32c0cf664b07e79c8229475"),
          NanoModelFiles.matches(cache, "weights/weight.bin", "dc2593fa41e4c18f7948e353168cba739783884f3cbeb3caacd44e2dbfbc7837")
    else {
      if !Task.isCancelled { log("verification failed, using full encoder") }
      return nil
    }
    do {
      try Task.checkCancellation()
      let config = MLModelConfiguration()
      config.computeUnits = .cpuAndNeuralEngine
      let model = try await MLModel.load(contentsOf: cache, configuration: config)
      try Task.checkCancellation()
      let encoder = try ShortNanoEncoder(model: model)
      try autoreleasepool {
        memset(encoder.features.dataPointer, 0, encoder.features.count * MemoryLayout<Float>.stride)
        _ = try encoder.predict(valid: 100)
      }
      return encoder
    } catch {
      if !Task.isCancelled { log("load or warmup failed (code \((error as NSError).code)), using full encoder") }
      return nil
    }
  }

  func encode(_ mel: MLMultiArray, valid: Int) throws -> MLMultiArray {
    let width = CohereMelFrontend.fixedFrames
    guard (1...Self.frames).contains(valid), mel.dataType == .float32,
          mel.shape == [1, 128, NSNumber(value: width)], mel.strides[1] == NSNumber(value: width),
          mel.strides[2] == 1 else {
      throw CohereAsrError.encodingFailed("Incompatible short Nano input")
    }
    // Each mel band has its own 3500-frame row. Copy its whole prefix,
    // including the frontend's freshly zeroed tail, on every prediction.
    let bytes = MemoryLayout<Float>.stride
    let input = mel.dataPointer
    let output = features.dataPointer
    for band in 0..<128 {
      memcpy(output.advanced(by: band * Self.frames * bytes),
             input.advanced(by: band * width * bytes), Self.frames * bytes)
    }
    return try predict(valid: valid)
  }

  private func predict(valid: Int) throws -> MLMultiArray {
    length[0] = NSNumber(value: valid)
    let result = try model.prediction(from: provider)
    guard let hidden = result.featureValue(for: "hidden_states")?.multiArrayValue,
          hidden.shape == [1, NSNumber(value: CompactNanoDecoder.frames), 1024],
          hidden.dataType == .float16, hidden.strides[1] == 1024, hidden.strides[2] == 1 else {
      throw CohereAsrError.encodingFailed("Incompatible short Nano output")
    }
    return hidden
  }
}
