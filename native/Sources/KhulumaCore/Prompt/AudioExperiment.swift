import Foundation

/// No saved value or implicit default. Only an Experimental action creates one.
package enum AudioExperiment: String, CaseIterable, Sendable {
  case game = "Game mode"
  case whole = "Whole WAV"

  package func prepare(samples: [Float], marks: [Range<Int>],
                       transcribe: () -> NativeTranscriber.Pass) -> AudioAttachment {
    switch self {
    case .whole: return .whole
    case .game: return .sounds(GameSounds(pass: transcribe(), audio: samples, marks: marks))
    }
  }
}

package enum AudioAttachment: Sendable {
  case sounds(GameSounds)
  case whole

  /// nil means exactly one file with no text paste. A missing game prompt
  /// must never turn a game take into consent to share the whole recording.
  package var prompt: String? {
    switch self {
    case .sounds(let project): return project.prompt
    case .whole: return nil
    }
  }

  package func export(samples: [Float], to parent: URL) throws -> [URL] {
    switch self {
    case .sounds(let project):
      let folder = try project.export(audio: samples, to: parent, includePrompt: false)
      return project.clips.map { folder.appendingPathComponent($0.name + ".wav") }
    case .whole:
      guard !samples.isEmpty else { throw CocoaError(.fileWriteUnknown) }
      let id = UUID().uuidString
      let dir = parent.appendingPathComponent("Khuluma-" + id, isDirectory: true)
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false,
                                              attributes: [.posixPermissions: 0o700])
      let url = dir.appendingPathComponent("take-" + id.prefix(8).lowercased() + ".wav")
      do {
        // Preserve even the last fraction of a millisecond. No padding,
        // speech gates, normalization, segmentation or transcript file.
        try WAVEncoder.encode(samples: samples).write(to: url, options: .withoutOverwriting)
        return [url]
      } catch {
        try? FileManager.default.trashItem(at: dir, resultingItemURL: nil)
        throw error
      }
    }
  }
}
