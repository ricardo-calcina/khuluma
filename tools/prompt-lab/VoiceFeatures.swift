import Foundation

/// Offline training helper. Each record is a 32-bit little-endian sample
/// count followed by mono signed PCM16 at 16 kHz. Respond once per record,
/// never with samples, a path or a transcription.
@main enum VoiceFeatures {
  static func read(_ size: Int) throws -> Data? {
    var result = Data()
    while result.count < size {
      guard let chunk = try FileHandle.standardInput.read(upToCount: size - result.count), !chunk.isEmpty else {
        if result.isEmpty { return nil }
        throw CocoaError(.fileReadCorruptFile)
      }
      result.append(chunk)
    }
    return result
  }

  static func main() throws {
    let out = FileHandle.standardOutput
    while let header = try read(4) {
      try autoreleasepool {
        let count = header.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) }
        guard (1...9_600_000).contains(count), let pcm = try read(2 * count) else {
          throw CocoaError(.fileReadCorruptFile)
        }
        let samples = pcm.withUnsafeBytes { bytes in
          bytes.bindMemory(to: Int16.self).map { Float(Int16(littleEndian: $0)) / 32768 }
        }
        let analysis = DeliveryCues.analyzeWithDiagnostics(samples: samples, collectWindows: true)
        let values = analysis.windows.map(\.values)
        try out.write(contentsOf: JSONEncoder().encode(values) + Data([10]))
      }
    }
  }
}
