@preconcurrency import CoreML
@preconcurrency import FluidAudio
import Foundation

/// English Nano with block verification. The Lab and the persistent daemon
/// use separate private asset directories. No prediction bypasses Nano.
final class FastNano {
  static let assets = ["align-224.mlmodelc", "align-438.mlmodelc", "verify-32-224.mlmodelc",
                       "verify-64-438.mlmodelc", "timing.f16", "timing.json", "vocab.json"]

  private struct Graph {
    let file: String
    let program: String
    let descriptor: String
    let weights: String

    func load(_ directory: URL) async throws -> MLModel {
      try Task.checkCancellation()
      let url = directory.appendingPathComponent(file, isDirectory: true)
      guard LocalSpeechPack.valid(url), LocalSpeechPack.valid(url.appendingPathComponent("weights")),
            NanoModelFiles.matches(url, "model.mil", program),
            NanoModelFiles.matches(url, "coremldata.bin", descriptor),
            NanoModelFiles.matches(url, "weights/weight.bin", weights) else { throw NanoBlockError.invalidModel }
      let config = MLModelConfiguration()
      config.computeUnits = .cpuAndNeuralEngine
      return try await MLModel.load(contentsOf: url, configuration: config)
    }
  }

  private static let weights = "466109cd7329c4c821a9dcd6fe100280aa07a64c7f2882a40788243d6403417f"
  private static let graphs = [
    Graph(file: assets[0], program: "501e9bc7bb30fdbcc683d1fd622b08fcfd63ce87a6d3985136c93309faec26bc",
          descriptor: "3bb3b49be0b4cd5da0c18e714e0c4e3f10df2a3f945fe0f86c26f1d6692c06e1",
          weights: "dc2593fa41e4c18f7948e353168cba739783884f3cbeb3caacd44e2dbfbc7837"),
    Graph(file: assets[1], program: "84d39e2b941288a189afcbb753f3b9b9ab1614cefa2ab1c98402eda4333f1044",
          descriptor: "a37d1813e34ff5644e6debac9a2dc7b1567b18ab1f6a2c079572cb37956ccd74",
          weights: "6c7432dab450c7ada136c3b7efaceaac68cbddfba32c0cf664b07e79c8229475"),
    Graph(file: assets[2], program: "5c9203bcaa2c78282300b01607176572dea8b90ec3746d3b5c7b35b6218927b1",
          descriptor: "157b451a839cf724f3c291c55304b90444c82e765de0e40ac1d55d269b1da5f0", weights: weights),
    Graph(file: assets[3], program: "593e59b2eaf319d2e379f3f39ee535375a2290d38bcac29f8e4f2a6430b99afe",
          descriptor: "aa975911eefc7a496ea73ceea447d6277429f57623ed19a199d93472b1f1a786", weights: weights),
  ]

  /// Owned by one serial recogniser, like CohereNanoRunner.
  private struct Branch {
    let encoder: MLModel
    let features: MLMultiArray
    let input: MLDictionaryFeatureProvider
    let decoder: NanoBlock
    let frames: Int
    let width: Int

    init(encoder: MLModel, decoder: MLModel, length: MLMultiArray, width: Int, frames: Int) throws {
      self.encoder = encoder
      self.width = width
      self.frames = frames
      features = try MLMultiArray(shape: [1, 128, NSNumber(value: width)], dataType: .float32)
      guard features.strides[1] == NSNumber(value: width), features.strides[2] == 1 else {
        throw NanoBlockError.invalidModel
      }
      input = try MLDictionaryFeatureProvider(dictionary: [
        "input_features": MLFeatureValue(multiArray: features), "feature_length": MLFeatureValue(multiArray: length)
      ])
      self.decoder = try NanoBlock(decoder, width: frames == 438 ? 64 : 32, frames: frames)
    }
  }

  let vocabulary: [Int: String]
  private let timing: NanoTiming
  private let head: NanoHead?
  private let optimized: Bool
  private var tiny: Branch?
  var shortAvailable: Bool { tiny != nil }
  private let vocal: VocalHead?
  var hasDraftHead: Bool { head != nil }
  var hasVocalHead: Bool { vocal != nil }
  private let mel = CohereMelFrontend()
  private let length: MLMultiArray
  private let short: Branch
  private let long: Branch

  private init(models: [MLModel], vocabulary: [Int: String], folder: URL, optimized: Bool) throws {
    self.vocabulary = vocabulary
    timing = try NanoTiming(directory: folder)
    self.optimized = optimized
    if optimized {
      guard let predictor = LocalSpeechPack.draft() else { throw NanoBlockError.invalidModel }
      head = predictor
      vocal = nil
    } else {
      head = NanoHead.load(from: folder.appendingPathComponent("Draft.bin"))
      vocal = VocalHead.load(in: folder)
    }
    length = try MLMultiArray(shape: [1], dataType: .int32)
    short = try Branch(encoder: models[0], decoder: models[2], length: length, width: 1792, frames: 224)
    long = try Branch(encoder: models[1], decoder: models[3], length: length, width: 3500, frames: 438)
  }

