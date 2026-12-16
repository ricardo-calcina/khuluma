import Foundation

/// Temporary spelling evidence from the focused window, local to one dictation.
public enum ScreenNames: Sendable {
  public struct Name: Sendable, Equatable {
    public let text: String
    public let count: Int
  }

  // ContextHints already excludes common words and most interface labels.
  private static let excluded = ContextHints.commonWords.union(ContextHints.everydayCaps).union([
    "recent", "sidebar", "settings", "window", "debug", "fixme", "trace",
    "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
    "january", "february", "march", "april", "may", "june", "july", "august",
    "september", "october", "november", "december",
  ])

  /// Candidate names in whole-window text, most frequent first, then first appearance.
  /// With `isKnownWord`, plain Title-case dictionary words ("Launch", "Pilot")
  /// never count, so a window's labels can't crowd out its names, and a
  /// Title-case word that opens a line or sentence (a sidebar title such as
  /// "Telnyx pricing") counts when it isn't one. Without it, sentence-opening
  /// Title-case words never count.
  /// Only letters-only words of 4–32 letters can be names here: identifiers,
  /// acronyms and numbers are ContextHints' job and would only take places.
  public static func extract(from text: String, limit: Int = 64,
                             isKnownWord: ((String) -> Bool)? = nil) -> [Name] {
    guard limit > 0 else { return [] }
    struct Entry {
      var spelling: String
      var count = 0
      var qualified = false
    }
    var slots: [String: Int] = [:]
    var entries: [Entry] = []
    // Repeated labels and prose need classification only once per spelling.
    var classified: [String: Int] = [:]
    for token in ContextHints.scan(text) {
      let word = token.text
      if let index = classified[word] {
        if index >= 0 { entries[index].count += 1 }
        continue
      }
      guard (4...32).contains(word.count), word.allSatisfy(\.isLetter) else {
        classified[word] = -1
        continue
      }
      let key = word.lowercased()
      guard !excluded.contains(key) else {
        classified[word] = -1
        continue
      }
      let index = slots[key] ?? entries.count
      if index == entries.count {
        slots[key] = index
        entries.append(Entry(spelling: word))
      }
      entries[index].count += 1
      let qualifies: Bool
      if ContextHints.isTitleWord(word) {
        if let isKnownWord {
          guard !isKnownWord(key) else {
            classified[word] = -1
            continue
          }
        } else {
          guard !token.atSentenceStart else { continue }
        }
        qualifies = true
      } else {
        qualifies = ContextHints.isIdentifierLike(word)
      }
      // The name is written as a qualifying occurrence spells it, never as a
      // lowercase mention ("telnyx api"), and a mixed-case spelling wins over
      // a logo or heading in capitals ("TELNYX").
      if qualifies, !entries[index].qualified || (isAllCaps(entries[index].spelling) && !isAllCaps(word)) {
        entries[index].spelling = word
        entries[index].qualified = true
      }
      classified[word] = index
    }
    // Stable sort retains the first occurrence, even if it preceded qualification.
    return entries.filter(\.qualified).sorted { $0.count > $1.count }.prefix(limit)
      .map { Name(text: $0.spelling, count: $0.count) }
  }

