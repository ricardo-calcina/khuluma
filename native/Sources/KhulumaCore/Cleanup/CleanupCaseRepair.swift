import Foundation

/// Sentence casing after the local tagger deletes words.
///
/// The tagger drops fillers, stutters and self-corrections but leaves the case of
/// whatever survives, so a deletion can leave a sentence starting in lowercase or a
/// capital stranded mid-sentence. This pure pass lines the tagger's words up with
/// the words it was given and repairs only those two cases:
///
/// - a survivor that now starts a sentence (start of text, or after `.` `?` `!`) is
///   capitalised when the deleted word that started that sentence in the raw text
///   was capitalised, and a word that follows `.` `?` `!` is never left lowercase
///   when it was capitalised in the raw text;
/// - a survivor capitalised in the raw text only because it started a sentence,
///   which no longer follows sentence-ending punctuation, is lowercased unless it
///   is `I` (or an I-contraction), all-caps or mixed case, a protected term, or a
///   word the raw text also capitalises mid-sentence (a name).
///
/// Words that cannot be lined up are left exactly as the tagger wrote them.
enum CleanupCaseRepair {
  static let maxCells = 6_000_000

  static func apply(raw: String, tagged: String, protectedTerms: [String] = []) -> String {
    let rawTokens = split(raw).tokens
    var (tokens, seps) = split(tagged)
    guard !rawTokens.isEmpty, !tokens.isEmpty,
          (rawTokens.count + 1) * (tokens.count + 1) <= maxCells else { return tagged }

    let rawKeys = rawTokens.map(key)
    let taggedKeys = tokens.map(key)
    let map = align(rawKeys, taggedKeys)

    let rawStart: [Bool] = rawTokens.indices.map { $0 == 0 || endsSentence(rawTokens[$0 - 1]) }
    var capitalisedMidSentence: Set<String> = []
    for i in rawTokens.indices where !rawStart[i] && isUpper(rawTokens[i]) {
      capitalisedMidSentence.insert(rawKeys[i])
    }
    var protected: Set<String> = []
    for phrase in protectedTerms {
      for piece in phrase.split(whereSeparator: \.isWhitespace) {
        let k = key(String(piece))
        if !k.isEmpty { protected.insert(k) }
      }
    }

    var changed = false
    var previousRaw = -1
    for k in tokens.indices {
      guard let r = map[k] else { continue }
      defer { previousRaw = r }
      guard !looksLikeToken(tokens[k]), let first = firstLetter(tokens[k]) else { continue }
      let followsTerminal = k == 0 || endsSentence(tokens[k - 1])
      let newlineBefore = k > 0 && seps[k].contains("\n")
      let lower = !first.isUppercase

      if followsTerminal {
        guard lower else { continue }
        let f = previousRaw + 1
        let restoredFromRaw = isUpper(rawTokens[r])
        let deletedOpener = f < r && rawStart[f] && isUpper(rawTokens[f])
        if restoredFromRaw || deletedOpener {
          tokens[k] = settingFirst(tokens[k], upper: true)
          changed = true
        }
      } else if !newlineBefore, !lower, rawStart[r], isUpper(rawTokens[r]) {
        let k2 = taggedKeys[k]
        guard !isIForm(tokens[k]), !hasInnerUpper(tokens[k]),
              !protected.contains(k2), !capitalisedMidSentence.contains(k2) else { continue }
        tokens[k] = settingFirst(tokens[k], upper: false)
        changed = true
      }
    }
    guard changed else { return tagged }
    var out = seps[0]
    for i in tokens.indices {
      out += tokens[i]
      out += seps[i + 1]
    }
    return out
  }

  // MARK: Alignment

  /// For each tagged index, the raw index it came from (earliest longest common
  /// subsequence on letter-and-digit keys), or nil.
  private static func align(_ raw: [String], _ tagged: [String]) -> [Int?] {
    let n = raw.count, m = tagged.count
    let width = m + 1
    var table = [UInt16](repeating: 0, count: (n + 1) * width)
    for i in stride(from: n - 1, through: 0, by: -1) {
      for j in stride(from: m - 1, through: 0, by: -1) {
        if !raw[i].isEmpty, raw[i] == tagged[j] {
          table[i * width + j] = table[(i + 1) * width + j + 1] &+ 1
        } else {
          table[i * width + j] = max(table[(i + 1) * width + j], table[i * width + j + 1])
        }
      }
    }
    var map = [Int?](repeating: nil, count: m)
    var i = 0, j = 0
    while i < n, j < m {
      if !raw[i].isEmpty, raw[i] == tagged[j], table[i * width + j] == table[(i + 1) * width + j + 1] &+ 1 {
        map[j] = i
        i += 1
        j += 1
      } else if table[(i + 1) * width + j] >= table[i * width + j + 1] {
        i += 1
      } else {
        j += 1
      }
    }
    return map
  }

  // MARK: Tokens

  /// Whitespace-separated tokens and the separators around them
  /// (`seps.count == tokens.count + 1`).
  static func split(_ text: String) -> (tokens: [String], seps: [String]) {
    var tokens: [String] = []
    var seps: [String] = []
    var current = ""
    var gap = ""
    for ch in text {
      if ch.isWhitespace {
        if !current.isEmpty {
          tokens.append(current)
          current = ""
        }
        gap.append(ch)
      } else {
        if current.isEmpty {
          seps.append(gap)
          gap = ""
        }
        current.append(ch)
      }
    }
    if !current.isEmpty { tokens.append(current) }
    seps.append(gap)
    return (tokens, seps)
  }

  private static let closers: Set<Character> = ["\"", "'", "\u{201d}", "\u{2019}", ")", "]", "}"]

  private static func key(_ word: String) -> String {
    String(word.lowercased().filter { $0.isLetter || $0.isNumber })
  }

  private static func endsSentence(_ word: String) -> Bool {
    var chars = Substring(word)
    while let last = chars.last, closers.contains(last) { chars = chars.dropLast() }
    guard let last = chars.last else { return false }
    return last == "." || last == "?" || last == "!"
  }

  /// The first letter after any opening quote or bracket; nil when the word
  /// starts with a digit or has no letter.
  private static func firstLetter(_ word: String) -> Character? {
    for ch in word {
      if ch.isLetter { return ch }
      if ch.isNumber { return nil }
    }
    return nil
  }

  private static func isUpper(_ word: String) -> Bool {
    firstLetter(word)?.isUppercase ?? false
  }

  private static func settingFirst(_ word: String, upper: Bool) -> String {
    guard let index = word.firstIndex(where: { $0.isLetter }) else { return word }
    var out = word
    let ch = String(word[index])
    out.replaceSubrange(index...index, with: upper ? ch.uppercased() : ch.lowercased())
    return out
  }

  private static func hasInnerUpper(_ word: String) -> Bool {
    guard let index = word.firstIndex(where: { $0.isLetter }) else { return false }
    return word[word.index(after: index)...].contains { $0.isUppercase }
  }

  private static func isIForm(_ word: String) -> Bool {
    let bare = String(word.filter { $0.isLetter || $0 == "'" || $0 == "\u{2019}" })
      .replacingOccurrences(of: "\u{2019}", with: "'")
    return bare == "I" || bare.hasPrefix("I'")
  }

  /// Emails, URLs, paths, file names, identifiers: never recased.
  private static func looksLikeToken(_ word: String) -> Bool {
    var chars = Substring(word)
    while let last = chars.last, !(last.isLetter || last.isNumber) { chars = chars.dropLast() }
    return chars.contains { "@/\\_#$.".contains($0) }
  }
}
