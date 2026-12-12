import Foundation
import Testing
@testable import KhulumaCore

struct DeliveryTargetTests {
  @Test func neverDeliversToKhulumaItself() {
    #expect(DeliveryTarget.isSelf(frontmostPID: 42, ownPID: 42))
    #expect(!DeliveryTarget.isSelf(frontmostPID: 7, ownPID: 42))
    #expect(!DeliveryTarget.isSelf(frontmostPID: nil, ownPID: 42))
  }

  @Test func everyKeyRequiresTheIntendedExternalAppToHaveFocus() {
    let intended: Int32 = 7, own: Int32 = 42
    #expect(DeliveryTarget.canPostKey(frontmostPID: intended, intendedPID: intended, ownPID: own))
    #expect(!DeliveryTarget.canPostKey(frontmostPID: 9, intendedPID: intended, ownPID: own))
    #expect(!DeliveryTarget.canPostKey(frontmostPID: nil, intendedPID: intended, ownPID: own))
    #expect(!DeliveryTarget.canPostKey(frontmostPID: nil, intendedPID: nil, ownPID: own))
    #expect(!DeliveryTarget.canPostKey(frontmostPID: own, intendedPID: own, ownPID: own))
  }

  @Test func aTakeStartedWithKhulumaInFrontIsForTheLastOtherApp() {
    let isSelf = { (app: String) in app == "Khuluma" }
    #expect(DeliveryTarget.original(frontmost: "Ghostty", lastExternal: "Claude", isSelf: isSelf) == "Ghostty")
    #expect(DeliveryTarget.original(frontmost: "Khuluma", lastExternal: "Claude", isSelf: isSelf) == "Claude")
    #expect(DeliveryTarget.original(frontmost: "Khuluma", lastExternal: nil, isSelf: isSelf) == nil)
    #expect(DeliveryTarget.original(frontmost: "Khuluma", lastExternal: "Khuluma", isSelf: isSelf) == nil)
    #expect(DeliveryTarget.original(frontmost: nil as String?, lastExternal: "Claude", isSelf: isSelf) == nil)
  }

  @Test func retryRestoresOnlyTheExternalAppPinnedWhenPasteWasChosen() throws {
    let own: Int32 = 42, editor: Int32 = 7, other: Int32 = 9
    let target = try #require(DeliveryTarget.original(frontmost: own, lastExternal: editor, isSelf: { $0 == own }))
    func focus(from selected: Int32, now front: Int32?) -> DeliveryTarget.RetryFocus {
      DeliveryTarget.retryFocus(frontmostPID: front, selectedFromPID: selected, targetPID: target, ownPID: own)
    }
    #expect(focus(from: own, now: own) == .activate)
    #expect(focus(from: own, now: editor) == .ready)
    #expect(focus(from: own, now: other) == .cancel)
    #expect(focus(from: own, now: nil) == .cancel)
    #expect(focus(from: editor, now: editor) == .ready)
    #expect(focus(from: editor, now: own) == .cancel)
    #expect(focus(from: editor, now: other) == .cancel)
    #expect(focus(from: other, now: editor) == .cancel)
    #expect(DeliveryTarget.retryFocus(frontmostPID: own, selectedFromPID: own,
                                      targetPID: own, ownPID: own) == .cancel)
  }
}

struct LocalDateTests {
  @Test func isTheGregorianDateInTheGivenZone() throws {
    // 21:30 UTC on 14 Oct is already 15 Oct in Dubai (UTC+4), still 14 Oct in London.
    let instant = try #require(ISO8601DateFormatter().date(from: "2026-10-14T21:30:00Z"))
    #expect(LocalDate.string(for: instant, timeZone: try #require(TimeZone(identifier: "Asia/Dubai"))) == "2026-10-15")
    #expect(LocalDate.string(for: instant, timeZone: try #require(TimeZone(identifier: "Europe/London"))) == "2026-10-14")
  }
}

struct RetargetedDeliveryTests {
  @Test func alreadyFocusedSkipsOnlyTheActivationGap() {
    let policy = Delivery(autosend: true, sendMode: "enter", pasteTarget: "restore", activateDelayMs: 90, sendDelayMs: 35)
    let active = DeliveryPlan.steps(text: "hi", delivery: policy, hasOriginalApp: true, originalAlreadyFocused: true)
    let switched = DeliveryPlan.steps(text: "hi", delivery: policy, hasOriginalApp: true)
    #expect(DeliveryPlan.waitMs(active) == 150)
    #expect(DeliveryPlan.waitMs(switched) == 240)
    #expect(active == switched.filter { $0 != .activateOriginalApp && $0 != .wait(milliseconds: 90) })
    #expect(DeliveryPlan.steps(text: "hi", delivery: policy.withoutSending(), hasOriginalApp: true,
                               originalAlreadyFocused: true) == [.setClipboard("hi"), .shortcut(character: "v", command: true, control: false)])
  }

  @Test func aRetargetedTakeReactivatesItsAppWhateverThePasteTarget() {
    let current = Delivery(autosend: true, sendMode: "enter", pasteTarget: "current", activateDelayMs: 90, sendDelayMs: 35)
    let steps = DeliveryPlan.steps(text: "hi", delivery: current.restoringOriginalApp(), hasOriginalApp: true)
    #expect(steps.prefix(3) == [.setClipboard("hi"), .activateOriginalApp, .wait(milliseconds: 90)])
    #expect(current.restoringOriginalApp().autosend && current.restoringOriginalApp().sendDelayMs == 35)
  }
}

struct DeliveryAppTests {
  @Test func historyRecordsTheAppTheTextIsDeliveredTo() {
    #expect(DeliveryTarget.deliveryApp(pasteTarget: "current", retargeted: false, original: "Ghostty",
                                       frontmostAtStop: "Safari") == "Safari")
    #expect(DeliveryTarget.deliveryApp(pasteTarget: "restore", retargeted: false, original: "Ghostty",
                                       frontmostAtStop: "Safari") == "Ghostty")
    // Started with Khuluma in front: delivered to Ghostty, so Ghostty.
    #expect(DeliveryTarget.deliveryApp(pasteTarget: "current", retargeted: true, original: "Ghostty",
                                       frontmostAtStop: "Khuluma") == "Ghostty")
    #expect(DeliveryTarget.deliveryApp(pasteTarget: nil, retargeted: false, original: "Ghostty",
                                       frontmostAtStop: "Safari") == "Safari")
  }
}

struct DeliveryPostsTests {
  @Test func onlyReportsPostedKeys() {
    var posts = DeliveryPosts()
    func line() -> String {
      var log = TakeLog()
      posts.log(to: &log, stoppedAt: 1000)
      return log.line
    }
    #expect(line() == "take:")
    posts.record(.shortcut(character: "v", command: true, control: false), at: 1210.6)
    #expect(line() == "take: stop_to_paste_post=211")
    for send in [DeliveryStep.key(code: 36, command: false, control: false),
                 .shortcut(character: "j", command: false, control: true)] {
      var sent = posts
      sent.record(send, at: 1365.2)
      var log = TakeLog()
      sent.log(to: &log, stoppedAt: 1000)
      #expect(log.line == "take: stop_to_paste_post=211 paste_to_send_post=155")
    }
  }
}
