import Foundation
import Testing
@testable import KhulumaCore

/// Settings' footer line: confirmations clear themselves after their moment,
/// errors stay, and a timer for an older confirmation never clears a newer
/// status or error.
@Suite struct TransientStatusTests {
  @Test func confirmationShowsAndClearsAfterItsMoment() {
    var status = TransientStatus()
    let generation = status.confirm("Settings saved")
    #expect(status.text == "Settings saved")
    #expect(status.kind == .confirmation)
    #expect(!status.isError)
    let cleared = status.clearIfCurrent(generation)
    #expect(cleared)
    #expect(status.text == nil)
    #expect(!status.isError)
  }

  @Test func confirmationStaysForTwoAndAHalfSeconds() {
    #expect(TransientStatus.confirmationDuration == 2.5)
  }

  @Test func errorStaysThroughItsTimer() {
    var status = TransientStatus()
    let generation = status.fail("Couldn't save settings.")
    #expect(status.isError)
    // An error is never auto-cleared, even by its own generation.
    let cleared = status.clearIfCurrent(generation)
    #expect(!cleared)
    #expect(status.text == "Couldn't save settings.")
    // Only a newer status replaces it.
    status.clear()
    #expect(status.text == nil)
    #expect(!status.isError)
  }

  @Test func olderTimerNeverClearsANewerConfirmation() {
    var status = TransientStatus()
    let first = status.confirm("Settings saved")
    let second = status.confirm("Settings reloaded")
    let stale = status.clearIfCurrent(first)
    #expect(!stale)
    #expect(status.text == "Settings reloaded")
    let current = status.clearIfCurrent(second)
    #expect(current)
    #expect(status.text == nil)
  }

  @Test func olderTimerNeverClearsANewerError() {
    var status = TransientStatus()
    let confirmation = status.confirm("Settings saved")
    status.fail("Finish the recording before changing settings.")
    let cleared = status.clearIfCurrent(confirmation)
    #expect(!cleared)
    #expect(status.text == "Finish the recording before changing settings.")
    #expect(status.isError)
  }

  @Test func invalidateStopsAPendingClearWithoutTouchingTheLine() {
    var status = TransientStatus()
    let generation = status.confirm("Settings saved")
    status.invalidate()
    let cleared = status.clearIfCurrent(generation)
    #expect(!cleared)
    #expect(status.text == "Settings saved")
  }

  @Test func clearBumpsTheGenerationSoAnOlderTimerIsSpent() {
    var status = TransientStatus()
    let generation = status.confirm("Settings saved")
    // A save started: the line goes, and the old timer can't act on it.
    status.clear()
    #expect(status.text == nil)
    let cleared = status.clearIfCurrent(generation)
    #expect(!cleared)
    #expect(status.generation > generation)
  }

  @Test func everyChangeBumpsTheGeneration() {
    var status = TransientStatus()
    #expect(status.generation == 0)
    status.confirm("A")
    status.fail("B")
    status.invalidate()
    status.clear()
    #expect(status.generation == 4)
  }
}
