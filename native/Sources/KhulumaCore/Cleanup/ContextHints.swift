import Foundation

/// Spelling hints taken from the text on screen ("Use on-screen names as
/// spelling hints", Settings › Text).
///
/// Pure and local: the caller passes in window and field text and gets back
/// candidate names plus a conservatively respelled transcript. Nothing here
/// logs, stores or sends the text, and no I/O happens in this file.
public enum ContextHints: Sendable {
  /// Only the start of a snapshot is looked at (the app caps the snapshot
  /// lower still); keeps extraction bounded.
  public static let maxInputChars = 4000
  /// The most consecutive transcript words one hint may span.
  public static let maxRunWords = 3
  /// A hint shorter than this (in letters and digits) is too risky to apply.
  public static let minKeyLength = 3

  // MARK: - Extraction

  /// Candidate names from on-screen text, in first-seen order, at most
  /// `limit` of them. Case-insensitive duplicates keep the first spelling.
  /// Whole-window reads pass a larger `maxChars` and `isKnownWord`, which
  /// drops plain Title-case dictionary words ("Settings") so a window's labels
  /// never capitalise ordinary speech; identifier-like names always count.
  public static func extract(from text: String, limit: Int = 40, maxChars: Int = maxInputChars,
                             isKnownWord: ((String) -> Bool)? = nil) -> [String] {
    guard limit > 0, !text.isEmpty else { return [] }
    let tokens = scan(String(text.prefix(maxChars)))

    // A bare Title-case word only counts when it repeats away from a sentence
    // start (that is what tells "Ricardo" from "The").
    var titleCounts: [String: Int] = [:]
    for token in tokens where isTitleWord(token.text) && !token.atSentenceStart {
      titleCounts[token.text.lowercased(), default: 0] += 1
    }

    var hints: [String] = []
    var seen = Set<String>()
    for token in tokens {
      let surface = token.text
      let isCandidate = isIdentifierLike(surface)
        || (isPlausibleTitleWord(surface, counts: titleCounts)
            && !(isKnownWord?(surface.lowercased()) ?? false))
      guard isCandidate else { continue }
      guard seen.insert(surface.lowercased()).inserted else { continue }
      hints.append(surface)
      if hints.count >= limit { break }
    }
    return hints
  }

  /// A word from the snapshot, with whether it opened a sentence.
  struct Token: Equatable {
    var text: String
    var atSentenceStart: Bool
  }

  /// Splits on whitespace and strips surrounding punctuation, remembering
  /// which words start a sentence.
  static func scan(_ text: String) -> [Token] {
    var tokens: [Token] = []
    var raw = ""
    var startedAtSentenceStart = true
    var nextAtSentenceStart = true

    func flush() {
      guard !raw.isEmpty else { return }
      let trimmed = trimEdges(raw)
      if !trimmed.isEmpty {
        tokens.append(Token(text: trimmed, atSentenceStart: startedAtSentenceStart))
      }
      nextAtSentenceStart = raw.last.map(isSentenceEnd) ?? false
      raw = ""
    }

    for character in text {
      if character.isWhitespace {
        flush()
        if character == "\n" { nextAtSentenceStart = true }
        continue
      }
      if raw.isEmpty { startedAtSentenceStart = nextAtSentenceStart }
      raw.append(character)
    }
    flush()
    return tokens
  }

  /// Rules 1–4: internal capitals, internal separators, acronyms and
  /// letter/digit mixes. Plain words (rule 5) are decided separately.
  static func isIdentifierLike(_ token: String) -> Bool {
    guard (2...40).contains(token.count) else { return false }
    guard token.contains(where: \.isLetter) else { return false }
    guard !isURLOrEmail(token) else { return false }
    let letters = token.filter(\.isLetter)

    if isAcronym(token) { return !isEverydayCaps(token) }
    // Two-character names such as "M4" or "G7".
    if token.count == 2, token.contains(where: \.isNumber) { return true }
    guard token.count >= 3 else { return false }
    if hasInternalSeparator(token) { return !isEverydayHyphenated(token) }
    if token.dropFirst().contains(where: \.isUppercase) { return true }
    let hasDigit = token.contains(where: \.isNumber)
    return hasDigit && !letters.isEmpty
  }

