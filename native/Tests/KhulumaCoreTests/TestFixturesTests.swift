import Foundation
import KhulumaTestSupport
import Testing
import os

@Suite(TestFixtures())
struct TestFixturesTests {
  @Test func cleansOnlyPassingCases() async throws {
    let test = try #require(Test.current)
    let testCase = try #require(Test.Case.current)
    let fixture = TestFixtures()
    let parent = TestFixtures.root
    let sibling = parent.appendingPathComponent("prior-run")
    try Data("unrelated".utf8).write(to: sibling)
    func names() throws -> [String] {
      try FileManager.default.contentsOfDirectory(atPath: parent.path)
    }

    try await fixture.provideScope(for: test, testCase: testCase) {
      try FileManager.default.createSymbolicLink(at: TestFixtures.root.appendingPathComponent("link"),
                                                 withDestinationURL: sibling)
    }
    #expect(try names() == ["prior-run"])
    #expect(try Data(contentsOf: sibling) == Data("unrelated".utf8))

    struct Failure: Error {}
    await #expect(throws: Failure.self) {
      try await fixture.provideScope(for: test, testCase: testCase) { throw Failure() }
    }
    #expect(try names().count == 2)

    // Catch only this synthetic issue outside the fixture scope. It must
    // reach the outer handler and retain its root even though no error escaped.
    let forwarded = OSAllocatedUnfairLock(initialState: false)
    let catcher = IssueHandlingTrait.filterIssues { issue in
      guard issue.comments.contains(where: { $0.rawValue == "synthetic failure" }) else { return true }
      forwarded.withLock { $0 = true }
      return false
    }
    try await catcher.provideScope(for: test, testCase: testCase) {
      try await fixture.provideScope(for: test, testCase: testCase) {
        Issue.record("synthetic failure")
      }
    }
    #expect(forwarded.withLock { $0 })
    #expect(try names().count == 3)
  }
}
