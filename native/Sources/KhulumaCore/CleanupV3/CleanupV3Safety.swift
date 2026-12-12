// Ported from anomalyco/hex (MIT License),
// ios/HEXMobile/CleanupV3/CleanupV3Safety.swift, dev @ 25604a4dbf566393253c96e5c40076bfb2849bc5.
// Copyright (c) 2026 Christopher Langton.
// Permission is hereby granted, free of charge, to any person obtaining a copy of this software
// and associated documentation files (the "Software"), to deal in the Software without
// restriction, including without limitation the rights to use, copy, modify, merge, publish,
// distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the
// Software is furnished to do so, subject to the following conditions: the above copyright
// notice and this permission notice shall be included in all copies or substantial portions of
// the Software. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A
// PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE
// LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
// OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS
// IN THE SOFTWARE.

import Foundation

/// Vocabulary protection shared with the schema-3 safety kernel (`src/dictation/cleanup/guard.rs`).
struct CleanupV3ProtectedTerms: Equatable, Sendable {
  private let terms: Set<String>
  fileprivate let protectsA: Bool

  init(_ rawTerms: [String] = []) {
    var collected: Set<String> = []
    var protectsA = false
    for phrase in rawTerms {
      for piece in phrase.split(whereSeparator: { $0.unicodeScalars.allSatisfy(\.properties.isWhitespace) }) {
        let normalized = Self.bare(String(piece))
        if normalized == "a" { protectsA = true }
        if normalized.unicodeScalars.count >= 2 {
          collected.insert(normalized)
        }
      }
    }
    self.terms = collected
    self.protectsA = protectsA
  }

  func contains(_ word: String) -> Bool {
    terms.contains(Self.bare(word))
  }

  static func bare(_ word: String) -> String {
    let lowered = word.lowercased().precomposedStringWithCanonicalMapping
    let scalars = Array(lowered.unicodeScalars)
    var start = 0
    while start < scalars.count {
      let ch = scalars[start]
      if isWordScalar(ch) || ch == "$" || ch == "#" { break }
      start += 1
    }
    var end = scalars.count
    while end > start {
      let ch = scalars[end - 1]
      if isWordScalar(ch) || ch == "%" { break }
      end -= 1
    }
    var view = String.UnicodeScalarView()
    view.append(contentsOf: scalars[start..<end])
    return String(view)
  }

  fileprivate static func isNumericScalar(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.properties.generalCategory {
    case .decimalNumber, .letterNumber, .otherNumber:
      true
    default:
      false
    }
  }

  fileprivate static func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
    scalar.properties.isAlphabetic || isNumericScalar(scalar) || scalar == "_"
  }
}

/// Permanent pure safety invariants (`src/dictation/cleanup/v2/safety.rs`).
enum CleanupV3Safety {
  private static let fullwidthPunct: Set<Unicode.Scalar> = [
    "。", "、", "，", "！", "？", "：", "；",
  ]
  private static let codeSurfaceMarks: Set<Unicode.Scalar> = [
    "@", "/", "\\", "_", "`", "-",
  ]
  private static let negations: Set<String> = [
    "no", "not", "never", "none", "nothing", "nobody", "cannot", "neither", "nor", "without",
  ]
  private static let quotativeLeft: Set<String> = [
    "am", "is", "are", "was", "were", "be", "been",
    "i'm", "he's", "she's", "it's", "we're", "they're", "you're",
    "say", "says", "said", "go", "goes", "went",
  ]
  private static let quotativeRight: Set<String> = [
    "i", "we", "you", "he", "she", "they", "it",
    "let's", "wait", "stop", "hey", "wow", "oh", "what", "why", "how",
  ]

  static func surfaceLocked(_ word: String) -> Bool {
    let scalars = Array(word.unicodeScalars)
    if scalars.contains(where: CleanupV3Atoms.cjk)
      || scalars.contains(where: { fullwidthPunct.contains($0) })
      || scalars.contains(where: { codeSurfaceMarks.contains($0) })
      || word.hasPrefix("--") {
      return true
    }
    let hasNumeric = scalars.contains(where: CleanupV3ProtectedTerms.isNumericScalar)
    if hasNumeric {
      let normalized = CleanupV3ITN.norm(word)
      let allAsciiDigits = normalized.unicodeScalars.allSatisfy { $0.value >= 0x30 && $0.value <= 0x39 }
      if !allAsciiDigits {
        return true
      }
    }
    if zip(scalars, scalars.dropFirst()).contains(where: { $0.properties.isLowercase && $1.properties.isUppercase }) {
      return true
    }
    if word.contains(".") {
      let alnumParts = word.split(separator: ".", omittingEmptySubsequences: false).filter { part in
        part.unicodeScalars.contains {
          $0.properties.isAlphabetic || CleanupV3ProtectedTerms.isNumericScalar($0)
        }
      }
      if alnumParts.count > 1 {
        return true
      }
    }
    return false
  }

