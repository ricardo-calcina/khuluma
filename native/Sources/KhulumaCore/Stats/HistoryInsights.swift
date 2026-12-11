import Foundation

/// A bounded, in-memory view of History, independent of the lifetime ledger.
public struct HistoryInsights: Sendable {
  public static let fileLimit = 500

  public struct Destination: Sendable, Identifiable {
    public let name: String?
    public let count: Int
    public var id: String? { name }
  }

  public let hours: [Int]
  public let apps: [Destination]
  public let first: Date?
  public let last: Date?
  public var count: Int { hours.reduce(0, +) }

  public init(entries: [(date: Date, app: String?)], includeApps: Bool, calendar: Calendar = .current) {
    var hours = Array(repeating: 0, count: 24)
    var counts: [String?: Int] = [:]
    for entry in entries {
      hours[calendar.component(.hour, from: entry.date)] += 1
      if includeApps {
        let name = entry.app?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        counts[name.isEmpty || name == "current" || name == "-" ? nil : name, default: 0] += 1
      }
    }
    self.hours = hours
    apps = counts.map { Destination(name: $0.key, count: $0.value) }.sorted {
      if $0.count != $1.count { return $0.count > $1.count }
      return ($0.name ?? "") < ($1.name ?? "")
    }
    first = entries.map(\.date).min()
    last = entries.map(\.date).max()
  }

  /// Decode only the fields this view needs. Like DictationHistory, an
  /// absent delivered flag is normal. Do not guess the hour from a file's
  /// modification time when the timestamp is missing.
  private struct Metadata: Decodable {
    static let includeApps = CodingUserInfoKey(rawValue: "includeApps")!
    enum Keys: CodingKey { case timestamp, delivered, app, raw, processed }
    let timestamp: String?
    let app: String?

    init(from decoder: Decoder) throws {
      let values = try decoder.container(keyedBy: Keys.self)
      guard values.contains(.raw) || values.contains(.processed),
            try values.decodeIfPresent(Bool.self, forKey: .delivered) != false else {
        timestamp = nil
        app = nil
        return
      }
      timestamp = try values.decode(String.self, forKey: .timestamp)
      if decoder.userInfo[Self.includeApps] as? Bool == true {
        app = try? values.decode(String.self, forKey: .app)
      } else {
        app = nil
      }
    }
  }

  /// Called on a background queue. Skip unreadable records without losing
  /// the rest, and never descend into the audio archive or follow links.
  public static func load(directory: URL, includeApps: Bool, calendar: Calendar = .current) throws -> Self {
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
    let files: [URL]
    do {
      files = try FileManager.default.contentsOfDirectory(at: directory,
        includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
    } catch CocoaError.fileReadNoSuchFile {
      return Self(entries: [], includeApps: includeApps)
    }
    let candidates = files.filter { url in
      guard url.pathExtension == "json", let attrs = try? url.resourceValues(forKeys: keys) else { return false }
      return attrs.isRegularFile == true && attrs.isSymbolicLink == false
    }.sorted { $0.lastPathComponent > $1.lastPathComponent }.prefix(fileLimit)
    let decoder = JSONDecoder()
    decoder.userInfo[Metadata.includeApps] = includeApps
    let formatter = ISO8601DateFormatter()
    var entries: [(Date, String?)] = []
    for url in candidates {
      try Task.checkCancellation()
      guard let data = try? Data(contentsOf: url),
            let item = try? decoder.decode(Metadata.self, from: data),
            let timestamp = item.timestamp, let date = formatter.date(from: timestamp) else { continue }
      entries.append((date, item.app))
    }
    return Self(entries: entries, includeApps: includeApps, calendar: calendar)
  }
}
