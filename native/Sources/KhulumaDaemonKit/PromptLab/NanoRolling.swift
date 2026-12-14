import FluidAudio
import Foundation

/// A full 35-second window is immutable once recorded. A partial window
/// is only a suggestion for the next pass over the same starting position.
struct NanoRolling {
  struct Mark: Equatable, Sendable {
    let text: String
    let startMs: Int
    let endMs: Int
    var reviewMargin: Float? = nil
  }

  struct Window: Sendable {
    var tokens: [Int]
    var marks: [Mark] = []
    var events: [VocalEvent] = []
    var calls: Int = 0
  }

  struct Reading {
    let tokens: [Int]
    let marks: [Mark]
    let events: [VocalEvent]
    let hits: Int
    let misses: Int
    let calls: Int
  }

  private let width: Int
  private let hop: Int
  // Give the speaker a first reading promptly, then spend fewer
  // passes revisiting partial audio. The last short pass finishes just
  // before 17.92 s so a 50 ms capture tick can still use the small model.
  private static let checkpoints = [4_500, 11_000, 17_750, 23_500, 29_250].map { $0 * 16 }
  private let previews: [Int]
  private let minGap: Int
  private var seen = [Float]()
  private var stable = Window(tokens: [])
  private var completed = 0
  private var partial = [Int]()

  init(width: Int = Int(CohereAsrConfig.maxAudioSeconds) * CohereAsrConfig.sampleRate,
       hop: Int = Int(CohereAsrConfig.chunkHopSeconds) * CohereAsrConfig.sampleRate,
       previews: [Int] = NanoRolling.checkpoints, minGap: Int = 32_000) {
    precondition(hop > 0 && hop <= width && minGap >= 0)
    self.width = width
    self.hop = hop
    self.previews = previews
    self.minGap = minGap
  }

  var nextPreview: Int {
    let start = completed * hop
    // A late tick or the five seconds of overlap can put us beyond a
    // checkpoint. Skip it, but never miss a complete immutable window.
    let elapsed = seen.count - start
    let due = previews.first { $0 > elapsed + minGap } ?? width
    return start + min(due, width)
  }

  /// Standard Nano has no proposed tokens or word timings.
  mutating func read(
    _ audio: [Float], final: Bool, vocabulary: [Int: String], decode: ([Float]) throws -> [Int]
  ) throws -> Reading {
    try read(audio, final: final, vocabulary: vocabulary) { clip, _ in
      try Window(tokens: decode(clip))
    }
  }

  mutating func read(
    _ samples: [Float], final: Bool, vocabulary: [Int: String],
    decode: ([Float], [Int]) throws -> Window
  ) rethrows -> Reading {
    if !seen.isEmpty && !samples.starts(with: seen) {
      self = Self(width: width, hop: hop, previews: previews, minGap: minGap)
    }
    var stitched = stable
    var count = completed
    var draft = partial
    var passes = 0, predictions = 0
    var covered = count > 0 ? (count - 1) * hop + width : 0
    // Commit only after the complete pass succeeds. In particular, a
    // failure on the second chunk cannot leave a phantom first chunk.
    var lastFull = stable
    while covered < samples.count {
      let start = count * hop
      let end = min(start + width, samples.count)
      if !final && previews.isEmpty && end - start < width { break }
      let window = try decode(Array(samples[start..<end]), draft)
      passes += 1
      predictions += window.calls
      stitched.tokens = CohereNanoRunner.mergeTokenStreams(
        prefix: stitched.tokens, suffix: window.tokens, vocabulary: vocabulary)
      let cut = count == 0 ? 0 : (start + (width - hop) / 2) / 16
      VocalEvent.stitch(window.events, into: &stitched.events, offsetMs: start / 16, cutMs: cut)
      if !window.marks.isEmpty {
        // Timing is independent of the final text. Keep either side of
        // the midpoint in the 5 s overlap, never two copies of a word.
        while let last = stitched.marks.last, last.startMs >= cut { stitched.marks.removeLast() }
        for mark in window.marks where start / 16 + mark.startMs >= cut {
          let at = start / 16 + mark.startMs
          guard at >= (stitched.marks.last?.endMs ?? 0) else { continue }
          stitched.marks.append(Mark(
            text: mark.text, startMs: at, endMs: start / 16 + mark.endMs, reviewMargin: mark.reviewMargin))
        }
      }
      covered = end
      if end - start == width {
        count += 1
        if !final { lastFull = stitched }
        draft = []
      } else {
        draft = window.tokens
      }
    }
    let hits = completed
    if !final {
      seen = previews.isEmpty ? Array(samples.prefix(covered)) : samples
      completed = count
      stable = lastFull
      partial = draft
    }
    return Reading(tokens: stitched.tokens, marks: stitched.marks, events: stitched.events,
                   hits: hits, misses: passes, calls: predictions)
  }
}
