import Foundation

/// Compares a prompt with a second recognizer's reading of the same take, so
/// the speaker can pick one disputed wording and hear it again.
///
/// Nothing is applied automatically. Differences are limited to wording:
/// punctuation, capitalisation in prose, fillers, stutters, deliberate repeats,
/// spacing of compounds and spelled-out numbers are not offered. When timed
/// words from the primary recognizer are given, wording that cleanup or a voice
/// edit removed is never offered back, and replay ranges are filled only where
/// the alignment is unambiguous.
public struct PromptComparison: Sendable {
  public struct TimedWord: Sendable, Equatable {
    public let text: String
    public let startMs: Int
    public let endMs: Int

    public init(text: String, startMs: Int, endMs: Int) {
      self.text = text
      self.startMs = startMs
      self.endMs = endMs
    }
  }

  public struct Difference: Identifiable, Equatable, Sendable {
    public let id: Int
    /// The prompt's wording, empty when the alternative adds words.
    public let original: String
    /// What accepting writes in its place, empty when the alternative drops words.
    public let replacement: String
    /// A few surrounding words from the prompt, to find the spot.
    public let context: String
    /// Negations, numbers, code, and command words such as "wait" or "stop".
    public let isCritical: Bool
    public let startMs: Int?
    public let endMs: Int?
  }

  public let differences: [Difference]
  private let primary: String
  private let edits: [Edit]
  private let timing: Timing
  private let wordRanges: [NSRange]

  public init(primary: String, alternative: String, timedWords: [TimedWord] = []) {
    self.primary = primary
    let p = Self.tokens(primary) ?? []
    let timing = Timing(prompt: p, words: timedWords)
    self.timing = timing
    wordRanges = timedWords.isEmpty ? [] : p.map { NSRange($0.core.startIndex..<$0.core.endIndex, in: primary) }

    var found: [Difference] = [], edits: [Edit] = []
    let a = Self.tokens(alternative) ?? []
    if let pairs = Self.pairs(p, a), Self.related(pairs.count, p.count, a.count) {
      let changes = Self.hunks(pairs, p.count, a.count)
      // A late "don't" must survive the display limit on a long take.
      let critical = changes.filter { (p[$0.0] + a[$0.1]).contains(where: \.isCritical) }
      let ordinary = changes.filter { !(p[$0.0] + a[$0.1]).contains(where: \.isCritical) }
      for (pr, ar) in (changes.count > Self.maxDifferences ? critical + ordinary : changes)
      where found.count < Self.maxDifferences {
        guard !Self.isNoise(p, pr, a, ar), !timing.removedByCleanup(a[ar], around: pr) else { continue }
        let (original, replacement, edit) = Self.change(primary, p, pr, alternative, a, ar)
        let range = timing.range(pr)
        found.append(Difference(
          id: found.count, original: original, replacement: replacement,
          context: Self.context(primary, p, pr),
          isCritical: (p[pr] + a[ar]).contains(where: \.isCritical),
          startMs: range?.0, endMs: range?.1))
        edits.append(edit)
      }
    }
    differences = found
    self.edits = edits
  }

  /// The prompt with one difference accepted, or nil when `current` is no
  /// longer the compared prompt or the difference is not one of these.
  public func applying(_ difference: Difference, to current: String) -> String? {
    guard current.utf8.elementsEqual(primary.utf8), differences.indices.contains(difference.id),
          differences[difference.id] == difference else { return nil }
    let edit = edits[difference.id], utf8 = primary.utf8
    var text = primary
    text.replaceSubrange(
      utf8.index(utf8.startIndex, offsetBy: edit.start)..<utf8.index(utf8.startIndex, offsetBy: edit.end),
      with: edit.text)
    return text
  }

  /// The prompt's spelling of timed word `index`, or nil when it was removed
  /// by cleanup or cannot be placed in the prompt unambiguously.
  public func wordLabel(at index: Int) -> String? { timing.labels[index] }

