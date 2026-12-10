import Foundation

/// `khuluma cleanup-eval`: the local tagger measured over the app's own
/// history, offline. Reads history JSON records and writes one report file;
/// it never writes to the history folder or any other app data.
public struct CleanupEvalCommand {
  public var stdout: (String) -> Void
  public var stderr: (String) -> Void
  /// Where settings.json, vocabulary.json and history live.
  public var support: URL

  public init(stdout: @escaping (String) -> Void, stderr: @escaping (String) -> Void,
              support: URL = AppRuntimePaths.support) {
    self.stdout = stdout
    self.stderr = stderr
    self.support = support
  }

  public static let usage = """
    usage: khuluma cleanup-eval --history-glob '<glob>' --model-dir <dir> \
    --vocabulary <vocabulary.json> --out <file.json>

    Runs the local Smart cleanup tagger over history records, the way a take
    would (same ASR family, protected terms and 350 ms warm deadline), and
    writes one JSON report of tagged and final text plus latencies.

      --history-glob <glob>   history files to read, e.g. '~/Library/Application Support/Khuluma/history/*.json'
      --model-dir <dir>       the installed cleanup-v3 bundle
      --vocabulary <file>     vocabulary.json (default: the app's own, if present)
      --out <file.json>       where the report is written (never the history folder)

    Read-only: history and app data are never modified.

    """

  struct Options: Equatable {
    var historyGlob: String
    var modelDirectory: URL
    var vocabulary: URL?
    var out: URL
  }

  public enum UsageError: Error, Equatable, LocalizedError {
    case message(String, exitCode: Int32)

    var exitCode: Int32 {
      switch self {
      case .message(_, let code): code
      }
    }

    public var errorDescription: String? {
      switch self {
      case .message(let text, _): text
      }
    }
  }

  /// `arguments` without the program name; returns the exit code.
  public func main(_ arguments: [String]) -> Int32 {
    let options: Options
    do {
      switch try Self.parse(arguments) {
      case .help:
        stdout(Self.usage)
        return 0
      case .run(let parsed):
        options = parsed
      }
    } catch let error as UsageError {
      if error.exitCode == 2, case .message(let text, _) = error, !text.isEmpty { stderr("khuluma: \(text)\n") }
      stderr(Self.usage)
      return error.exitCode
    } catch {
      stderr("khuluma: \(error.localizedDescription)\n")
      return 2
    }
    return run(options)
  }

  func run(_ options: Options) -> Int32 {
    // The report is the one file this command writes, and never over app data.
    guard !Self.insideAppData(options.out, support: support) else {
      let error = CleanupEval.EvalError.outputInsideAppData(options.out.path, support.path)
      stderr("khuluma: \(error.localizedDescription)\n")
      return 2
    }
    let items: [CleanupEval.Item]
    do {
      items = try CleanupEval.items(historyGlob: options.historyGlob)
    } catch {
      stderr("khuluma: \(error.localizedDescription)\n")
      return 2
    }

    let settings = Self.cleanupSettings(support: support)
    let vocabulary: CompiledVocabulary
    do {
      vocabulary = try Self.vocabulary(options.vocabulary, support: support)
    } catch {
      stderr("khuluma: \(error.localizedDescription)\n")
      return 2
    }

    let errorLine = LineWriter(self.stderr)
    let tagger = CleanupV3Tagger(modelDirectory: options.modelDirectory, idleInterval: nil) { line in
      errorLine.write(line + "\n")
    }
    guard tagger.isInstalled else {
      stderr("khuluma: \(CleanupEval.EvalError.modelNotInstalled(options.modelDirectory.path).localizedDescription)\n")
      return 2
    }

    let beforeLoad = ProcessMemory.residentMB
    guard let coldLoadMs = tagger.load() else {
      stderr("khuluma: the cleanup model could not be loaded\n")
      return 2
    }
    let afterLoad = ProcessMemory.residentMB
    let report = CleanupEval.run(
      items: items,
      settings: settings,
      vocabulary: vocabulary,
      coldLoadMs: coldLoadMs,
      memory: CleanupEval.Memory(beforeLoad: beforeLoad, afterLoad: afterLoad)
    ) { request in
      tagger.tag(request)
    }
    let afterRun = ProcessMemory.residentMB
    tagger.unload()
    // Give the release a moment to show in the footprint.
    Thread.sleep(forTimeInterval: 0.2)
    let afterUnload = ProcessMemory.residentMB
    let final = CleanupEval.Report(
      rows: report.rows,
      coldLoadMs: report.coldLoadMs,
      memory: CleanupEval.Memory(beforeLoad: report.memory.beforeLoad, afterLoad: report.memory.afterLoad,
                                 afterRun: afterRun, afterUnload: afterUnload)
    )

    do {
      try Self.write(try final.json(), to: options.out)
    } catch {
      stderr("khuluma: could not write \(options.out.path): \(error.localizedDescription)\n")
      return 2
    }
    stdout("cleanup-eval: \(final.rows.count) records, \(final.changedCount) changed, "
           + "p50 \(CleanupEval.Report.rounded(final.percentile(0.5))) ms, "
           + "p95 \(CleanupEval.Report.rounded(final.percentile(0.95))) ms, "
           + "\(final.timeouts) timed out → \(options.out.path)\n")
    return 0
  }

