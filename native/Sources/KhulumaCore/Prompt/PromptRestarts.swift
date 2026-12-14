import Foundation

/// A small personal model for English prompts. Fit on pairs from the same
/// audio. The second reading is a weak label, never a replacement prompt.
/// Store only indices into a closed list of short words, never examples.
public struct PromptRestarts: Sendable {
  // Stable indices for version 1. No negations, quantities, intensifiers,
  // commands, or grammatically necessary "that that", "had had", "is is".
  private static let eligible = [
    "the", "a", "an", "my", "i", "for", "on", "to", "we", "and", "of", "in",
    "but", "our", "your", "or", "so", "this", "if", "from", "with", "at", "he", "she",
  ]
  private struct Storage: Codable {
    let version: Int
    let indices: [Int]
  }

  private let enabled: Set<String>
  public var count: Int { enabled.count }

  public init?(data: Data) {
    guard data.count < 1024, let file = try? JSONDecoder().decode(Storage.self, from: data),
          file.version == 1, file.indices.allSatisfy(Self.eligible.indices.contains)
    else { return nil }
    enabled = Set(file.indices.map { Self.eligible[$0] })
  }

  public func encoded() throws -> Data {
    let ids = Self.eligible.indices.filter { enabled.contains(Self.eligible[$0]) }
    return try JSONEncoder().encode(Storage(version: 1, indices: ids))
  }

  /// Require evidence in independent recordings, with the same immediate
  /// context. Abstain if the teacher ever preserves both copies. Ignore
  /// ambiguous alignments and count repeated examples in one take once.
  public init(pairs: [(primary: String, teacher: String)]) {
    var evidence = [String: Int]()
    var veto = Set<String>()
    for pair in pairs {
      let candidates = Self.candidates(pair.primary)
      guard !candidates.isEmpty else { continue }
      let reference = Self.words(pair.teacher)
      var supported = Set<String>()
      for candidate in candidates {
        let one = candidate.left + [candidate.word] + candidate.right
        let two = candidate.left + [candidate.word, candidate.word] + candidate.right
        if Self.occurrences(two, in: reference) > 0 {
          veto.insert(candidate.word)
        } else if Self.occurrences(one, in: reference) == 1 {
          supported.insert(candidate.word)
        }
      }
      for word in supported { evidence[word, default: 0] += 1 }
    }
    enabled = Set(evidence.compactMap { $0.value >= 2 ? $0.key : nil }).subtracting(veto)
  }

  public func apply(_ text: String, protecting protected: Set<String> = []) -> (text: String, edits: Int) {
    guard !enabled.isEmpty else { return (text, 0) }
    let edits = Self.candidates(text).filter { enabled.contains($0.word) && !protected.contains($0.word) }
    guard !edits.isEmpty else { return (text, 0) }
    let output = NSMutableString(string: text)
    for edit in edits.reversed() { output.deleteCharacters(in: edit.removal) }
    return (String(output), edits.count)
  }

  private struct Candidate {
    let word: String
    let removal: NSRange
    let left: [String]
    let right: [String]
  }

  private static let token = try! NSRegularExpression(pattern: #"[\p{L}\p{N}_]+(?:['’][\p{L}\p{N}_]+)*"#)
  private static let forbidden = CharacterSet(charactersIn: "\n\r\"“”‘\u{0060}<>[]{}|@/\\=$#%*")
  private static let allowed = Set(eligible)

  private static func words(_ text: String) -> [String] {
    guard text.utf8.count <= 65_536 else { return [] }
    let source = text as NSString
    return token.matches(in: text, range: NSRange(location: 0, length: source.length))
      .map { source.substring(with: $0.range).lowercased() }
  }

  private static func candidates(_ text: String) -> [Candidate] {
    guard text.utf8.count <= 65_536, text.rangeOfCharacter(from: forbidden) == nil else { return [] }
    let source = text as NSString
    let matches = token.matches(in: text, range: NSRange(location: 0, length: source.length))
    guard matches.count >= 3 else { return [] }
    let spellings = matches.map { source.substring(with: $0.range) }
    let words = spellings.map { $0.lowercased() }
    var found: [Candidate] = []
    for i in 0..<(matches.count - 2) where words[i] == words[i + 1] {
      let word = words[i]
      guard allowed.contains(word), words[i+2] != word, i == 0 || words[i-1] != word,
            spellings[i+1] == (word == "i" ? "I" : word),
            spellings[i] == spellings[i+1] || spellings[i] == word.capitalized,
            spellings[i+2].first?.isLowercase == true, spellings[i+2].allSatisfy(\.isLetter)
      else { continue }
      let first = matches[i].range, next = matches[i+1].range
      if first.location > 0 {
        let previous = source.character(at: first.location - 1)
        guard previous == 0x20 else { continue }
      }
      let separator = source.substring(with: NSRange(location: NSMaxRange(first),
                                                    length: next.location - NSMaxRange(first)))
      guard separator == " " || separator == ", ",
            matches[i+2].range.location == NSMaxRange(next) + 1,
            source.character(at: NSMaxRange(next)) == 0x20
      else { continue }
      let left = Array(words[max(0, i-2)..<i])
      let right = Array(words[(i+2)..<min(i+4, words.count)])
      guard left.count + right.count >= 2 else { continue }
      found.append(Candidate(word: word, removal: NSRange(location: NSMaxRange(first),
        length: NSMaxRange(next) - NSMaxRange(first)), left: left, right: right))
    }
    return found
  }

  private static func occurrences(_ phrase: [String], in text: [String]) -> Int {
    guard text.count >= phrase.count else { return 0 }
    var hits = 0
    for i in 0...(text.count - phrase.count) where text[i] == phrase[0] {
      if text[i..<(i + phrase.count)].elementsEqual(phrase) {
        hits += 1
        if hits == 2 { break }
      }
    }
    return hits
  }
}
