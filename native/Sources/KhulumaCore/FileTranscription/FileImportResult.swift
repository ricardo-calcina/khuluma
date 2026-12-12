import Foundation
import UniformTypeIdentifiers

/// History keeps the output locations and errors, never the transcript text.
public struct FileImportResult: Sendable {
  public let files: [URL]
  public let failures: [String]

  public static let mediaTypes: [UTType] = [.audio, .movie, .video]

  /// Validate Finder drops on the worker queue. Never turn a remote URL into
  /// a local path or send a directory or special file to the decoder.
  public static func run(_ urls: [URL], transcribe: ([String]) -> QuickActionRun.Outcome) -> Self {
    var paths: [String] = []
    var failures: [String] = []
    for url in urls {
      guard url.isFileURL, (url.host ?? "").isEmpty || url.host == "localhost" else {
        failures.append("Choose audio or video files on this Mac.")
        continue
      }
      let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentTypeKey])
      guard values?.isRegularFile == true, let type = values?.contentType,
            mediaTypes.contains(where: { type.conforms(to: $0) }) else {
        failures.append("Choose a readable audio or video file instead of \(url.lastPathComponent).")
        continue
      }
      paths.append(url.path)
    }
    guard !paths.isEmpty else { return Self(files: [], failures: failures) }
    // Hold the original Finder/picker URLs through the last output write.
    let outcome = withExtendedLifetime(urls) { transcribe(paths) }
    return Self(files: outcome.written.map { URL(fileURLWithPath: $0) },
                failures: failures + outcome.failures)
  }

  public var summary: String {
    let saved = files.count == 1 ? "Saved \(files[0].lastPathComponent)" : "Saved \(files.count) transcripts"
    if failures.isEmpty { return saved }
    if files.isEmpty { return failures.count == 1 ? "Transcription failed" : "\(failures.count) files failed" }
    return "\(saved) · \(failures.count) failed"
  }
}
