import KhulumaCore
import Testing

struct StartingRouteTests {
  @Test func stopOverMockupOnlySubmitsAnEmptyAutoSendingThread() {
    for empty in [true, false] {
      for send in [true, false] {
        let target = StartingRoute.Capture.t3(empty: empty)
        #expect(StartingRoute.decide(target, focused: false, autoSend: send) ==
                (empty && send ? .submitThread : .keep))
        #expect(StartingRoute.decide(target, focused: true, autoSend: send) == .foreground)
      }
    }
  }

  @Test func neverSendKeysToAnUnverifiedOrBackgroundField() {
    for send in [true, false] {
      for focused in [true, false] {
        #expect(StartingRoute.decide(.unavailable, focused: focused, autoSend: send) == .keep)
        #expect(StartingRoute.decide(.nativeField, focused: focused, autoSend: send) ==
                (focused ? .foreground : .insertText))
      }
    }
  }

  @Test func codexQuestionBoxUsesAppActivationOnlyInTheExplicitHybrid() {
    // A web question box has no verified native editor identity.
    #expect(StartingRoute.plan(target: "locked", bundleID: "com.openai.codex") == .exact)
    #expect(StartingRoute.decide(.unavailable, focused: true, autoSend: true) == .keep)
    #expect(StartingRoute.plan(target: "t3", bundleID: "com.openai.codex") == .restoreApp)
    #expect(StartingRoute.plan(target: "t3", bundleID: nil) == .unavailable)
    #expect(StartingRoute.plan(target: "t3", bundleID: StartingRoute.t3BundleID) == .exact)
    #expect(StartingRoute.plan(target: "restore", bundleID: StartingRoute.t3BundleID) == .ordinary)
    #expect(DeliveryTarget.deliveryApp(pasteTarget: "t3", retargeted: false, original: "Codex",
                                      frontmostAtStop: "Preview") == "Codex")
  }

  @Test func historyUsesTheStartingAppEvenAfterSwitching() {
    #expect(DeliveryTarget.deliveryApp(pasteTarget: "locked", retargeted: false, original: "T3 Code",
                                       frontmostAtStop: "Preview") == "T3 Code")
  }
}
