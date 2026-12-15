import Foundation

/// Names and identifiers explicitly supplied by the speaker for this session.
/// Require every letter and digit, and every separator in a path or flag.
/// Never guess a command from a similar-sounding phrase.
public enum PromptIdentifiers {
  public static let limit = 40

  /// Tell the editor whenever an entry would be ignored, including two
  /// different capitalisations of the same name. Do not truncate a name.
  public static func parse(_ text: String) -> (names: [String], skipped: Int) {
    guard text.utf8.count <= 65_536 else { return ([], 1) }
    let lines = text.split { $0.isNewline || $0 == "," }
      .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    var seen = Set<String>()
    let unique = lines.filter { seen.insert($0).inserted }
    let byKey = Dictionary(grouping: unique, by: { $0.lowercased() })
    let names = unique.filter { valid($0) && byKey[$0.lowercased()]?.count == 1 }
    return (Array(names.prefix(limit)), unique.count - min(limit, names.count))
  }

  private static let separators = [
    "slash": "/", "dot": ".", "underscore": "_", "dash": "-", "hyphen": "-",
  ]
  private static let protected: Set<String> = [
    "not", "no", "never", "dont", "cannot", "wont", "stop", "wait", "only", "unless", "until",
  ]
  private static let marks: Set<Character> = [".", ",", "!", "?", ";", ":"]
  private static let literal: Set<Character> = ["/", "-", "_", "."]

  private struct Part {
    let range: Range<String.Index>
    let key: String
    let word: String
    let ends: Bool
  }

  /// Only for the speaker's selection. Never run this during transcription.
  /// A single group of letters can be off by one. The numbers and
  /// separators must match exactly, and flags aren't suggested.
  public static func choices(for phrase: String, from hints: [String]) -> [String] {
    guard !hints.isEmpty, (3...100).contains(phrase.count),
          !phrase.contains(where: \.isNewline) else { return [] }
    let words = phrase.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
    guard !words.contains(where: protected.contains),
          !zip(words, words.dropFirst()).contains(where: {
            $0.last?.isNumber == true && $1.first?.isNumber == true
          }) else { return [] }
    let key = words.map { separators[$0] ?? $0 }.joined()
    guard key.contains(where: literal.contains), !key.hasPrefix("--"),
          key.allSatisfy({ $0.isLetter || $0.isNumber || literal.contains($0) }) else { return [] }
    let structure = key.split(whereSeparator: \.isLetter)
    let fields = key.split(whereSeparator: { !$0.isLetter })
    return hints.prefix(limit).filter { name in
      guard name != phrase, valid(name), !name.hasPrefix("--") else { return false }
      let other = name.lowercased()
      guard other.split(whereSeparator: \.isLetter) == structure,
            key.first?.isLetter == other.first?.isLetter, key.last?.isLetter == other.last?.isLetter
      else { return false }
      let parts = other.split(whereSeparator: { !$0.isLetter })
      guard fields.count == parts.count else { return false }
      var changed = false
      for (a, b) in zip(fields, parts) where a != b {
        guard !changed, min(a.count, b.count) >= 3, abs(a.count - b.count) <= 1,
              !protected.contains(String(a)), !protected.contains(String(b)),
              a.difference(from: b).count <= 2 else { return false }
        changed = true
      }
      return true
    }
  }

  /// Spelling changes are one pass. No command recognition, correction
  /// cascade, network access, file lookup or screen capture.
  public static func apply(_ hints: [String], to text: String) -> (text: String, applied: Int) {
    guard !hints.isEmpty, !text.isEmpty, text.utf8.count <= 65_536 else { return (text, 0) }
    var names: [String: Set<String>] = [:]
    var prefixes = Set<String>()
    for name in hints.prefix(limit) where valid(name) {
      let key = name.lowercased()
      names[key, default: []].insert(name)
      var start = ""
      for letter in key {
        start.append(letter)
        prefixes.insert(start)
      }
    }
    guard !names.isEmpty else { return (text, 0) }

    var edits: [(Range<String.Index>, String)] = []
    var parts: [Part] = []
    func flush() {
      var i = 0
      while i < parts.count {
        var key = ""
        var match: (Int, String)?
        var j = i
        while j < min(parts.count, i + 32) {
          let token = parts[j]
          if token.word == "double", j + 1 < parts.count, parts[j+1].word == "dash", !token.ends {
            key += "--"
            j += 1
          } else {
            key += token.key
          }
          guard prefixes.contains(key) else { break }
          if let group = names[key], group.count == 1, let name = group.first,
             permitted(parts, from: i, through: j, name: name) {
            match = (j, name)
          }
          if parts[j].ends { break }
          j += 1
        }
        if let (last, name) = match {
          if let start = spellingStart(
            parts, at: i, name: name, text: text, after: edits.last?.0.upperBound ?? text.startIndex
          ) {
            let span = start..<parts[last].range.upperBound
            if text[span] != name { edits.append((span, name)) }
          }
          i = last + 1
        } else { i += 1 }
      }
      parts.removeAll(keepingCapacity: true)
    }

    // Keep quoted text and code blocks literal. Never join across a line
    // break, sentence boundary, or other punctuation in running prose.
    var quoted: Character?
    var previous = text.startIndex
    for raw in text.split(whereSeparator: \.isWhitespace) {
      if text[previous..<raw.startIndex].contains(where: \.isNewline) { flush() }
      previous = raw.endIndex
      var skip = quoted != nil
      for c in raw where c == "\u{0060}" || c == "\"" || c == "“" || c == "”" {
        skip = true
        if let end = quoted {
          if c == end { quoted = nil }
        } else { quoted = c == "“" ? "”" : c }
      }
      let ends = raw.last.map(marks.contains) ?? false
      let part = ends ? raw.dropLast() : raw
      guard !skip, !part.isEmpty, part.utf8.count <= 80,
            part.allSatisfy({ $0.isLetter || $0.isNumber || literal.contains($0) })
      else { flush(); continue }
      let word = part.lowercased()
      let key = separators[word] ?? word
      parts.append(Part(range: part.startIndex..<part.endIndex, key: key, word: word, ends: ends))
      if ends { flush() }
    }
    flush()
    guard !edits.isEmpty else { return (text, 0) }
    var result = ""
    var cursor = text.startIndex
    for (range, name) in edits {
      result += text[cursor..<range.lowerBound] + name
      cursor = range.upperBound
    }
    result += text[cursor...]
    return (result, edits.count)
  }

