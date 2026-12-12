import Foundation
import Testing
@testable import KhulumaCore

/// Accelerated audio time. Only the recognizer is replaced. Recovery itself
/// holds the whole take in memory, so run the two durations sequentially.
struct LongDictationTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["KHULUMA_LONG_TESTS"] == "1"))
  func longTakeContinuity() throws {
    try exercise(seconds: 600, provider: "parakeet", pauses: false)
    try exercise(seconds: 1800, provider: "cohere", pauses: true)
  }

  // Distinct amplitude per second. The optional pause ends half a second
  // before each 20 s boundary so the very last samples are non-silent.
  private static func signal(second: Int, pauses: Bool) -> [Float] {
    let level = Float(4096 + second) / 32767
    var block = [Float](repeating: level, count: 16_000)
    if pauses && second % 20 == 19 {
      block.replaceSubrange(0..<8000, with: repeatElement(Float.zero, count: 8000))
    }
    block[15_999] = -level
    return block
  }

  private func exercise(seconds: Int, provider: String, pauses: Bool) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let spool = LiveSpool(directory: root.appendingPathComponent("live"))
    let recovered = RecoveredTakes(directory: root.appendingPathComponent("recovered"))
    let writer = try spool.open(takeId: provider)
    defer { writer.close() }
    let config = PauseSegmenter.Config.live(provider: provider)
    let session = LiveSession(config: config) { samples in
      // Return the input length and checksum in place of recognized text.
      .init(text: "\(samples.count) \(Self.digest(samples))", wordSpansMs: nil, asrMs: 0)
    }
    for second in 0..<seconds {
      let block = Self.signal(second: second, pauses: pauses)
      // Split inside a 20 ms frame, including across the last pause.
      for start in stride(from: 0, to: block.count, by: 1023) {
        let chunk = Array(block[start..<min(start + 1023, block.count)])
        try #require(writer.append(chunk))
        session.feed(chunk)
      }
    }
    writer.close()
    let prefix = try session.finish(timeout: LiveSession.finishTimeout(provider: provider)).get()
    #expect(session.samplesFed == seconds * 16_000)
    #expect(prefix.segments == prefix.parts.count)
    #expect(prefix.forced == (pauses ? 0 : prefix.segments))
    if pauses { #expect(prefix.segments == seconds / 20) }
    var cursor = 0
    for part in prefix.parts {
      #expect(part.startMs == cursor / 16)
      let count = try #require(Int(part.text.prefix { $0 != " " }))
      try #require(count > 0 && count <= config.maxSegmentMs * 16)
      var expected = [Float]()
      let end = cursor + count
      while cursor < end {
        let block = Self.signal(second: cursor / 16_000, pauses: pauses)
        let offset = cursor % 16_000
        let length = min(end - cursor, block.count - offset)
        expected.append(contentsOf: block[offset..<(offset + length)])
        cursor += length
      }
      #expect(part.text == "\(count) \(Self.digest(expected))")
    }
    #expect(prefix.coveredSamples == cursor)
    let tail = session.samplesFed - cursor
    #expect(tail > 0 && tail <= config.maxSegmentMs * 16)
    if pauses { #expect(tail == 12_160) } // 25 silent frames, cut after 12.

    try #require(spool.recoverAll(into: recovered, only: spool.snapshotNames()) == 1)
    #expect(spool.snapshotNames().isEmpty)
    let files = try FileManager.default.contentsOfDirectory(at: recovered.directory, includingPropertiesForKeys: nil)
    let url = try #require(files.first { $0.pathExtension == "wav" })
    let wav = try FileHandle(forReadingFrom: url)
    defer { try? wav.close() }
    #expect(try wav.seekToEnd() == UInt64(44 + seconds * 32_000))
    try wav.seek(toOffset: 44)
    for second in 0..<seconds {
      let pcm = WAVEncoder.pcm16(Self.signal(second: second, pauses: pauses))
      let expected = pcm.withUnsafeBytes { Data($0) }
      let actual = try wav.read(upToCount: expected.count)
      try #require(actual == expected, "Recovered PCM differs at second \(second)")
    }
  }

  private static func digest(_ samples: [Float]) -> Int {
    var hasher = Hasher()
    samples.withUnsafeBytes { hasher.combine(bytes: $0) }
    return hasher.finalize()
  }
}
