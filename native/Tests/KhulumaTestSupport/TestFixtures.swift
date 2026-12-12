import Foundation
import Testing
import os

/// Own exactly one new, private root per test case. No directory scans:
/// old runs and failed cases remain available for inspection.
public struct TestFixtures: SuiteTrait, TestTrait, TestScoping {
  public let isRecursive = true
  private let shortPath: Bool
  @TaskLocal private static var current: URL?

  public init(shortPath: Bool = false) { self.shortPath = shortPath }

  public static var root: URL {
    guard let current else { preconditionFailure("Apply TestFixtures() to this test or suite") }
    return current
  }

  public func scopeProvider(for test: Test, testCase: Test.Case?) -> Self? {
    testCase == nil ? nil : self
  }

  public func provideScope(for test: Test, testCase: Test.Case?,
                           performing function: @Sendable () async throws -> Void) async throws {
    // sockaddr_un limits the whole socket path to 104 bytes on macOS.
    let parent = shortPath ? URL(fileURLWithPath: "/tmp") : (Self.current ?? FileManager.default.temporaryDirectory)
    let root = parent.appendingPathComponent("khuluma-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
    let failed = OSAllocatedUnfairLock(initialState: false)
    // #expect and Issue.record can fail without throwing. Pass every issue
    // through unchanged so Swift Testing still reports the original failure.
    let observer = IssueHandlingTrait.compactMapIssues { issue in
      failed.withLock { $0 = true }
      return issue
    }
    try await Self.$current.withValue(root) {
      try await observer.provideScope(for: test, testCase: testCase, performing: function)
    }
    if !Task.isCancelled && !failed.withLock({ $0 }) {
      try FileManager.default.removeItem(at: root)
    }
  }
}
