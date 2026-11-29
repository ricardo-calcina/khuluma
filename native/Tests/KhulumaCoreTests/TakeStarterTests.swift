import Foundation
import Testing
@testable import KhulumaCore

/// What AVAudioEngine raises for a tap in the format of a device that is no
/// longer the input (the 2026-10-11 headphones bug); message as observed.
private func raiseAVAudioEngineAssertion() {
  NSException(name: NSExceptionName("com.apple.coreaudio.avfaudio"),
              reason: "Failed to create tap due to format mismatch, <AVAudioFormat 0x1:  1 ch,  24000 Hz, Float32>",
              userInfo: nil).raise()
}

private struct CaptureFailed: Error, Equatable {}

struct ObjCExceptionTests {
  @Test func anNSExceptionBecomesASwiftError() {
    #expect(throws: ObjCException(name: "com.apple.coreaudio.avfaudio",
                                  reason: "Failed to create tap due to format mismatch, <AVAudioFormat 0x1:  1 ch,  24000 Hz, Float32>")) {
      try ObjCException.catching { raiseAVAudioEngineAssertion() }
    }
    do {
      try ObjCException.catching { raiseAVAudioEngineAssertion() }
      Issue.record("expected an error")
    } catch {
      #expect(error.localizedDescription
              == "com.apple.coreaudio.avfaudio: Failed to create tap due to format mismatch, <AVAudioFormat 0x1:  1 ch,  24000 Hz, Float32>")
    }
  }

  @Test func valuesAndSwiftErrorsPassThrough() throws {
    #expect(try ObjCException.catching { 42 } == 42)
    #expect(throws: CaptureFailed()) { try ObjCException.catching { throw CaptureFailed() } }
  }
}

struct TakeStarterTests {
  @Test func pressesAfterAnEngineExceptionFailCleanly() {
    // Four presses, each one raising from AVAudioEngine: each is a .failed
    // outcome, and the starter is free for the next press.
    let starter = TakeStarter()
    for press in 1...4 {
      let outcome = starter.start(capture: { () -> Double in
        raiseAVAudioEngineAssertion()
        return 0
      })
      guard case .failed(let error) = outcome else {
        Issue.record("press \(press): expected .failed, got \(outcome)")
        continue
      }
      #expect((error as? ObjCException)?.name == "com.apple.coreaudio.avfaudio")
      #expect(!starter.isStarting)
    }
  }

  @Test func aSwiftErrorFails() {
    let outcome = TakeStarter().start(capture: { () -> Double in throw CaptureFailed() })
    guard case .failed(let error) = outcome else {
      Issue.record("expected .failed, got \(outcome)")
      return
    }
    #expect(error as? CaptureFailed == CaptureFailed())
  }

  @Test func aStartedTakeReturnsItsValue() {
    guard case .started(let engineMs) = TakeStarter().start(capture: { 12.5 }) else {
      Issue.record("expected .started")
      return
    }
    #expect(engineMs == 12.5)
  }

  @Test func aPressDuringAStartIsRefused() {
    // A nested run loop inside the engine start can deliver another hotkey
    // press: it must not stack a second start.
    let starter = TakeStarter()
    var inner: TakeStarter.Outcome<Double>?
    var captures = 0
    let outer = starter.start(capture: { () -> Double in
      captures += 1
      #expect(starter.isStarting)
      inner = starter.start(capture: { captures += 1; return 1 })
      return 2
    })
    guard case .busy? = inner else {
      Issue.record("expected the nested press to be refused, got \(String(describing: inner))")
      return
    }
    guard case .started(2) = outer else {
      Issue.record("expected the first start to finish, got \(outer)")
      return
    }
    #expect(captures == 1)
    #expect(!starter.isStarting)
  }
}

struct OneShotTests {
  @Test func firesOnceAcrossThreads() {
    let shot = OneShot()
    let fired = Locked(0)
    DispatchQueue.concurrentPerform(iterations: 64) { _ in
      if shot.fire() { fired.update { $0 += 1 } }
    }
    #expect(fired.value == 1)
    #expect(!shot.fire())
  }

  @Test func cancelBeatsALateFire() {
    let shot = OneShot()
    shot.cancel()
    #expect(!shot.fire())
  }
}

private final class Locked<Value>: @unchecked Sendable {
  private let lock = NSLock()
  private var stored: Value
  init(_ value: Value) { stored = value }
  var value: Value { lock.withLock { stored } }
  func update(_ body: (inout Value) -> Void) { lock.withLock { body(&stored) } }
}

struct RetryWhileTests {
  @Test func retriesWhileRecoverSaysSoThenThrowsTheLastError() {
    var attempts = 0
    var seen: [Int] = []
    #expect(throws: CaptureFailed()) {
      try RetryWhile.run({ () -> Int in
        attempts += 1
        throw CaptureFailed()
      }, recover: { _, failures in seen.append(failures); return failures < 3 })
    }
    #expect(attempts == 3)
    #expect(seen == [1, 2, 3])
  }

  @Test func stopsAtTheFirstSuccess() throws {
    var attempts = 0
    let value = try RetryWhile.run({ () -> Int in
      attempts += 1
      if attempts < 3 { throw CaptureFailed() }
      return 5
    }, recover: { _, _ in true })
    #expect(value == 5)
    #expect(attempts == 3)
  }
}
