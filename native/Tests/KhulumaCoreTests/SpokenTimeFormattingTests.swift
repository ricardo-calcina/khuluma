import Foundation
import Testing
@testable import KhulumaCore

@Suite struct SpokenTimeFormattingTests {
  static let rewritten: [(String, String)] = [
    // Word hour + word minutes.
    ("eight thirty a.m.", "8:30 a.m."),
    ("nine oh five p.m.", "9:05 p.m."),
    ("nine o five p.m.", "9:05 p.m."),
    ("nine zero five p.m.", "9:05 p.m."),
    ("nine oh 5 p.m.", "9:05 p.m."),
    ("nine o 5 p.m.", "9:05 p.m."),
    ("one oh one p.m.", "1:01 p.m."),
    ("eight sixteen a.m.", "8:16 a.m."),
    ("eight nineteen a.m.", "8:19 a.m."),
    ("eight thirty five a.m.", "8:35 a.m."),
    ("eight forty a.m.", "8:40 a.m."),
    ("eight fifty-five a.m.", "8:55 a.m."),
    ("eleven fifty-nine a.m.", "11:59 a.m."),
    ("eleven eleven a.m.", "11:11 a.m."),
    ("twelve twelve p.m.", "12:12 p.m."),
    ("twelve oh nine a.m.", "12:09 a.m."),
    ("four thirty am", "4:30 a.m."),
    // Hyphenated minutes, and hyphen vs space.
    ("twelve twenty-five pm", "12:25 p.m."),
    ("twelve twenty five pm", "12:25 p.m."),
    ("eight thirty-eight a.m.", "8:38 a.m."),
    // Digit hour with word minutes.
    ("8 thirty am", "8:30 a.m."),
    ("12 twenty-five pm", "12:25 p.m."),
    // Digits written as digits.
    ("8 30 pm", "8:30 p.m."),
    ("eight 30 a.m.", "8:30 a.m."),
    ("8:30 AM", "8:30 a.m."),
    ("8:30 PM", "8:30 p.m."),
    ("8:05 pm", "8:05 p.m."),
    ("7:09 pm", "7:09 p.m."),
    ("May 5 8:30 am", "May 5 8:30 a.m."),
    // Zero-padded digits lose their leading zero.
    ("08:30 a.m.", "8:30 a.m."),
    ("08:00 am", "8:00 a.m."),
    // Meridiem spellings all come out as "a.m." / "p.m.".
    ("eight thirty A.M.", "8:30 a.m."),
    ("eight thirty P.M.", "8:30 p.m."),
    ("eight thirty a. m.", "8:30 a.m."),
    ("eight thirty p. m.", "8:30 p.m."),
    ("eight thirty p.m", "8:30 p.m."),
    ("eight thirty am", "8:30 a.m."),
    ("Meet at 8 P. M.", "Meet at 8 p.m."),
    // Hour with no minutes, with or without "o'clock".
    ("eight a.m.", "8 a.m."),
    ("eight o'clock a.m.", "8 a.m."),
    ("eight o’clock a.m.", "8 a.m."),
    ("eight o clock a.m.", "8 a.m."),
    ("twelve p.m.", "12 p.m."),
    ("8 o'clock pm", "8 p.m."),
    ("1 am", "1 a.m."),
    ("9 AM", "9 a.m."),
    ("nine o'clock am", "9 a.m."),
    // Already formatted stays put.
    ("8 a.m.", "8 a.m."),
    ("8:30 a.m.", "8:30 a.m."),
    ("8:30 p.m.", "8:30 p.m."),
    // Trailing punctuation: one full stop, never "a.m..".
    ("Meet at eight thirty a.m.", "Meet at 8:30 a.m."),
    ("Meet at eight thirty am.", "Meet at 8:30 a.m."),
    ("Meet at eight thirty am. I'll be there.", "Meet at 8:30 a.m. I'll be there."),
    ("eight thirty a.m., then", "8:30 a.m., then"),
    ("eight thirty am?", "8:30 a.m.?"),
    ("eight thirty a.m.!", "8:30 a.m.!"),
    ("eight thirty a.m.; next", "8:30 a.m.; next"),
    ("eight thirty a.m.) then", "8:30 a.m.) then"),
    ("at 8 AM, then", "at 8 a.m., then"),
    ("eight thirty a.m...", "8:30 a.m..."),
    ("\"eight thirty a.m.\"", "\"8:30 a.m.\""),
    ("(eight thirty a.m.)", "(8:30 a.m.)"),
    // Sentence start and surrounding whitespace are preserved.
    ("Eight thirty a.m. we meet.", "8:30 a.m. we meet."),
    ("  eight thirty a.m.  ", "  8:30 a.m.  "),
    ("Line one.\neight thirty a.m.", "Line one.\n8:30 a.m."),
    // A newline is not a number-word boundary for the next line.
    ("twenty\neight a.m.", "twenty\n8 a.m."),
    // Several times in one sentence.
    ("from eight thirty a.m. to five fifteen p.m.", "from 8:30 a.m. to 5:15 p.m."),
    ("between nine a.m. and ten o'clock a.m.", "between 9 a.m. and 10 a.m."),
    ("eight thirty a.m. and five p.m.", "8:30 a.m. and 5 p.m."),
    ("ten a.m. to eleven a.m.", "10 a.m. to 11 a.m."),
    ("eight thirty a.m. to 9:15 p.m.", "8:30 a.m. to 9:15 p.m."),
    // A colon that is not the clock's ("Step 1:") never joins a time.
    ("Day 1: ten a.m.", "Day 1: 10 a.m."),
    ("Step 1: 10 a.m.", "Step 1: 10 a.m."),
    // Words that merely end in a number word are not compound numbers.
    ("to five fifteen p.m.", "to 5:15 p.m."),
    ("subzero eight a.m.", "subzero 8 a.m."),
    ("and eight a.m.", "and 8 a.m."),
    // Hyphenated word hour with unambiguous compound minutes.
    ("ten-thirty a.m.", "10:30 a.m."),
    ("eleven-twenty a.m.", "11:20 a.m."),
    ("eight oh-five a.m.", "8:05 a.m."),
    // "am" as a verb still reads as a time when the hour is capitalised or dotted.
    ("At one a.m. I left", "At 1 a.m. I left"),
    ("At 1 AM I left", "At 1 a.m. I left"),
    ("At eight thirty am I left", "At 8:30 a.m. I left"),
    ("eight am Iain", "8 a.m. Iain"),
    ("I'll call at eight am tomorrow", "I'll call at 8 a.m. tomorrow"),
  ]

