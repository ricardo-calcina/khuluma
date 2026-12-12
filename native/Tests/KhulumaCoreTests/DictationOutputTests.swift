import KhulumaCore
import Testing

struct DictationOutputTests {
  @Test func literalOutputBypassesAllRewritesAndSending() {
    for matched in [true, false] {
      let result = DictationOutput(
        heard: "insert signature", local: "Camel case user profile.", developerMode: true,
        snippet: { matched && $0 == "insert signature" ? "Exact\nbody" : nil },
        cloud: { _ in Issue.record("Unexpected upload"); return nil },
        hints: { _ in Issue.record("Unexpected rewrite"); return "" })
      #expect(result.text == (matched ? "Exact\nbody" : "userProfile"))
      #expect(!result.allowsAutoSend)
    }
  }

  @Test func normalOutputUsesHintsLast() {
    let result = DictationOutput(heard: "hello", local: "Hello", developerMode: false,
                                 snippet: { _ in nil }, cloud: { $0 + " world" }, hints: { $0 + "!" })
    #expect(result.text == "Hello world!")
    #expect(result.allowsAutoSend)
  }

  @Test func draftIsHistoryOnly() {
    var record = TakeRecord(takeId: "draft", status: "scratchpad", delivered: false)
    record.text = "First take"
    #expect(TakeRecorder.needsHistory(record))
    #expect(!TakeRecorder.wantsUsage(record))
    #expect(TakeResult.drafted(recorded: false).keepsAudio)
    #expect(TakeResult.drafted(recorded: true).settlesAudio)
  }
}