  /// Fold a spoken case instruction into a project name only when the
  /// supplied spelling actually satisfies it. Keep conflicting and
  /// negated instructions intact for the person reviewing the prompt.
  private static func spellingStart(
    _ parts: [Part], at index: Int, name: String, text: String, after cursor: String.Index
  ) -> String.Index? {
    let start = parts[index].range.lowerBound
    guard index >= 1 else { return start }
    let one = parts[index - 1].word
    let two = index >= 2 ? parts[index - 2].word + " " + one : ""
    let style: String
    let count: Int
    switch two {
    case "all caps", "upper case", "pascal case", "camel case":
      style = two.replacingOccurrences(of: " ", with: "")
      count = 2
    default:
      guard ["uppercase", "pascalcase", "camelcase"].contains(one) else { return start }
      style = one
      count = 1
    }
    let first = parts[index - count].range.lowerBound
    guard first >= cursor else { return start }
    let clause = text[..<first].suffix(160)
      .split(whereSeparator: { $0.isNewline || marks.contains($0) })
      .last ?? ""
    let negative = clause.lowercased().split { !$0.isLetter && $0 != "'" && $0 != "’" }
      .contains { protected.contains(String($0)) || $0.hasSuffix("n't") || $0.hasSuffix("n’t") || $0 == "avoid" }
    guard !negative else { return nil }
    switch style {
    case "allcaps", "uppercase":
      guard name.contains("_"), name.allSatisfy({ $0.isUppercase || $0.isNumber || $0 == "_" })
      else { return nil }
    default:
      guard name.allSatisfy({ $0.isLetter || $0.isNumber }),
            name.contains(where: \.isLowercase), name.dropFirst().contains(where: \.isUppercase),
            name.first?.isUppercase == (style == "pascalcase")
      else { return nil }
    }
    return first
  }

  private static func valid(_ name: String) -> Bool {
    guard (3...80).contains(name.utf8.count), name.contains(where: \.isLetter),
          name.last?.isLetter == true || name.last?.isNumber == true,
          name.allSatisfy({ $0.isLetter || $0.isNumber || literal.contains($0) }),
          !name.contains(".."), !name.contains("//") else { return false }
    return name.first?.isLetter == true || name.hasPrefix("--") && name.dropFirst(2).first?.isLetter == true
  }

  private static func permitted(_ parts: [Part], from start: Int, through end: Int, name: String) -> Bool {
    // Do not change a substring of a longer spoken path or flag.
    if start > 0 && separators[parts[start-1].word] != nil { return false }
    if end + 1 < parts.count && separators[parts[end+1].word] != nil { return false }
    let phrase = parts[start...end]
    guard !phrase.contains(where: { protected.contains($0.word) }) else { return false }
    if phrase.count == 1 { return true }
    // Two successive quantities must not collapse into one number.
    guard !zip(phrase, phrase.dropFirst()).contains(where: {
      $0.word.last?.isNumber == true && $1.word.first?.isNumber == true
    }) else { return false }
    if name.allSatisfy(\.isUppercase) {
      // The acronym "API" cannot be inferred from "a pi".
      return phrase.allSatisfy { $0.word.count == 1 }
    }
    if !name.contains(where: literal.contains) {
      // Join ordinary words only at camel-case or digit boundaries.
      var boundary = 0
      let letters = Array(name)
      for part in phrase.dropLast() {
        boundary += part.word.count
        guard boundary < letters.count else { return false }
        let next = letters[boundary]
        if !next.isUppercase && !next.isNumber { return false }
      }
    }
    return true
  }
}
