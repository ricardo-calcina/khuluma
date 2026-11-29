import Foundation
import KhulumaObjC

/// An Objective-C exception (NSException) turned into a Swift error.
public struct ObjCException: LocalizedError, Equatable, CustomStringConvertible {
  public let name: String
  public let reason: String

  public var description: String { "\(name): \(reason)" }
  public var errorDescription: String? { description }

  /// Runs `body`, turning an NSException it raises into an `ObjCException`.
  /// Swift errors and return values pass through unchanged. Keep `body`
  /// small: the exception unwinds through it without running Swift cleanup.
  public static func catching<T>(_ body: () throws -> T) throws -> T {
    var result: Result<T, Error>?
    do {
      try KHObjC.catchException {
        result = Result { try body() }
      }
    } catch let error as NSError where error.domain == KHObjCExceptionDomain {
      throw ObjCException(name: error.userInfo[KHObjCExceptionNameKey] as? String ?? "NSException",
                          reason: error.userInfo[KHObjCExceptionReasonKey] as? String ?? "")
    }
    // A block that returns normally always set the result.
    return try result!.get()
  }
}

/// Starts one take at a time.
///
/// AVAudioEngine can raise an Objective-C exception from the hotkey handler:
/// Swift's `catch` never runs and HIToolbox swallows it, so every later press
/// replayed the chime. Here an exception becomes a `.failed` outcome, and a
/// press that arrives while a start is still running (through a nested run
/// loop) is refused instead of stacking a second start.
public final class TakeStarter {
  public enum Outcome<Value> {
    case started(Value)
    /// Another start was still in progress; nothing was done.
    case busy
    /// Capture didn't start.
    case failed(Error)
  }

  public private(set) var isStarting = false

  public init() {}

  /// Starts capture. Call on one thread (main).
  public func start<Value>(capture: () throws -> Value) -> Outcome<Value> {
    guard !isStarting else { return .busy }
    isStarting = true
    defer { isStarting = false }
    do {
      return .started(try ObjCException.catching(capture))
    } catch {
      return .failed(error)
    }
  }
}

/// Something that should happen at most once, from whichever thread gets
/// there first: the start chime fires on the first audio buffer (audio
/// thread) or a fallback timer (main), and never after the take stopped.
public final class OneShot: @unchecked Sendable {
  private let lock = NSLock()
  private var done = false

  public init() {}

  /// True for the first caller only (and never after `cancel`).
  public func fire() -> Bool {
    lock.withLock {
      defer { done = true }
      return !done
    }
  }

  public func cancel() {
    lock.withLock { done = true }
  }
}

/// Retries driven by a policy: after each failure `recover` gets the error
/// and the failure count and returns false to stop (the last error is thrown).
public enum RetryWhile {
  public static func run<T>(_ attempt: () throws -> T, recover: (Error, Int) throws -> Bool) throws -> T {
    var failures = 0
    while true {
      do {
        return try attempt()
      } catch {
        failures += 1
        guard try recover(error, failures) else { throw error }
      }
    }
  }
}
