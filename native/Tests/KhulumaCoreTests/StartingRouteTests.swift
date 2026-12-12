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

  @Test func historyUsesTheStartingAppEvenAfterSwitching() {
    #expect(DeliveryTarget.deliveryApp(pasteTarget: "locked", retargeted: false, original: "T3 Code",
                                       frontmostAtStop: "Preview") == "T3 Code")
  }
}