  /// Map a selection in the original prompt to one consecutive stretch of
  /// audio. Do not cross a word removed by cleanup or a broken time span.
  public func playback(for selection: NSRange) -> ClosedRange<Int>? {
    guard selection.location >= 0, selection.length > 0,
          selection.length <= primary.utf16.count,
          selection.location <= primary.utf16.count - selection.length,
          let first = wordRanges.firstIndex(where: { NSIntersectionRange($0, selection).length > 0 }),
          let last = wordRanges.lastIndex(where: { NSIntersectionRange($0, selection).length > 0 }),
          let (start, end) = timing.range(first..<(last + 1)) else { return nil }
    return start...end
  }

  /// UTF-16 range in the editor for a timed recogniser word. A word with
  /// no unambiguous match in the finished prompt has no selectable range.
  public func selection(forTimedWord index: Int) -> NSRange? {
    guard let i = timing.promptIndex(for: index), wordRanges.indices.contains(i) else { return nil }
    return wordRanges[i]
  }

  /// Return a quote in this prompt aligned to an audible event. Keep the
  /// text and the audio alignment together so a stale editor can't be used.
  public func anchor(for event: ClosedRange<Int>, pause: Bool = false) -> PromptAnchor? {
    PromptAnchor.find(event, pause: pause, text: primary, words: timing.words, timing: self)
  }

  /// Keep suggested phrases bound to the wording that was aligned.
  public func feelingPhrases() -> [PromptFeeling.Phrase] {
    PromptFeeling.phrases(in: primary, timing: self, wordCount: timing.words.count)
  }

  // MARK: - Limits

  private static let maxBytes = 200_000
  private static let maxTokens = 5_000
  /// Words left after trimming the shared start and end; bounds the diff's memory.
  private static let maxMiddle = 800
  private static let maxHunkWords = 24
  private static let maxDifferences = 32

  private struct Edit: Sendable { let start: Int, end: Int, text: String }

  // MARK: - Words

  private struct Token: Sendable {
    let whole: Substring
    let core: Substring
    let fold: String
    let isCode: Bool

    init?(_ whole: Substring) {
      var lo = whole.startIndex, hi = whole.endIndex
      while lo < hi, Token.edge.contains(whole[lo]) {
        let next = whole.index(after: lo)
        // Preserve .5, .env, ../src and != even inside quotes.
        if next < hi {
          if whole[lo] == ".", whole[next].isLetter || whole[next].isNumber ||
            whole[next...].hasPrefix("./") || whole[next] == "/" { break }
          if whole[lo] == "!", whole[next] == "=" { break }
        }
        lo = next
      }
      while lo < hi {
        let last = whole.index(before: hi), c = whole[last]
        guard Token.edge.contains(c) else { break }
        if let opener = Token.openers[c], whole[whole.index(after: lo)..<last].contains(opener) { break }
        hi = last
      }
      guard lo < hi else { return nil }
      self.whole = whole
      core = whole[lo..<hi]
      fold = core.lowercased().replacingOccurrences(of: "’", with: "'")
      isCode = Token.looksLikeCode(core)
    }

    var trailing: Substring { whole[core.endIndex...] }

    var isCritical: Bool {
      isCode || core.contains(where: \.isNumber) || Token.criticalWords.contains(fold)
        || Token.numberWords.contains(fold) || fold.hasSuffix("n't")
    }

    static func same(_ x: Token, _ y: Token) -> Bool {
      x.fold == y.fold && (!(x.isCode && y.isCode) || x.core == y.core)
    }

    private static func looksLikeCode(_ word: Substring) -> Bool {
      var letter = false, digit = false, lower = false, upper = 0
      for c in word {
        if codeMarks.contains(c) || (c.isUppercase && lower) { return true }
        lower = lower || c.isLowercase
        upper += c.isUppercase ? 1 : 0
        letter = letter || c.isLetter
        digit = digit || c.isNumber
      }
      return (letter && digit) || (upper > 1 && lower) || word.hasPrefix("-")
    }

