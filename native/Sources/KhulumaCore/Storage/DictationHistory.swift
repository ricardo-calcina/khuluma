import Foundation

/// Reads the history folder: one JSON record per take, written by
/// HistoryWriter. The `inline-debug` subfolder holds audio and is never
/// read. Newest first.
public enum DictationHistory {
  public struct Item: Identifiable, Equatable, Sendable {
    /// The record's file name.
    public let id: String
    /// The record's `timestamp`; the file's modification time when it
    /// can't be parsed.
    public let date: Date
    /// The app the text went to, "" when the record doesn't say.
    public let app: String
    /// `processed` when non-blank, else `raw`.
    public let text: String
    /// False only when the record says `"delivered": false`.
    public let delivered: Bool
    public let scratchpad: Bool
    /// `metrics.record_ms`, when the record has it.
    public let recordMs: Int?
    /// The record's `raw` transcript ("" when absent).
    public let raw: String
    /// The take's kept WAV (`audio.debug_archive_prefix` + ".wav"), only
    /// while it still exists.
    public let keptWAV: URL?
    /// The record's `model` (the transcription model's bench label), when the
    /// record has one. Older records and blank values read as nil.
    public let model: String?

    /// The raw transcript differs from the text shown.
    public var rawDiffers: Bool {
      !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && raw != text
    }

    /// A readable label for `model` (`Parakeet v3`, `Cohere 2.0 Nano`, …).
    public var modelDisplayName: String? { DictationHistory.modelDisplayName(model) }

    public init(id: String, date: Date, app: String, text: String,
                delivered: Bool, recordMs: Int?, raw: String = "", keptWAV: URL? = nil,
                model: String? = nil, scratchpad: Bool = false) {
      self.id = id
      self.date = date
      self.app = app
      self.text = text
      self.delivered = delivered
      self.recordMs = recordMs
      self.raw = raw
      self.keptWAV = keptWAV
      self.model = model
      self.scratchpad = scratchpad
    }
  }

  public struct Day: Equatable, Sendable {
    public let title: String
    public var items: [Item]
  }

  /// Newest first: date desc, then file name desc (same-second records
  /// order `…_2` before `…`). Only the newest `limit` file names are
  /// parsed, so a long history stays cheap. Skips dot-files, non-regular
  /// files, unreadable or non-object JSON and blank text.
  public static func load(directory: URL, limit: Int = 500) -> [Item] {
    let names = candidateNames(directory, limit: limit)
    let fmt = ISO8601DateFormatter()
    return names.compactMap { name in
      let url = directory.appendingPathComponent(name)
      guard let item = read(url, id: name, format: fmt) else { return nil }
      return item
    }.sorted {
      $0.date == $1.date ? $0.id > $1.id : $0.date > $1.date
    }
  }

  /// The newest readable non-blank item, walking names newest-first.
  public static func latest(directory: URL) -> Item? {
    let fmt = ISO8601DateFormatter()
    for name in candidateNames(directory, limit: .max) {
      if let item = read(directory.appendingPathComponent(name), id: name, format: fmt) {
        return item
      }
    }
    return nil
  }

  /// Every whitespace-separated term must occur in the text, the app, the
  /// model or the model's display name, case- and diacritic-insensitive. A
  /// non-blank `model` keeps only that model first. A blank query keeps
  /// everything.
  public static func filter(_ items: [Item], query: String, model: String? = nil) -> [Item] {
    var candidates = items
    if let selected = model?.trimmingCharacters(in: .whitespacesAndNewlines), !selected.isEmpty {
      candidates = candidates.filter { item in
        item.modelDisplayName?.localizedCaseInsensitiveCompare(selected) == .orderedSame
          || item.model?.localizedCaseInsensitiveCompare(selected) == .orderedSame
      }
    }
    let terms = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    guard !terms.isEmpty else { return candidates }
    return candidates.filter { item in
      terms.allSatisfy { term in
        item.text.localizedStandardContains(term)
          || item.app.localizedStandardContains(term)
          || item.model?.localizedStandardContains(term) == true
          || item.modelDisplayName?.localizedStandardContains(term) == true
      }
    }
  }

