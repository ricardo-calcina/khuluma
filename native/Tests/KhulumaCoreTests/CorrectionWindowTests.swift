import Foundation
import Testing
@testable import KhulumaCore

struct CorrectionWindowTests {
  private func caret(_ offset: Int) -> CFRange { CFRange(location: offset, length: 0) }

  @Test func onlyTailPastesAndBoundedSelections() throws {
    #expect(CorrectionWindow(text: "test", count: 9, selection: caret(8)) == nil)
    #expect(CorrectionWindow(text: String(repeating: "😀", count: 1001), count: 0, selection: caret(0)) == nil)
    var watch = try #require(CorrectionWindow(text: "😀 abc", count: 9, selection: CFRange(location: 5, length: 4)))
    let range = watch.range(count: 11, selection: caret(11), verifyingPaste: true)
    let paste = try #require(range)
    #expect(paste.location == 5 && paste.length == 6)
    #expect(watch.range(count: 11, selection: caret(11), verifyingPaste: false)?.length == 0)
    #expect(watch.range(count: 11, selection: caret(4), verifyingPaste: false) == nil)
    #expect(watch.range(count: 11, selection: CFRange(location: 10, length: 2), verifyingPaste: false) == nil)
    #expect(watch.range(count: 11, selection: caret(9), verifyingPaste: false)?.length == 6)
    #expect(watch.range(count: 10, selection: caret(10), verifyingPaste: false)?.length == 5)
    #expect(watch.range(count: 11, selection: caret(11), verifyingPaste: false) == nil)
  }

  @Test func rejectUnverifiedPasteAndTrailingTyping() throws {
    var watch = try #require(CorrectionWindow(text: "test", count: 0, selection: caret(0)))
    #expect(watch.range(count: 4, selection: caret(3), verifyingPaste: true) == nil)
    #expect(watch.range(count: 4, selection: caret(4), verifyingPaste: true)?.length == 4)
    #expect(watch.range(count: 5, selection: caret(5), verifyingPaste: false) == nil)
  }

  @Test func narrowRules() throws {
    let watch = try #require(CorrectionWindow(text: "Open kaluma.", count: 0, selection: caret(0)))
    #expect(watch.suggestion(for: "Open Khuluma.") == .init(heard: "kaluma", write: "Khuluma"))
    for edit in ["Open kaluma.", "Open kalumas.", "Open  Khuluma.", "Close Khuluma.", "Open .",
                 "Open new name.", "Open key123.", "Open user@example.com.", "Open kaluma!"] {
      #expect(watch.suggestion(for: edit) == nil)
    }
  }
}
