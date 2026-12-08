import Foundation

/// Spoken clock times turned into `8:30 a.m.` / `5 p.m.` form.
///
/// A rewrite needs an explicit meridiem right after the time (`a.m.`, `a. m.`,
/// `a.m`, `am`, `p.m.`, `p. m.`, `pm`, any case), so bare numbers and ordinary
/// speech stay as said: "five thirty", "half past eight", "in ten minutes",
/// "two o'clock". Hours are strictly 1...12 and minutes 0...59, the hour may
/// not be the tail of a compound number ("twenty one a.m.", "nine-ten a.m.",
/// "one hundred and eight a.m.") or of something numeric-looking ("13 a.m.",
/// "108 a.m.", "8:30:05 a.m.", "version 2.05 a.m.", "$8 pm"), and `:` only
/// takes tight two-digit minutes. Times always come out as `a.m.` / `p.m.`
/// with one closing stop, whatever marks follow them.
///
/// Runs on the cleaned text after `TextPipeline`, never inside it (that
/// pipeline is parity-tested against the CLI).
public enum SpokenTimeFormatting {
  /// Groups: 1 hour, 2 minutes separator, 3 minutes, 4 "o'clock", 5 the
  /// meridiem letter.
  private static let pattern =
    // The hour must not sit inside a word or attach to a number, path, price,
    // version or timestamp ("v8am", "108 a.m.", "2.05 a.m.", "12/05 am").
    #"(?<![\p{L}\p{N}_:./\$€£¥₹#+\-–—])"#
    // ...nor be the tail of a compound number ("twenty one", "nine-ten").
    // \b keeps words that merely end in one of these ("subzero", "to").
    + #"(?<!\b(?i:thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|hundred|thousand|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|eleven|twelve|three|seven|eight|four|five|nine|one|six|ten|two|oh|o|zero)[ \t\-–—])"#
    + #"((?i:eleven|twelve|three|seven|eight|four|five|nine|one|six|ten|two|1[0-2]|0?[1-9]))"#
    // Either minutes with their separator, or "o'clock", never both.
    + #"(?:(:|[ \t]+|[-–—][ \t]*)"#
    + #"((?i:oh|o|zero)[ \t\-–—]+(?:[1-9]|(?i:one|two|three|four|five|six|seven|eight|nine))"#
    + #"|(?i:ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen)"#
    + #"|(?i:twenty|thirty|forty|fifty)(?:[ \t\-–—]+(?i:one|two|three|four|five|six|seven|eight|nine))?"#
    + #"|[0-5][0-9])"#
    + #"|[ \t]+((?i:o['’]?[ \t]*clock)))?"#
    // The meridiem anchor: nothing is rewritten without one, it may not start a
    // longer word ("one amble", "five ppm"), and the possessive stop keeps
    // "8 am.com" from matching as "am.".
    + #"[ \t]+(?i:([ap])(?:\.[ \t]*m\.?+|m\.?+))(?![\p{L}\p{N}_])"#

