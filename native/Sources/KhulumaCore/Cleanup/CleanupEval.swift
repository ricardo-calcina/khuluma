import Darwin
import Foundation

/// Offline evaluation of the local Smart cleanup tagger over the app's own
/// history: read history JSON records, run every record's `raw` through the
/// same tagger and the same pipeline tail a take uses, and write one JSON
/// report. Strictly read-only: nothing here writes to the history folder or any
/// other app data.
public enum CleanupEval {
  /// One history record, as `HistoryWriter` wrote it.
  public struct Item: Equatable, Sendable {
    public let takeId: String
    public let timestamp: String?
    /// The recognizer's label at the time (`parakeet-tdt-0.6b-v3`, `scribe_v2`).
    public let model: String?
    /// What was transcribed, before cleanup: the tagger's input.
    public let raw: String
    /// What was delivered at the time, cleanup and formatting included.
    public let processed: String

    public init(takeId: String, timestamp: String?, model: String?, raw: String, processed: String) {
      self.takeId = takeId
      self.timestamp = timestamp
      self.model = model
      self.raw = raw
      self.processed = processed
    }
  }

  /// One record's result.
  public struct Row: Equatable, Sendable {
    public let takeId: String
    public let timestamp: String?
    public let model: String?
    public let asr: CleanupTaggerASR
    public let raw: String
    public let processedAtTheTime: String
    /// The tagger's own output, or "" when it did not run.
    public let tagged: String
    /// After vocabulary, British spelling, spoken breaks and spoken times.
    public let final: String
    /// The delivered text at the time differs from `final`.
    public let changed: Bool
    public let latencyMs: Double
    public let outcome: CleanupTaggerOutcome
  }

  /// Resident memory (phys footprint) at each stage, in MB.
  public struct Memory: Equatable, Sendable {
    public var beforeLoad: Double
    public var afterLoad: Double
    public var afterRun: Double
    public var afterUnload: Double

    public init(beforeLoad: Double = 0, afterLoad: Double = 0, afterRun: Double = 0, afterUnload: Double = 0) {
      self.beforeLoad = beforeLoad
      self.afterLoad = afterLoad
      self.afterRun = afterRun
      self.afterUnload = afterUnload
    }
  }

  public struct Report: Equatable, Sendable {
    public let rows: [Row]
    public let coldLoadMs: Double
    public let memory: Memory

    public init(rows: [Row], coldLoadMs: Double = 0, memory: Memory = Memory()) {
      self.rows = rows
      self.coldLoadMs = coldLoadMs
      self.memory = memory
    }

    public var changedCount: Int { rows.filter(\.changed).count }
    public var timeouts: Int { rows.filter { $0.outcome == .timeout }.count }
    public var latencies: [Double] { rows.map(\.latencyMs).sorted() }

    public func percentile(_ fraction: Double) -> Double {
      let values = latencies
      guard !values.isEmpty else { return 0 }
      let index = min(values.count - 1, max(0, Int((fraction * Double(values.count)).rounded(.up)) - 1))
      return values[index]
    }

