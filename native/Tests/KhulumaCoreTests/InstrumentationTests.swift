import Foundation
import Testing
@testable import KhulumaCore

struct TakeLogTests {
  @Test func formatsKeyValuePairsAndSkipsNils() {
    var line = TakeLog()
    line.add("path", "native")
    line.add("record", 3200)
    line.add("total", ms: 1911.6)
    line.add("missing", nil as Int?)
    line.add("target", "Google Chrome")
    line.add("error", "said \"no\" \\ twice\nreally")
    line.add("empty", "")
    #expect(line.line
      == #"take: path=native record=3200 total=1912 target="Google Chrome" error="said \"no\" \\ twice really" empty="""#)
  }

  @Test func quotesValuesThatWouldBreakParsing() {
    #expect(TakeLog.quoted("a=b") == #""a=b""#)
    #expect(TakeLog.quoted("tab\there") == #""tab here""#)
    #expect(TakeLog.quoted("Claude") == "Claude")
  }

  @Test func formatsModelLabelsUnquoted() {
    for label in ["cohere-transcribe-2.0-nano", "parakeet-tdt-0.6b-v3", "scribe_v2"] {
      var line = TakeLog()
      line.add("path", "native")
      line.add("model", label)
      line.add("record", 3200)
      #expect(line.line == "take: path=native model=\(label) record=3200")
    }
  }
}

struct TakeDaemonStateTests {
  @Test func parsesServerReportedDaemonStates() {
    #expect(TakeDaemonState.parse("warm") == .warm)
    #expect(TakeDaemonState.parse("cold") == .cold)
    #expect(TakeDaemonState.parse("contended") == .contended)
    #expect(TakeDaemonState.parse("unknown") == .unknown)
    #expect(TakeDaemonState.parse(nil) == .unknown)
    #expect(TakeDaemonState.parse("unexpected") == .unknown)
    #expect(TakeDaemonState.parse("") == .unknown)
  }
}

struct TranscriberTimingTests {
  private let settings = TranscriptionSettings(socketPath: "/s", modelPath: "/m")

  @Test func includesEveryFinalWindowAttempt() {
    var timings = NativeTranscriber.Timings()
    timings.passes = [.init(flow: "inline", elapsedMs: 200, daemonMs: 190),
                      .init(flow: "inline", elapsedMs: 300, daemonMs: 280)]
    #expect(timings.pass("inline")?.elapsedMs == 500)
    #expect(timings.pass("inline")?.daemonMs == 470)
    timings.passes.append(.init(flow: "inline", elapsedMs: 25, daemonMs: nil))
    #expect(timings.pass("inline")?.daemonMs == nil)
  }

  @Test func recordsEachPassWithTheDaemonsTime() throws {
    let samples = [Float](repeating: 0, count: 16_000 * 13)
    let result = try NativeTranscriber(settings: settings).transcribeTimed(samples: samples, passes: { _, flow in
      Thread.sleep(forTimeInterval: 0.02)
      return NativeTranscriber.Pass(text: flow == "inline" ? "full" : "tail", daemonMs: flow == "inline" ? 15 : 5)
    })
    let timings = result.timings
    #expect(timings.passes.map(\.flow) == ["inline", "inline-tail"])
    #expect(timings.pass("inline")?.daemonMs == 15)
    #expect(timings.pass("inline-tail")?.daemonMs == 5)
    #expect(timings.passes.allSatisfy { $0.elapsedMs >= 20 })
    #expect(timings.prepMs >= 0 && timings.prepMs < 1000)
  }

  @Test func timesAFailedTailPassWithoutDaemonTime() throws {
    let samples = [Float](repeating: 0, count: 16_000 * 13)
    let result = try NativeTranscriber(settings: settings).transcribeTimed(samples: samples, passes: { _, flow in
      if flow == "inline-tail" { throw DaemonClient.ClientError.daemon(code: "x", message: "y") }
      return NativeTranscriber.Pass(text: "full", daemonMs: 10)
    })
    #expect(result.tailRescueFailed)
    #expect(result.timings.pass("inline-tail")?.daemonMs == nil)
    #expect(result.timings.passes.count == 2)
  }

  @Test func textOnlyTranscribersHaveNoDaemonTime() throws {
    let result = try NativeTranscriber(settings: settings).transcribe(samples: [0.1]) { _, _ in "x" }
    #expect(result.timings.passes.map(\.flow) == ["inline"])
    #expect(result.timings.pass("inline")?.daemonMs == nil)
    #expect(result.timings.daemonState == nil)
  }

  @Test func recordsInlineDaemonStateWithoutLettingTailOverwriteIt() throws {
    let samples = [Float](repeating: 0, count: 16_000 * 13)
    let pcmResult = try NativeTranscriber(settings: settings).transcribeTimed(
      samples: samples,
      pcmPasses: { _, flow in
        NativeTranscriber.Pass(
          text: flow == "inline" ? "full" : "tail",
          daemonMs: 10,
          daemonState: flow == "inline" ? "cold" : "warm")
      },
      wavFallback: { _, _ in
        Issue.record("unexpected wav fallback")
        return NativeTranscriber.Pass(text: "")
      })
    #expect(pcmResult.timings.daemonState == "cold")

    let wavResult = try NativeTranscriber(settings: settings).transcribeTimed(
      samples: samples,
      passes: { _, flow in
        NativeTranscriber.Pass(
          text: flow == "inline" ? "full" : "tail",
          daemonMs: 10,
          daemonState: flow == "inline" ? "contended" : "warm")
      })
    #expect(wavResult.timings.daemonState == "contended")
  }
}

struct DeliveryWaitTests {
  @Test func sumsTheDeliberateWaits() {
    let delivery = Delivery(autosend: true, sendMode: "enter", pasteTarget: "restore",
                            activateDelayMs: 40, sendDelayMs: 35)
    let steps = DeliveryPlan.steps(text: "x", delivery: delivery, hasOriginalApp: true)
    #expect(DeliveryPlan.waitMs(steps) == 40 + DeliveryPlan.minimumSendGapMs)
    let noSend = Delivery(autosend: false, sendMode: "enter", pasteTarget: "current",
                          activateDelayMs: 40, sendDelayMs: 35)
    #expect(DeliveryPlan.waitMs(DeliveryPlan.steps(text: "x", delivery: noSend, hasOriginalApp: true)) == 0)
  }
}
