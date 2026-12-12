import Darwin
import FluidAudio
import Foundation
import KhulumaCore
import KhulumaDaemonKit

// What every `khuluma transcribe`-style executable shares: the app's model
// and settings (read-only), the in-process engine, and the process plumbing
// (isolation, signals, the work folder's cleanup, a quiet stderr). The
// shipping helper is khuluma-cli; khuluma-live-sim is a dev-only experiment.

/// The work folder, for the interrupt handler.
final class Cleanup: @unchecked Sendable {
  static let shared = Cleanup()
  private let lock = NSLock()
  private var directory: URL?
  func set(_ url: URL) { lock.withLock { directory = url } }
  func run() {
    PendingOutputs.shared.removeAll()
    if let directory = lock.withLock({ directory }) { try? FileManager.default.removeItem(at: directory) }
  }
}

/// Blocks on the in-process engine (this is a command-line tool).
final class ResultBox<T>: @unchecked Sendable { var result: Result<T, Error>? }

public enum FileCommandRunner {
  /// Runs `body` to completion on a detached task and returns its result.
  public static func runBlocking<T: Sendable>(_ body: @escaping @Sendable () async throws -> T) throws -> T {
    let box = ResultBox<T>()
    let done = DispatchSemaphore(value: 0)
    Task.detached {
      do { box.result = .success(try await body()) } catch { box.result = .failure(error) }
      done.signal()
    }
    done.wait()
    return try box.result!.get()
  }

  /// The model loaded in this process.
  public static func inProcessEngine(
    path: String, version: String, language: String? = nil
  ) -> FileTranscriber.Engine {
    let engine = ASREngine()
    let modelURL = URL(fileURLWithPath: path, isDirectory: true)
    return FileTranscriber.Engine(
      name: DaemonInfo.engineName(forModelVersion: version),
      model: DaemonInfo.modelName(forModelVersion: version, path: path)
    ) { wav, _, _ in
      try runBlocking {
        try await engine.transcribe(
          audioURL: wav, modelURL: modelURL, modelVersion: version, language: language).text
      }
    }
  }

  /// FluidAudio's shared cache folder for a model version (Parakeet's, or
  /// Cohere's `q8/`), or an isolated run's own folder.
  public static func defaultModelPath(version: String) -> String {
    let environment = ProcessInfo.processInfo.environment
    let home = FileManager.default.homeDirectoryForCurrentUser
    guard version == DaemonInfo.cohereModelVersion else {
      return AppRuntimePaths.defaultModelDirectory(
        environment: environment, home: home,
        sharedCache: AsrModels.defaultCacheDirectory(for: version == "v2" ? .v2 : .v3)).path
    }
    // Cohere's cache is two folders deep, so the isolated folder keeps both.
    return AppRuntimePaths.defaultModelDirectory(
      environment: environment, home: home,
      sharedCache: MLModelConfigurationUtils.defaultModelsDirectory(for: .cohereTranscribe2NanoCoreml),
      cacheRoot: MLModelConfigurationUtils.defaultModelsDirectory()).path
  }

  /// The app's settings and the model they resolve to, read-only (the
  /// helper never writes settings: no last-good refresh).
  public static func resolveModel() throws -> (settings: AppSettings, model: (path: String, version: String)) {
    let support = AppRuntimePaths.support
    var environment = SettingsEnvironment.current(appFolder: support)
    // The same default model folders as the app: FluidAudio's shared caches,
    // or private ones in isolated runs.
    environment.defaultModelPath = defaultModelPath(version: "v3")
    environment.defaultCohereModelPath = defaultModelPath(version: DaemonInfo.cohereModelVersion)
    environment.modelAvailable = { ModelBundleCheck.isComplete($0, required: requiredFiles($1)) }
    var store = SettingsStore(folder: support)
    store.readOnly = true
    let settings = store.load().settings
    guard let model = settings.resolvedModel(in: environment) else {
      throw FileTranscribeOptions.UsageError(FileEngineChoice.noModelMessage)
    }
    return (settings, model)
  }

  static func requiredFiles(_ version: String) -> Set<String> {
    guard version != DaemonInfo.cohereModelVersion else {
      return ModelNames.CohereTranscribe.requiredModels
    }
    return (version == "v2" ? ModelNames.ASR.requiredModels : ModelNames.ASR.requiredModelsV3(precision: .int8))
      .union([ModelNames.ASR.vocabularyFile])
  }

  /// Contents/Helpers/khuluma → Contents/Info.plist; "dev" outside the app.
  static func appVersion() -> String {
    let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let plist = executable.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
    if let info = NSDictionary(contentsOf: plist), let version = info["CFBundleShortVersionString"] as? String {
      return version
    }
    return "dev"
  }

  /// Runs the file-transcription command on this process's arguments and
  /// exits. `stderrLine` sees each line for the user and writes it with the
  /// given writer (the default writes it as is); `configure` adjusts the
  /// command before it runs.
  public static func run(makeEngine: @escaping () throws -> FileTranscriber.Engine,
                         stderrLine: @escaping (String, (String) -> Void) -> Void = { line, write in write(line) },
                         configure: (inout FileTranscribeCommand) -> Void = { _ in }) -> Never {
    var signalSources: [DispatchSourceSignal] = []
    for number in [SIGINT, SIGTERM, SIGHUP] {
      signal(number, SIG_IGN)
      let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
      source.setEventHandler {
        Cleanup.shared.run()
        exit(130)
      }
      source.resume()
      signalSources.append(source)
    }

    // FluidAudio writes its own log lines to stderr; only ours reach the user
    // (and -q silences those too).
    let userError = FileHandle(fileDescriptor: dup(STDERR_FILENO), closeOnDealloc: false)
    let devNull = open("/dev/null", O_WRONLY)
    if devNull >= 0 { dup2(devNull, STDERR_FILENO); close(devNull) }

    // The app's isolation rules, before any settings or socket is touched: a
    // partial or unsafe override is refused instead of mixing in daily state.
    do {
      // Agent commands validate isolation themselves and can inspect a missing store
      // without creating a directory or touching last-good settings.
      if !FileTranscribeCommand.agentCommands.contains(CommandLine.arguments.dropFirst().first ?? "") {
        try AppRuntimePaths.prepareIsolation()
      }
    } catch {
      userError.write(Data("khuluma: \(error.localizedDescription)\n".utf8))
      exit(2)
    }

    let write: (String) -> Void = { userError.write(Data($0.utf8)) }
    var command = FileTranscribeCommand(
      stdout: { FileHandle.standardOutput.write(Data($0.utf8)) },
      stderr: { line in stderrLine(line, write) },
      version: appVersion(),
      makeEngine: makeEngine,
      makeWorkDirectory: {
        let url = try FileTranscribeCommand.privateWorkDirectory()
        Cleanup.shared.set(url)
        return url
      })
    configure(&command)
    let status = command.main(Array(CommandLine.arguments.dropFirst()))
    withExtendedLifetime(signalSources) {}
    exit(status)
  }
}