  // MARK: Wiring

  /// The app's cleanup settings, read only: the same stages a take runs.
  static func cleanupSettings(support: URL) -> CleanupSettings {
    var store = SettingsStore(folder: support)
    store.readOnly = true
    return CleanupSettings(app: store.load().settings, configDir: support.path)
  }

  /// `--vocabulary`, else the app's own file, else the built-in defaults.
  static func vocabulary(_ file: URL?, support: URL) throws -> CompiledVocabulary {
    if let file {
      return CompiledVocabulary(sheet: try VocabularySheet.decode(Data(contentsOf: file)))
    }
    if let sheet = try? VocabularySheet.load(configDir: support.path) {
      return CompiledVocabulary(sheet: sheet)
    }
    return CompiledVocabulary(sheet: .defaults)
  }

  /// Atomic write, 0600: a report is one person's dictated text.
  static func write(_ data: Data, to url: URL) throws {
    let directory = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let temporary = directory.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
    guard FileManager.default.createFile(atPath: temporary.path, contents: data,
                                         attributes: [.posixPermissions: 0o600]) else {
      throw CocoaError(.fileWriteUnknown)
    }
    if FileManager.default.fileExists(atPath: url.path) {
      _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
    } else {
      try FileManager.default.moveItem(at: temporary, to: url)
    }
  }

  /// True when `url` sits inside the app's own folder — history, settings,
  /// vocabulary, models: the report must never land on app data. The folder is
  /// resolved through symlinks and the file name is not, so a report that does
  /// not exist yet still compares against the real folder.
  static func insideAppData(_ url: URL, support: URL) -> Bool {
    let root = support.standardizedFileURL.resolvingSymlinksInPath().path
    let folder = url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
    let path = folder.appendingPathComponent(url.lastPathComponent).path
    return path == root || path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
  }

  // MARK: Arguments

  enum Parsed {
    case help
    case run(Options)
  }

  static func parse(_ arguments: [String]) throws -> Parsed {
    var historyGlob: String?
    var modelDirectory: String?
    var vocabulary: String?
    var out: String?
    var index = 0
    func value(_ flag: String) throws -> String {
      index += 1
      guard index < arguments.count else {
        throw UsageError.message("\(flag) needs a value", exitCode: 2)
      }
      return arguments[index]
    }
    while index < arguments.count {
      let argument = arguments[index]
      switch argument {
      case "--help", "-h", "help":
        return .help
      case "--history-glob": historyGlob = try value(argument)
      case "--model-dir": modelDirectory = try value(argument)
      case "--vocabulary": vocabulary = try value(argument)
      case "--out": out = try value(argument)
      default:
        throw UsageError.message("cleanup-eval: unknown argument: \(argument)", exitCode: 2)
      }
      index += 1
    }
    guard let historyGlob, !historyGlob.isEmpty else {
      throw UsageError.message("cleanup-eval needs --history-glob", exitCode: 2)
    }
    guard let modelDirectory, !modelDirectory.isEmpty else {
      throw UsageError.message("cleanup-eval needs --model-dir", exitCode: 2)
    }
    guard let out, !out.isEmpty else {
      throw UsageError.message("cleanup-eval needs --out", exitCode: 2)
    }
    return .run(Options(
      historyGlob: historyGlob,
      modelDirectory: URL(fileURLWithPath: (modelDirectory as NSString).expandingTildeInPath, isDirectory: true),
      vocabulary: vocabulary.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) },
      out: URL(fileURLWithPath: (out as NSString).expandingTildeInPath)
    ))
  }
}

/// The command's stderr, for the tagger's `@Sendable` log closure.
private final class LineWriter: @unchecked Sendable {
  let write: (String) -> Void

  init(_ write: @escaping (String) -> Void) {
    self.write = write
  }
}