  private static let time = ICURegex(pattern)
  private static let pronounQuestion = ICURegex(#"^[ \t]+I(?![\p{L}\p{N}_])"#)

  private static let hourWords: [String: Int] = [
    "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
    "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12,
  ]

  private static let minuteWords: [String: Int] = [
    "zero": 0, "oh": 0, "o": 0,
    "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
    "six": 6, "seven": 7, "eight": 8, "nine": 9,
    "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14,
    "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19,
    "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50,
  ]

  /// Minutes that can follow a spoken hour across a hyphen ("ten-thirty").
  private static let compoundMinuteWords: Set<String> = ["twenty", "thirty", "forty", "fifty"]

  public static func apply(_ text: String) -> String {
    guard isWorthScanning(text) else { return text }
    let ns = text as NSString
    let matches = time.matches(text)
    guard !matches.isEmpty else { return text }
    var out = ""
    out.reserveCapacity(text.utf8.count)
    var cursor = 0
    for match in matches {
      guard match.range.location >= cursor,
            let formatted = formatted(match, in: ns) else { continue }
      out += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
      out += formatted
      cursor = match.range.location + match.range.length
    }
    guard cursor > 0 else { return text }
    out += ns.substring(from: cursor)
    return out
  }

  /// Cheap ASCII gate: every meridiem carries an "m" and an "a" or "p", so
  /// text with neither can skip the scan entirely.
  private static func isWorthScanning(_ text: String) -> Bool {
    var hasM = false, hasMeridiemSeed = false
    for byte in text.utf8 {
      switch byte {
      case UInt8(ascii: "m"), UInt8(ascii: "M"): hasM = true
      case UInt8(ascii: "a"), UInt8(ascii: "A"), UInt8(ascii: "p"), UInt8(ascii: "P"):
        hasMeridiemSeed = true
      default: continue
      }
      if hasM && hasMeridiemSeed { return true }
    }
    return false
  }

  /// The replacement for one match, or nil when the tokens do not read as a
  /// time after all (the text is then left exactly as it was).
  private static func formatted(_ match: NSTextCheckingResult, in text: NSString) -> String? {
    let hourToken = group(1, of: match, in: text)
    let separator = group(2, of: match, in: text)
    let minutesToken = group(3, of: match, in: text)
    let clock = group(4, of: match, in: text)
    let meridiem = group(5, of: match, in: text).lowercased()
    guard let hour = hourNumber(hourToken) else { return nil }
    guard !minutesToken.isEmpty else {
      guard !isPronounQuestion(match, hourToken: hourToken, clock: clock, in: text),
            !followsSplitNumber(match, in: text) else { return nil }
      return "\(hour) \(meridiem).m."
    }
    guard minutesAreValid(separator: separator, minutes: minutesToken, hourIsWord: Int(hourToken) == nil),
          let minutes = minuteNumber(minutesToken) else { return nil }
    return "\(hour):\(minutes < 10 ? "0" : "")\(minutes) \(meridiem).m."
  }

  /// ":" takes tight two-digit minutes only, a dash joins a spoken hour to
  /// spoken compound minutes ("ten-thirty"), spaces take anything.
  private static func minutesAreValid(separator: String, minutes: String, hourIsWord: Bool) -> Bool {
    if separator == ":" {
      return minutes.count == 2 && minutes.allSatisfy { $0.isASCII && $0.isNumber }
    }
    if separator.contains(where: { $0 == "-" || $0 == "–" || $0 == "—" }) {
      let lower = minutes.lowercased()
      return hourIsWord && compoundMinuteWords.contains { lower.hasPrefix($0) }
    }
    return true
  }

  /// "which one am I supposed to use" is speech, not a clock time: a spoken
  /// hour with a bare lowercase "am" and no `o'clock`, followed by " I ".
  /// "At one a.m. I left" and "At 1 AM I left" still rewrite.
  private static func isPronounQuestion(
    _ match: NSTextCheckingResult, hourToken: String, clock: String, in text: NSString
  ) -> Bool {
    guard clock.isEmpty, Int(hourToken) == nil else { return false }
    let matched = text.substring(with: match.range)
    guard matched.hasSuffix(" am") || matched.hasSuffix("\tam") else { return false }
    return pronounQuestion.isMatch(text.substring(from: match.range.location + match.range.length))
  }

  /// "one hundred and eight", "1 08": the hour belongs to a longer number.
  /// Checked only when minutes are absent, so "May 5 8:30 a.m." still reads.
  private static func followsSplitNumber(_ match: NSTextCheckingResult, in text: NSString) -> Bool {
    let before = text.substring(to: match.range.location) as NSString
    let lower = (before as String).lowercased()
    if lower.hasSuffix("hundred and ") || lower.hasSuffix("thousand and ") { return true }
    guard before.length >= 2 else { return false }
    let last = before.character(at: before.length - 1)
    guard last == UInt16(UInt8(ascii: " ")) || last == UInt16(UInt8(ascii: "\t")) else { return false }
    let digit = before.character(at: before.length - 2)
    return digit >= UInt16(UInt8(ascii: "0")) && digit <= UInt16(UInt8(ascii: "9"))
  }

  private static func group(_ index: Int, of match: NSTextCheckingResult, in text: NSString) -> String {
    let range = match.range(at: index)
    return range.location == NSNotFound ? "" : text.substring(with: range)
  }

  private static func hourNumber(_ token: String) -> Int? {
    if let digits = Int(token) { return (1...12).contains(digits) ? digits : nil }
    return hourWords[token.lowercased()]
  }

  /// Sums the words or digits in a minutes token: "twenty-five" and "25" both
  /// give 25, "oh five" and "o 5" both give 5.
  private static func minuteNumber(_ token: String) -> Int? {
    var minutes = 0
    var sawToken = false
    for part in token.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
      if let digits = Int(part) {
        minutes += digits
      } else if let value = minuteWords[String(part)] {
        minutes += value
      } else {
        return nil
      }
      sawToken = true
    }
    guard sawToken, (0...59).contains(minutes) else { return nil }
    return minutes
  }
}
