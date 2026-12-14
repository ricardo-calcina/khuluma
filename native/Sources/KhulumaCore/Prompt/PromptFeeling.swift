import Foundation

/// These are the speaker's choices. Acoustic features never select one.
public enum PromptFeeling: String, CaseIterable, Sendable {
  case praise = "Praise"
  case frustration = "Frustration"
  case surprise = "Pleasant surprise"
  case disappointment = "Disappointment"
  case excitement = "Excitement"
  case joking = "Joking"

  public func note(for words: String?) -> String {
    let prefix = words.map { "When I said “\($0)”, " } ?? ""
    switch self {
    case .praise: return words.map { "I meant “\($0)” as praise." } ?? "I meant that as praise."
    case .frustration: return prefix + "I felt frustrated."
    case .surprise: return prefix + "I was pleasantly surprised."
    case .disappointment: return prefix + "I was disappointed."
    case .excitement: return prefix + "I was excited."
    case .joking: return prefix + "I was joking."
    }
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