  static let untouched: [String] = [
    // No meridiem, no rewrite.
    "five thirty",
    "three forty five",
    "in ten minutes",
    "two o'clock",
    "half past eight",
    "quarter to nine",
    "twenty fifteen",
    "8:30",
    "Meet at eight thirty",
    "I am",
    "I am here",
    // Hours outside 1...12, and compound numbers that contain an hour word.
    "twenty one a.m.",
    "twenty-one a.m.",
    "thirty two p.m.",
    "one hundred eight a.m.",
    "108 a.m.",
    "13 a.m.",
    "0 a.m.",
    "seventeen a.m.",
    "fourteen fifty a.m.",
    "five thousand a.m.",
    "one two a.m.",
    "eight five a.m.",
    "nine-ten a.m.",
    "eight-oh-five a.m.",
    "twenty-one oh five a.m.",
    "twenty one ten a.m.",
    "twenty one 05 a.m.",
    "one hundred and eight a.m.",
    "May 5 8 am",
    // Minutes outside 0...59.
    "eight sixty a.m.",
    "eight 99 p.m.",
    // Meridiem letters inside another word or identifier.
    "one amp",
    "five ppm",
    "one amble",
    "8am_backup",
    "v8am",
    "the 8:30am train",
    "at 8 am.com",
    "at 8 pm.txt",
    "eight thirty a.m.New",
    // A dotless "a m" is not a meridiem.
    "one a m",
    "8 a m",
    // Meridiem with no time before it.
    "a.m.",
    "p.m.",
    "am",
    "",
    "Plain text with commas,  and spaces",
    // The digits belong to a timestamp, version, fraction, date or price.
    "13:05 a.m.",
    "00:05 a.m.",
    "8:30:05 a.m.",
    "version 2.05 a.m.",
    "at 1.5 pm",
    "12/05 am",
    "8/5 pm",
    "$8 pm",
    "2026-05-08 am",
    // A digit range is not a hyphenated time.
    "8-10 a.m.",
    "8:5 a.m.",
    // "am" as a verb after a spoken hour.
    "which one am I supposed to use",
    "the one am I right",
    "number one am I",
    "which two am I picking",
    "eight am I",
    // Minutes and "o'clock" are mutually exclusive.
    "eight thirty o'clock a.m.",
  ]

