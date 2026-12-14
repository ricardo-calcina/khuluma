import Foundation
import KhulumaCore
import Testing

/// Synthetic prompts only. The alternative stands in for a second recognizer's
/// raw reading; timed words stand in for the primary recognizer's output
/// before cleanup.
struct PromptComparisonTests {
  private typealias Word = PromptComparison.TimedWord

  /// Timed words 300 ms apart, each 250 ms long.
  private func timed(_ text: String) -> [Word] {
    text.split(separator: " ").enumerated().map {
      Word(text: String($1), startMs: $0 * 300, endMs: $0 * 300 + 250)
    }
  }

  private func only(_ comparison: PromptComparison) throws -> PromptComparison.Difference {
    try #require(comparison.differences.count == 1, "\(comparison.differences)")
    return comparison.differences[0]
  }

  private func accepting(_ primary: String, _ alternative: String) throws -> String {
    let comparison = PromptComparison(primary: primary, alternative: alternative)
    return try #require(comparison.applying(try only(comparison), to: primary))
  }

  @Test func selectionAndPlaybackRespectUTF16AndRepeatedWords() throws {
    let text = "Keep 🎉 the “second” one, then the second one."
    let map = PromptComparison(primary: text, alternative: "",
                               timedWords: timed("Keep 🎉 the second one then the second one"))
    let range = try #require(map.selection(forTimedWord: 3))
    #expect(range == (text as NSString).range(of: "second"))
    #expect(map.playback(for: range) == 900...1150)
    let last = try #require(map.selection(forTimedWord: 7))
    #expect(range != last)
    #expect(map.playback(for: last) == 2100...2350)
    #expect(map.playback(for: (text as NSString).range(of: "the second one.")) == 1800...2650)
    #expect(map.playback(for: (text as NSString).range(of: "“")) == nil)
  }

  @Test func playbackNeverSpansDiscardedOrAmbiguousAudio() {
    let map = PromptComparison(primary: "Keep this version.", alternative: "",
                               timedWords: timed("Keep that draft this this version"))
    #expect(map.selection(forTimedWord: 1) == nil)
    #expect(map.selection(forTimedWord: 3) == nil)
    #expect(map.selection(forTimedWord: 4) == nil)
    #expect(map.playback(for: NSRange(location: 0, length: 17)) == nil)
    #expect(map.playback(for: NSRange(location: 0, length: 4)) == 0...250)
    #expect(map.playback(for: NSRange(location: NSNotFound, length: Int.max)) == nil)
    #expect(map.playback(for: NSRange(location: -1, length: 1)) == nil)
    #expect(map.playback(for: NSRange(location: 0, length: 0)) == nil)
    #expect(map.selection(forTimedWord: Int.max) == nil)
    let bad = PromptComparison(primary: "Test", alternative: "",
                               timedWords: [Word(text: "test", startMs: 120, endMs: 30)])
    #expect(bad.selection(forTimedWord: 0) == nil)
    #expect(bad.playback(for: NSRange(location: 0, length: 4)) == nil)
  }

  // MARK: - Meaning differences

