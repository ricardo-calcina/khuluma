@preconcurrency import CoreML
@preconcurrency import FluidAudio
import Foundation
import KhulumaProtocol

/// Only prepared local assets are eligible. No download, repair or access
/// to another app's models. A missing export costs a normal recognition.
enum LocalSpeechPack {
  static let directory = NanoModelFiles.directory.appendingPathComponent(DaemonInfo.speechPack, isDirectory: true)
  static let ultra = directory.appendingPathComponent(DaemonInfo.ultraFolder, isDirectory: true)
  static let lean = "c2b183244ceff36c1d373b0c67783aa2018397235ae4358fe33d0216b50a1022"

  static func log(_ message: String) {
    FileHandle.standardError.write(Data("speech: \(message)\n".utf8))
  }

  static func valid(_ directory: URL) -> Bool {
    guard directory.standardizedFileURL.path == directory.resolvingSymlinksInPath().path,
          let attributes = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    else { return false }
    return attributes.isDirectory == true && attributes.isSymbolicLink != true
  }

  static func matches(_ folder: URL, _ signatures: [String: String]?) -> Bool {
    guard valid(folder), let signatures, !signatures.isEmpty else { return false }
    return signatures.allSatisfy { path, expected in
      let parent = folder.appendingPathComponent(path).deletingLastPathComponent()
      return valid(parent) && NanoModelFiles.matches(folder, path, expected)
    }
  }

  static func draft() -> NanoHead? {
    let folder = directory
    guard valid(folder), NanoModelFiles.matches(folder, "lean.bin", lean) else { return nil }
    return NanoHead.load(from: folder.appendingPathComponent("lean.bin"))
  }

  static func load(_ key: String, cpu: Bool = false) async throws -> MLModel {
    try Task.checkCancellation()
    let url = directory.appendingPathComponent(key + ".mlmodelc", isDirectory: true)
    guard matches(url, LocalSpeechPins.exports[key]) else { throw NanoBlockError.invalidModel }
    let config = MLModelConfiguration()
    config.computeUnits = cpu ? .cpuOnly : .cpuAndNeuralEngine
    let m = try await MLModel.load(contentsOf: url, configuration: config)
    try Task.checkCancellation()
    return m
  }
}

/// Same decoder, joint and vocabulary. For a complete single window,
/// trim masked mel columns on the CPU and pass a native shape to the ANE.
/// Never use a short graph for part of a longer decoded recording.
enum ShortUltra {
  // Only use a smaller graph for a completed phrase. The app adds
  // 500 ms of zeros after Stop. Ignore them here and preserve them for
  // recognition. This is a routing hint, never a silence detector that
  // can discard a take. Noise or uncertainty costs the standard pass.
  static func hasQuietEnding(_ padded: [Float]) -> Bool {
    let end = padded.count - 8_000
    guard end >= 1_280, padded.suffix(8_000).allSatisfy({ $0 == 0 }) else { return false }
    let span = min(16_000, end)
    var energy = 0.0, short = 0.0, tail = 0.0
    for n in 1...span {
      let x = Double(padded[end-n])
      energy += x*x
      if n == 320 { short = energy / 320 }
      if n == 1_280 { tail = energy / 1_280 }
    }
    let average = energy / Double(span)
    guard average.isFinite && average > 1e-10 else { return false }
    // Both the last 20 and 80 ms must be quiet. The larger threshold
    // is -50 dBFS or about 16 dB below this recording's last second.
    let maximum = max(0.00001, 0.025 * average)
    return short < maximum && tail < maximum
  }

  static func bucket(samples: Int) -> Int? {
    switch samples {
    // Leave a quarter of a second of native-frame context beyond the
    // requested audio, even after the recording's 500 ms digital pad.
    // Avoid the last frames of the export. v3 and Ultra can both change
    // the last word when a recording lands exactly on a width boundary.
    case 1...76_000: 63
    case 76_001...156_000: 126
    default: nil
    }
  }

  static func build(_ standard: AsrModels) async throws -> [Int: AsrManager] {
    var managers: [Int: AsrManager] = [:]
    for size in [63, 126] {
      do {
        let preprocessor = try await LocalSpeechPack.load("u-front\(size)", cpu: true)
        let encoder = try await LocalSpeechPack.load("u-native\(size)")
        let models = AsrModels(encoder: encoder, preprocessor: preprocessor, decoder: standard.decoder,
          joint: standard.joint, configuration: standard.configuration, vocabulary: standard.vocabulary, version: .ultra)
        let manager = AsrManager(models: models)
        var state = TdtDecoderState.make(decoderLayers: AsrModelVersion.ultra.decoderLayers)
        _ = try await manager.transcribe([Float](repeating: 0, count: 16_000), decoderState: &state)
        try Task.checkCancellation()
        managers[size] = manager
      } catch {
        try Task.checkCancellation()
        // A failed, unprepared or incompatible branch stays out of the routing table.
      }
    }
    return managers
  }
}