  static func caseLocked(_ word: String) -> Bool {
    surfaceLocked(word) || word.unicodeScalars.contains(where: CleanupV3ProtectedTerms.isNumericScalar)
  }

  private static func isProtected(_ word: String, terms: CleanupV3ProtectedTerms) -> Bool {
    let bare = CleanupV3ITN.norm(word).replacingOccurrences(of: "\u{2019}", with: "'")
    return terms.contains(word)
      || caseLocked(word)
      || word.unicodeScalars.contains(where: CleanupV3Atoms.cjk)
      || word.contains("-")
      || negations.contains(bare)
      || bare.hasSuffix("n't")
  }

  private static func isQuotative(_ words: [String], at index: Int) -> Bool {
    guard index > 0, index + 1 < words.count, CleanupV3ITN.norm(words[index]) == "like" else {
      return false
    }
    let left = CleanupV3ITN.norm(words[index - 1]).replacingOccurrences(of: "\u{2019}", with: "'")
    let right = CleanupV3ITN.norm(words[index + 1]).replacingOccurrences(of: "\u{2019}", with: "'")
    guard quotativeLeft.contains(left) else { return false }
    let nextWord = words[index + 1]
    if let first = nextWord.unicodeScalars.first, first == "\"" || first == "\u{201c}" || first == "\u{2018}" {
      return true
    }
    return quotativeRight.contains(right)
  }

  /// "I do like that" loses its verb if "like" is dropped. Keep this
  /// narrow: punctuation can distinguish "I do, like, three a day".
  private static let likeAuxiliaries: Set<String> = [
    "do", "does", "did", "don't", "doesn't", "didn't", "would",
  ]

  private static func changesMeaning(_ words: [String], deleting gap: Range<Int>) -> Bool {
    // Commands left in the transcript were literal, ambiguous or disabled.
    // Reject even paired deletions that touch just part of one.
    for command in VoiceEditing.protectedPhrases {
      let first = max(0, gap.lowerBound - command.count + 1)
      for i in first..<gap.upperBound where i + command.count <= words.count {
        if command.indices.allSatisfy({ CleanupV3ITN.norm(words[i + $0]) == command[$0] }) {
          return true
        }
      }
    }
    guard gap.lowerBound > 0, gap.upperBound < words.count else { return false }
    // Do not stitch “make it red, or rather, make it blue” into
    // “make it make it blue”. Keep the original correction if in doubt.
    if CleanupV3ITN.norm(words[gap.upperBound - 1]) == "rather" {
      let limit = min(8, gap.lowerBound, words.count - gap.upperBound)
      for size in stride(from: limit, through: 2, by: -1) {
        if (0..<size).allSatisfy({
          CleanupV3ITN.norm(words[gap.lowerBound - size + $0]) == CleanupV3ITN.norm(words[gap.upperBound + $0])
        }) { return true }
      }
    }
    let left = words[gap.lowerBound - 1].lowercased().replacingOccurrences(of: "’", with: "'")
    if gap.count == 1 {
      return likeAuxiliaries.contains(left) && words[gap.lowerBound].lowercased() == "like"
        && CleanupV3ITN.norm(words[gap.upperBound]) != "like"
    }
    // A paired correction can turn "not X, sorry, Y" into "not Y".
    // Preserve the speaker's correction instead of guessing their intent.
    return CleanupV3ITN.norm(left) == "not"
      && ["sorry", "rather"].contains(CleanupV3ITN.norm(words[gap.upperBound - 1]))
  }

  /// Subordinators that can own "I mean" as a clause's subject and verb.
  private static let subordinateLeads: Set<String> = [
    "when", "whenever", "what", "whatever", "if",
  ]

  /// The start of a filler-tagged "I mean" that is the subject and verb of a
  /// subordinate clause ("when I mean best flight", "what I mean is"), never a
  /// discourse filler. Any punctuation after the subordinator ("when, I mean,")
  /// leaves it a filler.
  ///
  /// Ported with the rest of this kernel from `src/dictation/cleanup/v2/safety.rs`
  /// (`subordinate_i_mean`): Hex's Swift copy predates that veto.
  private static func isSubordinateIMean(
    _ words: [String],
    _ actions: [CleanupV3Action],
    at index: Int
  ) -> Bool {
    guard index > 0, index + 1 < words.count,
          actions[index] == .deleteFiller,
          actions[index + 1] == .deleteFiller,
          CleanupV3ITN.norm(words[index]) == "i",
          CleanupV3ITN.norm(words[index + 1]) == "mean",
          let last = words[index - 1].unicodeScalars.last,
          last.properties.isAlphabetic || CleanupV3ProtectedTerms.isNumericScalar(last) else {
      return false
    }
    return subordinateLeads.contains(CleanupV3ITN.norm(words[index - 1]))
  }