  /// A bare Title-case word, repeated away from a sentence start and not an
  /// everyday English word.
  static func isPlausibleTitleWord(_ token: String, counts: [String: Int]) -> Bool {
    guard isTitleWord(token) else { return false }
    let key = token.lowercased()
    guard counts[key, default: 0] >= 2 else { return false }
    return !commonWords.contains(key)
  }

  static func isTitleWord(_ token: String) -> Bool {
    guard (3...40).contains(token.count) else { return false }
    guard let first = token.first, first.isUppercase else { return false }
    guard token.allSatisfy(\.isLetter) else { return false }
    return token.dropFirst().allSatisfy(\.isLowercase)
  }

  /// "API", "CLI", "HTTP2" style names of 2–6 characters.
  static func isAcronym(_ token: String) -> Bool {
    let letters = token.filter(\.isLetter)
    guard (2...6).contains(token.count), letters.count >= 2 else { return false }
    return !token.contains(where: \.isLowercase) && letters.allSatisfy(\.isUppercase)
  }

  /// An ordinary word in capitals ("NOTE", "DO NOT EDIT"), not an acronym.
  static func isEverydayCaps(_ token: String) -> Bool {
    let lower = token.lowercased()
    return commonWords.contains(lower) || everydayCaps.contains(lower)
  }

  /// "follow-up", "sign-in", "read-only": lowercase, hyphen-joined everyday
  /// words. Identifiers with "_" or ".", digits or capitals are not this.
  static func isEverydayHyphenated(_ token: String) -> Bool {
    guard token.contains("-"), !token.contains("_"), !token.contains("."),
          !token.contains(where: \.isNumber), !token.contains(where: \.isUppercase) else { return false }
    return token.split(separator: "-").allSatisfy {
      let part = String($0)
      return commonWords.contains(part) || hyphenParts.contains(part)
    }
  }

  static func hasInternalSeparator(_ token: String) -> Bool {
    let characters = Array(token)
    guard characters.count >= 3 else { return false }
    for index in 1..<(characters.count - 1) where isSeparator(characters[index]) {
      if characters[index - 1].isLetter, characters[index + 1].isLetter { return true }
    }
    return false
  }

  static func isURLOrEmail(_ token: String) -> Bool {
    if token.contains("@") || token.contains("/") { return true }
    let lower = token.lowercased()
    return lower.hasPrefix("http") || lower.hasPrefix("www.")
  }

  static func trimEdges(_ token: String) -> String {
    var characters = Substring(token)
    while let first = characters.first, !first.isLetter, !first.isNumber {
      characters = characters.dropFirst()
    }
    while let last = characters.last, !last.isLetter, !last.isNumber {
      characters = characters.dropLast()
    }
    return String(characters)
  }

  static func isSeparator(_ character: Character) -> Bool {
    character == "_" || character == "." || character == "-"
  }

  static func isSentenceEnd(_ character: Character) -> Bool {
    character == "." || character == "!" || character == "?" || character == ":"
  }

  // MARK: - Application

