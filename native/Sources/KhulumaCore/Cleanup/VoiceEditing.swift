import Foundation

/// Interpret an explicit edit in one recognition result, before cleanup.
/// No remembered text or undo events. The caller keeps the unedited take
/// and must suppress delivery when the last sentence was removed.
public enum VoiceEditing {
  // Shared with Smart cleanup. Only this parser may act on a command.
  static let command = ["dictation", "undo"]
  // Discussing a common editing phrase must not trigger an implicit undo either.
  static let protectedPhrases = [command, ["scratch", "that"], ["delete", "the", "last", "sentence"]]

  private static let abbreviations: Set<String> = [
    "mr", "mrs", "ms", "dr", "prof", "sr", "jr", "st", "mt", "vs", "etc", "fig",
    "approx", "dept", "no", "vol", "inc", "ltd", "co", "jan", "feb", "mar", "apr",
    "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec",
  ]

  /// Treat a dubious period as a barrier on both sides. Deleting only
  /// “Jones” in “Ask Dr. Jones.” would change the sense of what survives.
  private static func clearStop(_ word: Substring) -> Bool {
    guard let mark = word.last, ".!?".contains(mark) else { return false }
    let stem = word.dropLast()
    guard let end = stem.last, !".!?…".contains(end) else { return false }
    if mark != "." { return true }
    guard stem.count > 1 || !end.isLetter, !abbreviations.contains(stem.lowercased()) else { return false }
    return !stem.contains(".")
  }

  private static func isCommand(_ words: ArraySlice<Substring>) -> Bool {
    guard words.count == command.count else { return false }
    var tokens = words.map { $0.lowercased() }
    if tokens.last?.last == "." || tokens.last?.last == "!" { tokens[tokens.count - 1].removeLast() }
    return tokens == command
  }

  public static func apply(_ text: String) -> String {
    guard text.range(of: command[0], options: .caseInsensitive) != nil else {
      return text
    }

    let words = text.split(whereSeparator: \.isWhitespace)
    var result = ""
    var keepFrom = text.startIndex
    var start = 0
    var editable: String.Index?
    var clearStart = true
    var quoted = false
    var unsafe = false
    for (index, word) in words.enumerated() {
      if index > 0 {
        let gap = text[words[index - 1].endIndex..<word.startIndex]
        if gap.contains(where: \.isNewline) {
          editable = nil
          if start != index { unsafe = true }
        }
      }

      // A command can itself be part of a quotation spanning sentences.
      for ch in word where "\"“”‘’'`".contains(ch) {
        if ch == "'" || ch == "’" {
          if word.first != ch && word.last != ch { continue } // contraction
        }
        quoted.toggle()
        unsafe = true
      }
      if quoted || word.contains(where: { "…;:。？！".contains($0) }) { unsafe = true }

      let stop = clearStop(word)
      guard stop || word.last.map({ ".!?".contains($0) }) == true || index == words.count - 1 else { continue }
      let sentence = words[start...index]
      let command = isCommand(sentence)
      if command, !unsafe, let removeFrom = editable {
        result += text[keepFrom..<removeFrom]
        keepFrom = index + 1 < words.count ? words[index + 1].startIndex : text.endIndex
      }
      // Never walk backwards through earlier edits on a repeated command.
      editable = !command && clearStart && stop && !unsafe && sentence.count <= 64
        ? words[start].startIndex : nil
      clearStart = stop
      start = index + 1
      unsafe = false
    }
    guard keepFrom != text.startIndex else { return text }
    if keepFrom == text.endIndex {
      while result.last?.isWhitespace == true { result.removeLast() }
    } else {
      result += text[keepFrom...]
    }
    return result
  }
}
