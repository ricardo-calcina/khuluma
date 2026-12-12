import Darwin
import Foundation

/// Snapshot commands never launch the app, prepare directories or refresh settings.
public enum AgentReadCommand {
  public static func run(_ args: [String]) throws -> String {
    let environment = ProcessInfo.processInfo.environment
    let home = FileManager.default.homeDirectoryForCurrentUser
    if let issue = AppRuntimePaths.isolationIssue(environment: environment, home: home) {
      throw DataFiles.Failure(issue)
    }
    return try run(args, support: AppRuntimePaths.support, logs: AppRuntimePaths.logs)
  }

  static func run(_ args: [String], support: URL, logs: URL) throws -> String {
    let options = try Options(args)
    let snapshot = Snapshot(support: support, logs: logs, options: options)
    switch options.command {
    case "status": return try snapshot.status()
    case "history": return try snapshot.history()
    case "stats": return try snapshot.stats()
    case "logs": return try snapshot.logTail()
    default: throw DataFiles.Failure("Expected status, history, stats or logs")
    }
  }

  private struct Options {
    let command: String
    var json = false
    var limit = 20
    var search = ""
    var app: String?
    var model: String?
    var text = false

    init(_ args: [String]) throws {
      command = args.first ?? ""
      var remaining = args.dropFirst()
      var seen = Set<String>()
      while let flag = remaining.popFirst() {
        guard seen.insert(flag).inserted else { throw DataFiles.Failure("Repeated option") }
        func value() throws -> String {
          guard let input = remaining.popFirst(), !input.hasPrefix("--"),
                !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DataFiles.Failure("Expected a value after \(flag)")
          }
          return input
        }
        switch (command, flag) {
        case (_, "--json"): json = true
        case ("history", "--text"): text = true
        case ("history", "--search"): search = try value()
        case ("history", "--app"): app = try value()
        case ("history", "--model"): model = try value()
        case ("history", "--limit"), ("logs", "--limit"):
          guard let n = Int(try value()), (1...100).contains(n) else {
            throw DataFiles.Failure("--limit must be an integer from 1 to 100")
          }
          limit = n
        default: throw DataFiles.Failure("Unexpected argument. See khuluma --help")
        }
      }
    }
  }

  private struct Snapshot {
    let support: URL
    let logs: URL
    let options: Options

    func output(_ fields: [String: Any], _ human: String) throws -> String {
      guard options.json else { return human }
      var response = fields
      response["command"] = options.command
      let data = try JSONSerialization.data(withJSONObject: response, options: [.sortedKeys, .withoutEscapingSlashes])
      return String(decoding: data, as: UTF8.self)
    }

    /// Reject redirected fixture inputs before calling the app's normal readers.
    func checked(_ url: URL, directory: Bool = false) throws -> URL {
      var info = stat()
      guard lstat(url.path, &info) == 0 else {
        if errno == ENOENT { return url }
        throw DataFiles.Failure("Cannot inspect Khuluma data")
      }
      guard info.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG) else {
        throw DataFiles.Failure("Unexpected file type in Khuluma data")
      }
      return url
    }

    var usage: URL { support.appendingPathComponent("usage.json") }
    var log: URL { logs.appendingPathComponent("app.log") }

    func settings() throws -> SettingsStore.Loaded {
      var store = SettingsStore(folder: support)
      store.readOnly = true
      _ = try checked(store.url)
      _ = try checked(store.lastGoodURL)
      return store.load()
    }

    func status() throws -> String {
      let loaded = try settings()
      let provider = loaded.settings.transcription.provider
      let settingsPresent = FileManager.default.fileExists(atPath: support.appendingPathComponent(AppSettings.fileName).path)
      let source = settingsPresent ? loaded.status.source : "defaults"
      let valid = loaded.status.error == nil
      func count(_ folder: String, suffix: String) throws -> Int {
        let url = try checked(support.appendingPathComponent(folder), directory: true)
        guard FileManager.default.fileExists(atPath: url.path) else { return 0 }
        return try FileManager.default.contentsOfDirectory(atPath: url.path)
          .filter { !$0.hasPrefix(".") && $0.hasSuffix(suffix) }.count
      }
      // PendingRecords.leftovers() can quarantine files. Only count names here.
      let pending = try count("pending", suffix: ".json")
      let recovered = try count("recovered", suffix: ".wav")
      let socket = DaemonSocketPath.resolve(support: support).path
      var info = stat()
      let available = lstat(socket, &info) == 0 && info.st_mode & S_IFMT == S_IFSOCK && info.st_uid == getuid()
      let daemon = available
        ? DaemonClient(socketPath: socket).status(timeout: 0.5) : nil
      let state = daemon == nil ? "unreachable" : (daemon?.modelLoaded == nil ? "responding" : "model_loaded")
      let hasUsage = FileManager.default.fileExists(atPath: usage.path)
      let hasLog = FileManager.default.fileExists(atPath: log.path)
      var fields: [String: Any] = [
        "provider": provider, "settings_source": source, "settings_valid": valid, "daemon": state,
        "pending": pending, "recovered": recovered, "has_usage": hasUsage, "has_log": hasLog,
      ]
      fields["active_requests"] = daemon?.activeRequests
      return try output(fields, """
        Provider: \(provider) · Settings: \(source)\(valid ? "" : " (invalid settings.json)")
        Local daemon: \(state)\(daemon?.activeRequests.map { " · Active requests: \($0)" } ?? "")
        Pending: \(pending) · Recovered: \(recovered) · Usage file: \(hasUsage) · Log file: \(hasLog)
        """)
    }

    func history() throws -> String {
      let directory = try checked(support.appendingPathComponent("history"), directory: true)
      let items = DictationHistory.load(directory: directory)
      let matches = DictationHistory.filter(items, query: options.search, model: options.model).filter { item in
        guard let app = options.app else { return true }
        return item.app.localizedCaseInsensitiveCompare(app) == .orderedSame
      }
      let format = ISO8601DateFormatter()
      var lines = [String]()
      var rows = [[String: Any]]()
      for item in matches.prefix(options.limit) {
        let date = format.string(from: item.date)
        var row: [String: Any] = ["id": item.id, "timestamp": date, "app": item.app, "delivered": item.delivered]
        row["model"] = item.model
        row["record_ms"] = item.recordMs
        if options.text { row["text"] = item.text }
        rows.append(row)
        if !options.json {
          var parts = [date, item.id, item.app, item.model ?? "", item.delivered ? "delivered" : "undelivered"]
          if options.text { parts.append(item.text) }
          lines.append(parts.map { $0.components(separatedBy: .controlCharacters).joined(separator: " ") }
            .joined(separator: "\t"))
        }
      }
      return try output(["items": rows, "matches": matches.count],
                        lines.isEmpty ? "No matching dictations." : lines.joined(separator: "\n"))
    }

    func stats() throws -> String {
      let today = CivilDate(Date())
      let report = try UsageReportBuilder.report(url: checked(usage), today: today,
                                                 typingWPM: settings().settings.history.typingWpm)
      let daily = report.daily?.status ?? "not_started"
      let day = report.daily?.days.first { $0.date == today }
      let count = day?.count ?? 0, words = day?.words ?? 0
      var lifetime: [String: Any] = ["dictations": report.dictations, "words": report.words,
                                     "recording_ms": report.recordingMs, "estimated_saved_ms": report.estimatedTimeDifferenceMs]
      lifetime["wpm"] = UsageStats.wpm(words: report.words, recordingMs: report.recordingMs, pauseMs: report.pauseMs)
      var fields: [String: Any] = ["lifetime": lifetime, "daily_status": daily, "typing_wpm": report.typingWPM]
      if daily == "active" {
        fields["today"] = ["date": today.description, "dictations": count, "words": words, "recording_ms": day?.recordingMs ?? 0]
      }
      let summary = daily == "active" ? "\(count) dictations, \(words) words" : "unavailable (\(daily))"
      return try output(fields, """
        Today (\(today)): \(summary)
        Lifetime: \(report.dictations) dictations, \(report.words) words, \(report.recordingMs) ms recorded
        Estimated time saved at \(report.typingWPM) typing WPM: \(report.estimatedTimeDifferenceMs) ms
        """)
    }

    func logTail() throws -> String {
      let url = try checked(log)
      var lines = [String]()
      if FileManager.default.fileExists(atPath: url.path) {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let end = try file.seekToEnd()
        let size = min(end, 256 * 1024)
        try file.seek(toOffset: end - size)
        let data = try file.read(upToCount: Int(size)) ?? Data()
        let tail = String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
        lines = Array(tail.dropFirst(end > size ? 1 : 0).filter { !$0.isEmpty }.suffix(options.limit).map(diagnostic))
      }
      return try output(["lines": lines], lines.isEmpty ? "No log entries." : lines.joined(separator: "\n"))
    }

    // Free-form messages may contain filenames, target apps or provider errors.
    // Only project known categories, timings and fixed values from take lines.
    func diagnostic(_ line: Substring) -> String {
      var parts = line.split(separator: " ")
      guard parts.count >= 2, parts[0].wholeMatch(of: #/\[\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{3})?Z\]/#) != nil
      else { return "[redacted]" }
      let stamp = parts.removeFirst()
      let category = parts.removeFirst()
      let categories = "audio cancel daemon deliver duck error gate hints hold hotkey launch live login model mute note paste-last paste-retry permission persist pipeline quick quit recover retry settings sound start stats status stop supervisor take toggle vocabulary"
      guard category.last == ":", categories.split(separator: " ").contains(category.dropLast()) else {
        return "\(stamp) [redacted]"
      }
      var result = "\(stamp) \(category)"
      guard category == "take:" else { return result }
      for field in parts {
        if field.wholeMatch(of: #/(record|total|queue|prep|full|tail|asr|clean|tagger_ms|deliver|chars|kept|live_segments)=[0-9]{1,12}/#) != nil
          || field.wholeMatch(of: #/outcome=(delivered|no_speech|timed_out|failed|paste_failed|no_audio)|state=(cold|warm|contended|unknown)|model=(scribe_v2|cohere-transcribe-2\.0-nano|parakeet-tdt-0\.6b-v[23])/#) != nil {
          result += " \(field)"
        }
      }
      return result
    }
  }
}