    static let edge: Set<Character> = [
      ".", ",", ";", ":", "!", "?", "…", "\"", "`", "“", "”", "„", "‘", "’", "'", "(", ")", "[", "]",
      "{", "}", "«", "»", "‹", "›", "¿", "¡", "—", "–", "。", "，", "、", "！", "？", "；", "：",
    ]
    static let openers: [Character: Character] = [")": "(", "]": "[", "}": "{"]
    static let codeMarks: Set<Character> = [
      "_", "/", "\\", ".", "(", ")", "[", "]", "{", "}", "<", ">", "=", ":", "@", "#", "$", "`",
      "|", "~", "^", "&", "+",
    ]
    static let criticalWords: Set<String> = [
      "not", "no", "never", "nor", "none", "nothing", "nobody", "nowhere", "neither", "without",
      "cannot", "dont", "cant", "wont", "isnt", "doesnt", "didnt", "shouldnt", "wouldnt",
      "couldnt", "arent", "wasnt", "werent", "hasnt", "havent", "aint", "wait", "stop", "cancel",
      "undo", "delete", "remove", "revert", "reset", "drop", "kill", "abort", "hold", "pause",
      "skip", "only", "always", "force", "rm", "avoid", "except", "unless", "until", "keep",
      "send", "save", "push", "commit", "merge", "publish", "ship", "release", "install", "deploy",
      "enable", "disable", "approve", "reject", "replace", "overwrite", "allow", "deny",
    ]
    static let numberWords: Set<String> = [
      "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
      "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen",
      "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety",
      "hundred", "thousand", "million",
    ]
  }

  private static func tokens(_ text: String) -> [Token]? {
    guard text.utf8.count <= maxBytes else { return nil }
    var found: [Token] = []
    var i = text.startIndex
    while i < text.endIndex {
      guard !text[i].isWhitespace else { i = text.index(after: i); continue }
      var j = i
      while j < text.endIndex, !text[j].isWhitespace { j = text.index(after: j) }
      if let token = Token(text[i..<j]) {
        found.append(token)
        guard found.count <= maxTokens else { return nil }
      }
      i = j
    }
    return found
  }

  // MARK: - Alignment

  private typealias Pair = (x: Int, y: Int)

  /// Partition long takes at an unambiguous shared phrase near the middle.
  /// A noisy middle with no such phrase cannot be aligned reliably.
  private static func anchor(_ x: [Token], _ y: [Token]) -> Pair? {
    func phrases(_ tokens: [Token]) -> [[String]: Int] {
      var positions = [[String]: Int]()
      guard tokens.count >= 6 else { return positions }
      for i in 0...(tokens.count - 6) {
        let key = tokens[i..<(i + 6)].map(\.fold)
        positions[key] = positions[key] == nil ? i : -1
      }
      return positions
    }
    let left = phrases(x), right = phrases(y)
    var best: Pair?
    var distance = Int.max
    for (phrase, i) in left where i >= x.count / 4 && i < 3 * x.count / 4 {
      guard let j = right[phrase], j >= y.count / 4, j < 3 * y.count / 4,
            (0..<6).allSatisfy({ Token.same(x[i + $0], y[j + $0]) }) else { continue }
      let score = abs(i - x.count / 2) + abs(j - y.count / 2)
      if score < distance || (score == distance && i < (best?.x ?? .max)) {
        best = (i, j)
        distance = score
      }
    }
    return best
  }

