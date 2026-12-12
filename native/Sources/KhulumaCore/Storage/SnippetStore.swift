import Darwin
import Foundation

public struct VoiceSnippet: Codable, Equatable, Sendable {
  public let trigger: String
  public let body: String

  public init(trigger: String, body: String) {
    self.trigger = trigger.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    self.body = body
  }
}

/// Only an entire dictation of “insert <trigger>” expands. Leave punctuation
/// inside the phrase intact so similar triggers cannot shadow each other.
public struct SnippetStore: Sendable {
  private let root: URL
  private var file: URL { root.appendingPathComponent("snippets.json") }
  private static let maximumBytes = 1_048_576

  public init(root: URL = AppRuntimePaths.support) { self.root = root }

  public func expand(_ text: String) -> String? {
    let words = text.split(whereSeparator: \.isWhitespace)
    guard words.first?.lowercased() == "insert", words.count > 1 else { return nil }
    let key = words.dropFirst().joined(separator: " ").lowercased()
    let trigger = String(key.reversed().drop(while: { ".!? ".contains($0) }).reversed())
    return try? load().first { $0.trigger.lowercased() == trigger }?.body
  }

  public static func validate(_ entries: [VoiceSnippet]) throws {
    var seen = Set<String>()
    for entry in entries {
      let trigger = entry.trigger
      guard trigger.contains(where: { $0.isLetter || $0.isNumber }),
            trigger == trigger.split(whereSeparator: \.isWhitespace).joined(separator: " "),
            !trigger.hasSuffix("."), !trigger.hasSuffix("?"), !trigger.hasSuffix("!") else {
        throw DataFiles.Failure("Enter a spoken trigger without final punctuation.")
      }
      guard seen.insert(trigger.lowercased()).inserted else {
        throw DataFiles.Failure("That trigger is already in use. Choose another phrase.")
      }
      guard !entry.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw DataFiles.Failure("Enter the text to paste.")
      }
    }
  }

  private func exists(_ url: URL, kind: mode_t) throws -> Bool {
    var info = stat()
    if lstat(url.path, &info) != 0 {
      if errno == ENOENT { return false }
      throw DataFiles.Failure("Couldn’t inspect \(url.lastPathComponent).")
    }
    guard info.st_mode & S_IFMT == kind else {
      throw DataFiles.Failure("Unexpected file type for \(url.lastPathComponent).")
    }
    return true
  }

  public func load() throws -> [VoiceSnippet] {
    guard try exists(root, kind: S_IFDIR), try exists(file, kind: S_IFREG) else { return [] }
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    let data = try handle.read(upToCount: Self.maximumBytes + 1) ?? Data()
    guard data.count <= Self.maximumBytes else { throw DataFiles.Failure("Snippets exceed 1 MB.") }
    let entries = try JSONDecoder().decode([VoiceSnippet].self, from: data)
    try Self.validate(entries)
    return entries
  }

  public func save(_ entries: [VoiceSnippet], replacing previous: [VoiceSnippet]) throws {
    try Self.validate(entries)
    let data = try JSONEncoder().encode(entries)
    guard data.count <= Self.maximumBytes else { throw DataFiles.Failure("Snippets exceed 1 MB.") }
    let lock = root.appendingPathComponent(".snippets.lock")
    _ = try exists(root, kind: S_IFDIR)
    _ = try exists(lock, kind: S_IFREG)
    try DataFiles.withLock(lock, timeout: 0) {
      guard try load() == previous else {
        throw DataFiles.Failure("Snippets changed on disk. Reload before saving.")
      }
      try DataFiles.replace(file, with: data)
    }
  }
}
