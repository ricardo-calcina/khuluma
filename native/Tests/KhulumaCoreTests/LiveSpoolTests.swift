import Darwin
import Foundation
import Testing
@testable import KhulumaCore

/// LiveSpool: the on-disk PCM the take leaves behind while recording.
struct LiveSpoolTests {
  private func scratch() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("khuluma-spool-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  /// The PCM16 bytes a recovered WAV wraps (after its 44-byte header).
  private func wavPCM(_ url: URL) throws -> [Int16] {
    let data = try Data(contentsOf: url)
    #expect(data.count > 44)
    return Array(data[44...]).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
  }

  @Test func appendedPiecesRecoverAsOneWAV() throws {
    let dir = try scratch()
    defer { try? FileManager.default.removeItem(at: dir) }
    let spool = LiveSpool(directory: dir.appendingPathComponent("live"))
    let recovered = RecoveredTakes(directory: dir.appendingPathComponent("recovered"))
    let samples: [Float] = [0.1, -0.2, 0.3, -0.4, 0.5, -0.6]
    let writer = try spool.open(takeId: "abc123")
    #expect(writer.append(Array(samples[..<3])))
    #expect(writer.append(Array(samples[3...])))
    writer.close()
    #expect(spool.recoverAll(into: recovered, only: spool.snapshotNames()) == 1)
    #expect((try? FileManager.default.contentsOfDirectory(atPath: spool.directory.path)) == [])
    let wavs = try FileManager.default.contentsOfDirectory(atPath: recovered.directory.path)
    #expect(wavs.count == 1 && wavs[0].hasSuffix("-abc123.wav"))
    #expect(try wavPCM(recovered.directory.appendingPathComponent(wavs[0])) == WAVEncoder.pcm16(samples))
  }

  @Test func launchSnapshotLeavesARecordingStartedAfterItUntouched() throws {
    let dir = try scratch()
    defer { try? FileManager.default.removeItem(at: dir) }
    let spool = LiveSpool(directory: dir.appendingPathComponent("live"))
    let recovered = RecoveredTakes(directory: dir.appendingPathComponent("recovered"))
    let leftover = try spool.open(takeId: "leftover")
    #expect(leftover.append([0.25]))
    leftover.close()
    let names = spool.snapshotNames()

    let active = try spool.open(takeId: "active")
    defer { active.close() }
    #expect(active.append([0.5]))
    #expect(spool.recoverAll(into: recovered, only: names) == 1)
    #expect(recovered.all().map(RecoveredTakes.takeId(of:)) == ["leftover"])
    #expect(spool.snapshotNames() == ["active.pcm"])
    #expect(active.append([-0.5]))
    #expect(try Data(contentsOf: active.url).count == 4)
  }

  @Test func recoveryDropsAnIncompleteSample() throws {
    let dir = try scratch()
    defer { try? FileManager.default.removeItem(at: dir) }
    let spool = LiveSpool(directory: dir.appendingPathComponent("live"))
    let recovered = RecoveredTakes(directory: dir.appendingPathComponent("recovered"))
    let writer = try spool.open(takeId: "partial")
    writer.close()
    var bytes = Data()
    bytes.appendLE(Int16(123))
    bytes.appendLE(Int16(-456))
    bytes.append(0xFF)
    try bytes.write(to: writer.url)
    try Data([0xFF]).write(to: spool.directory.appendingPathComponent("one-byte.pcm"))

    #expect(spool.recoverAll(into: recovered, only: spool.snapshotNames()) == 1)
    #expect(try FileManager.default.contentsOfDirectory(atPath: spool.directory.path).isEmpty)
    let wav = try #require(recovered.all().first)
    #expect(try wavPCM(wav) == [123, -456])
  }

  @Test func secondLaunchSkipsAnOpenRecordingEvenBeforeItsFirstSample() throws {
    let dir = try scratch()
    defer { try? FileManager.default.removeItem(at: dir) }
    let spool = LiveSpool(directory: dir.appendingPathComponent("live"))
    let recovered = RecoveredTakes(directory: dir.appendingPathComponent("recovered"))
    let writer = try spool.open(takeId: "active")
    defer { writer.close() }
    let names = spool.snapshotNames()
    #expect(names == ["active.pcm"])
    #expect(spool.recoverAll(into: recovered, only: names) == 0)
    #expect(writer.append([0.25]))
    #expect(spool.recoverAll(into: recovered, only: names) == 0)
    #expect(recovered.all().isEmpty)
    #expect(writer.append([-0.5]))
    writer.close()
    #expect(spool.recoverAll(into: recovered, only: names) == 1)
    let wav = try #require(recovered.all().first)
    #expect(try wavPCM(wav) == WAVEncoder.pcm16([0.25, -0.5]))
  }

  @Test func duplicateWriterAndFailedHandoffPreserveTheOriginalRecording() throws {
    let dir = try scratch()
    defer { try? FileManager.default.removeItem(at: dir) }
    let spool = LiveSpool(directory: dir.appendingPathComponent("live"))
    let writer = try spool.open(takeId: "pending")
    #expect(writer.append([0.25, -0.5]))
    writer.close()
    #expect(throws: (any Error).self) { try spool.open(takeId: "pending").close() }

    let blocked = dir.appendingPathComponent("blocked")
    try Data().write(to: blocked)
    let names = spool.snapshotNames()
    #expect(spool.recoverAll(into: RecoveredTakes(directory: blocked), only: names) == 0)
    #expect(try Data(contentsOf: writer.url).count == 4)
    let recovered = RecoveredTakes(directory: dir.appendingPathComponent("recovered"))
    #expect(spool.recoverAll(into: recovered, only: names) == 1)
    let wav = try #require(recovered.all().first)
    #expect(try wavPCM(wav) == WAVEncoder.pcm16([0.25, -0.5]))
  }

  @Test func recoverySkipsSymbolicLinks() throws {
    let dir = try scratch()
    defer { try? FileManager.default.removeItem(at: dir) }
    let spool = LiveSpool(directory: dir)
    let target = dir.appendingPathComponent("other")
    try Data([1, 2]).write(to: target)
    try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("link.pcm"), withDestinationURL: target)
    let recovered = RecoveredTakes(directory: dir.appendingPathComponent("recovered"))
    #expect(spool.recoverAll(into: recovered, only: spool.snapshotNames()) == 0)
    #expect(recovered.all().isEmpty)
    #expect(spool.snapshotNames() == ["link.pcm"])
  }