  @Test(arguments: rewritten)
  func rewritesSpokenTimes(_ input: String, _ expected: String) {
    #expect(SpokenTimeFormatting.apply(input) == expected)
  }

  @Test(arguments: untouched)
  func leavesEverythingElseAlone(_ input: String) {
    #expect(SpokenTimeFormatting.apply(input) == input)
  }

  @Test func idempotent() {
    for (_, expected) in Self.rewritten {
      #expect(SpokenTimeFormatting.apply(expected) == expected)
    }
  }

  @Test func minutePadding() {
    #expect(SpokenTimeFormatting.apply("nine o two a.m.") == "9:02 a.m.")
    #expect(SpokenTimeFormatting.apply("seven:09 pm") == "7:09 p.m.")
    #expect(SpokenTimeFormatting.apply("ten oh nine am") == "10:09 a.m.")
    #expect(SpokenTimeFormatting.apply("eight ten a.m.") == "8:10 a.m.")
    #expect(SpokenTimeFormatting.apply("eight twenty a.m.") == "8:20 a.m.")
  }

  @Test func trailingStopIsNeverDoubled() {
    for text in [
      "It starts at eight am.",
      "It starts at eight thirty p.m.",
      "Meet at nine a.m.",
      "Meet at nine a. m.",
      "Meet at nine PM.",
    ] {
      #expect(!SpokenTimeFormatting.apply(text).contains(".."))
    }
  }

  /// A colon only ever joins tight two-digit minutes, so a numbered list stays
  /// a numbered list.
  @Test func colonOnlyTakesTightTwoDigitMinutes() {
    #expect(SpokenTimeFormatting.apply("Day 1: ten a.m.") == "Day 1: 10 a.m.")
    #expect(SpokenTimeFormatting.apply("Step 1: 10 a.m.") == "Step 1: 10 a.m.")
    #expect(SpokenTimeFormatting.apply("Step 1: 8:30 a.m.") == "Step 1: 8:30 a.m.")
    #expect(SpokenTimeFormatting.apply("Meet at 8: thirty a.m.") == "Meet at 8: thirty a.m.")
    #expect(SpokenTimeFormatting.apply("Meet at 8 :30 a.m.") == "Meet at 8 :30 a.m.")
  }

  /// "which one am I" is a pronoun, not a time.
  @Test func bareAmBeforePronounIIsSpeech() {
    for text in [
      "which one am I supposed to use",
      "the one am I right",
      "number one am I",
      "which two am I picking",
      "eight am I",
    ] {
      #expect(SpokenTimeFormatting.apply(text) == text)
    }
    #expect(SpokenTimeFormatting.apply("At eight am I left") == "At eight am I left")
    #expect(SpokenTimeFormatting.apply("At one a.m. I left") == "At 1 a.m. I left")
    #expect(SpokenTimeFormatting.apply("At 1 AM I left") == "At 1 a.m. I left")
    #expect(SpokenTimeFormatting.apply("At eight thirty am I left") == "At 8:30 a.m. I left")
  }

  /// Digits glued to other punctuation are never a clock time.
  @Test func numericContextIsLeftAlone() {
    for text in [
      "13:05 a.m.",
      "00:05 a.m.",
      "8:30:05 a.m.",
      "version 2.05 a.m.",
      "at 1.5 pm",
      "12/05 am",
      "8/5 pm",
      "$8 pm",
      "2026-05-08 am",
    ] {
      #expect(SpokenTimeFormatting.apply(text) == text)
    }
  }

