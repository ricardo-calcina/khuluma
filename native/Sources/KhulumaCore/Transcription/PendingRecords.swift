import Darwin
import Foundation

/// A spooled take plus which destinations already have it, so a replay redoes
/// only what is missing.
public struct PendingTake: Codable, Equatable, Sendable {
  public enum Destination: String, Sendable, CaseIterable {
    case history, usage
  }

  /// Older builds also wrote a `bench` flag; it is ignored when read and
  /// dropped on the next write.
  public struct Done: Codable, Equatable, Sendable {
    public var history = false
    public var usage = false
    public init(history: Bool = false, usage: Bool = false) {
      self.history = history
      self.usage = usage
    }

    public subscript(_ destination: Destination) -> Bool {
      get {
        switch destination {
        case .history: history
        case .usage: usage
        }
      }
      set {
        switch destination {
        case .history: history = newValue
        case .usage: usage = newValue
        }
      }
    }

    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: Keys.self)
      history = try c.decodeIfPresent(Bool.self, forKey: .history) ?? false
      usage = try c.decodeIfPresent(Bool.self, forKey: .usage) ?? false
    }

    enum Keys: String, CodingKey { case history, usage }
  }

  public var record: TakeRecord
  public var done: Done

  public init(record: TakeRecord, done: Done = Done()) {
    self.record = record
    self.done = done
  }

  enum Keys: String, CodingKey { case record, done }

  /// Reads the wrapped shape, or a bare `TakeRecord` as written by build 415
  /// (nothing done).
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    if c.contains(.record) {
      record = try c.decode(TakeRecord.self, forKey: .record)
      done = try c.decodeIfPresent(Done.self, forKey: .done) ?? Done()
    } else {
      record = try TakeRecord(from: decoder)
      done = Done()
    }
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: Keys.self)
    try c.encode(record, forKey: .record)
    try c.encode(done, forKey: .done)
  }
}

/// Durable queue of takes waiting to be recorded. Each record is written
/// here before persistence runs and removed once every destination has it, so
/// a quit that cannot wait, a crash or a failing writer never loses a
/// delivered take: leftovers are replayed at the next launch. Records never
/// expire; files that cannot be read are moved to `quarantine/`, never deleted.
public struct PendingRecords: Sendable {
  public let directory: URL
  private static let writeLock = NSLock()
  /// Hidden temp files older than this are quarantined.
  public var staleTempAge: TimeInterval = 3600

  public static var standard: PendingRecords {
    PendingRecords(directory: AppRuntimePaths.support.appendingPathComponent("pending", isDirectory: true))
  }

  public init(directory: URL) {
    self.directory = directory
  }

  public var quarantineDirectory: URL {
    directory.appendingPathComponent("quarantine", isDirectory: true)
  }

  /// Writes the record (0600, fsynced, atomically) and returns its file.
  @discardableResult
  public func save(_ record: TakeRecord, at date: Date = Date()) throws -> URL {
    try ensureDirectory(directory)
    let name = String(format: "%013lld", Int64(date.timeIntervalSince1970 * 1000)) + "-\(record.takeId).json"
    let url = directory.appendingPathComponent(name)
    Self.writeLock.lock()
    defer { Self.writeLock.unlock() }
    try write(PendingTake(record: record), to: url)
    return url
  }

  /// Sets one destination's flag and rewrites the file atomically.
  public func markDone(_ url: URL, _ destination: PendingTake.Destination) throws {
    // The whole read-modify-write is serialized in this process, so two
    // flags set at once cannot overwrite each other. (One app process owns
    // the spool, so there is no cross-process lock.)
    Self.writeLock.lock()
    defer { Self.writeLock.unlock() }
    let data = try Data(contentsOf: url)
    var take = try JSONDecoder().decode(PendingTake.self, from: data)
    guard !take.done[destination] else { return }
    take.done[destination] = true
    try write(take, to: url)
  }

  public func remove(_ url: URL) {
    try? FileManager.default.removeItem(at: url)
  }

  /// Leftover records, oldest first, with their flags. Unreadable files and
  /// stale temp files are moved to `quarantine/` and their names reported.
  public func leftovers(now: Date = Date()) -> (records: [(url: URL, take: PendingTake)], quarantined: [String]) {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return ([], []) }
    var records: [(URL, PendingTake)] = []
    var quarantined: [String] = []
    for name in names.sorted() {
      let url = directory.appendingPathComponent(name)
      if name.hasPrefix(".") {
        guard name.hasSuffix(".tmp"), let modified = Self.modified(url),
              now.timeIntervalSince(modified) > staleTempAge else { continue }
        if quarantine(url) { quarantined.append(name) }
      } else if name.hasSuffix(".json") {
        if let data = FileManager.default.contents(atPath: url.path),
           let take = try? JSONDecoder().decode(PendingTake.self, from: data) {
          records.append((url, take))
        } else if quarantine(url) {
          quarantined.append(name)
        }
      }
    }
    return (records, quarantined)
  }

  // MARK: - Files

  private static func modified(_ url: URL) -> Date? {
    (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
  }

  private func ensureDirectory(_ dir: URL) throws {
    try FileManager.default.createDirectory(
      at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    // An existing directory keeps its old mode, so enforce it.
    let path = dir.path
    if chmod(path, 0o700) != 0 {
      let code = errno
      throw DataFiles.posix("cannot set the mode of", path, code)
    }
  }

  /// Renames the file into `quarantine/` without overwriting anything there;
  /// false if that failed (it is left in place, never deleted).
  private func quarantine(_ url: URL) -> Bool {
    do { try ensureDirectory(quarantineDirectory) } catch { return false }
    var target = quarantineDirectory.appendingPathComponent(url.lastPathComponent)
    for _ in 0..<8 {
      do {
        try DataFiles.moveExclusive(url.path, to: target.path)
        return true
      } catch let error as DataFiles.Failure where error.code == EEXIST {
        // Name taken: try a fresh one.
      } catch {
        return false
      }
      target = quarantineDirectory.appendingPathComponent("\(UUID().uuidString.prefix(8))-\(url.lastPathComponent)")
    }
    return false
  }

  /// Atomic, durable rewrite (DataFiles.write): succeeds only after the
  /// directory fsync.
  private func write(_ take: PendingTake, to url: URL) throws {
    try DataFiles.write(try JSONEncoder().encode(take), to: url)
  }
}
