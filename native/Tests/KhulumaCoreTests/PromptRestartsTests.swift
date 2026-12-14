import Foundation
import Testing
@testable import KhulumaCore

struct PromptRestartsTests {
  private let first = ("Review the the new build.", "Review the new build.")
  private let second = ("Leave the, the old version alone.", "Leave the old version alone.")

  @Test func weakLabelsRequireIndependentSupportAndNoContradiction() {
    let one = PromptRestarts(pairs: [
      ("Try the the new one and keep the the other one.", "Try the new one and keep the other one.")
    ])
    #expect(one.count == 0)
    let veto = PromptRestarts(pairs: [first, second, ("Like the the original?", "Like the the original?")])
    #expect(veto.count == 0)
    let unrelated = PromptRestarts(pairs: [first, (second.0, "The weather is nice.")])
    #expect(unrelated.count == 0)
  }

  @Test func learnsOnlyTheDoubledWordPreservingEverythingElse() throws {
    let model = PromptRestarts(pairs: [first, second])
    let text = "🦜 Try the the new icon. Keep the, the other files."
    let refined = model.apply(text)
    #expect(refined.text == "🦜 Try the new icon. Keep the other files.")
    #expect(refined.edits == 2)
    #expect(model.apply(refined.text).edits == 0)
    #expect(model.apply(text, protecting: ["the"]).text == text)
    let data = try model.encoded()
    #expect(!String(decoding: data, as: UTF8.self).contains("build"))
    #expect(PromptRestarts(data: data)?.apply(text).text == refined.text)
  }

  @Test func repeatedEmphasisAndCriticalInstructionsRemain() throws {
    let file = #"{"version":1,"indices":[0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23]}"#
    let model = try #require(PromptRestarts(data: Data(file.utf8)))
    for text in [
      "No, no, don’t ship yet.", "I never, never asked.", "That’s really, really fucking good.",
      "Keep The The in Library.", "What it is is a very, very odd word.", "Read that that was valid.",
      "I think I think more clearly.", "We had had enough.", "We, we, we need a break.",
      "Please wait, wait, wait!", "I can't. I can't do this.", "Use the the 3 values.",
      "Run ./the the tests.", "Add the the API.", "Keep “the the new build” intact.",
      "Go go go! Stop stop stop.", "Do not not use it.", "Send to to@example.com",
    ] {
      #expect(model.apply(text).text == text, "\(text)")
    }
    #expect(PromptRestarts(data: Data(#"{"version":1,"indices":[24]}"#.utf8)) == nil)
  }
}