  @Test func numberInATechnicalPromptIsCritical() throws {
    let primary = "Set the request timeout in `config/server.ts` to 30 seconds, then rerun pnpm test."
    let comparison = PromptComparison(
      primary: primary,
      alternative: "set the request timeout in config/server.ts to 13 seconds then rerun pnpm test")
    let difference = try only(comparison)
    #expect(difference.original == "30")
    #expect(difference.replacement == "13")
    #expect(difference.isCritical)
    #expect(difference.context == "…in `config/server.ts` to 30 seconds, then rerun…")
    #expect(comparison.applying(difference, to: primary)
      == "Set the request timeout in `config/server.ts` to 13 seconds, then rerun pnpm test.")
  }

  @Test func negationsAndCommandWordsAreCritical() throws {
    let dropped = try only(PromptComparison(
      primary: "Do not force push the branch.", alternative: "Do force push the branch."))
    #expect(dropped.original == "not" && dropped.replacement.isEmpty && dropped.isCritical)

    let added = try only(PromptComparison(
      primary: "Please merge it.", alternative: "please don’t merge it"))
    #expect(added.original.isEmpty && added.replacement == "don’t" && added.isCritical)
    #expect(try accepting("Please merge it.", "please don’t merge it") == "Please don’t merge it.")

    #expect(try only(PromptComparison(primary: "Go ahead and deploy.", alternative: "Wait and deploy.")).isCritical)
    #expect(!(try only(PromptComparison(primary: "Paint the shed blue.", alternative: "Paint the shed green.")).isCritical))
  }

  @Test func shortPromptsStillCompare() throws {
    let difference = try only(PromptComparison(primary: "Stop.", alternative: "Start"))
    #expect(difference.original == "Stop" && difference.replacement == "Start" && difference.isCritical)
  }

  @Test func codeIsCaseSensitiveButProseIsNot() throws {
    let code = try only(PromptComparison(primary: "Use URLSession here.", alternative: "Use UrlSession here."))
    #expect(code.original == "URLSession" && code.replacement == "UrlSession" && code.isCritical)
    #expect(try only(PromptComparison(primary: "Run rm -rf build.", alternative: "run rm -f build")).replacement == "-f")
    #expect(PromptComparison(primary: "Rename userId please.", alternative: "rename userid please").differences.isEmpty)
    #expect(PromptComparison(primary: "Ship it, then wait.", alternative: "ship it then Wait").differences.isEmpty)
  }

  // MARK: - Noise

  @Test func punctuationCaseAndUnicodeFormsAreNotDifferences() {
    let pairs = [
      ("Ship it, then wait.", "ship it then wait"),
      ("“Hello,” she said — twice!", "hello she said twice"),
      ("It's done; isn't it?", "it’s done isn’t it"),
      ("Order a café crème.", "order a cafe\u{301} cre\u{300}me"),
    ]
    for (primary, alternative) in pairs {
      #expect(PromptComparison(primary: primary, alternative: alternative).differences.isEmpty, "\(primary)")
    }
  }

  @Test func emphasisAndDeliberateRepeatsAreKept() {
    let pairs = [
      ("Do NOT delete the cache.", "do not delete the cache"),
      ("This is very, very important.", "this is very important"),
      ("No no no, keep the old one.", "no keep the old one"),
      ("Run it again, run it again now.", "run it again now"),
    ]
    for (primary, alternative) in pairs {
      #expect(PromptComparison(primary: primary, alternative: alternative).differences.isEmpty, "\(primary)")
    }
  }

  @Test func cleanupFormattingIsNotOfferedBack() {
    let pairs = [
      ("Rebuild the index.", "um rebuild the uh index"),
      ("Open the build log.", "open the the build log"),
      ("Wait 25 minutes.", "wait twenty five minutes"),
      ("Book 1,200 seats.", "book one thousand two hundred seats"),
      ("Write the follow-up.", "write the follow up"),
      ("Email support@example.com today.", "email support at example dot com today"),
      ("Open src/main.swift now.", "open src slash main dot swift now"),
      ("Set the user_id field.", "set the user underscore id field"),
      ("Call foo() then run the build.", "call foo then run the build"),
      ("Allow 1,200 requests.", "allow 1200 requests"),
      ("Wait 121 minutes.", "wait one hundred and twenty-one minutes"),
      ("Don't touch it.", "dont touch it"),
    ]
    for (primary, alternative) in pairs {
      #expect(PromptComparison(primary: primary, alternative: alternative).differences.isEmpty, "\(primary)")
    }
  }

  @Test func punctuationAndGroupingCanChangeAnInstruction() throws {
    for (before, after) in [
      ("1.5", "15"), (".5", "5"), ("-10", "10"), ("+5", "-5"), ("1,5", "15"),
      ("20%", "20"), ("1:30", "130"), ("12", "1 2"), ("3", "one two"), ("007", "seven"),
      ("--force", "force"), ("-rf", "rf"), ("!=0", "=0"), ("src/app", "srcapp"),
      (".env", "env"), ("C++", "C#"), ("a_b", "ab"), ("1-2", "12"),
    ] {
      let source = "Use \(before) for this step."
      let other = "Use \(after) for this step."
      let diff = PromptComparison(primary: source, alternative: other)
      let change = try only(diff)
      #expect(change.isCritical)
      #expect(diff.applying(change, to: source) == other)
    }
  }

  @Test func preserveAgentActionsAndAmbiguousContractions() throws {
    for command in ["ship", "push", "approve", "deploy", "enable", "keep", "deny", "until", "unless"] {
      let diff = PromptComparison(primary: "Please \(command) this.", alternative: "Please inspect this.")
      #expect(try only(diff).isCritical)
    }
    let diff = PromptComparison(primary: "Then we’ll check it.", alternative: "Then well check it.")
    #expect(try only(diff).replacement == "well")
  }

  @Test func profanityIsComparedButCensoringIsNotOffered() throws {
    #expect(PromptComparison(primary: "This fucking build is broken.", alternative: "this f***ing build is broken")
      .differences.isEmpty)
    let uncensored = try only(PromptComparison(
      primary: "This f***ing build is broken.", alternative: "this fucking build is broken"))
    #expect(uncensored.replacement == "fucking" && !uncensored.isCritical)
    #expect(try accepting("Damn, the build broke.", "dam the build broke") == "Dam, the build broke.")
  }

  // MARK: - Accepting

  @Test func acceptingKeepsSpacingAndPunctuation() throws {
    let cases = [
      ("Ship it now.", "ship it", "Ship it."),
      ("Ship it.", "ship it now", "Ship it now."),
      ("Ship it.", "ship it. Now.", "Ship it. Now."),
      ("Wait, stop, go.", "wait go", "Wait, go."),
      ("Do not, please.", "do please", "Do, please."),
      ("We ship it, now.", "we ship it", "We ship it."),
      ("So we ship it.", "we ship it", "We ship it."),
      ("We ship it.", "so we ship it", "So we ship it."),
      ("Ship it. Then test.", "Ship it. Skip test.", "Ship it. Skip test."),
      ("ship it. then test it.", "ship it. skip test it.", "ship it. Skip test it."),
      ("We then test.", "We. Then test.", "We then test."),
      ("Push to the main branch.", "Push to the. Main branch.", "Push to the main branch."),
      ("Send it to Alice.", "send it to Alice Smith", "Send it to Alice Smith."),
      ("Push the  tag\nthen  release.", "push the tags then release", "Push the  tags\nthen  release."),
      ("Merge the PR.", "merge PR", "Merge PR."),
    ]
    for (primary, alternative, expected) in cases {
      let comparison = PromptComparison(primary: primary, alternative: alternative)
      if comparison.differences.isEmpty {
        #expect(primary == expected, "\(primary) → \(alternative)")
      } else {
        #expect(comparison.applying(try only(comparison), to: primary) == expected, "\(primary) → \(alternative)")
      }
    }
  }

  @Test func sentenceStartChangesCarryTheNextWord() throws {
    let difference = try only(PromptComparison(primary: "So we ship it.", alternative: "we ship it"))
    #expect(difference.original == "So we" && difference.replacement == "We")
  }

  @Test func realUnicodeIsReplacedExactly() throws {
    let primary = "Résumé für Größe 😀: café über naïve façade 東京"
    let comparison = PromptComparison(primary: primary, alternative: "résumé für größe 😀 cafe über naïve façade 東京")
    let difference = try only(comparison)
    #expect(difference.original == "café" && difference.replacement == "cafe")
    #expect(comparison.applying(difference, to: primary) == "Résumé für Größe 😀: cafe über naïve façade 東京")
    #expect(try accepting("Meet in 東京 tomorrow.", "meet in 京都 tomorrow") == "Meet in 京都 tomorrow.")
  }

  @Test func repeatedAnchorsPickTheRightOccurrence() throws {
    let primary = "Copy the file to the server, not the file to the client."
    let comparison = PromptComparison(
      primary: primary, alternative: "copy the file to the server not the files to the client")
    let difference = try only(comparison)
    #expect(difference.original == "file" && difference.replacement == "files")
    #expect(difference.context == "…server, not the file to the client.")
    #expect(comparison.applying(difference, to: primary) == "Copy the file to the server, not the files to the client.")
  }

  @Test func staleTextAndForeignDifferencesAreRefused() throws {
    let primary = "Deploy to staging."
    let comparison = PromptComparison(primary: primary, alternative: "deploy to production")
    let difference = try only(comparison)
    #expect(comparison.applying(difference, to: "Deploy to staging now.") == nil)
    #expect(comparison.applying(difference, to: primary + " ") == nil)

    let other = try only(PromptComparison(primary: primary, alternative: "deploy to prod"))
    #expect(other.id == difference.id)
    #expect(comparison.applying(other, to: primary) == nil)

    let two = PromptComparison(primary: "Deploy staging code today.", alternative: "deploy production code tomorrow")
    let second = try #require(two.differences.last)
    #expect(second.id == 1)
    #expect(comparison.applying(second, to: primary) == nil)
  }

  // MARK: - Bounds

  @Test func unrelatedOrEmptyReadingsHaveNoDifferences() {
    #expect(PromptComparison(primary: "Refactor the parser and add tests for it.", alternative: "").differences.isEmpty)
    #expect(PromptComparison(primary: "", alternative: "").differences.isEmpty)
    #expect(PromptComparison(primary: "Hello world", alternative: " ").differences.isEmpty)
    #expect(PromptComparison(primary: "", alternative: "hello world").differences.isEmpty)
    #expect(PromptComparison(
      primary: "Refactor the parser and add tests for it.",
      alternative: "thanks for watching please subscribe").differences.isEmpty)
  }

  @Test func longPromptWithChangesAtBothEndsKeepsTheFinalInstruction() throws {
    let middle = (0..<2_000).map { "project\($0)" }.joined(separator: " ")
    let prompt = "Try alpha on \(middle) then release it."
    let other = "Try beta on \(middle) then don't release it."
    let diff = PromptComparison(primary: prompt, alternative: other)
    #expect(diff.differences.count == 2)
    let last = try #require(diff.differences.last)
    #expect(last.isCritical)
    #expect(diff.applying(last, to: prompt) == "Try alpha on \(middle) then don't release it.")
  }

  @Test func criticalDifferencesAreKeptWhenDisplayIsFull() {
    let primary = String(repeating: "open this link and ", count: 45) + "send now"
    let alternative = String(repeating: "review this link and ", count: 45) + "don't send now"
    let changes = PromptComparison(primary: primary, alternative: alternative).differences
    #expect(changes.count == 32)
    #expect(changes.contains { $0.isCritical && $0.replacement.contains("don't") })
  }

  @Test func longInputsStayBounded() throws {
    let words = (0..<3_000).map { "word\($0 % 97)" }
    var changed = words
    changed[1_500] = "different"
    let comparison = PromptComparison(primary: words.joined(separator: " "), alternative: changed.joined(separator: " "))
    #expect(try only(comparison).replacement == "different")

    let unrelated = PromptComparison(
      primary: (0..<4_000).map { "alpha\($0)" }.joined(separator: " "),
      alternative: (0..<4_000).map { "beta\($0)" }.joined(separator: " "))
    #expect(unrelated.differences.isEmpty)

    let noisy = (0..<600).map { $0 % 2 == 0 ? "keep\($0)" : "x\($0)" }
    let other = (0..<600).map { $0 % 2 == 0 ? "keep\($0)" : "y\($0)" }
    #expect(PromptComparison(primary: noisy.joined(separator: " "), alternative: other.joined(separator: " "))
      .differences.count == 32)

    let huge = String(repeating: "a ", count: 150_000)
    #expect(PromptComparison(primary: huge, alternative: huge + "b").differences.isEmpty)
  }

  // MARK: - Timing and labels

  @Test func replayRangesFollowTimedWords() throws {
    let primary = "Push the build to main."
    let words = timed("push the build to main")
    let replaced = try only(PromptComparison(primary: primary, alternative: "push the bill to main", timedWords: words))
    #expect(replaced.startMs == 600 && replaced.endMs == 850)

    let inserted = try only(PromptComparison(primary: primary, alternative: "push the build not to main", timedWords: words))
    #expect(inserted.startMs == 600 && inserted.endMs == 1_150)

    let dropped = try only(PromptComparison(primary: primary, alternative: "push build to main", timedWords: words))
    #expect(dropped.startMs == 300 && dropped.endMs == 550)

    let untimed = try only(PromptComparison(primary: primary, alternative: "push the bill to main"))
    #expect(untimed.startMs == nil && untimed.endMs == nil)
  }

  @Test func corruptOrMissingTimingsLeaveRangesEmpty() throws {
    let primary = "Push the build to main."
    let corrupt: [[Word]] = [
      [Word(text: "push", startMs: 0, endMs: 200), Word(text: "the", startMs: 300, endMs: 500),
       Word(text: "build", startMs: 900, endMs: 700), Word(text: "to", startMs: 1_000, endMs: 1_200),
       Word(text: "main", startMs: 1_300, endMs: 1_500)],
      [Word(text: "push", startMs: 0, endMs: 200), Word(text: "the", startMs: 300, endMs: 500),
       Word(text: "build", startMs: 9_000, endMs: 9_200), Word(text: "to", startMs: 1_000, endMs: 1_200),
       Word(text: "main", startMs: 1_300, endMs: 1_500)],
      [Word(text: "push", startMs: -50, endMs: 200), Word(text: "the", startMs: 300, endMs: 500),
       Word(text: "build", startMs: -1, endMs: .max), Word(text: "to", startMs: 1_000, endMs: 1_200),
       Word(text: "main", startMs: 1_300, endMs: 1_500)],
      timed("push the"),
      [Word(text: "", startMs: 0, endMs: 0), Word(text: "  ", startMs: .min, endMs: .min)],
    ]
    for words in corrupt {
      let difference = try only(PromptComparison(primary: primary, alternative: "push the bill to main", timedWords: words))
      #expect(difference.startMs == nil && difference.endMs == nil, "\(words)")
    }
  }

  @Test func labelsUseThePromptSpelling() {
    let comparison = PromptComparison(
      primary: "I think we should ship the API today.", alternative: "",
      timedWords: timed("um I think we should uh ship the api today"))
    #expect(comparison.wordLabel(at: 0) == nil)
    #expect(comparison.wordLabel(at: 1) == "I")
    #expect(comparison.wordLabel(at: 5) == nil)
    #expect(comparison.wordLabel(at: 8) == "API")
    #expect(comparison.wordLabel(at: 9) == "today")
    #expect(comparison.wordLabel(at: 10) == nil)
    #expect(comparison.wordLabel(at: -1) == nil)
  }

  @Test func ambiguousRepeatsHaveNoLabelOrRange() throws {
    let comparison = PromptComparison(
      primary: "Go now, then test.", alternative: "go now then rest", timedWords: timed("go go go now then test"))
    #expect((0...2).allSatisfy { comparison.wordLabel(at: $0) == nil })
    #expect(comparison.wordLabel(at: 3) == "now")
    let difference = try only(comparison)
    #expect(difference.replacement == "rest" && difference.startMs == 1_500 && difference.endMs == 1_750)
  }

  @Test func voiceEditsAreNeverResurrected() throws {
    let spoken = "please send the report to Bob scratch that send the report to Alice by Friday"
    let primary = "Please send the report to Alice by Friday."
    let comparison = PromptComparison(
      primary: primary, alternative: "please send the report to Bob scratch that send the report to Alice by Monday",
      timedWords: timed(spoken))
    let difference = try only(comparison)
    #expect(difference.original == "Friday" && difference.replacement == "Monday")
    #expect(difference.startMs == 4_200 && difference.endMs == 4_450)
    #expect(comparison.applying(difference, to: primary) == "Please send the report to Alice by Monday.")
    // The removed words, and the duplicates that could have matched them, get no label.
    #expect((0...11).allSatisfy { comparison.wordLabel(at: $0) == nil || $0 == 0 })
    #expect(comparison.wordLabel(at: 12) == "Alice")

    let filler = PromptComparison(
      primary: "Rebuild the index.", alternative: "rebuild the like index",
      timedWords: timed("rebuild the like index"))
    #expect(filler.differences.isEmpty)
  }
}
