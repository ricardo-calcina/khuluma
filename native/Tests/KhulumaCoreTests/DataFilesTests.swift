import Darwin
import Foundation
import Testing
import KhulumaTestSupport

@testable import KhulumaCore

/// The shared durable-write primitives behind history, usage, settings,
/// vocabulary, the pending spool and recovered takes.
@Suite(TestFixtures())
struct DataFilesTests {
  private func makeDir() throws -> URL {
    let dir = TestFixtures.root.appendingPathComponent("khuluma-datafiles-\(UUID().uuidString)")
    try DataFiles.ensureDirectory(dir)
    return dir
  }

  private func mode(_ url: URL) throws -> Int {
    (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue ?? -1
  }

  private func names(_ dir: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
  }

  @Test func writeCreatesA0600FileAndLeavesNoTemp() throws {
    let dir = try makeDir()
    let url = dir.appendingPathComponent("a.json")
    try DataFiles.write(Data("one".utf8), to: url)
    try DataFiles.write(Data("two".utf8), to: url)
    #expect(try Data(contentsOf: url) == Data("two".utf8))
    #expect(try mode(url) == 0o600)
    #expect(try names(dir) == ["a.json"])
  }

  @Test func exclusiveWriteRefusesAnExistingFileWithEEXIST() throws {
    let dir = try makeDir()
    let url = dir.appendingPathComponent("a.wav")
    try DataFiles.write(Data("first".utf8), to: url, exclusive: true)
    #expect(throws: DataFiles.Failure.self) { try DataFiles.write(Data("second".utf8), to: url, exclusive: true) }
    do {
      try DataFiles.write(Data("second".utf8), to: url, exclusive: true)
    } catch let error as DataFiles.Failure {
      #expect(error.code == EEXIST)
    }
    #expect(try Data(contentsOf: url) == Data("first".utf8))
    #expect(try names(dir) == ["a.wav"])
  }

  @Test func replaceKeepsTheModeExplicitDespiteTheUmask() throws {
    let dir = try makeDir()
    let url = dir.appendingPathComponent("settings.json")
    let old = umask(0)
    defer { umask(old) }
    try DataFiles.replace(url, with: Data("{}".utf8))
    #expect(try mode(url) == 0o600)
  }

  @Test func createNewRefusesExistingFilesAndSymlinks() throws {
    let dir = try makeDir()
    let url = dir.appendingPathComponent("backup.json")
    try DataFiles.createNew(Data("x".utf8), at: url)
    #expect(try mode(url) == 0o600)
    #expect(throws: DataFiles.Failure.self) { try DataFiles.createNew(Data("y".utf8), at: url) }
    let link = dir.appendingPathComponent("link.json")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: dir.appendingPathComponent("target"))
    #expect(throws: DataFiles.Failure.self) { try DataFiles.createNew(Data("y".utf8), at: link) }
    #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("target").path))
    #expect(try Data(contentsOf: url) == Data("x".utf8))
  }

  @Test func failedPublishRemovesTheTempFile() throws {
    let dir = try makeDir()
    let temp = try DataFiles.writeTemp(Data("x".utf8), in: dir, prefix: ".t.", suffix: ".tmp")
    #expect(URL(fileURLWithPath: temp).lastPathComponent.hasSuffix(".tmp"))
    let missing = dir.appendingPathComponent("no-such-folder/a.json")
    #expect {
      try DataFiles.publish(temp, to: missing, exclusive: false)
    } throws: { error in
      (error as? DataFiles.Failure)?.code == ENOENT
    }
    #expect(!FileManager.default.fileExists(atPath: temp))
  }

  @Test func failedTempCreationReportsMissingDirectory() throws {
    let dir = try makeDir().appendingPathComponent("missing")
    #expect {
      _ = try DataFiles.writeTemp(Data("x".utf8), in: dir, prefix: ".test.")
    } throws: { error in
      (error as? DataFiles.Failure)?.code == ENOENT
    }
  }

  @Test func aFailedFolderSyncIsReportedAfterTheRename() throws {
    let dir = try makeDir()
    let url = dir.appendingPathComponent("a.json")
    struct SyncFailed: Error {}
    #expect(throws: SyncFailed.self) {
      try DataFiles.write(Data("x".utf8), to: url, syncDirectory: { _ in throw SyncFailed() })
    }
    #expect(try Data(contentsOf: url) == Data("x".utf8))
  }

  @Test func moveExclusiveNeverReplaces() throws {
    let dir = try makeDir()
    let a = dir.appendingPathComponent("a"), b = dir.appendingPathComponent("b")
    try Data("a".utf8).write(to: a)
    try Data("b".utf8).write(to: b)
    do {
      try DataFiles.moveExclusive(a.path, to: b.path)
      Issue.record("moved over an existing file")
    } catch let error as DataFiles.Failure {
      #expect(error.code == EEXIST)
    }
    #expect(try Data(contentsOf: b) == Data("b".utf8))
    try DataFiles.moveExclusive(a.path, to: dir.appendingPathComponent("c").path)
    #expect(try names(dir) == ["b", "c"])
  }

  @Test func descriptorsAreCloseOnExec() throws {
    let dir = try makeDir()
    let fd = DataFiles.openRetrying(dir.appendingPathComponent("f").path, O_WRONLY | O_CREAT, 0o600)
    #expect(fd >= 0)
    defer { close(fd) }
    #expect(fcntl(fd, F_GETFD) & FD_CLOEXEC != 0)
  }
}