  /// A rejected compound number must not leave a tail to rewrite.
  @Test func compoundNumbersAreNotPartlyRewritten() {
    for text in [
      "twenty-one oh five a.m.",
      "twenty one ten a.m.",
      "twenty one 05 a.m.",
      "one two a.m.",
      "eight five a.m.",
      "eight-oh-five a.m.",
      "nine-ten a.m.",
      "one hundred and eight a.m.",
    ] {
      #expect(SpokenTimeFormatting.apply(text) == text)
    }
    #expect(SpokenTimeFormatting.apply("to five fifteen p.m.") == "to 5:15 p.m.")
    #expect(SpokenTimeFormatting.apply("subzero eight a.m.") == "subzero 8 a.m.")
  }

  /// The meridiem's closing stop is possessive and dotless "a m" is not a time.
  @Test func meridiemBoundsAreStrict() {
    for text in ["at 8 am.com", "at 8 pm.txt", "eight thirty a.m.New", "one a m", "8 a m"] {
      #expect(SpokenTimeFormatting.apply(text) == text)
    }
  }

  /// A hyphen may join a spoken hour to spoken compound minutes, not digits.
  @Test func hyphenJoinsOnlySpokenCompoundMinutes() {
    #expect(SpokenTimeFormatting.apply("ten-thirty a.m.") == "10:30 a.m.")
    #expect(SpokenTimeFormatting.apply("eight oh-five a.m.") == "8:05 a.m.")
    #expect(SpokenTimeFormatting.apply("8-10 a.m.") == "8-10 a.m.")
    #expect(SpokenTimeFormatting.apply("nine-ten a.m.") == "nine-ten a.m.")
    #expect(SpokenTimeFormatting.apply("eight-oh-five a.m.") == "eight-oh-five a.m.")
  }
}

@Suite struct SpokenTimeFormattingOutcomeTests {
  static let said = "Meet at eight thirty a.m. New line. Bring notes."

  private static func settings(clean: String = "0", spokenFormatting: String? = nil) -> CleanupSettings {
    var settings = CleanupSettings(configDir: "/tmp", clean: clean)
    settings.spokenFormatting = spokenFormatting
    return settings
  }

  private static func outcome(_ text: String = said) -> CleanupOutcome {
    .text(raw: text, text: text)
  }

  @Test func offWhenBothSettingsAreOff() {
    #expect(Self.outcome().formatted(Self.settings()) == Self.outcome())
  }

  @Test func onWithCleanupOnly() {
    let formatted = Self.outcome().formatted(Self.settings(clean: "1"))
    #expect(formatted == .text(raw: Self.said, text: "Meet at 8:30 a.m. New line. Bring notes."))
  }

  @Test func onWithSpokenFormattingOnly() {
    let formatted = Self.outcome().formatted(Self.settings(spokenFormatting: "1"))
    #expect(formatted == .text(raw: Self.said, text: "Meet at 8:30 a.m.\nBring notes."))
  }

  @Test func bothOnBreaksLinesAndFormatsTimes() {
    let formatted = Self.outcome().formatted(Self.settings(clean: "1", spokenFormatting: "1"))
    #expect(formatted == .text(raw: Self.said, text: "Meet at 8:30 a.m.\nBring notes."))
  }

  /// Breaks are placed before times are formatted, so a spoken time that is
  /// followed by "new line" is not turned into a false break.
  @Test func spokenTimeBeforeNewLineStaysOneLine() {
    let text = "The eight am new line starts today."
    let formatted = Self.outcome(text).formatted(Self.settings(clean: "1", spokenFormatting: "1"))
    #expect(formatted == .text(raw: text, text: "The 8 a.m. new line starts today."))
  }

  @Test func rawIsNeverTouched() {
    let text = "Meet at eight thirty a.m."
    guard case .text(let raw, let delivered) = Self.outcome(text).formatted(Self.settings(clean: "1")) else {
      Issue.record("expected text outcome")
      return
    }
    #expect(raw == text)
    #expect(delivered == "Meet at 8:30 a.m.")
  }

  @Test func noSpeechStaysNoSpeech() {
    #expect(CleanupOutcome.noSpeech.formatted(Self.settings(clean: "1", spokenFormatting: "1")) == .noSpeech)
  }

  @Test func cleanOnlyLeavesNewLineAsSaid() {
    let text = "One. New line. Two."
    #expect(Self.outcome(text).formatted(Self.settings(clean: "1")) == Self.outcome(text))
  }
}
