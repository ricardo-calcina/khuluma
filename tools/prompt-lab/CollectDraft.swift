import Foundation
@preconcurrency import CoreML
@preconcurrency import FluidAudio

/// Offline teacher, compiled separately. Output contains recoverable speech
/// information and token IDs. Never publish these files or put them in Git.
@main enum CollectDraft {
  enum Failure: Error { case usage, inputs, models, format, directory }

  static func main() async {
    do { try await run() }
    catch {
      let message = switch error {
      case Failure.usage: "Expected an input folder of mono 16 kHz PCM16 WAVs and a new private output folder."
      case Failure.inputs: "Choose a folder of regular WAV files."
      case Failure.models: "This requires local Nano and both of its verified short models."
      case Failure.directory: "Choose a new output folder. The parent must already exist."
      default: "Extraction stopped. Check the audio and installed models. Discard this incomplete set."
      }
      FileHandle.standardError.write(Data((message + "\n").utf8))
      exit(1)
    }
  }

  static func run() async throws {
    umask(0o077)
    ModelHub.offlineMode = true
    guard CommandLine.arguments.count == 3 else { throw Failure.usage }
    let source = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let destination = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
    let files = try FileManager.default.contentsOfDirectory(
      at: source, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]
    ).filter { $0.pathExtension.lowercased() == "wav" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    guard !files.isEmpty else { throw Failure.inputs }
    for file in files {
      let attrs = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
      guard attrs.isRegularFile == true, attrs.isSymbolicLink == false, let size = attrs.fileSize,
            (44...20_000_000).contains(size) else { throw Failure.inputs }
    }
    guard mkdir(destination.path, 0o700) == 0 else { throw Failure.directory }
    let base = MLModelConfigurationUtils.defaultModelsDirectory(for: .cohereTranscribe2NanoCoreml)
    guard let compact = await CompactNanoDecoder.load(from: base),
          let short = await ShortNanoEncoder.load(from: base) else { throw Failure.models }
    let models = try await CoherePipeline.loadModels(
      encoderDir: base, decoderDir: base, vocabDir: base, model: .transcribe2Nano, decoderVariant: .v3)
    let teacher = try CohereNanoRunner(models: models, compactModel: compact)
    teacher.shortEncoder = short
    let mel = CohereMelFrontend()
    let features = try MLMultiArray(shape: [1, 128, 3500], dataType: .float32)
    guard features.strides[1] == 3500, features.strides[2] == 1 else { throw Failure.models }
    let length = try MLMultiArray(shape: [1], dataType: .int32)
    let provider = try MLDictionaryFeatureProvider(dictionary: [
      "input_features": MLFeatureValue(multiArray: features), "feature_length": MLFeatureValue(multiArray: length)
    ])

    for (index, file) in files.enumerated() {
      try autoreleasepool {
        guard let audio = CohereNanoRunner.fastReadPCM16Mono16kWAV(file),
              (8000...(601 * 16_000)).contains(audio.count) else { throw Failure.format }
        var data = Data()
        for start in stride(from: 0, to: audio.count, by: 480_000) {
          let end = min(audio.count, start + 560_000)
          let clip = Array(audio[start..<end])
          let ids = try teacher.transcribeChunk(
            audio: clip, language: .english, transcriptMode: .clean, maxNewTokens: nil)
          guard teacher.shortEncoder != nil, teacher.hasCompactDecoder else { throw Failure.models }
          // Deliberately repeat the encoder here. The production recogniser
          // never needs a training mode, callback or retained intermediate.
          let n = mel.computeInto(audio: clip, dest: features.dataPointer.assumingMemoryBound(to: Float.self))
          length[0] = NSNumber(value: n)
          let hidden: MLMultiArray
          if n <= ShortNanoEncoder.frames {
            hidden = try short.encode(features, valid: n)
          } else {
            let prediction = try models.encoder.prediction(from: provider)
            guard let array = prediction.featureValue(for: "hidden_states")?.multiArrayValue
            else { throw Failure.models }
            hidden = array
          }
          let width = n <= ShortNanoEncoder.frames ? 224 : 438
          let valid = models.model.encoderValidFrames(featureLength: n, encoderSeqLen: width)
          guard (1...width).contains(valid), hidden.shape == [1, NSNumber(value: width), 1024],
                hidden.dataType == .float16, hidden.strides[1] == 1024, hidden.strides[2] == 1
          else { throw Failure.models }
          let header = [valid, ids.count, start, end] + ids
          header.map { Int32($0).littleEndian }.withUnsafeBytes { data.append(contentsOf: $0) }
          data.append(hidden.dataPointer.assumingMemoryBound(to: UInt8.self), count: valid * 2048)
          if end == audio.count { break }
        }
        try data.write(to: destination.appendingPathComponent("\(index).khd"), options: .withoutOverwriting)
      }
    }
    try Data(String(files.count).utf8).write(to: destination.appendingPathComponent("complete"), options: .withoutOverwriting)
    print("Created \(files.count) private training records.")
  }
}
