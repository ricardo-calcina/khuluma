import Foundation

/// Per-phrase acoustics. The classifier never sees a transcript, so an
/// expletive by itself cannot increase the score. No raw audio is retained.
public struct DeliveryWindow: Equatable, Codable, Sendable {
  public let startMs: Int
  public let endMs: Int
  let values: [Double]

  /// During training and preview use the same pitch track, activity gate
  /// and feature order. Only the voiced frames contribute. Half-overlap
  /// avoids splitting an unusually expressive word across boundaries.
  static func measure(_ take: DeliveryCues.Take) -> [Self] {
    let width = 300
    var result = [Self]()
    var start = 0
    while start < take.frameCount {
      let end = min(start + width, take.frameCount)
      let voiced = (start..<end).filter { take.voiced[$0] }
      if voiced.count >= 18 {
        let values = [take.level, take.semitones, take.hf, take.peak].map { vector in
          Double(DeliveryCues.median(voiced.map { vector[$0] }))
        }
        if values.allSatisfy(\.isFinite) {
          result.append(Self(
            startMs: start * DeliveryCues.hopMs, endMs: end * DeliveryCues.hopMs, values: values))
        }
      }
      if end == take.frameCount { break }
      start = min(start + width / 2, take.frameCount - width)
    }
    return result
  }
}

/// A private speaker centre plus a small linear model of vocal energy.
/// This can locate a passage worth hearing back. The speaker decides
/// what it meant and whether anything about it belongs in the prompt.
public struct DeliveryProfile: Sendable {
  private struct File: Decodable, Sendable {
    let version: Int
    let takes: Int
    let centre: [Double]
    let weights: [Double]
    let intercept: Double
  }

  private let model: File
  public var takes: Int { model.takes }

  public init?(data: Data) {
    guard data.count < 4096, let file = try? JSONDecoder().decode(File.self, from: data),
          file.version == 1, file.takes >= 8, file.centre.count == 4, file.weights.count == 4,
          (file.weights + file.centre + [file.intercept]).allSatisfy({ $0.isFinite && abs($0) < 1_000 })
    else { return nil }
    model = file
  }

  public struct Highlight: Equatable, Sendable {
    public let startMs: Int
    public let endMs: Int
    public let levelChangeDb: Double
    public let pitchChangeSemitones: Double
  }

  /// A different microphone can make the entire recording louder. For
  /// longer speech also require a local change, and ignore clipped audio.
  public func highlight(_ analysis: DeliveryCues.Analysis) -> Highlight? {
    guard analysis.diagnostics.clippedSamples == 0, !analysis.windows.isEmpty else { return nil }
    let centre = model.centre
    var best: Highlight?
    var largest = log(9.0)
    let long = analysis.diagnostics.durationMs > 6_000
    for window in analysis.windows where window.values.count == 4 {
      var delta = zip(window.values, centre).map(-)
      guard delta.allSatisfy(\.isFinite) else { continue }
      if long, let level = analysis.diagnostics.speechLevelDbfs, let pitch = analysis.diagnostics.medianPitchHz,
         pitch > 0 {
        delta[0] = min(delta[0], window.values[0] - level)
        delta[1] = min(delta[1], window.values[1] - 12 * log2(pitch / 100))
      }
      // A gain change on its own, or an octave tracking error on its
      // own, is poor evidence. Require a measured rise on both axes.
      guard (delta[0] >= 4 && delta[1] >= 1) || (delta[0] >= 2 && delta[1] >= 3),
            delta[1] < 12 else { continue }
      let score = zip(model.weights, delta).reduce(model.intercept) { $0 + $1.0 * $1.1 }
      if score > largest {
        largest = score
        best = Highlight(startMs: window.startMs, endMs: window.endMs,
                         levelChangeDb: delta[0], pitchChangeSemitones: delta[1])
      }
    }
    return best
  }
}