  /// Respells transcript words that spell a hint's key but not the hint
  /// ("wez term" → "WezTerm"). Local, conservative and longest-first; returns
  /// the text and how many runs changed.
  public static func apply(_ hints: [String], to text: String) -> (text: String, applied: Int) {
    guard !text.isEmpty, !hints.isEmpty else { return (text, 0) }
    let ordered = orderedHints(hints)
    guard !ordered.isEmpty else { return (text, 0) }

    var words: [String] = []
    var leading: [String] = []
    var pending = ""
    var current = ""
    for character in text {
      if character.isLetter || character.isNumber || character == "'" || character == "’" {
        if current.isEmpty { leading.append(pending); pending = "" }
        current.append(character)
      } else {
        if !current.isEmpty { words.append(current); current = "" }
        pending.append(character)
      }
    }
    if !current.isEmpty { words.append(current); current = "" }
    let trailing = pending
    guard !words.isEmpty else { return (text, 0) }

    var locked = [Bool](repeating: false, count: words.count)
    var applied = 0
    for hint in ordered {
      let hintKey = key(hint)
      // An acronym never merges words: "a pi call" must survive "API".
      let longestRun = isAcronym(hint) ? 1 : maxRunWords
      var index = 0
      while index < words.count {
        if locked[index] { index += 1; continue }
        let runLimit = min(longestRun, words.count - index)
        for length in stride(from: runLimit, through: 1, by: -1) {
          let end = index + length - 1
          var combined = ""
          var usable = true
          for offset in 0..<length {
            let position = index + offset
            // "she'll" spells "shell": an apostrophe word only matches a hint with one.
            if words[position].contains(where: { $0 == "'" || $0 == "’" }),
               !hint.contains(where: { $0 == "'" || $0 == "’" }) {
              usable = false
              break
            }
            if locked[position] || (offset > 0 && !isBlank(leading[position])) {
              usable = false
              break
            }
            combined += key(words[position])
          }
          guard usable, combined == hintKey else { continue }
          guard words[index...end].joined(separator: " ") != hint else { continue }
          words[index] = hint
          if length > 1 {
            words.replaceSubrange((index + 1)...end, with: [])
            leading.replaceSubrange((index + 1)...end, with: [])
            locked.replaceSubrange((index + 1)...end, with: [])
          }
          locked[index] = true
          applied += 1
          break
        }
        index += 1
      }
    }
    guard applied > 0 else { return (text, 0) }

    var result = ""
    for (index, word) in words.enumerated() {
      result += leading[index]
      result += word
    }
    return (result + trailing, applied)
  }

  /// Hints deduped by key, longest key first, so a longer name wins over a
  /// shorter one it contains.
  static func orderedHints(_ hints: [String]) -> [String] {
    var byKey: [String: String] = [:]
    var order: [String] = []
    for hint in hints {
      let trimmed = hint.trimmingCharacters(in: .whitespacesAndNewlines)
      let hintKey = key(trimmed)
      guard hintKey.count >= minKeyLength, byKey[hintKey] == nil else { continue }
      byKey[hintKey] = trimmed
      order.append(hintKey)
    }
    return order.enumerated()
      .sorted { first, second in
        let a = byKey[first.element] ?? "", b = byKey[second.element] ?? ""
        return a.count == b.count ? first.offset < second.offset : a.count > b.count
      }
      .compactMap { byKey[$0.element] }
  }

  /// Lowercase letters and digits only: what a spelling is compared on.
  static func key(_ word: String) -> String {
    var result = ""
    result.reserveCapacity(word.count)
    for character in word.lowercased() where character.isLetter || character.isNumber {
      result.append(character)
    }
    return result
  }

  static func isBlank(_ separator: String) -> Bool {
    !separator.isEmpty && separator.allSatisfy(\.isWhitespace)
  }

  // MARK: - Everyday English

