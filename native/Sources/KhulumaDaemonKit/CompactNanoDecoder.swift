@preconcurrency import CoreML
import CryptoKit
import Darwin
@preconcurrency import FluidAudio
import Foundation

enum NanoModelFiles {
  static let directory: URL = {
    let support = ProcessInfo.processInfo.environment["KHULUMA_SUPPORT_DIR"]
      .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
      ?? URL.applicationSupportDirectory.appendingPathComponent("Khuluma", isDirectory: true)
    return support.appendingPathComponent("models", isDirectory: true)
  }()

  static func matches(_ directory: URL, _ path: String, _ digest: String) -> Bool {
    // Reuse one buffer. Foundation reads can otherwise retain an entire
    // pair of weight files in the daemon's autorelease pool during warmup.
    let file = open(directory.appendingPathComponent(path).path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    guard file >= 0 else { return false }
    defer { close(file) }
    var info = stat()
    guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return false }
    var hash = SHA256()
    var buffer = [UInt8](repeating: 0, count: 256 * 1024)
    return buffer.withUnsafeMutableBytes { bytes in
      while true {
        if Task.isCancelled { return false }
        let count = read(file, bytes.baseAddress, bytes.count)
        if count == 0 { break }
        if count < 0 {
          if errno == EINTR { continue }
          return false
        }
        hash.update(bufferPointer: UnsafeRawBufferPointer(rebasing: bytes[..<count]))
      }
      return hash.finalize().map { String(format: "%02x", $0) }.joined() == digest
    }
  }
}

/// Optional local specialization of FluidAudio's Nano v3 decoder. The encoder
/// and all weights stay unchanged. Only masked audio frames
/// are dropped. See tools/prepare-compact-nano.py.
enum CompactNanoDecoder {
  static let frames = 224
  static let cacheURL = NanoModelFiles.directory.appendingPathComponent("Nano-224x256-v1.mlmodelc", isDirectory: true)

  static func log(_ message: String) {
    try? FileHandle.standardError.write(contentsOf: Data("khulumad: compact Nano decoder \(message)\n".utf8))
  }

  private static let weights = "466109cd7329c4c821a9dcd6fe100280aa07a64c7f2882a40788243d6403417f"
  private static let originalGraph = "664cb97f69c9385d15f3fec2d14dea3fb67bd0d69fed42cbcc83d88182a34d4f"
  private static let compactGraph = "104b283f14ab6020e33f3fc9a27ed1983b3e74519d0a82aae7b65308767ab9c3"
  private static let descriptor = "8c8923e6db3c77a11569b225b5245d62db95905dc2dd9a9e28b377b722bc6748"

  /// Only use a locally prepared and verified pair. An absent or stale
  /// specialization must never prevent the normal decoder from loading.
  static func load(from directory: URL, cache: URL = cacheURL) async -> MLModel? {
    let source = directory.appendingPathComponent(ModelNames.CohereTranscribe.decoderCacheExternalV3CompiledFile)
    guard FileManager.default.fileExists(atPath: cache.path) else {
      log("absent, using full decoder")
      return nil
    }
    guard NanoModelFiles.matches(cache, "model.mil", compactGraph), NanoModelFiles.matches(cache, "coremldata.bin", descriptor),
          NanoModelFiles.matches(source, "model.mil", originalGraph),
          NanoModelFiles.matches(source, "weights/weight.bin", weights), NanoModelFiles.matches(cache, "weights/weight.bin", weights)
    else {
      log("verification failed, using full decoder")
      return nil
    }

    let config = MLModelConfiguration()
    config.computeUnits = .cpuAndNeuralEngine
    do {
      return try await MLModel.load(contentsOf: cache, configuration: config)
    } catch {
      log("load failed (code \((error as NSError).code)), using full decoder")
      return nil
    }
  }

  /// Keep the original frame positions, including masked rows up to the new
  /// width. Defer to the full model on unfamiliar Core ML output layouts.
  static func prefix(_ hidden: MLMultiArray, valid: Int) -> MLMultiArray? {
    guard (1...frames).contains(valid), hidden.shape == [1, 438, 1024],
          hidden.dataType == .float16, hidden.strides[1] == 1024, hidden.strides[2] == 1,
          let result = try? MLMultiArray(shape: [1, NSNumber(value: frames), 1024], dataType: .float16)
    else { return nil }
    memcpy(result.dataPointer, hidden.dataPointer, frames * 1024 * MemoryLayout<Float16>.stride)
    return result
  }
}
