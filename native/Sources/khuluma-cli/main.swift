import Foundation
import KhulumaCLIKit
import KhulumaCore

// `khuluma`, bundled as Khuluma.app/Contents/Helpers/khuluma: file
// transcription without the CLI. Uses the app's daemon on the app's socket
// when it holds the model, else loads the model in this process. Never the
// CLI's daemon, socket or command.

func makeEngine() throws -> FileTranscriber.Engine {
  let (settings, model) = try FileCommandRunner.resolveModel()
  let socket = DaemonSocketPath.prepared(support: AppRuntimePaths.support)
  let status = socket.issue == nil ? DaemonClient(socketPath: socket.resolved.path).status(timeout: 1) : nil
  let local = FileCommandRunner.inProcessEngine(
    path: model.path, version: model.version, language: settings.transcription.language)
  switch FileEngineChoice.choose(model: model, daemon: status) {
  case .noModel: throw FileTranscribeOptions.UsageError(FileEngineChoice.noModelMessage)
  case .inProcess: return local
  case .daemon:
    let daemon = FileTranscriber.Engine.daemon(
      socketPath: socket.resolved.path, modelPath: model.path, modelVersion: model.version,
      language: settings.transcription.language)
    // The app quit meanwhile: nothing was sent, so load the model here.
    return FileTranscriber.Engine(name: daemon.name, model: daemon.model, chunksLongFiles: true) { wav, flow, timeout in
      do {
        return try daemon.transcribe(wav, flow, timeout)
      } catch DaemonClient.ClientError.unreachable {
        return try local.transcribe(wav, flow, timeout)
      }
    }
  }
}

FileCommandRunner.run(makeEngine: makeEngine)
