import Foundation

/// These are the speaker's choices. Acoustic features never select one.
public enum PromptFeeling: String, CaseIterable, Sendable {
  case praise = "Praise"
  case frustration = "Frustration"
  case surprise = "Pleasant surprise"
  case disappointment = "Disappointment"
  case excitement = "Excitement"
  case anger = "Anger"
  case joking = "Joking"

  public func note(for words: String?) -> String {
    let prefix = words.map { "When I said “\($0)”, " } ?? ""
    switch self {
    case .praise: return words.map { "I meant “\($0)” as praise." } ?? "I meant that as praise."
    case .frustration: return prefix + "I felt frustrated."
    case .surprise: return prefix + "I was pleasantly surprised."
    case .disappointment: return prefix + "I was disappointed."
    case .excitement: return prefix + "I was excited."
    case .anger: return prefix + "I was angry."
    case .joking: return prefix + "I was joking."
    }
  }

  /// Offer a shortcut to the part of an utterance where an agent might
  /// miss the speaker's intention. These English expressions never choose
  /// a feeling or alter the text. Only suggest unique, replayable quotes.
  public struct Phrase: Equatable, Sendable {
    public let words: String
    public let range: NSRange
    public let time: ClosedRange<Int>
  }

  static func phrases(
    in prompt: String, timing: PromptComparison, wordCount: Int
  ) -> [Phrase] {
    guard (1...5_000).contains(wordCount), prompt.utf8.count <= 200_000 else { return [] }
    let text = prompt as NSString
    let triggers: Set<String> = [
      "fuck", "fucking", "fucked", "shit", "shitty", "bullshit", "damn", "goddamn", "bloody"
    ]
    let leads: Set<String> = ["holy", "the", "really", "absolutely", "total", "so"]
    func label(_ i: Int) -> String {
      guard (0..<wordCount).contains(i) else { return "" }
      return timing.wordLabel(at: i)?.lowercased() ?? ""
    }
    func make(_ i: Int, _ j: Int) -> Phrase? {
      guard i >= 0, i <= j, j < wordCount, let first = timing.selection(forTimedWord: i),
            let last = timing.selection(forTimedWord: j), last.location >= first.location,
            NSMaxRange(last) <= text.length else { return nil }
      let range = NSRange(location: first.location, length: NSMaxRange(last) - first.location)
      guard let words = excerpt(range, in: prompt), words.count <= 42,
            words.allSatisfy({ $0.isLetter || $0 == " " || $0 == "'" || $0 == "’" }),
            let time = timing.playback(for: range), time.upperBound - time.lowerBound <= 2_500,
            text.range(of: words, options: .caseInsensitive) == range,
            text.range(of: words, options: [.backwards, .caseInsensitive]) == range else { return nil }
      let lo = max(0, range.location - 1)
      let hi = min(text.length, NSMaxRange(range) + 1)
      let span = text.substring(with: NSRange(location: lo, length: hi - lo))
      guard !span.contains(where: { "\u{0060}\"“”[]/\\#@_$".contains($0) }) else { return nil }
      return Phrase(words: words, range: range, time: time)
    }
    var result = [Phrase]()
    var attempts = 0
    for i in 0..<wordCount where triggers.contains(label(i)) {
      attempts += 1
      guard attempts <= 16 else { break }
      let word = label(i)
      let previous = label(i - 1)
      var options = [(Int, Int)]()
      if label(i - 2) == "what" && previous == "the" { options.append((i - 2, i)) }
      if previous == "holy" { options.append((i - 1, i)) }
      if ["fucking", "fucked", "shitty", "damn", "goddamn", "bloody"].contains(word) {
        options.append((i, i + 1))
        if !triggers.contains(label(i + 2)) { options.append((i, i + 2)) }
      }
      if leads.contains(previous) { options.append((i - 1, i)) }
      options.append((i, i))
      guard let phrase = options.lazy.compactMap({ make($0.0, $0.1) }).first,
            !result.contains(where: { NSIntersectionRange(phrase.range, $0.range).length > 0 })
      else { continue }
      result.append(phrase)
      if result.count == 2 { break }
    }
    return result
  }

  /// A comparison or edit might have removed the words a delivery note
  /// refers to. Return the full generated note for explicit review. Never
  /// rewrite a person's own text or retarget the quote automatically.
  public static func unmatchedNote(in text: String, generated suffix: String) -> String? {
    guard suffix.contains("“"), text.hasSuffix(suffix) else { return nil }
    let spoken = text.dropLast(suffix.count)
    func contains(_ quote: Substring) -> Bool {
      func part(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }
      var start = spoken.startIndex
      while start < spoken.endIndex,
            let match = spoken.range(of: quote, options: .caseInsensitive, range: start..<spoken.endIndex) {
        let left = match.lowerBound == spoken.startIndex || !part(spoken[spoken.index(before: match.lowerBound)])
        let right = match.upperBound == spoken.endIndex || !part(spoken[match.upperBound])
        if left && right { return true }
        start = spoken.index(after: match.lowerBound)
      }
      return false
    }
    for note in suffix.components(separatedBy: "\n\n") {
      guard note.hasPrefix("[Delivery — "), note.hasSuffix("]"),
            let open = note.firstIndex(of: "“"), let close = note.lastIndex(of: "”"), open < close
      else { continue }
      let quote = note[note.index(after: open)..<close]
      if !quote.isEmpty && !contains(quote) { return note }
    }
    return nil
  }

  /// An out-of-date or oversized selection should never quote the wrong
  /// words. Never treat an earlier annotation as speech.
  public static func excerpt(_ range: NSRange, in text: String) -> String? {
    let units = text.utf16
    guard range.location != NSNotFound, range.location >= 0, (1...240).contains(range.length),
          range.location <= units.count - range.length else { return nil }
    // Range(_:in:) can preserve an offset halfway through a surrogate pair.
    let a = units.index(units.startIndex, offsetBy: range.location)
    let b = units.index(a, offsetBy: range.length)
    guard let start = String.Index(a, within: text), let end = String.Index(b, within: text)
    else { return nil }
    let excerpt = text[start..<end].trimmingCharacters(in: .whitespacesAndNewlines)
    guard (1...100).contains(excerpt.count),
          excerpt.rangeOfCharacter(from: .newlines) == nil,
          !excerpt.contains("["), !excerpt.contains("]"), !excerpt.contains("“"), !excerpt.contains("”")
    else { return nil }
    return excerpt
  }
}