  private static func isRepeatedLaugh(_ words: [String], at i: Int) -> Bool {
    let sound = CleanupV3ITN.norm(words[i])
    switch sound {
    case "ha", "hah", "heh", "hee", "ho":
      return (i > 0 && CleanupV3ITN.norm(words[i - 1]) == sound)
        || (i + 1 < words.count && CleanupV3ITN.norm(words[i + 1]) == sound)
    default:
      return false
    }
  }

  /// Only propose isolated restarts the model left untouched. With no audio
  /// cues, leave quotations, spelling, emphatic runs and uncertain grammar alone.
  static func markMissedRestarts(
    atoms: CleanupV3Atoms, states: inout [Int], terms: CleanupV3ProtectedTerms
  ) {
    let items = atoms.items
    guard items.count >= 3 else { return }
    // An apostrophe inside a contraction is not a quote boundary.
    lazy var hasQuotes = items.map(\.core).joined(separator: " ").range(
      of: #"["“”‘«»`]|(?<!\p{L})['’]|['’](?!\p{L})"#, options: .regularExpression
    ) != nil
    func plainGap(_ i: Int) -> Bool {
      let gap = items[i].trailingSep
      return !gap.isEmpty && gap.allSatisfy { $0 == " " || $0 == "\t" }
    }
    for i in 0..<(items.count - 2) {
      let word = items[i].core
      guard word == items[i + 1].core, ["the", "a", "my", "to"].contains(word),
            plainGap(i), plainGap(i + 1), !terms.contains(word),
            states[max(0, i - 1)...i + 2].allSatisfy({ $0 == 0 }) else { continue }
      let left = i > 0 ? items[i - 1].core.lowercased() : ""
      let right = items[i + 2].core
      guard i == 0 || (plainGap(i - 1) && left.last?.isLetter == true),
            CleanupV3ITN.norm(left) != word, CleanupV3ITN.norm(right) != word,
            right.first?.isLowercase == true, right.dropFirst().first?.isLetter == true,
            !surfaceLocked(right) else { continue }
      // "Someone to talk to to get help" needs both prepositions.
      if word == "to" && !["want", "wants", "need", "needs", "trying", "going", "have", "has"].contains(left) {
        continue
      }
      if word == "a" && terms.protectsA { continue }
      if word == "a" || word == "my" {
        let leads = ["have", "has", "had", "need", "want", "make", "get", "use", "on", "in", "with", "for", "to"]
        guard leads.contains(left) else { continue }
      }
      if hasQuotes { return }
      states[i + 1] = 7 // S_RESTART
    }
  }

  @discardableResult
  static func enforce(
    words: [String],
    actions: inout [CleanupV3Action],
    paired: [Bool],
    terms: CleanupV3ProtectedTerms
  ) -> Int {
    var restored = 0
    var start = 0
    while start < actions.count {
      guard actions[start].isDelete else {
        start += 1
        continue
      }
      var end = start
      while end < actions.count && actions[end].isDelete {
        end += 1
      }
      let len = end - start

      var repeatEnd: Int?
      for split in stride(from: end, through: start + 1, by: -1) {
        let n = split - start
        guard end + n <= words.count,
           actions[split..<end].allSatisfy({ $0 == .deleteFiller }),
           actions[end..<(end + n)].allSatisfy({ !$0.isDelete }) else {
          continue
        }
        let exactMatch = zip(words[start..<split], words[end..<(end + n)]).allSatisfy { left, right in
          let nl = CleanupV3ITN.norm(left)
          return !nl.isEmpty && nl == CleanupV3ITN.norm(right)
        }
        guard exactMatch else { continue }
        let firstNorm = CleanupV3ITN.norm(words[start])
        if n == 1 && (firstNorm == "no" || firstNorm == "not" || firstNorm == "never") {
          continue
        }
        repeatEnd = split
        break
      }

      let veto = changesMeaning(words, deleting: start..<end) || (start..<end).contains { i in
        if isRepeatedLaugh(words, at: i) { return true }
        if isQuotative(words, at: i) && actions[i] == .deleteFiller {
          return true
        }
        let inRepeat = repeatEnd.map { i < $0 } ?? false
        return !paired[i] && !inRepeat && isProtected(words[i], terms: terms)
      }
      if veto {
        for index in start..<end {
          actions[index] = .keep
        }
        restored += len
      } else {
        // Only the two words return; other fillers in the run still go.
        for index in start..<end where isSubordinateIMean(words, actions, at: index) {
          actions[index] = .keep
          actions[index + 1] = .keep
          restored += 2
        }
      }
      start = end
    }

    if !actions.isEmpty && actions.allSatisfy(\.isDelete) {
      restored += actions.count
      for index in actions.indices {
        actions[index] = .keep
      }
    }
    return restored
  }
}