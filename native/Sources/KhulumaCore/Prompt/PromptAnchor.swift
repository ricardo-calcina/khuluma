import Foundation

/// A short, unique quote in the *edited* prompt, aligned to a sound or a
/// pause. No original word can be quoted if it disappeared during cleanup.
public struct PromptAnchor: Sendable, Equatable {
  public enum Position: Sendable { case before, during, after }
  public let text: String
  public let range: NSRange
  public let position: Position

  static func find(
    _ event: ClosedRange<Int>, pause: Bool, text: String,
    words: [PromptComparison.TimedWord], timing: PromptComparison
  ) -> Self? {
    guard event.lowerBound >= 0, event.upperBound <= 10_000_000, !words.isEmpty,
          words.count <= 5_000, text.utf8.count <= 200_000 else { return nil }

    func quote(_ start: Int, _ end: Int, position: Position) -> Self? {
      guard end >= start, words.indices.contains(start), words.indices.contains(end),
            let first = timing.selection(forTimedWord: start),
            let last = timing.selection(forTimedWord: end), last.location >= first.location
      else { return nil }
      let range = NSRange(location: first.location, length: NSMaxRange(last) - first.location)
      guard let audio = timing.playback(for: range), audio.upperBound - audio.lowerBound <= 3000,
            let phrase = PromptFeeling.excerpt(range, in: text), phrase.count <= 54,
            !phrase.contains(where: { ".!?…\u{0060}".contains($0) }),
            let occurrence = text.range(of: phrase, options: .caseInsensitive),
            NSRange(occurrence, in: text) == range,
            occurrence == text.range(of: phrase, options: [.caseInsensitive, .backwards])
      else { return nil }
      return Self(text: phrase, range: range, position: position)
    }

    if pause {
      if let i = words.firstIndex(where: { $0.startMs >= event.upperBound }),
         words[i].startMs <= event.upperBound + 1_500 {
        for width in [3, 4, 5, 2, 1] {
          if let result = quote(i, i + width - 1, position: .before) { return result }
        }
      }
      if let i = words.lastIndex(where: { $0.endMs <= event.lowerBound }),
         words[i].endMs >= event.lowerBound - 1_500 {
        for width in [3, 4, 5, 2, 1] {
          if let result = quote(i - width + 1, i, position: .after) { return result }
        }
      }
      return nil
    }

    let overlap = words.indices.filter {
      words[$0].endMs > event.lowerBound && words[$0].startMs < event.upperBound
    }
    guard let first = overlap.first, let last = overlap.last else { return nil }
    // Prefer a phrase near the middle, with a shorter quote for a brief
    // rise. Keep the search bounded even for sustained changes in volume.
    for width in [3, 4, 5, 2, 1] where last - first + 1 >= width {
      let middle = first + (last - first + 1 - width) / 2
      for i in [middle, first, last - width + 1] {
        if let result = quote(i, i + width - 1, position: .during) { return result }
      }
    }
    return nil
  }
}