  /// The models present in `items`, by display name: the known ones first in
  /// capture order, then any others alphabetically. Distinct, never blank.
  public static func availableModels(in items: [Item]) -> [String] {
    let present = Set(items.compactMap(\.modelDisplayName))
    let known = ["Parakeet Ultra", "Parakeet v3", "Parakeet v2", "Parakeet",
                 "Cohere Nano Fast", "Cohere 2.0 Nano", "Scribe v2", "Scribe"]
    let ordered = known.filter { present.contains($0) }
    let others = present.subtracting(ordered).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    return ordered + others
  }

  /// The model's readable name, nil when there is none to show.
  public static func modelDisplayName(_ model: String?) -> String? {
    guard let trimmed = model?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
    let lower = trimmed.lowercased()
    if lower.contains("cohere") { return lower.contains("nano-fast") ? "Cohere Nano Fast" : "Cohere 2.0 Nano" }
    if lower.contains("scribe") { return lower.contains("v2") ? "Scribe v2" : "Scribe" }
    if lower.contains("parakeet") {
      if lower.contains("ultra") { return "Parakeet Ultra" }
      if lower.contains("v3") { return "Parakeet v3" }
      return lower.contains("v2") ? "Parakeet v2" : "Parakeet"
    }
    return trimmed
  }

  /// Consecutive same-day runs, newest first: "Today", "Yesterday", else
  /// a short weekday+day ("Mon 9 Nov"). Order is preserved.
  public static func days(_ items: [Item], now: Date, calendar: Calendar,
                          locale: Locale) -> [Day] {
    let fmt = DateFormatter()
    fmt.locale = locale
    fmt.calendar = calendar
    fmt.dateFormat = "EEE d MMM"
    var days: [Day] = []
    for item in items {
      let title: String
      if calendar.isDate(item.date, inSameDayAs: now) {
        title = "Today"
      } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
                calendar.isDate(item.date, inSameDayAs: yesterday) {
        title = "Yesterday"
      } else {
        title = fmt.string(from: item.date)
      }
      if days.last?.title == title {
        days[days.count - 1].items.append(item)
      } else {
        days.append(Day(title: title, items: [item]))
      }
    }
    return days
  }

  /// Regular, non-hidden files, newest names first, top `limit` only.
  private static func candidateNames(_ directory: URL, limit: Int) -> [String] {
    let urls = (try? FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: [.isRegularFileKey])) ?? []
    return urls.filter {
      !$0.lastPathComponent.hasPrefix(".")
        && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }.map(\.lastPathComponent).sorted(by: >).prefix(limit).map { $0 }
  }

  private static func read(_ url: URL, id: String, format fmt: ISO8601DateFormatter) -> Item? {
    guard let data = try? Data(contentsOf: url),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return nil }
    let processed = (object["processed"] as? String) ?? ""
    let raw = (object["raw"] as? String) ?? ""
    let text = processed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? raw : processed
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    var date = (object["timestamp"] as? String).flatMap { fmt.date(from: $0) }
    if date == nil {
      date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }
    guard let date else { return nil }
    let delivered = (object["delivered"] as? Bool) ?? true
    let metrics = object["metrics"] as? [String: Any]
    let trimmedModel = (object["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let model = trimmedModel?.isEmpty == false ? trimmedModel : nil
    let wav = ((object["audio"] as? [String: Any])?["debug_archive_prefix"] as? String)
      .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0 + ".wav") }
      .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    return Item(id: id, date: date, app: object["app"] as? String ?? "",
                text: text, delivered: delivered,
                recordMs: metrics?["record_ms"] as? Int, raw: raw, keptWAV: wav,
                model: model, scratchpad: object["scratchpad"] as? Bool == true)
  }
}
