import Foundation
import Testing
@testable import KhulumaCore

struct ScreenNamesTests {
  typealias Name = ScreenNames.Name
  let telnyx = Name(text: "Telnyx", count: 3)

  @Test func countsAllOccurrencesAndRanksStableTies() {
    let text = "Telnyx first. Brevo too. compare Brevo and Telnyx with Twilio TWILIO twilio"
    #expect(ScreenNames.extract(from: text) == [
      Name(text: "Twilio", count: 3), Name(text: "Telnyx", count: 2), Name(text: "Brevo", count: 2),
    ])
    #expect(ScreenNames.extract(from: text, limit: 1).first?.text == "Twilio")
    #expect(ScreenNames.extract(from: text, limit: 0).isEmpty)
    #expect(ScreenNames.extract(from: "telnyx then Telnyx") == [Name(text: "Telnyx", count: 2)])
    #expect(ScreenNames.extract(from: "see TELNYX then Telnyx") == [Name(text: "Telnyx", count: 2)])
  }

  @Test func extractsIdentifiersButSkipsLabelsAndSentenceOpeners() {
    let text = """
      Ricardo spoke. Ricardo wrote: Ricardo agreed.
      OpenCode API Qwen3 AI Recent Sidebar Settings Search Home File Edit View Window
      Help New Open Save Close Share More Today Monday Sunday January December NOTE
      """
    // Acronyms, digits and identifiers are left to ContextHints.
    #expect(ScreenNames.extract(from: text).map(\.text) == ["OpenCode"])
  }

  @Test func countsLineOpeningNamesOnlyWhenTheyAreNotOrdinaryWords() {
    let sidebar = "Telnyx pricing comparison\nDeploy the website\nTelnyx setup\nArchive"
    let known: Set<String> = ["deploy", "archive", "pricing", "comparison", "website", "setup"]
    #expect(ScreenNames.extract(from: sidebar).isEmpty)
    #expect(ScreenNames.extract(from: sidebar) { known.contains($0) } == [Name(text: "Telnyx", count: 2)])
    // Dictionary words never take a name's place, wherever they appear.
    let labels = "ask about Launch and Launch, then Pilot, Pilot and Telnyx"
    #expect(ScreenNames.extract(from: labels) { ["launch", "pilot"].contains($0) } == [Name(text: "Telnyx", count: 1)])
  }

  @Test func correctsBrandNamesAndPreservesFormatting() {
    let names = [telnyx, Name(text: "Twilio", count: 2), Name(text: "Brevo", count: 2)]
    for (input, expected) in [
      ("Yeah, so we'll look into Telnix properly tomorrow.", "Yeah, so we'll look into Telnyx properly tomorrow."),
      ("what are Telnix prices", "what are Telnyx prices"),
      ("use Telnix's API", "use Telnyx's API"),
      ("things like Twillo or Brevo", "things like Twilio or Brevo"),
      ("  I\t“Telnix’s”  API!\n", "  I\t“Telnyx’s”  API!\n"),
      ("Okay, Telnix prices are lower.", "Okay, Telnyx prices are lower."),
      ("So Telnix is cheaper.", "So Telnyx is cheaper."),
    ] {
      let result = ScreenNames.respell(input, names: names) { _ in false }
      #expect(result.text == expected)
      #expect(result.applied == 1)
    }
    #expect(ScreenNames.respell("use Telnix and Twillo", names: names) { _ in false }.applied == 2)
  }

  @Test func protectsSentenceStartsTitlesAndIdentifiers() {
    for input in [
      "Telnix is great.", "try telnix", "read The Telnix Story", "ask Big Telnix",
      "try telnix.com", "try Telnix.com", "try Telnix_id", "try my_Telnix",
      "try a/Telnix", "try Telnix@example.com", "try my-Telnix", "try Telnix3",
      "try Telnix'ed", "try https://host/Telnix", "try /Telnix", "try Telnix?query", "read Adam’s Telnix Story",
    ] + [".", "!", "?", ":", "\n"].map({ "done" + $0 + " “Telnix”" }) {
      let result = ScreenNames.respell(input, names: [telnyx]) { _ in false }
      #expect(result.text == input)
      #expect(result.applied == 0)
    }
  }

  @Test func capitalsOnlyNamesNeverRespell() {
    for names in [[Name(text: "TELNYX", count: 1)], [Name(text: "TELNYX", count: 3)]] {
      #expect(ScreenNames.respell("use Telnix", names: names) { _ in false }.applied == 0)
    }
  }

  @Test func titleGuardLooksAtTheWholeGapToThePreviousWord() {
    // A capitalised token ending in a digit still starts a title run.
    #expect(ScreenNames.respell("read Chapter2 Telnix Story", names: [telnyx]) { _ in false }.applied == 0)
    // Punctuation followed by extra spaces still separates the words.
    #expect(ScreenNames.respell("Okay,  Telnix prices", names: [telnyx]) { _ in false }.text == "Okay,  Telnyx prices")
  }

  @Test func aClearScreenMajoritySettlesAMisheardSpellingItAlsoShows() {
    let mixed = [Name(text: "Telnyx", count: 6), Name(text: "Telnix", count: 3)]
    #expect(ScreenNames.respell("go with Telnix", names: mixed) { _ in false }.text == "go with Telnyx")
    #expect(ScreenNames.respell("go with Telnyx", names: mixed) { _ in false }.applied == 0)
    let close = [Name(text: "Telnyx", count: 5), Name(text: "Telnix", count: 3)]
    #expect(ScreenNames.respell("go with Telnix", names: close) { _ in false }.applied == 0)
  }

  @Test func protectsKnownVisibleAndAmbiguousWords() {
    let marc = [Name(text: "Marc", count: 5)]
    #expect(ScreenNames.respell("ask Mark", names: marc) { $0 == "mark" }.applied == 0)
    #expect(ScreenNames.respell("ask Mark", names: marc) { _ in false }.text == "ask Marc")
    for names in [
      [telnyx, Name(text: "Telnix", count: 2)],
      [telnyx, Name(text: "Telnex", count: 2)],
      [Name(text: "Telnyx", count: 1)],
      [Name(text: "Telnyx3", count: 4)],
    ] {
      #expect(ScreenNames.respell("try Telnix", names: names) { _ in false }.applied == 0)
    }
  }

  @Test func enforcesFirstLetterSoundAndEditLimits() {
    for (heard, target) in [("Versal", "Vercel"), ("Karl", "Carl"), ("Jann", "Jenn")] {
      let names = [Name(text: target, count: 3)]
      #expect(ScreenNames.respell("ask " + heard, names: names) { _ in false }.applied == 0)
    }
    let names = [Name(text: "OpenCode", count: 1)]
    #expect(ScreenNames.respell("use Opencode", names: names) { _ in false }.applied == 0)
    #expect(ScreenNames.respell("use Openkode", names: names) { _ in false }.text == "use OpenCode")
    // A spelling with capitals inside was chosen on purpose, even when the
    // screen shows a misheard version of it.
    let misheard = [Name(text: "Westerm", count: 3)]
    #expect(ScreenNames.respell("open WezTerm now", names: misheard) { _ in false }.applied == 0)
    #expect(ScreenNames.respell("use OpenKode", names: names) { _ in false }.applied == 0)
    #expect(ScreenNames.editDistance(Array("ab"), Array("ba")) == 1)
    #expect(ScreenNames.editDistance(Array("ca"), Array("abc")) == 2)
  }

  @Test func soundKeyMatchesHex() {
    typealias Key = ScreenNames.SoundKey
    for (a, b) in [("Versal", "Vercel"), ("Jeff", "Geoff"), ("Sara", "Sarah"),
                   ("Study", "Studio"), ("Philip", "Phillip"), ("Telnix", "Telnyx"), ("Twillo", "Twilio")] {
      #expect(Key(a) == Key(b))
    }
    for (a, b) in [("Jen", "Jon"), ("Jan", "Jon"), ("Aim", "Aimee")] {
      #expect(Key(a) != Key(b))
    }
  }

  @Test func leavesOrdinaryProseAlone() {
    let names = [telnyx, Name(text: "Twilio", count: 2), Name(text: "Brevo", count: 2),
                 Name(text: "Khuluma", count: 4), Name(text: "Ricardo", count: 3),
                 Name(text: "Parakeet", count: 2), Name(text: "OpenCode", count: 1)]
    let text = """
      On Monday we walked over to the park with Richard and the children.
      We brought a book about birds and watched a parakeet fly between the trees.

      I told Mark that the tennis courts were closed. He said we could play on
      Tuesday instead, if the weather held and we could borrow a racket.

      When we got home, Ricardo had left a note about the new phone plan.
      We agreed to check the prices again in January before making a decision.
      """
    let result = ScreenNames.respell(text, names: names) { _ in false }
    #expect(result.text == text)
    #expect(result.applied == 0)
  }

  @Test func extractsWholeWindowQuickly() {
    let line = "We discussed Telnyx and Twilio, the OpenCode API and Qwen3 in Settings. Compare Telnix with Brevo.\n"
    let text = String(repeating: line, count: 32768 / line.utf8.count)
    let start = ContinuousClock.now
    let names = ScreenNames.extract(from: text)
    let elapsed = ContinuousClock.now - start
    print("ScreenNames.extract \(text.utf8.count) bytes in \(elapsed)")
    #expect(names.first?.count == 32768 / line.utf8.count)
    #expect(elapsed < .milliseconds(500))

    let candidates = names.filter { $0.text != "Telnix" }
    let transcript = text.replacingOccurrences(of: "Compare", with: "compare")
    let before = ContinuousClock.now
    let result = ScreenNames.respell(transcript, names: candidates) { _ in false }
    let duration = ContinuousClock.now - before
    #expect(result.applied == 32768 / line.utf8.count)
    #expect(duration < .milliseconds(500))
  }
}
