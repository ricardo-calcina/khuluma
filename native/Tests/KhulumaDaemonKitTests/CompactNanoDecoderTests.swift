@preconcurrency import CoreML
import Foundation
import Testing
@testable import KhulumaDaemonKit

struct CompactNanoDecoderTests {
  @Test func onlyMaskedFramesMayBeDropped() throws {
    let hidden = try MLMultiArray(shape: [1, 438, 1024], dataType: .float16)
    let end = 224 * 1024 - 1
    hidden[0] = 4
    hidden[end] = 7
    hidden[end + 1] = 9
    let prefix = try #require(CompactNanoDecoder.prefix(hidden, valid: 224))
    #expect(prefix.shape == [1, 224, 1024])
    #expect(prefix[0] == 4 && prefix[end] == 7)
    #expect(CompactNanoDecoder.prefix(hidden, valid: 225) == nil)
    #expect(CompactNanoDecoder.prefix(hidden, valid: 0) == nil)
    #expect(CompactNanoDecoder.prefix(prefix, valid: 12) == nil)
    let other = try MLMultiArray(shape: hidden.shape, dataType: .float32)
    #expect(CompactNanoDecoder.prefix(other, valid: 12) == nil)
  }

  @Test func unavailableOrChangedExportIsIgnored() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    #expect(await CompactNanoDecoder.load(from: root, cache: root) == nil)
    #expect(await ShortNanoEncoder.load(from: root, cache: root) == nil)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try Data("changed".utf8).write(to: root.appendingPathComponent("model.mil"))
    #expect(await CompactNanoDecoder.load(from: root, cache: root) == nil)
    #expect(await ShortNanoEncoder.load(from: root, cache: root) == nil)
  }
}
