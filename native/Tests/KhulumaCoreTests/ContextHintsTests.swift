import Testing
@testable import KhulumaCore

/// Screen-context spelling hints: which on-screen words become hints, and how
/// they are applied to a transcript.
struct ContextHintsTests {
  // MARK: - Extraction

  @Test func extractFindsNamesIdentifiersAndAcronyms() {
    let text = """
      Open WezTerm and FluidAudio, then snake_case_name, Package.swift and iPhone \
      on an M4 chip via the API and CLI.
      """
    let hints = ContextHints.extract(from: text)
    for expected in ["WezTerm", "FluidAudio", "snake_case_name", "Package.swift",
                     "iPhone", "M4", "API", "CLI"] {
      #expect(hints.contains(expected), "missing \(expected) in \(hints)")
    }
    // A capital that only opens the sentence says nothing.
    #expect(!hints.contains("Open"))
  }

  @Test func extractSkipsTitleWordsAtSentenceStarts() {
    #expect(ContextHints.extract(from: "The build is ready. This is the second note. Then it ends.")
      .isEmpty)
  }

  @Test func extractKeepsANameThatRepeatsMidSentence() {
    #expect(ContextHints.extract(from: "I asked Ricardo to check the file and Ricardo said yes.")
      == ["Ricardo"])
  }

  @Test func extractIgnoresAOneOffCapitalisedWord() {
    #expect(ContextHints.extract(from: "I told Khuluma about it yesterday.").isEmpty)
  }

  @Test func extractIgnoresEverydayTitleWords() {
    let text = "Please check the log and Please send it. Thanks, and Thanks again."
    #expect(ContextHints.extract(from: text).isEmpty)
  }

  @Test func extractDedupesCaseInsensitivelyKeepingTheFirstSpelling() {
    #expect(ContextHints.extract(from: "WezTerm then wezTerm then WEZTERM") == ["WezTerm"])
  }

  @Test func extractDropsURLsEmailsNumbersAndLongTokens() {
    let text = """
      42 https://example.com info@example.com \
      averyveryverylongidentifierthatexceedsthefortycharacterlimit
      """
    #expect(ContextHints.extract(from: text).isEmpty)
  }

  @Test func extractRespectsTheLimit() {
    let text = "WezTerm FluidAudio Package.swift snake_case_name iPhone"
    #expect(ContextHints.extract(from: text, limit: 2).count == 2)
    #expect(ContextHints.extract(from: text, limit: 2).first == "WezTerm")
    #expect(ContextHints.extract(from: text, limit: 0).isEmpty)
  }

  @Test func extractCapsTheInputAtFourThousandCharacters() {
    #expect(ContextHints.maxInputChars == 4000)
    let padding = String(repeating: "a ", count: 2_100)
    #expect(ContextHints.extract(from: padding + "WezTerm").isEmpty)
    let shortPadding = String(repeating: "a ", count: 1_900)
    #expect(ContextHints.extract(from: shortPadding + "WezTerm") == ["WezTerm"])
  }

  @Test func extractHandlesEmptyInput() {
    #expect(ContextHints.extract(from: "").isEmpty)
    #expect(ContextHints.extract(from: "   \n\t ").isEmpty)
    #expect(ContextHints.extract(from: "a b c").isEmpty)
  }

  @Test func extractNeverLeavesPunctuationOnAHint() {
    let hints = ContextHints.extract(from: "(Package.swift), \"WezTerm\";")
    #expect(hints == ["Package.swift", "WezTerm"])
  }

  // MARK: - Application

  @Test func applyJoinsSplitNames() {
    let result = ContextHints.apply(["WezTerm"], to: "wez term is open")
    #expect(result.text == "WezTerm is open")
    #expect(result.applied == 1)
  }

  @Test func applyKeepsSurroundingPunctuation() {
    let result = ContextHints.apply(["FluidAudio"], to: "fluid audio.")
    #expect(result.text == "FluidAudio.")
    #expect(result.applied == 1)
  }

  @Test func applyFixesTheCaseOfAnAcronym() {
    let result = ContextHints.apply(["API"], to: "the api works")
    #expect(result.text == "the API works")
    #expect(result.applied == 1)
  }

  @Test func anAcronymNeverMergesTwoWords() {
    let result = ContextHints.apply(["API"], to: "a pi call")
    #expect(result.text == "a pi call")
    #expect(result.applied == 0)
  }

  @Test func applyNeverMatchesInsideLongerWords() {
    let result = ContextHints.apply(["Term"], to: "terminal")
    #expect(result.text == "terminal")
    #expect(result.applied == 0)
  }

  @Test func applyRespellsAHyphenatedName() {
    let result = ContextHints.apply(["test-affected"], to: "run the test affected script")
    #expect(result.text == "run the test-affected script")
    #expect(result.applied == 1)
  }

  @Test func applyIsLongestRunFirst() {
    let result = ContextHints.apply(["Term", "WezTerm"], to: "wez term term")
    #expect(result.text == "WezTerm Term")
    #expect(result.applied == 2)
  }

  @Test func applyLeavesCorrectTextAlone() {
    let result = ContextHints.apply(["WezTerm"], to: "WezTerm is open")
    #expect(result.text == "WezTerm is open")
    #expect(result.applied == 0)
  }

  @Test func applyDoesNotMergeAcrossPunctuation() {
    let result = ContextHints.apply(["WezTerm"], to: "wez, term")
    #expect(result.text == "wez, term")
    #expect(result.applied == 0)
  }

  @Test func applySkipsHintsTooShortToBeSafe() {
    let result = ContextHints.apply(["pi"], to: "a pi call")
    #expect(result.text == "a pi call")
    #expect(result.applied == 0)
  }

  @Test func applyReplacesOnlyOncePerRun() {
    // Non-overlapping: the replaced words are not matched again.
    let result = ContextHints.apply(["WezTerm"], to: "wez term and wez term")
    #expect(result.text == "WezTerm and WezTerm")
    #expect(result.applied == 2)
  }

  @Test func applyHandlesEmptyInput() {
    #expect(ContextHints.apply([], to: "wez term").text == "wez term")
    #expect(ContextHints.apply([], to: "wez term").applied == 0)
    #expect(ContextHints.apply(["WezTerm"], to: "").text == "")
    #expect(ContextHints.apply(["WezTerm"], to: "").applied == 0)
    #expect(ContextHints.apply([""], to: "wez term").applied == 0)
  }

  @Test func extractIgnoresEverydayWordsInCapitals() {
    let hints = ContextHints.extract(from: "NOTE: DO NOT EDIT THIS FILE. OPEN DRAFT, NEW API and CLI")
    #expect(hints == ["API", "CLI"])
    #expect(ContextHints.apply(hints, to: "do not edit this file").text == "do not edit this file")
  }

  @Test func applyNeverMatchesAcrossAnApostrophe() {
    #expect(ContextHints.apply(["Shell", "WELL"], to: "she'll say we’ll go").applied == 0)
    #expect(ContextHints.apply(["were"], to: "we're here").applied == 0)
    #expect(ContextHints.apply(["O'Neil"], to: "o'neil said").text == "O'Neil said")
  }

  @Test func extractIgnoresEverydayHyphenatedWords() {
    let hints = ContextHints.extract(from: "follow-up sign-in check-in set-up read-only wez-term snake_case node.js")
    #expect(hints == ["wez-term", "snake_case", "node.js"])
    #expect(ContextHints.apply(hints, to: "a follow up please").text == "a follow up please")
  }

  @Test func wholeWindowExtractionDropsOrdinaryTitleWords() {
    let text = "open Settings now, then Settings again; ask Brevo and Brevo; use WezTerm"
    let known: Set<String> = ["settings"]
    #expect(ContextHints.extract(from: text).contains("Settings"))
    let filtered = ContextHints.extract(from: text, maxChars: 32_000) { known.contains($0) }
    #expect(!filtered.contains("Settings"))
    #expect(filtered.contains("Brevo"))
    #expect(filtered.contains("WezTerm"))
  }
}
