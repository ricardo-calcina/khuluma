import Foundation

/// Decides whether a finished take has enough speech in it to be worth
/// transcribing, from its 16 kHz mono samples alone (energy only: no model,
/// no download). Deliberately conservative: when in doubt, keep the take.
public enum SilenceGate {
  /// What the samples looked like, for the log line and for tuning.
  public struct Metrics: Equatable, Sendable {
    /// The take's length.
    public let durationMs: Int
    /// The loudest single sample.
    public let peakDbfs: Float
    /// How much of the take was above the voiced threshold.
    public let voicedMs: Int
    /// The 10th-percentile frame level: the room, not the speaker.
    public let noiseFloorDbfs: Float

    public init(durationMs: Int, peakDbfs: Float, voicedMs: Int, noiseFloorDbfs: Float) {
      self.durationMs = durationMs
      self.peakDbfs = peakDbfs
      self.voicedMs = voicedMs
      self.noiseFloorDbfs = noiseFloorDbfs
    }
  }

  public enum Decision: Equatable, Sendable {
    case keep(Metrics)
    case discard(reason: String, Metrics)

    public var metrics: Metrics {
      switch self {
      case .keep(let metrics), .discard(_, let metrics): return metrics
      }
    }

    /// Nil when the take is kept.
    public var reason: String? {
      switch self {
      case .keep: return nil
      case .discard(let reason, _): return reason
      }
    }

    public var isKept: Bool { reason == nil }
  }

  /// Why a take was dropped (logged as-is, numbers only alongside).
  public enum Reason {
    /// No samples at all.
    public static let empty = "empty"
    /// Nothing above `digitalSilenceDbfs` anywhere: the microphone was off.
    public static let digitalSilence = "digital silence"
    /// Quiet and with too little voiced audio to be speech.
    public static let noVoicedAudio = "no voiced audio"
  }

  /// Analysis frame length.
  public static let frameMs = 30
  /// A take needs at least this much voiced audio unless it peaks loudly.
  public static let minVoicedMs = 150
  /// A frame is voiced above this level, or above the noise floor plus
  /// `voiceMarginDb`, whichever is higher.
  public static let voiceFloorDbfs: Float = -55
  public static let voiceMarginDb: Float = 6
  /// The adaptive floor never counts above this: in a take that is nearly
  /// all quiet speech the 10th percentile is the speaker, not the room.
  public static let maxAdaptiveFloorDbfs: Float = -50
  /// Below this peak the take is treated as digital silence.
  public static let digitalSilenceDbfs: Float = -70
  /// A quiet take below this peak with too little voiced audio is dropped.
  public static let quietPeakDbfs: Float = -30
  /// 0 RMS, reported as this, so no metric is ever -inf or NaN.
  public static let floorDbfs: Float = -140

  /// Keeps unless the take is digitally silent or quiet with almost no
  /// voiced audio. Empty samples are always dropped.
  public static func decide(samples: [Float], sampleRate: Int = 16000) -> Decision {
    guard !samples.isEmpty, sampleRate > 0 else {
      let empty = Metrics(durationMs: 0, peakDbfs: floorDbfs, voicedMs: 0, noiseFloorDbfs: floorDbfs)
      return .discard(reason: Reason.empty, empty)
    }

    let frameLength = max(1, sampleRate * frameMs / 1000)
    let frameCount = (samples.count + frameLength - 1) / frameLength
    var frameDbs = [Float](repeating: floorDbfs, count: frameCount)
    var peak: Float = 0
    var frame = 0
    var start = 0
    while start < samples.count {
      let end = min(start + frameLength, samples.count)
      var sum: Float = 0
      for index in start..<end {
        let sample = samples[index]
        let magnitude = abs(sample)
        if magnitude > peak { peak = magnitude }
        sum += sample * sample
      }
      frameDbs[frame] = dbfs((sum / Float(end - start)).squareRoot())
      frame += 1
      start = end
    }

    let noiseFloor = percentile(frameDbs, 0.10)
    let threshold = max(voiceFloorDbfs, min(noiseFloor, maxAdaptiveFloorDbfs) + voiceMarginDb)
    var voicedFrames = 0
    for db in frameDbs where db > threshold { voicedFrames += 1 }

    let metrics = Metrics(durationMs: samples.count * 1000 / sampleRate,
                          peakDbfs: dbfs(peak),
                          voicedMs: voicedFrames * frameMs,
                          noiseFloorDbfs: noiseFloor)

    if metrics.peakDbfs < digitalSilenceDbfs {
      return .discard(reason: Reason.digitalSilence, metrics)
    }
    if metrics.voicedMs < minVoicedMs && metrics.peakDbfs < quietPeakDbfs {
      return .discard(reason: Reason.noVoicedAudio, metrics)
    }
    return .keep(metrics)
  }

  /// RMS → dBFS, floored so silence is a number rather than -inf.
  static func dbfs(_ rms: Float) -> Float {
    20 * log10(max(rms, minRms))
  }

  /// 0 RMS, read back as `floorDbfs`.
  private static let minRms: Float = 1e-7

  /// Nearest-rank percentile of a copy, so the frame array stays untouched.
  static func percentile(_ values: [Float], _ fraction: Double) -> Float {
    guard !values.isEmpty else { return floorDbfs }
    let sorted = values.sorted()
    let rank = Int((Double(sorted.count - 1) * fraction).rounded(.down))
    return sorted[min(max(rank, 0), sorted.count - 1)]
  }
}