  /// Each call to CollectionDifference has a bounded middle.
  private static func pairs(_ x: [Token], _ y: [Token]) -> [Pair]? {
    var head = 0, tail = 0
    while head < x.count, head < y.count, Token.same(x[head], y[head]) { head += 1 }
    while tail < x.count - head, tail < y.count - head,
          Token.same(x[x.count - 1 - tail], y[y.count - 1 - tail]) { tail += 1 }
    let midX = Array(x[head..<(x.count - tail)]), midY = Array(y[head..<(y.count - tail)])
    if midX.count > maxMiddle || midY.count > maxMiddle {
      guard let a = anchor(midX, midY),
            let first = pairs(Array(midX.prefix(a.x)), Array(midY.prefix(a.y))),
            let last = pairs(Array(midX.dropFirst(a.x + 6)), Array(midY.dropFirst(a.y + 6)))
      else { return nil }
      var result: [Pair] = (0..<head).map { ($0, $0) }
      result += first.map { (head + $0.x, head + $0.y) }
      for i in 0..<6 { result.append((head + a.x + i, head + a.y + i)) }
      result += last.map { (head + a.x + 6 + $0.x, head + a.y + 6 + $0.y) }
      result += (0..<tail).map { (x.count - tail + $0, y.count - tail + $0) }
      return result
    }

    var removed = Set<Int>(), inserted = Set<Int>()
    for change in midY.difference(from: midX, by: Token.same) {
      switch change {
      case .remove(let offset, _, _): removed.insert(offset)
      case .insert(let offset, _, _): inserted.insert(offset)
      }
    }
    var result: [Pair] = (0..<head).map { ($0, $0) }
    var i = 0, j = 0
    while i < midX.count, j < midY.count {
      if removed.contains(i) { i += 1 }
      else if inserted.contains(j) { j += 1 }
      else { result.append((head + i, head + j)); i += 1; j += 1 }
    }
    result += (0..<tail).map { (x.count - tail + $0, y.count - tail + $0) }
    return result
  }

  /// Unrelated readings, or a recognizer that failed, produce no differences.
  private static func related(_ matched: Int, _ xCount: Int, _ yCount: Int) -> Bool {
    let longer = max(xCount, yCount), shorter = min(xCount, yCount)
    return shorter > 0 && (longer < 6 || (matched * 2 >= shorter && matched * 3 >= longer))
  }

  private static func hunks(_ pairs: [Pair], _ xCount: Int, _ yCount: Int) -> [(Range<Int>, Range<Int>)] {
    var found: [(Range<Int>, Range<Int>)] = []
    var previous: Pair = (-1, -1)
    for next in pairs + [(xCount, yCount)] {
      let xs = (previous.x + 1)..<next.x, ys = (previous.y + 1)..<next.y
      if !(xs.isEmpty && ys.isEmpty), xs.count <= maxHunkWords, ys.count <= maxHunkWords {
        found.append((xs, ys))
      }
      previous = next
    }
    return found
  }

  // MARK: - Noise

  private static let fillers: Set<String> = [
    "um", "umm", "uh", "uhh", "uhm", "erm", "er", "ah", "hm", "hmm", "mm", "mhm",
  ]
  private static let spokenSymbols: [String: String] = [
    "dot": ".", "slash": "/", "dash": "-", "hyphen": "-", "underscore": "_", "at": "@", "colon": ":",
  ]

  private static func isNoise(_ p: [Token], _ pr: Range<Int>, _ a: [Token], _ ar: Range<Int>) -> Bool {
    let ours = p[pr], theirs = a[ar]
    if ours.isEmpty || theirs.isEmpty {
      let (side, range) = ours.isEmpty ? (a, ar) : (p, pr)
      return side[range].allSatisfy { fillers.contains($0.fold) } || repeatsNeighbour(side, range)
    }
    if ours.count == theirs.count, zip(ours, theirs).allSatisfy({ masks($1, $0) || sameFormatting($0, $1) }) {
      return true
    }
    if let n = number(ours), n == number(theirs) || speaks(n, theirs) { return true }
    if let n = number(theirs), speaks(n, ours) { return true }
    guard ours.count != theirs.count else { return false }
    // Combining digits, signs or flags can change a command. Only
    // ignore a spoken separator when it matches the literal one.
    let both = ours + theirs
    if both.contains(where: { $0.core.first == "-" || $0.core.contains(where: \.isNumber) }) {
      return both.contains { spokenSymbols[$0.fold] != nil } &&
        joined(ours, keepDashes: true) == joined(theirs, keepDashes: true)
    }
    return joined(ours) == joined(theirs)
  }

