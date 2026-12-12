import KhulumaCore
import Testing

struct StartingRouteTests {
  @Test func stopOverMockupOnlySubmitsAnEmptyAutoSendingThread() {
    for empty in [true, false] {
      for send in [true, false] {
        let target = StartingRoute.Capture.t3(startedEmpty: empty, stillEmpty: empty)
        #expect(StartingRoute.decide(target, focused: false, autoSend: send) ==
                (empty && send ? .submitThread : .keep))
        #expect(StartingRoute.decide(target, focused: true, autoSend: send) == .foreground)
      }
    }
  }

  @Test func aColdOrUnresponsiveEditorIsNotAnInWindowPreview() {
    let verified = StartingRoute.Capture.t3(startedEmpty: true, stillEmpty: true)
    #expect(StartingRoute.decide(.unavailable, focused: false, autoSend: true) == .keep)
    #expect(StartingRoute.decide(verified, focused: nil, autoSend: true) == .keep)
    #expect(StartingRoute.decide(verified, focused: false, autoSend: true) == .submitThread)
    #expect(StartingRoute.decide(verified, focused: false, autoSend: false) == .keep)
  }

  @Test func recheckTheOriginalComposerBeforeDeliveryAndBeforeSending() {
    let changed = StartingRoute.Capture.t3(startedEmpty: true, stillEmpty: false)
    let cleared = StartingRoute.Capture.t3(startedEmpty: false, stillEmpty: true)
    for focused in [true, false] {
      #expect(StartingRoute.decide(changed, focused: focused, autoSend: true) == .keep)
      #expect(StartingRoute.decide(cleared, focused: focused, autoSend: true) == .keep)
    }
    #expect(StartingRoute.decide(changed, focused: true, autoSend: true, afterPaste: true) == .foreground)
    #expect(StartingRoute.decide(changed, focused: false, autoSend: true, afterPaste: true) == .keep)
    #expect(StartingRoute.decide(.t3(startedEmpty: true, stillEmpty: true), focused: true,
                                 autoSend: true, afterPaste: true) == .keep)
  }

  @Test func emptyComposerRequiresPositiveLayoutEvidence() {
    func eligible(_ length: Int?, paragraph: Bool = true, placeholder: Bool = true,
                  rows: Int = 2, first: Bool = true, footer: Bool = true) -> Bool {
      StartingRoute.emptyComposer(characterCount: length, emptyParagraph: paragraph,
                                  placeholder: placeholder, rowCount: rows,
                                  editorFirst: first, emptyFooter: footer)
    }
    #expect(eligible(0))
    #expect(eligible(1)) // Trailing ProseMirror break.
    #expect(!eligible(nil))
    #expect(!eligible(2))
    #expect(!eligible(1, paragraph: false))
    #expect(!eligible(1, placeholder: false))
    #expect(!eligible(0, rows: 3)) // Attachment row.
    #expect(!eligible(0, rows: 1))
    #expect(!eligible(0, first: false))
    #expect(!eligible(0, footer: false))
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
