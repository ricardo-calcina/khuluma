import Foundation

/// Timing only. Never associate a model with text, a destination or a timestamp.
public struct ModelPerformance: Sendable, Identifiable {
  public let id: String
  public let takes: Int
  public let medianRecordingMs: Double
  public let medianMs: Double
  public let p95Ms: Int?

  public struct Sample: Sendable {
    let model: String
    let recording: Int
    let delivery: Int
    let transcription: Int?

    public init?(model: String, recordingMs: Int, totalMs: Int, transcriptionMs: Int?) {
      guard let name = DictationHistory.modelDisplayName(model),
            recordingMs > 0, totalMs > recordingMs else { return nil }
      self.model = name
      recording = recordingMs
      delivery = totalMs - recordingMs
      if let ms = transcriptionMs, ms > 0, ms <= delivery {
        transcription = ms
      } else {
        transcription = nil
      }
    }
  }

  static func summarize(_ samples: [Sample], transcription: Bool) -> [Self] {
    let eligible = samples.filter { !transcription || $0.transcription != nil }
    return Dictionary(grouping: eligible, by: \.model).map { name, group in
      let times = (transcription ? group.compactMap(\.transcription) : group.map(\.delivery)).sorted()
      let recordings = group.map(\.recording).sorted()
      let n = times.count
      // Nearest rank. Below 20 observations P95 would simply be the maximum.
      return Self(id: name, takes: n, medianRecordingMs: median(recordings), medianMs: median(times),
                  p95Ms: n >= 20 ? times[n - n / 20 - 1] : nil)
    }.sorted { $0.id < $1.id }
  }

  private static func median(_ sorted: [Int]) -> Double {
    (Double(sorted[(sorted.count - 1) / 2]) + Double(sorted[sorted.count / 2])) / 2
  }
}