  /// Plain Title-case words that are ordinary English, so a capital says
  /// nothing about them being a name. Lowercase.
  static let commonWords: Set<String> = [
    "about", "actually", "after", "again", "ago", "all", "almost", "along", "already",
    "also", "although", "always", "among", "and", "another", "any", "anyone", "anything",
    "anyway", "are", "around", "as", "ask", "at", "back", "be", "because", "become", "been",
    "before", "being", "best", "better", "between", "both", "bring", "but", "by", "call",
    "came", "can", "cannot", "case", "certain", "check", "come", "could", "day", "did",
    "different", "do", "does", "doing", "done", "down", "during", "each", "early", "either",
    "else", "end", "enough", "even", "ever", "every", "everyone", "everything", "exactly",
    "example", "far", "few", "find", "first", "for", "found", "from", "further", "get",
    "give", "go", "going", "gone", "good", "got", "great", "had", "half", "has", "have",
    "having", "he", "hello", "her", "here", "hey", "hi", "him", "his", "how", "however", "i",
    "if", "in", "into", "is", "it", "its", "just", "keep", "kind", "know", "last", "later",
    "least", "less", "let", "like", "little", "long", "look", "lot", "made", "make", "many",
    "may", "maybe", "me", "mean", "might", "mine", "more", "most", "much", "must", "my",
    "need", "never", "new", "next", "no", "none", "not", "nothing", "now", "of", "off",
    "okay", "on", "once", "one", "only", "or", "other", "others", "our", "out", "over", "own",
    "part", "people", "please", "put", "quite", "rather", "really", "right", "said", "same",
    "say", "see", "seem", "seen", "she", "should", "since", "so", "some", "someone",
    "something", "sometimes", "sorry", "start", "still", "such", "sure", "take", "talk",
    "tell", "than", "thank", "thanks", "that", "the", "their", "them", "then", "there",
    "these", "they", "thing", "things", "think", "this", "those", "though", "through", "time",
    "to", "today", "together", "tomorrow", "too", "took", "try", "two", "under", "until", "up",
    "us", "use", "used", "very", "want", "was", "way", "we", "well", "went", "were", "what",
    "when", "where", "whether", "which", "while", "who", "why", "will", "with", "without",
    "work", "would", "yeah", "yes", "yet", "you", "your", "yesterday",
  ]

  /// Interface and everyday words often shown in capitals that aren't
  /// acronyms. Lowercase; checked along with `commonWords`.
  static let everydayCaps: Set<String> = [
    "edit", "file", "open", "note", "send", "save", "view", "help", "main", "test", "draft",
    "done", "next", "back", "free", "live", "auto", "stop", "play", "warn", "info", "todo",
    "new", "all", "and", "the", "not", "for", "you", "are", "ok", "on", "off", "yes", "no",
    "add", "delete", "copy", "paste", "cut", "undo", "redo", "close", "quit", "exit", "home",
    "menu", "search", "find", "read", "write", "run", "log", "error", "warning", "tip",
    "important", "urgent", "now", "today", "sale", "buy", "get", "go", "do", "dont",
    "only", "this", "that", "with", "from", "your", "our", "out", "in", "up", "down", "top",
    "end", "fix", "bug", "wip", "fyi", "asap", "am", "pm", "hi", "hey", "my", "me", "we",
    "us", "it", "is", "be", "or", "of", "to", "at", "by", "an", "if", "so", "as", "see",
    "more", "less", "full", "show", "hide", "prev", "last", "first", "lock", "sign",
    "login", "logout", "share", "like", "reply", "post", "draw", "list", "item", "name",
    "date", "time", "size", "type", "kind", "tags", "tag", "link", "page", "text", "data",
  ]

  /// Parts of everyday hyphenated words ("follow-up", "set-up", "read-only").
  static let hyphenParts: Set<String> = [
    "follow", "sign", "check", "set", "read", "log", "opt", "built", "called", "known",
    "re", "co", "self", "non", "pre", "post", "write", "drop", "pop", "pick", "short", "full",
    "high", "low", "real", "year", "old", "based", "free", "side", "front", "top", "run",
    "sub", "multi", "cross", "three", "four", "five", "e", "x", "add", "on", "in", "off",
    "out", "up", "down", "back", "end", "to", "date", "face", "hand", "made", "minded",
    "term", "wide", "level", "line", "step", "hold", "push", "pull", "break", "lock", "mail",
  ]
}
