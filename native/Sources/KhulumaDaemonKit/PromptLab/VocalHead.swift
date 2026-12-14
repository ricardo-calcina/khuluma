@preconcurrency import CoreML
import Foundation

/// A possible sound for the speaker to replay. It never supplies prompt
/// tokens or a judgement about the speaker's state of mind.
package struct VocalEvent: Equatable, Sendable {
  package enum Kind: Sendable { case laugh, sigh }
  package let kind: Kind
  package let startMs: Int
  package let endMs: Int
  package init(kind: Kind, startMs: Int, endMs: Int) {
    self.kind = kind
    self.startMs = startMs
    self.endMs = endMs
  }

  /// The half of the overlap nearer the window centre owns the event.
  /// A sound can straddle the seam with slightly different boundaries.
  static func stitch(_ fresh: [Self], into result: inout [Self], offsetMs: Int, cutMs: Int) {
    result.removeAll { ($0.startMs + $0.endMs) / 2 >= cutMs }
    for item in fresh {
      let a = item.startMs + offsetMs, b = item.endMs + offsetMs
      guard (a + b) / 2 >= cutMs else { continue }
      if let last = result.last, last.kind == item.kind, last.endMs >= a {
        result[result.count - 1] = Self(kind: item.kind, startMs: min(last.startMs, a), endMs: max(last.endMs, b))
      } else {
        result.append(Self(kind: item.kind, startMs: a, endMs: b))
      }
    }
  }
}

/// Optional eight-way acoustic classifier. Uses the already computed
/// alignment features (one row per 80 ms). Only two classes have UI.
struct VocalHead {
  private let mean, scale: [Float]
  private let lift, mix, classify: NanoLinear
  private static let size = 426_660

  static func load(in directory: URL) -> Self? {
    let url = directory.appendingPathComponent("Vocal.bin")
    guard let data = NanoWeights.file(url, size: size...size) else { return nil }
    return try? Self(data: data)
  }

  init(data: Data) throws {
    guard data.count == Self.size, data.prefix(4) == Data("KHG1".utf8) else {
      throw NanoBlockError.invalidModel
    }
    var reader = NanoWeights(data: data)
    mean = try reader.floats(768)
    scale = try reader.floats(768)
    lift = try reader.linear(768, 96)
    mix = try reader.linear(5 * 96, 64)
    classify = try reader.linear(64, 8)
    guard reader.position == data.count, scale.allSatisfy({ $0 > 0 }) else { throw NanoBlockError.invalidModel }
  }

  func events(layer: MLMultiArray, frames: Int, durationMs: Int) -> [VocalEvent] {
    guard let x = NanoWeights.input(layer, frames: frames, mean: mean, scale: scale) else { return [] }
    let lifted = lift.run(x, frames: frames)
    // Sliding five-row receptive field. The first two and last two
    // neighbours are zero regardless of padding in the encoder graph.
    var padded = [Float](repeating: 0, count: (frames + 4) * 96)
    for i in lifted.indices { padded[192 + i] = max(0, lifted[i]) }
    var context = [Float](repeating: 0, count: frames * 480)
    padded.withUnsafeBufferPointer { src in
      context.withUnsafeMutableBufferPointer { dst in
        for t in 0..<frames {
          dst.baseAddress!.advanced(by: 480 * t).update(from: src.baseAddress!.advanced(by: 96 * t), count: 480)
        }
      }
    }
    var mixed = mix.run(context, frames: frames)
    for i in mixed.indices { mixed[i] = max(0, mixed[i]) }
    let logits = classify.run(mixed, frames: frames)
    var laugh = [Float](), sigh = [Float]()
    for t in 0..<frames {
      let row = logits[(t * 8)..<(t * 8 + 8)]
      guard let peak = row.max(), peak.isFinite else { return [] }
      let sum = row.reduce(Float(0)) { $0 + expf($1 - peak) }
      guard sum.isFinite, sum > 0 else { return [] }
      laugh.append(expf(logits[8 * t + 2] - peak) / sum)
      sigh.append(expf(logits[8 * t + 3] - peak) / sum)
    }
    let events = Self.regions(laugh, kind: .laugh, durationMs: durationMs)
      + Self.regions(sigh, kind: .sigh, durationMs: durationMs)
    return events.sorted { $0.startMs < $1.startMs }
  }

  /// Require the whole interval to average 97%. Join brief gaps inside
  /// a single event, with an upper bound of three frames (240 ms).
  static func regions(_ scores: [Float], kind: VocalEvent.Kind, durationMs: Int) -> [VocalEvent] {
    let width = kind == .laugh ? 4 : 5
    guard scores.count >= width else { return [] }
    var events = [VocalEvent]()
    for i in 0...(scores.count - width) {
      guard scores[i..<(i + width)].reduce(0, +) >= 0.97 * Float(width) else { continue }
      var start = i * 80
      let end = min(durationMs, (i + width) * 80)
      guard start < end else { break }
      if let last = events.last, start - last.endMs <= 240 {
        start = last.startMs
        events.removeLast()
      }
      events.append(VocalEvent(kind: kind, startMs: start, endMs: end))
    }
    return events
  }
}
