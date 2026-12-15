import Foundation
import KhulumaCore
import Testing

struct PromptIdentifiersTests {
  @Test func parsesCompleteUniqueHintsAndReportsConflictsAndOverflow() {
    let list = PromptIdentifiers.parse("  GitHub, GitHub\nReadMe.txt\nreadme.txt\nAPI \n../bad\n\n")
    #expect(list.names == ["GitHub", "API"] && list.skipped == 3)
    let many = PromptIdentifiers.parse((0..<49).map { "Flag\($0)" }.joined(separator: "\n"))
    #expect(many.names.count == 40 && many.skipped == 9)
    #expect(PromptIdentifiers.parse(String(repeating: "a", count: 81)).names.isEmpty)
  }

  @Test func turnsOnlyExplicitlyNamedProjectTermsIntoLiterals() {
    let text = "Open prompt view dot swift, then check src slash lab slash app dot ts."
    let result = PromptIdentifiers.apply(["PromptView.swift", "src/lab/app.ts", "app.ts"], to: text)
    #expect(result.text == "Open PromptView.swift, then check src/lab/app.ts.")
    #expect(result.applied == 2)
    let again = PromptIdentifiers.apply(["PromptView.swift", "src/lab/app.ts"], to: result.text)
    #expect(again.text == result.text && again.applied == 0)
    #expect(PromptIdentifiers.apply([], to: text).text == text)
  }

  @Test func supportsTypedOrSpokenSeparatorsAndAcronyms() {
    let result = PromptIdentifiers.apply(
      ["GitHub", "Schön", "OIDC", "API", "LOG_LEVEL", "--dry-run", "client-v2.swift"],
      to: "😂 Git hub, schön! O I D C, a pi and api. Log underscore level. Double dash dry dash run. Client-v2 dot swift.")
    #expect(result.text == "😂 GitHub, Schön! OIDC, a pi and API. LOG_LEVEL. --dry-run. client-v2.swift.")
    #expect(result.applied == 7)
  }

  @Test func rejectsCollisionsAndNeverAddsAnUnspokenFlagOrSeparator() {
    let text = "Git hub, API and the plan. Cache size. Use help or dash plan, then wait."
    let result = PromptIdentifiers.apply(
      ["GitHub", "GitHUB", "Api", "API", "--plan", "--help", "cache_size", "Wait"], to: text)
    #expect(result.text == text && result.applied == 0)
    let path = "Open src slash main dot swift or main dot swift dot bak."
    #expect(PromptIdentifiers.apply(["main.swift"], to: path).text == path)
  }

  @Test func abstainsOnQuotesSyntaxSentenceBreaksAndDistinctQuantities() {
    let text = "Do not. \u{0060}git hub\u{0060} “git hub” \"git hub\" git. Hub. Git\nhub. It's git, hub. Use AB12 34. Rebuild git hub's app."
    let result = PromptIdentifiers.apply(["DoNot", "GitHub", "AB1234", "git&&hub", "../Hub"], to: text)
    #expect(result.text == text && result.applied == 0)
    let long = String(repeating: "git hub ", count: 10_000)
    #expect(PromptIdentifiers.apply(["GitHub"], to: long).applied == 0)
    #expect(PromptIdentifiers.apply(Array(repeating: "NotHere", count: 40) + ["GitHub"], to: "Git hub").applied == 0)
  }

  @Test func anExplicitCaseInstructionCanBecomeTheVerifiedProjectName() {
    let result = PromptIdentifiers.apply(
      ["EDGE_HOST", "API_V2_PORT", "openPanel", "BuildCache", "--plan"],
      to: """
        Use all caps edge underscore host and uppercase API_V2_PORT.
        Check camel case open panel. PascalCase build cache.
        Use double dash plan, not dash p.
        """)
    #expect(result.text == """
      Use EDGE_HOST and API_V2_PORT.
      Check openPanel. BuildCache.
      Use --plan, not dash p.
      """)
    #expect(result.applied == 5)
  }

  @Test func conflictingStylesAndNegationsStayLiteral() {
    let text = """
      Don't make it all caps edge underscore host. Never use camel case test run.
      Avoid upper case edge underscore host. Do not use Pascal case test run.
      Uppercase test run. Pascal case other task. All caps API.
      “All caps edge underscore host” or "camel case other task".
      """
    let result = PromptIdentifiers.apply(["EDGE_HOST", "TestRun", "otherTask", "API"], to: text)
    #expect(result.text == text && result.applied == 0)
    let prose = "All caps. Edge underscore host. Keep all caps in this heading."
    #expect(PromptIdentifiers.apply(["EDGE_HOST"], to: prose).text == "All caps. EDGE_HOST. Keep all caps in this heading.")
  }

  @Test func anOverlappingHintCannotConsumeAnEarlierReplacement() {
    let result = PromptIdentifiers.apply(["AllCaps", "TEST_KEY"], to: "Use all caps test underscore key.")
    #expect(result.text == "Use AllCaps TEST_KEY." && result.applied == 2)
  }

  @Test func aSelectedFilenameCanOfferANearbySpellingWithoutChangingCleanup() {
    let path = "test slash api slash panel dot swift"
    let names = ["tests/api/Panel.swift", "test/apis/Panel.swift", "tests/apis/Panel.swift"]
    #expect(PromptIdentifiers.choices(for: path, from: names) == Array(names.prefix(2)))
    #expect(PromptIdentifiers.apply(names, to: path).text == path)
    #expect(PromptIdentifiers.choices(for: "tests/api/Panel.swift", from: names) == [names[2]])
    #expect(PromptIdentifiers.choices(for: "log dot cSV", from: ["log.tsv"]) == ["log.tsv"])
    #expect(PromptIdentifiers.choices(for: "BUILD underscore CACHES", from: ["BUILD_CACHE"]) == ["BUILD_CACHE"])
  }

  @Test func nearbySpellingsCannotChangeQuantitiesFlagsOrRestrictions() {
    let cases = [
      ("team slash log dash 19 dot txt", "team/log-91.txt"),
      ("run dash 20 26 dot json", "run-2026.json"),
      ("records dash file", "records/file"),
      ("dash dash dried", "--dried"),
      ("--force", "--forge"),
      ("do not stop", "DoNowStop"),
      ("not slash trial", "now/trial"),
      ("now slash trial", "not/trial"),
      ("run\nslash task", "run/task"),
      ("a dot c", "a.h"),
      ("room dot swift", "../room.swift"),
      ("any", "and"),
    ]
    for (words, name) in cases {
      #expect(PromptIdentifiers.choices(for: words, from: [name]).isEmpty)
    }
    let many = Array(repeating: "other.txt", count: 40) + ["tests/api"]
    #expect(PromptIdentifiers.choices(for: "test slash api", from: many).isEmpty)
  }
}