  static func load(_ folder: URL, optimized: Bool = false) async throws -> sending FastNano {
    func read(_ name: String, _ hash: String) throws -> [Int: String] {
      guard NanoModelFiles.matches(folder, name, hash) else { throw NanoBlockError.invalidModel }
      return try JSONDecoder().decode([Int: String].self, from: Data(contentsOf: folder.appendingPathComponent(name)))
    }
    guard !optimized || LocalSpeechPack.valid(folder) else { throw NanoBlockError.invalidModel }
    let vocabulary = try read("vocab.json", "43439bf10b6818ed8df748a119abd0c8bd8d4d783baf5fa470d3a16903311076")
    var models = [MLModel]()
    for graph in graphs {
      let model = try await graph.load(folder)
      models.append(model)
    }
    let engine = try FastNano(models: models, vocabulary: vocabulary, folder: folder, optimized: optimized)
    for seconds in [1, 18] {
      try Task.checkCancellation()
      _ = try engine.infer([Float](repeating: 0, count: 16_000 * seconds), proposal: .prefix([]))
    }
    guard optimized else { return engine }
    do {
      let encoder = try await LocalSpeechPack.load("align-112")
      let decoder = try await LocalSpeechPack.load("verify-32-112")
      engine.tiny = try Branch(encoder: encoder, decoder: decoder, length: engine.length, width: 896, frames: 112)
      _ = try engine.infer([Float](repeating: 0, count: 16_000), proposal: .prefix([]))
    } catch {
      try Task.checkCancellation()
      engine.tiny = nil
    }
    return engine
  }

  /// The daily app already owns live segmentation and stitching. Each
  /// request receives a fresh history, with no tokens from another take.
  func transcribe(_ samples: [Float]) throws -> String {
    var windows = NanoRolling(previews: [])
    let pass = try windows.read(samples, final: true, vocabulary: vocabulary) { chunk, previous in
      try infer(chunk, proposal: .prefix(previous), timingNeeded: false)
    }
    return CohereNanoRunner.convertTokensToText(pass.tokens, vocabulary: vocabulary)
  }

  func infer(
    _ audio: [Float], proposal: NanoDraft.Source, timingNeeded: Bool = true
  ) throws -> NanoRolling.Window {
    try autoreleasepool {
      guard (160...560_000).contains(audio.count) else { throw NanoBlockError.invalidModel }
      let ptr = long.features.dataPointer.assumingMemoryBound(to: Float.self)
      let count = mel.computeInto(audio: audio, dest: ptr)
      // A failed extra branch has no side effects on the full mel buffer,
      // the immutable proposal or the original verifier's key/value caches.
      if let fast = tiny, count <= fast.width - 16 {
        do {
          let window = try run(fast, count: count, duration: audio.count, proposal: proposal, timingNeeded: timingNeeded)
          return window
        } catch {
          try Task.checkCancellation()
          tiny = nil
        }
      }
      return try run(count <= short.width ? short : long, count: count, duration: audio.count,
                     proposal: proposal, timingNeeded: timingNeeded)
    }
  }

  private func run(_ branch: Branch, count: Int, duration: Int, proposal: NanoDraft.Source,
                   timingNeeded: Bool) throws -> NanoRolling.Window {
    try autoreleasepool {
      try Task.checkCancellation()
      let ptr = long.features.dataPointer.assumingMemoryBound(to: Float.self)
      if branch.width < long.width {
        let dest = branch.features.dataPointer.assumingMemoryBound(to: Float.self)
        for band in 0..<128 {
          memcpy(dest.advanced(by: band * branch.width), ptr.advanced(by: band * long.width),
                 branch.width * MemoryLayout<Float>.stride)
        }
      }
      length[0] = NSNumber(value: count)
      let output = try branch.encoder.prediction(from: branch.input)
      guard let hidden = output.featureValue(for: "hidden_states")?.multiArrayValue,
            let layer = output.featureValue(for: "x_143_cast_fp16")?.multiArrayValue else {
        throw NanoBlockError.invalidModel
      }
      let valid = CohereAsrConfig.Model.transcribe2Nano.encoderValidFrames(
        featureLength: count, encoderSeqLen: branch.frames)
      branch.decoder.narrow = optimized
      let draft = proposal.guesses {
        head?.predict(hiddenStates: hidden, frames: valid) ?? []
      }
      let pass = try branch.decoder.decode(hidden: hidden, valid: valid, draft: draft, review: timingNeeded)
      guard timingNeeded else { return NanoRolling.Window(tokens: pass.tokens, calls: pass.calls) }
      let text = CohereNanoRunner.convertTokensToText(pass.tokens, vocabulary: vocabulary)
      let times = timing.locate(
        text: text, layer: layer, frames: valid, durationMs: duration / 16,
        reviewMargins: pass.reviewMargins(text: text, vocabulary: vocabulary))
      let events = vocal?.events(layer: layer, frames: valid, durationMs: duration / 16) ?? []
      return NanoRolling.Window(tokens: pass.tokens, marks: times, events: events, calls: pass.calls)
    }
  }
}
