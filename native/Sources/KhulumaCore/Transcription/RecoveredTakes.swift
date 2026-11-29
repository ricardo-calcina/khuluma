import Darwin
import Foundation

/// Audio of takes that were still recording when Khuluma quit. Written before
/// anything else happens at quit, so a dictation survives even if there's no
/// time to transcribe it; the next launch transcribes leftovers into history.
public struct RecoveredTakes: Sendable {
  public let directory: URL

  public static var standard: RecoveredTakes {
    RecoveredTakes(directory: AppRuntimePaths.support.appendingPathComponent("recovered", isDirectory: true))
  }

  public init(directory: URL) {
    self.directory = directory
  }

  /// Writes the take as a 16 kHz 16-bit WAV (0600) and returns its file.
  public func save(samples: [Float], takeId: String, at date: Date = Date()) throws -> URL {
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let name = String(format: "%013lld", Int64(date.timeIntervalSince1970 * 1000)) + "-\(takeId).wav"
    let url = directory.appendingPathComponent(name)
    guard FileManager.default.createFile(
      atPath: url.path, contents: WAVEncoder.encode(samples: samples), attributes: [.posixPermissions: 0o600]) else {
      throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
    }
    return url
  }

  /// Hands over a WAV that already exists elsewhere (a timed-out take that
  /// expired): written to a temp file in recovered/, fsynced, renamed into
  /// place and the folder fsynced, so the caller may delete its copy once
  /// this returns. Idempotent: if recovered/ already holds this take id
  /// with the same bytes (a crash after the copy, before the source was
  /// removed), that file is synced and returned instead of a second copy.
  @discardableResult
  public func adopt(wav data: Data, takeId: String, at date: Date = Date()) throws -> URL {
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    var safeId = String(takeId.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "-" })
    if safeId.isEmpty { safeId = "take" }
    // This take (or a numbered variant of its id) already here with the same
    // bytes: a repeat of an earlier handoff.
    let ids = all().map { ($0, Self.takeId(of: $0)) }
    func isVariant(_ id: String) -> Bool {
      id == safeId || (id.hasPrefix(safeId + "-") && Int(id.dropFirst(safeId.count + 1)) != nil)
    }
    for (existing, id) in ids where isVariant(id) && (try? Data(contentsOf: existing)) == data {
      try DataFiles.syncExisting(existing)
      return existing
    }
    // Different bytes under the same id are a different take: a distinct id
    // (`<id>-2`, ...), so recording one never settles the other. Published
    // with an exclusive rename, so two adoptions never overwrite each other.
    let taken = Set(ids.map(\.1))
    let stamp = String(format: "%013lld", Int64(date.timeIntervalSince1970 * 1000))
    var n = 1
    while true {
      let id = n == 1 ? safeId : "\(safeId)-\(n)"
      n += 1
      guard !taken.contains(id) else { continue }
      let url = directory.appendingPathComponent("\(stamp)-\(id).wav")
      do {
        try DataFiles.write(data, to: url, exclusive: true)
        return url
      } catch let error as DataFiles.Failure where error.code == EEXIST {
        continue
      }
    }
  }

  /// Saved takes, oldest first.
  public func all() -> [URL] {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [] }
    return names.filter { $0.hasSuffix(".wav") && !$0.hasPrefix(".") }.sorted()
      .map { directory.appendingPathComponent($0) }
  }

  /// Samples of a WAV written by `save` (44-byte header, 16-bit mono PCM).
  public static func samples(at url: URL) throws -> [Float] {
    let data = try Data(contentsOf: url)
    guard data.count >= 44 else { throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path]) }
    let usable = data.count & ~1
    let pcm = data.withUnsafeBytes { bytes in
      Array(UnsafeRawBufferPointer(rebasing: bytes[44..<usable]).bindMemory(to: Int16.self))
    }
    return pcm.map { Float($0) / 32767 }
  }

  /// The take id encoded in a saved file's name.
  public static func takeId(of url: URL) -> String {
    let stem = url.deletingPathExtension().lastPathComponent
    guard let dash = stem.firstIndex(of: "-") else { return stem }
    return String(stem[stem.index(after: dash)...])
  }

  public func remove(_ url: URL) {
    try? FileManager.default.removeItem(at: url)
  }
}
