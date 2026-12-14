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
}