  /// Respells transcript words that are a near-miss of an on-screen name.
  public static func respell(
    _ text: String, names: [Name], isKnownWord: (String) -> Bool
  ) -> (text: String, applied: Int) {
    var candidates: [SoundKey: [String]] = [:]
    // How often the screen shows each spelling, to settle a heard word that is
    // itself on screen: a chat can show the user's own misheard "Telnix" beside
    // the replies' "Telnyx".
    var shown: [String: Int] = [:]
    for name in names { shown[name.text.lowercased(), default: 0] += name.count }
    var rejected = Set<String>()
    for name in names {
      let word = name.text
      // A name in capitals only ("TELNYX" in a heading or logo) never becomes
      // a respelling; a single mention counts only for CamelCase ("OpenCode").
      guard (4...32).contains(word.count), word.allSatisfy(\.isLetter), word.contains(where: \.isLowercase),
            name.count >= 2 || (name.count == 1 && word.dropFirst().contains(where: \.isUppercase))
      else { continue }
      let sound = SoundKey(word)
      guard !sound.consonants.isEmpty else { continue }
      candidates[sound, default: []].append(word)
    }
    guard !candidates.isEmpty else { return (text, 0) }

    let initials = Set(candidates.values.flatMap { $0 }.compactMap { $0.first?.uppercased() })
    var corrections: [String: String] = [:]
    let chars = Array(text)
    var startSentence = true
    var previousCapital = false
    var previousEnd: Int?
    var result: [Character] = []
    result.reserveCapacity(chars.count)
    var applied = 0
    var copied = 0
    var i = 0
    func isWordCharacter(_ c: Character) -> Bool {
      guard let byte = c.asciiValue else { return c.isLetter || c.isNumber }
      switch byte {
      case 65...90, 97...122, 48...57: return true
      default: return false
      }
    }
    while i < chars.count {
      let first = chars[i]
      guard isWordCharacter(first) else {
        if first.isNewline || ContextHints.isSentenceEnd(first) { startSentence = true }
        i += 1
        continue
      }
      let start = i
      while i < chars.count && isWordCharacter(chars[i]) { i += 1 }
      // A title run ("read The Telnix Story") blocks a word; a capital that
      // opened the sentence or sits across punctuation ("Okay, Telnix") does not.
      let joinedToPrevious = previousEnd.map { end in
        end < start && chars[end..<start].allSatisfy { $0.isWhitespace && !$0.isNewline }
      } ?? false
      let eligible = first.isUppercase && !startSentence && !(previousCapital && joinedToPrevious)
      previousCapital = first.isUppercase && !startSentence && !(first == "I" && i == start + 1)
      startSentence = false
      let end = i
      if i + 1 < chars.count, chars[i] == "'" || chars[i] == "’", chars[i + 1] == "s",
         i + 2 == chars.count || !(chars[i + 2].isLetter || chars[i + 2].isNumber) {
        i += 2
      }
      previousEnd = i
      // Only a plain Title-case word is a guess: "WezTerm" or "iPhone" was
      // spelled on purpose (often by Vocabulary) and is never rewritten.
      guard eligible, end - start <= 34, initials.contains(first.uppercased()),
            chars[start..<end].allSatisfy(\.isLetter),
            chars[(start + 1)..<end].allSatisfy(\.isLowercase),
            !locked(chars, start: start, end: i) else { continue }
      let lower = String(chars[start..<end]).lowercased()
      guard !rejected.contains(lower) else { continue }
      let replacement: String
      if let cached = corrections[lower] {
        replacement = cached
      } else {
        // A spelling the screen also shows is replaced only when the name
        // outnumbers it at least two to one there.
        guard !ContextHints.commonWords.contains(lower),
              let matches = candidates[SoundKey(lower)]?.filter({ $0.lowercased() != lower }),
              let match = closest(lower, in: matches), !isKnownWord(lower),
              shown[lower].map({ shown[match.lowercased(), default: 0] >= 2 * $0 }) ?? true else {
          rejected.insert(lower)
          continue
        }
        corrections[lower] = match
        replacement = match
      }
      result.append(contentsOf: chars[copied..<start])
      result.append(contentsOf: replacement)
      copied = end // Leave any possessive in the original text.
      applied += 1
    }
    guard applied > 0 else { return (text, 0) }
    result.append(contentsOf: chars[copied...])
    return (String(result), applied)
  }

  private static func isAllCaps(_ word: String) -> Bool {
    word.contains(where: \.isLetter) && !word.contains(where: \.isLowercase)
  }

  private static let joiners: Set<Character> = Set("/\\@_-#=+&~")

  private static func locked(_ chars: [Character], start: Int, end: Int) -> Bool {
    if start > 0 {
      let before = chars[start - 1]
      if joiners.contains(before) || before == "." { return true }
      if "'’".contains(before), start > 1, chars[start - 2].isLetter { return true }
    }
    guard end < chars.count else { return false }
    if joiners.contains(chars[end]) { return true }
    return end + 1 < chars.count && ".'’:?".contains(chars[end])
      && (chars[end + 1].isLetter || chars[end + 1].isNumber)
  }

  private static func closest(_ word: String, in names: [String]) -> String? {
    let heard = Array(word)
    var best: String?
    var distance = 3
    for name in names {
      let target = Array(name.lowercased())
      let limit = target.count <= 6 ? 1 : 2
      guard heard.first == target.first, abs(heard.count - target.count) <= limit else { continue }
      let edits = editDistance(heard, target)
      guard edits <= limit, edits <= distance else { continue }
      best = edits == distance ? nil : name
      distance = edits
    }
    return best
  }

  // Damerau–Levenshtein. Last matching row and column also handle an insertion
  // or deletion between transposed letters. Inputs are bounded to 34 × 32.
  static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
    var d = Array(repeating: Array(0...b.count), count: a.count + 1)
    var lastRow: [Character: Int] = [:]
    for i in a.indices {
      d[i + 1][0] = i + 1
      var lastColumn: Int?
      for j in b.indices {
        var cost = min(d[i][j + 1] + 1, d[i + 1][j] + 1, d[i][j] + (a[i] == b[j] ? 0 : 1))
        if let row = lastRow[b[j]], let column = lastColumn {
          cost = min(cost, d[row][column] + (i - row) + (j - column) - 1)
        }
        if a[i] == b[j] { lastColumn = j }
        d[i + 1][j + 1] = cost
      }
      lastRow[a[i]] = i
    }
    return d[a.count][b.count]
  }
}