    /// The report as one JSON document (`{items: [...], summary: {...}}`).
    public func json() throws -> Data {
      var items: [[String: Any]] = []
      for row in rows {
        items.append([
          "take_id": row.takeId,
          "timestamp": row.timestamp ?? NSNull(),
          "model": row.model ?? NSNull(),
          "asr": row.asr.rawValue,
          "raw": row.raw,
          "processed_at_the_time": row.processedAtTheTime,
          "tagged": row.tagged,
          "final": row.final,
          "changed": row.changed,
          "latency_ms": Self.rounded(row.latencyMs),
          "outcome": row.outcome.rawValue,
        ])
      }
      let summary: [String: Any] = [
        "count": rows.count,
        "changed_count": changedCount,
        "cold_load_ms": Self.rounded(coldLoadMs),
        "latency_ms": [
          "p50": Self.rounded(percentile(0.5)),
          "p95": Self.rounded(percentile(0.95)),
          "max": Self.rounded(latencies.last ?? 0),
        ],
        "timeouts": timeouts,
        "outcomes": Dictionary(grouping: rows, by: \.outcome.rawValue).mapValues(\.count),
        "peak_rss_mb": [
          "before_load": Self.rounded(memory.beforeLoad),
          "after_load": Self.rounded(memory.afterLoad),
          "after_run": Self.rounded(memory.afterRun),
        ],
        "rss_after_unload_mb": Self.rounded(memory.afterUnload),
      ]
      let document: [String: Any] = ["items": items, "summary": summary]
      return try JSONSerialization.data(
        withJSONObject: document, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    /// Two decimal places, which is all a report needs.
    static func rounded(_ value: Double) -> Double {
      (value * 100).rounded() / 100
    }
  }

  // MARK: History

  /// The history records a shell-style glob names (`~` expands), oldest first.
  /// A file is a record when it parses and holds a `raw` string.
  public static func items(
    historyGlob: String,
    home: String = NSHomeDirectory(),
    read: (URL) throws -> Data = { try Data(contentsOf: $0) }
  ) throws -> [Item] {
    let paths = matchingPaths(historyGlob, home: home)
    guard !paths.isEmpty else { throw EvalError.noMatches(historyGlob) }
    var items: [Item] = []
    for path in paths {
      let url = URL(fileURLWithPath: path)
      guard let data = try? read(url),
            let item = item(from: data) else { continue }
      items.append(item)
    }
    guard !items.isEmpty else { throw EvalError.noRecords(historyGlob) }
    return items.sorted {
      ($0.timestamp ?? "", $0.takeId) < ($1.timestamp ?? "", $1.takeId)
    }
  }

  public static func item(from data: Data) -> Item? {
    guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let raw = object["raw"] as? String else { return nil }
    return Item(
      takeId: object["take_id"] as? String ?? "",
      timestamp: object["timestamp"] as? String,
      model: object["model"] as? String,
      raw: raw,
      processed: object["processed"] as? String ?? ""
    )
  }

  /// `glob(3)` with `~` expanded: `*` and `?` per path component, as a shell.
  static func matchingPaths(_ pattern: String, home: String) -> [String] {
    var expanded = pattern
    if expanded == "~" || expanded.hasPrefix("~/") {
      expanded = home + expanded.dropFirst()
    }
    var matches = glob_t()
    defer { globfree(&matches) }
    guard glob(expanded, 0, nil, &matches) == 0, let paths = matches.gl_pathv else { return [] }
    return (0..<matches.gl_pathc).compactMap { index in
      paths[index].map { String(cString: $0) }
    }
  }

  // MARK: Running

  /// Runs every record through the tagger and the pipeline tail. `run` is the
  /// real engine in the command (or a fake in tests); it is called once per
  /// record unless the first pass leaves nothing to clean.
  public static func run(
    items: [Item],
    settings: CleanupSettings,
    vocabulary: CompiledVocabulary,
    coldLoadMs: Double = 0,
    memory: Memory = Memory(),
    run: @escaping @Sendable (CleanupTaggerRequest) -> CleanupTaggerReply
  ) -> Report {
    var settings = settings
    // The evaluation is about the tagger: run it whatever settings.json says.
    settings.smartCleanup = "1"
    var rows: [Row] = []
    rows.reserveCapacity(items.count)
    for item in items {
      let asr = CleanupTaggerASR(modelLabel: item.model)
      let recorder = ReplyRecorder()
      let step = CleanupTaggerStep(asr: asr) { request in
        let reply = run(request)
        recorder.record(reply)
        return reply
      }
      let pipeline = TextPipeline(settings: settings, tagger: step)
      let tagged = pipeline.processTagging(firstPass: item.raw, vocabulary: vocabulary)
      let final: String
      switch tagged.formatted(settings) {
      case .noSpeech: final = ""
      case .text(_, let text): final = text
      }
      let reply = recorder.reply
      rows.append(Row(
        takeId: item.takeId,
        timestamp: item.timestamp,
        model: item.model,
        asr: asr,
        raw: item.raw,
        processedAtTheTime: item.processed,
        tagged: reply?.outcome == .ok ? (reply?.text ?? "") : "",
        final: final,
        changed: final != item.processed,
        latencyMs: reply?.latencyMs ?? 0,
        outcome: reply?.outcome ?? (tagged.tagger.outcome == .off ? .off : .unavailable)
      ))
    }
    return Report(rows: rows, coldLoadMs: coldLoadMs, memory: memory)
  }

  public enum EvalError: Error, Equatable, LocalizedError {
    case noMatches(String)
    case noRecords(String)
    case modelNotInstalled(String)
    /// `--out` points into the app's own folder: the report would land on app
    /// data (history, settings, vocabulary or models).
    case outputInsideAppData(String, String)

    public var errorDescription: String? {
      switch self {
      case .noMatches(let pattern): "no files match \(pattern)"
      case .noRecords(let pattern): "no history records in \(pattern)"
      case .modelNotInstalled(let directory): "the cleanup model is not installed in \(directory)"
      case .outputInsideAppData(let path, let support):
        "refusing to write \(path): it is inside the app's own folder (\(support)); pick a path elsewhere"
      }
    }
  }

  /// One record's tagger reply, written by the step and read after the
  /// pipeline returns (the pipeline is synchronous and single-threaded here).
  private final class ReplyRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: CleanupTaggerReply?

    func record(_ reply: CleanupTaggerReply) {
      lock.withLock { stored = reply }
    }

    var reply: CleanupTaggerReply? {
      lock.withLock { stored }
    }
  }
}

/// This process's resident memory (phys footprint), in MB, for the report's
/// before/after snapshots.
public enum ProcessMemory {
  public static var residentMB: Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
      pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    guard result == KERN_SUCCESS else { return 0 }
    return Double(info.phys_footprint) / 1_048_576
  }
}