  @Test func openingASpoolsSymbolicLinkLeavesItsTargetUntouched() throws {
    let dir = try scratch()
    defer { try? FileManager.default.removeItem(at: dir) }
    let spool = LiveSpool(directory: dir)
    let target = dir.appendingPathComponent("target")
    let original = Data([0x01, 0x02])
    try original.write(to: target)
    try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("link.pcm"), withDestinationURL: target)
    #expect {
      _ = try spool.open(takeId: "link")
    } throws: { error in
      let error = error as NSError
      return error.domain == NSPOSIXErrorDomain && error.code == Int(ELOOP)
    }
    #expect(try Data(contentsOf: target) == original)
  }

  @Test func openThrowsWhenTheSpoolPathCannotBeOpenedForWriting() throws {
    let dir = try scratch()
    defer { try? FileManager.default.removeItem(at: dir) }
    let spool = LiveSpool(directory: dir)
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("blocked.pcm"),
                                            withIntermediateDirectories: false)
    #expect {
      _ = try spool.open(takeId: "blocked")
    } throws: { error in
      let error = error as NSError
      return error.domain == NSPOSIXErrorDomain && error.code == Int(EISDIR)
    }
  }

  @Test func failedAppendKeepsPartialAudioLockedUntilHandoff() throws {
    let dir = try scratch()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("readonly.pcm")
    try Data([0x01, 0x02]).write(to: url)
    let fd = Darwin.open(url.path, O_RDONLY | O_CLOEXEC | O_EXLOCK | O_NONBLOCK)
    try #require(fd >= 0)
    let writer = LiveSpool.Writer(url: url, fileDescriptor: fd)
    #expect(!writer.append([0.5]))
    #expect(!writer.append([0.5]))
    let spool = LiveSpool(directory: dir)
    let recovered = RecoveredTakes(directory: dir.appendingPathComponent("recovered"))
    #expect(spool.recoverAll(into: recovered, only: spool.snapshotNames()) == 0)
    writer.close()
    #expect(try Data(contentsOf: url) == Data([0x01, 0x02]))
    #expect(spool.recoverAll(into: recovered, only: spool.snapshotNames()) == 1)
  }

  @Test func settledWriterCannotDeleteAReplacementSpool() throws {
    let dir = try scratch()
    defer { try? FileManager.default.removeItem(at: dir) }
    let spool = LiveSpool(directory: dir)
    let old = try spool.open(takeId: "reused")
    old.remove()
    let replacement = try spool.open(takeId: "reused")
    defer { replacement.remove() }
    #expect(replacement.append([0.5]))
    old.remove()
    #expect(FileManager.default.fileExists(atPath: replacement.url.path))
  }

  @Test func anEmptySpoolIsJustDeleted() throws {
    let dir = try scratch()
    defer { try? FileManager.default.removeItem(at: dir) }
    let spool = LiveSpool(directory: dir.appendingPathComponent("live"))
    let recovered = RecoveredTakes(directory: dir.appendingPathComponent("recovered"))
    let writer = try spool.open(takeId: "empty1")
    writer.close()
    #expect(spool.recoverAll(into: recovered, only: spool.snapshotNames()) == 0)
    #expect((try? FileManager.default.contentsOfDirectory(atPath: spool.directory.path)) == [])
  }

  @Test func removeDeletesTheFile() throws {
    let dir = try scratch()
    defer { try? FileManager.default.removeItem(at: dir) }
    let spool = LiveSpool(directory: dir.appendingPathComponent("live"))
    let writer = try spool.open(takeId: "gone11")
    writer.append([0.5])
    writer.remove()
    #expect(!FileManager.default.fileExists(atPath: writer.url.path))
  }

  @Test func dirAndFilePermissionsArePrivate() throws {
    let dir = try scratch()
    defer { try? FileManager.default.removeItem(at: dir) }
    let spool = LiveSpool(directory: dir.appendingPathComponent("live"))
    let writer = try spool.open(takeId: "perm22")
    writer.close()
    let attrs = try FileManager.default.attributesOfItem(atPath: writer.url.path)
    #expect(attrs[.posixPermissions] as? Int == 0o600)
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: writer.url.path)
    try spool.open(takeId: "perm22").close()
    let reopenedAttrs = try FileManager.default.attributesOfItem(atPath: writer.url.path)
    #expect(reopenedAttrs[.posixPermissions] as? Int == 0o600)
    let dirAttrs = try FileManager.default.attributesOfItem(atPath: spool.directory.path)
    #expect(dirAttrs[.posixPermissions] as? Int == 0o700)
  }

  @Test func recoverAllTwiceDoesNotDuplicate() throws {
    let dir = try scratch()
    defer { try? FileManager.default.removeItem(at: dir) }
    let spool = LiveSpool(directory: dir.appendingPathComponent("live"))
    let recovered = RecoveredTakes(directory: dir.appendingPathComponent("recovered"))
    let writer = try spool.open(takeId: "once99")
    writer.append([0.5])
    writer.close()
    let names = spool.snapshotNames()
    #expect(spool.recoverAll(into: recovered, only: names) == 1)
    #expect(spool.recoverAll(into: recovered, only: names) == 0)
    #expect(try FileManager.default.contentsOfDirectory(atPath: recovered.directory.path).count == 1)
  }
}