  /// A stutter cleanup removed, or a deliberate repeat the speaker kept:
  /// the words repeat the phrase, or the single word, right beside them.
  private static func repeatsNeighbour(_ side: [Token], _ range: Range<Int>) -> Bool {
    let n = range.count, words = side[range]
    let phrases = [(range.lowerBound - n)..<range.lowerBound, range.upperBound..<(range.upperBound + n)]
    let neighbours = [(range.lowerBound - 1)..<range.lowerBound, range.upperBound..<(range.upperBound + 1)]
    return phrases.contains { r in
      r.lowerBound >= 0 && r.upperBound <= side.count && zip(side[r], words).allSatisfy { Token.same($0, $1) }
    } || neighbours.contains { r in
      r.lowerBound >= 0 && r.upperBound <= side.count && words.allSatisfy { Token.same($0, side[r.lowerBound]) }
    }
  }

  /// An alternative that only censors the prompt's word adds nothing.
  private static func masks(_ censored: Token, _ word: Token) -> Bool {
    let x = Array(censored.fold), y = Array(word.fold)
    return x.contains("*") && x.count == y.count && zip(x, y).allSatisfy { $0 == $1 || $0 == "*" }
  }

  /// Stripping every symbol would hide 1.5 vs 15, or C# vs C++.
  /// Suppress recognisable formatting while preserving ambiguous
  /// contractions like "we'll" and "well" for review.
  private static func sameFormatting(_ x: Token, _ y: Token) -> Bool {
    if x.fold == y.fold { return Token.same(x, y) }
    if x.fold == y.fold + "()" || y.fold == x.fold + "()" { return true }
    let contracted = x.fold.contains("'") ? x.fold : y.fold
    let plain = x.fold.contains("'") ? y.fold : x.fold
    return contracted.hasSuffix("n't") && !["cant", "wont"].contains(plain)
      && contracted.replacingOccurrences(of: "'", with: "") == plain
  }

  private static func joined(_ words: ArraySlice<Token>, keepDashes: Bool = false) -> String {
    let literal = words.map { spokenSymbols[$0.fold] ?? $0.fold }.joined()
    return keepDashes ? literal : literal.replacingOccurrences(of: "-", with: "")
  }

  private static func number(_ words: ArraySlice<Token>) -> Int? {
    guard words.count == 1, let word = words.first?.core, word.utf8.count <= 11 else { return nil }
    let groups = word.split(separator: ",", omittingEmptySubsequences: false)
    guard groups.count == 1 || ((1...3).contains(groups[0].count) &&
      groups.dropFirst().allSatisfy({ $0.count == 3 })) else { return nil }
    let digits = groups.joined()
    guard digits.count <= 9, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
          digits.count == 1 || digits.first != "0" else { return nil }
    return Int(digits)
  }

