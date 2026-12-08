import FluidAudio
import Foundation
import KhulumaCore
import KhulumaProtocol

/// FluidAudio's own answers about our speech models: where its shared cache
/// keeps each one, which files a load-ready copy has, and the download. Two
/// local models are known: Parakeet (v2/v3) and Cohere Transcribe 2.0 Nano
/// (`cohere-2-nano`, FluidAudio's `q8/` export).
enum SpeechModel {
  /// Cohere Transcribe 2.0 Nano's FluidAudio repo (its `q8/` folder).
  static let cohereRepo: Repo = .cohereTranscribe2NanoCoreml

  /// FluidAudio's shared cache folder for a version, or in isolated runs a
  /// private one (`AppRuntimePaths.defaultModelDirectory`, shared with the
  /// `khuluma` helper).
  static func defaultPath(version: String) -> String {
    let environment = ProcessInfo.processInfo.environment
    let home = FileManager.default.homeDirectoryForCurrentUser
    guard version == DaemonInfo.cohereModelVersion else {
      return AppRuntimePaths.defaultModelDirectory(
        environment: environment, home: home,
        sharedCache: AsrModels.defaultCacheDirectory(for: version == "v2" ? .v2 : .v3)).path
    }
    // Cohere's cache is two folders deep (`<models>/cohere-transcribe-2.0-nano/q8`),
    // so the isolated folder keeps both under its own models root.
    return AppRuntimePaths.defaultModelDirectory(
      environment: environment, home: home,
      sharedCache: MLModelConfigurationUtils.defaultModelsDirectory(for: cohereRepo),
      cacheRoot: MLModelConfigurationUtils.defaultModelsDirectory()).path
  }

  /// One download at a time across processes, beside the model folder (so
  /// an isolated run locks its own folder, never the shared cache).
  static func downloadLockPath(version: String) -> String {
    (defaultPath(version: version) as NSString).deletingLastPathComponent + "/.khuluma-download.lock"
  }

  static func requiredFiles(version: String) -> Set<String> {
    guard version != DaemonInfo.cohereModelVersion else {
      return ModelNames.CohereTranscribe.requiredModels
    }
    let v2 = version == "v2"
    return (v2 ? ModelNames.ASR.requiredModels : ModelNames.ASR.requiredModelsV3(precision: .int8))
      .union([ModelNames.ASR.vocabularyFile])
  }

  static func isComplete(_ path: String, version: String) -> Bool {
    ModelBundleCheck.isComplete(path, required: requiredFiles(version: version))
  }

  /// The default Parakeet cache only ever holds the downloaded v3.
  static func isCompleteV3(_ path: String) -> Bool { isComplete(path, version: "v3") }

  /// Into the version's default folder, from this process. Only a folder that
  /// exists and fails `ModelBundleCheck` (an interrupted download) is replaced
  /// (`force` deletes it first): FluidAudio's own check would otherwise take
  /// its bare folders for a finished model. A complete bundle is never
  /// forced, nor one modified in the last 15 minutes (`ModelRepair`).
  static func download(version: String,
                       progress: @escaping @Sendable (Double) -> Void,
                       done: @escaping @Sendable (Result<String, Error>) -> Void) {
    let target = URL(fileURLWithPath: defaultPath(version: version), isDirectory: true)
    let repair = FileManager.default.fileExists(atPath: target.path) && !isComplete(target.path, version: version)
    // Never delete a folder that changed in the last 15 minutes: another
    // app may be downloading into the shared cache. The provisioner retries.
    // Known, accepted race: we can't coordinate with other apps' downloads
    // (the lock is Khuluma's only), so one that pauses for over 15 minutes
    // and then resumes could still lose its folder. The window is the
    // mitigation.
    if repair, ModelRepair.isBusy(target.path) {
      done(.failure(ModelRepair.Busy()))
      return
    }
    Task.detached(priority: .utility) {
      do {
        let url = try await downloadModel(version: version, to: target, force: repair) { fraction in
          progress(fraction)
        }
        done(.success(url.path))
      } catch {
        done(.failure(error))
      }
    }
  }

  private static func downloadModel(
    version: String, to target: URL, force: Bool,
    progress: @escaping @Sendable (Double) -> Void
  ) async throws -> URL {
    guard version == DaemonInfo.cohereModelVersion else {
      return try await AsrModels.download(
        to: target, force: force, version: version == "v2" ? .v2 : .v3
      ) { update in
        progress(update.fractionCompleted)
      }
    }
    // FluidAudio downloads a repo below its models root, keeping the repo
    // folder (`cohere-transcribe-2.0-nano`) and the precision folder (`q8`)
    // it names, so the root is as many components above `target`.
    let depth = max(1, cohereRepo.folderName.split(separator: "/").count)
    let root = (0..<depth).reduce(target) { url, _ in url.deletingLastPathComponent() }
    if force { try? FileManager.default.removeItem(at: target) }
    try await ModelHub.download(cohereRepo, to: root) { update in
      // ModelHub counts the download as half of its 0…1 progress and reserves
      // the other half for a Core ML compile phase this API never runs, so
      // the reported fraction would stop at 50%. Scale it back to 0…1.
      progress(min(1, update.fractionCompleted * 2))
    }
    return target
  }

  /// The provisioner's world for one model version.
  static func environment(version: String) -> ModelProvisioner.Environment {
    ModelProvisioner.Environment(
      isComplete: { path in isComplete(path, version: version) },
      lockDownload: { FileLock.tryLock(downloadLockPath(version: version)) },
      download: { progress, done in download(version: version, progress: progress, done: done) },
      schedule: { delay, work in DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: work) })
  }
}