extension ScreenNames {
  // Ported from Hex (MIT), src/dictation/sound_alike.rs.
  struct SoundKey: Hashable {
    let consonants: String
    let firstVowel: String
    let endsOnVowel: Bool
    let syllables: Int

    init(_ word: String) {
      var letters: [Character] = []
      for scalar in word.decomposedStringWithCompatibilityMapping.unicodeScalars {
        switch scalar {
        case "ß": letters += ["s", "s"]
        case "æ", "Æ": letters += ["a", "e"]
        case "œ", "Œ": letters += ["o", "e"]
        case "ø", "Ø": letters.append("o")
        case "ł", "Ł": letters.append("l")
        case "đ", "Đ": letters.append("d")
        case "þ", "Þ": letters += ["t", "h"]
        case "ı": letters.append("i")
        default:
          if scalar.isASCII, Character(scalar).isLetter {
            letters.append(Character(scalar.properties.lowercaseMapping))
          }
        }
      }
      consonants = Self.consonants(letters)
      func vowel(_ i: Int) -> Bool { "aeiou".contains(letters[i]) }
      func vowelish(_ i: Int) -> Bool { vowel(i) || (i > 0 && letters[i] == "y") }
      let start = letters.indices.first(where: vowelish) ?? letters.count
      let group = (start..<letters.count).prefix(while: vowelish)
      firstVowel = Self.vowelSound(String(group.prefix(2).map { letters[$0] }))
      var n = letters.count
      if n > 2, letters.last == "h", vowel(n - 2) { n -= 1 }
      endsOnVowel = n > 0 && ("aiouy".contains(letters[n - 1])
        || (letters[n - 1] == "e" && n > 1 && vowel(n - 2)))
      var groups = 0
      for i in 0..<n where vowelish(i) && (i == 0 || !vowelish(i - 1)) { groups += 1 }
      if n > 2, letters[n - 1] == "e", !vowel(n - 2), groups > 1 { groups -= 1 }
      syllables = groups
    }

    private static func vowelSound(_ group: String) -> String {
      // Unlisted pairs fall back to their first vowel.
      switch group {
      case "oa", "oe", "au", "aw": return "o"
      case "oi", "oy": return "oi"
      case "ou", "ow": return "ou"
      case "oo": return "u"
      default: return group.first == "y" ? "i" : String(group.prefix(1))
      }
    }

    private static func consonants(_ letters: [Character]) -> String {
      var input = letters
      switch String(input.prefix(2)) {
      case "kn", "gn", "pn", "ae", "wr": input.removeFirst()
      default: break
      }
      if input.first == "x" { input[0] = "s" }
      if input.starts(with: ["w", "h"]) { input.remove(at: 1) }
      var w: [Character] = []
      for c in input where c == "c" || c != w.last { w.append(c) }
      func at(_ i: Int) -> Character { w.indices.contains(i) ? w[i] : " " }
      func vowel(_ c: Character) -> Bool { "aeiouy".contains(c) }
      func soft(_ c: Character) -> Bool { "eiy".contains(c) }
      var out = ""
      func emit(_ c: Character) { if out.last != c { out.append(c) } }
      for (i, c) in w.enumerated() {
        let prev = at(i - 1), next = at(i + 1), after = at(i + 2)
        if "aeiou".contains(c) || (c == "y" && i > 0) {
          if i == 0 { emit(c) }
          continue
        }
        let iaOrIo = next == "i" && (after == "a" || after == "o")
        switch c {
        case "b":
          if prev != "m" || i != w.count - 1 { emit("b") }
        case "c":
          if next == "h" { emit(prev == "s" || after == "r" ? "k" : "x") }
          else if next == "i" && after == "a" { emit("x") }
          else if !soft(next) { emit("k") }
          else if prev != "s" { emit("s") }
        case "d": emit(next == "g" && soft(after) ? "j" : "d")
        case "g":
          if next == "h" && i + 2 < w.count && !vowel(after) { continue }
          if next == "n" && i + 2 == w.count { continue }
          if prev == "d" && soft(next) { continue }
          emit(soft(next) ? "j" : "g")
        case "h":
          if !"cspgt".contains(prev) && (i == 0 || vowel(next)) { emit("h") }
        case "k":
          if prev != "c" { emit("k") }
        case "p": emit(next == "h" ? "f" : "p")
        case "q": emit("k")
        case "s": emit(next == "h" || iaOrIo ? "x" : "s")
        case "t":
          if iaOrIo { emit("x") }
          else if next == "h" { emit("0") }
          else if next != "c" || after != "h" { emit("t") }
        case "w", "y":
          if vowel(next) { emit(c) }
        case "x": emit("k"); emit("s")
        case "z": emit("s")
        default: emit(c)
        }
      }
      return out
    }
  }
}