  /// Compare the canonical cardinal to what was spoken. Summing
  /// individual digits would equate "one two" with 3.
  private static func speaks(_ n: Int, _ words: ArraySlice<Token>) -> Bool {
    guard words.count <= 12, let first = words.first?.fold,
          Token.numberWords.contains(String(first.prefix { $0 != "-" })) else { return false }
    let spoken = words.map(\.fold).joined(separator: " ").replacingOccurrences(of: "-", with: " ")
    let formatter = NumberFormatter()
    formatter.numberStyle = .spellOut
    formatter.locale = Locale(identifier: "en_GB")
    guard let text = formatter.string(from: NSNumber(value: n)) else { return false }
    let cardinal = text.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: ",", with: "")
    func normalized(_ s: String) -> String {
      ["hundred", "thousand", "million"].reduce(s) {
        $0.replacingOccurrences(of: $1 + " and ", with: $1 + " ")
      }
    }
    return normalized(spoken) == normalized(cardinal)
  }

  // MARK: - Accepting

  /// The visible wording on both sides and the edit that accepts it. A change
  /// that adds or drops the first word of a sentence takes the next word with
  /// it, so capitalisation stays right.
  private static func change(
    _ primary: String, _ p: [Token], _ pr: Range<Int>,
    _ alternative: String, _ a: [Token], _ ar: Range<Int>
  ) -> (String, String, Edit) {
    var pr = pr, ar = ar
    // Words added after the last word open a sentence only if the alternative says so.
    let appending = pr.lowerBound == p.count && !p.isEmpty
    let opensSentence = appending && !ar.isEmpty
      ? startsSentence(alternative, a, ar.lowerBound) : startsSentence(primary, p, pr.lowerBound)
    if (pr.isEmpty || ar.isEmpty), opensSentence, pr.upperBound < p.count, ar.upperBound < a.count {
      pr = pr.lowerBound..<(pr.upperBound + 1)
      ar = ar.lowerBound..<(ar.upperBound + 1)
    }
    let original = pr.isEmpty ? "" : collapse(primary[p[pr.first!].core.startIndex..<p[pr.last!].core.endIndex])
    var replacement = ""
    if let first = ar.first, let last = ar.last {
      let end = appending && opensSentence ? a[last].whole.endIndex : a[last].core.endIndex
      replacement = recase(
        collapse(alternative[a[first].core.startIndex..<end]), word: a[first],
        opensSentence: opensSentence, theirsOpens: startsSentence(alternative, a, first),
        originalIsLower: original.first?.isLowercase ?? true)
    }

    let offset = { (i: String.Index) in primary.utf8.distance(from: primary.utf8.startIndex, to: i) }
    let edit: Edit
    if let first = pr.first, let last = pr.last, !replacement.isEmpty {
      edit = Edit(start: offset(p[first].core.startIndex), end: offset(p[last].core.endIndex), text: replacement)
    } else if let last = pr.last {
      if pr.lowerBound > 0 {
        let previous = p[pr.lowerBound - 1], tail = p[last].trailing
        let keep = tail.contains(where: { ".!?…。！？".contains($0) }) || previous.trailing.isEmpty
          ? tail : previous.trailing
        edit = Edit(start: offset(previous.core.endIndex), end: offset(p[last].whole.endIndex), text: String(keep))
      } else {
        edit = Edit(start: offset(p[0].whole.startIndex), end: offset(p[last].whole.endIndex), text: "")
      }
    } else if p.isEmpty {
      edit = Edit(start: 0, end: primary.utf8.count, text: replacement)
    } else if pr.lowerBound < p.count {
      let at = offset(p[pr.lowerBound].whole.startIndex)
      edit = Edit(start: at, end: at, text: replacement + " ")
    } else {
      let last = p[p.count - 1], at = offset(opensSentence ? last.whole.endIndex : last.core.endIndex)
      edit = Edit(start: at, end: at, text: " " + replacement)
    }
    return (original, replacement, edit)
  }

  private static func startsSentence(_ text: String, _ words: [Token], _ index: Int) -> Bool {
    guard index > 0 else { return true }
    let previous = words[index - 1]
    if index < words.count, text[previous.whole.endIndex..<words[index].whole.startIndex].contains("\n") {
      return true
    }
    let ending = previous.whole.last { !"\"”’')]»".contains($0) }
    return ending.map { ".!?…。！？".contains($0) } ?? false
  }

  private static func recase(
    _ text: String, word: Token, opensSentence: Bool, theirsOpens: Bool, originalIsLower: Bool
  ) -> String {
    guard let first = text.first, !word.isCode else { return text }
    if opensSentence, first.isLowercase { return first.uppercased() + text.dropFirst() }
    let shouting = word.core.count > 1 && word.core.allSatisfy { !$0.isLowercase }
    if !opensSentence, theirsOpens, first.isUppercase, originalIsLower, !shouting, word.fold != "i",
       !word.fold.hasPrefix("i'") {
      return first.lowercased() + text.dropFirst()
    }
    return text
  }

  private static func context(_ primary: String, _ p: [Token], _ pr: Range<Int>) -> String {
    guard !p.isEmpty else { return "" }
    let lo = max(0, pr.lowerBound - 3), hi = min(p.count, pr.upperBound + 3)
    guard lo < hi else { return "" }
    let words = collapse(primary[p[lo].whole.startIndex..<p[hi - 1].whole.endIndex])
    return (lo > 0 ? "…" : "") + words + (hi < p.count ? "…" : "")
  }

  private static func collapse(_ text: Substring) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  // MARK: - Timing

  /// Where the prompt's words sit among the primary recognizer's timed words.
  /// Only alignments that cannot shift onto another equal word are kept.
  private struct Timing: Sendable {
    var labels: [Int: String] = [:]
    private var timedOf: [Int?] = []
    private(set) var words: [TimedWord] = []
    private var folds: [String?] = []
    private var kept = Set<Int>()
    private var validTiming: [Bool] = []

    init(prompt p: [Token], words: [TimedWord]) {
      timedOf = Array(repeating: nil, count: p.count)
      guard !words.isEmpty, words.count <= PromptComparison.maxTokens else { return }
      let tokens = words.map { Token(Substring($0.text.trimmingCharacters(in: .whitespacesAndNewlines))) }
      let present = tokens.indices.filter { tokens[$0] != nil }
      let timed = present.map { tokens[$0]! }
      guard let pairs = PromptComparison.pairs(p, timed) else { return }
      self.words = words
      folds = tokens.map { $0?.fold }
      kept = Set(pairs.map { present[$0.y] })
      validTiming = words.indices.map { i in
        let w = words[i]
        return w.startMs >= 0 && w.endMs > w.startMs && w.endMs - w.startMs <= 15_000
          && (i == 0 || words[i - 1].startMs <= w.startMs)
          && (i == words.count - 1 || w.startMs <= words[i + 1].startMs)
      }

      // A run of consecutive pairs is unsafe where an unmatched equal word
      // lies between its neighbouring runs on either side.
      let matchedX = Set(pairs.map(\.x)), matchedY = Set(pairs.map(\.y))
      var start = 0
      while start < pairs.count {
        var end = start + 1
        while end < pairs.count, pairs[end].x == pairs[end - 1].x + 1, pairs[end].y == pairs[end - 1].y + 1 {
          end += 1
        }
        let lowX = start > 0 ? pairs[start - 1].x : -1, highX = end < pairs.count ? pairs[end].x : p.count
        let lowY = start > 0 ? pairs[start - 1].y : -1, highY = end < pairs.count ? pairs[end].y : timed.count
        let loose = Set(((lowX + 1)..<highX).filter { !matchedX.contains($0) }.map { p[$0].fold })
          .union(((lowY + 1)..<highY).filter { !matchedY.contains($0) }.map { timed[$0].fold })
        for pair in pairs[start..<end] where !loose.contains(p[pair.x].fold) {
          timedOf[pair.x] = present[pair.y]
          labels[present[pair.y]] = String(p[pair.x].core)
        }
        start = end
      }
    }

    func promptIndex(for index: Int) -> Int? {
      guard validTiming.indices.contains(index), validTiming[index] else { return nil }
      return timedOf.firstIndex(of: index)
    }

    /// Replay the prompt words, or their immediate neighbours for an insertion.
    func range(_ pr: Range<Int>) -> (Int, Int)? {
      let span = pr.isEmpty ? (pr.lowerBound - 1)...pr.lowerBound : pr.lowerBound...(pr.upperBound - 1)
      let indices = span.filter { timedOf.indices.contains($0) }.map { timedOf[$0] }
      guard !indices.isEmpty, indices.allSatisfy({ $0 != nil }) else { return nil }
      let timed = indices.map { $0! }
      guard zip(timed, timed.dropFirst()).allSatisfy({ $1 == $0 + 1 }),
            timed.allSatisfy({ validTiming[$0] }) else { return nil }
      let start = words[timed.first!].startMs, end = words[timed.last!].endMs
      return end > start && end - start <= 30_000 ? (start, end) : nil
    }

    /// Whether the alternative's words were spoken and then removed by cleanup
    /// or a voice edit between the prompt words around `pr`.
    func removedByCleanup(_ theirs: ArraySlice<Token>, around pr: Range<Int>) -> Bool {
      guard !words.isEmpty, !theirs.isEmpty else { return false }
      let low = timedOf[..<pr.lowerBound].last { $0 != nil }.flatMap { $0 } ?? -1
      let high = timedOf[pr.upperBound...].first { $0 != nil }.flatMap { $0 } ?? words.count
      guard low < high else { return false }
      let removed = Set(((low + 1)..<high).filter { !kept.contains($0) }.compactMap { folds[$0] })
      return theirs.contains { removed.contains($0.fold) }
    }
  }
}
