import Foundation
import Testing
@testable import KhulumaCore

struct CloudCleanupCredentialTests {
  @Test func explicitOptIn() throws {
    let suite = "khuluma.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let credential = CloudCleanupCredential(keychain: MemoryKeychain(), isolated: false)
    #expect(!CloudCleanupPreference.isEnabled(in: defaults, isolated: false))
    try credential.save("  fake-token\n")
    #expect(credential.read() == "fake-token")
    #expect(!CloudCleanupPreference.isEnabled(in: defaults, isolated: false))
    CloudCleanupPreference.setEnabled(true, in: defaults)
    #expect(CloudCleanupPreference.isEnabled(in: defaults, isolated: false))
    #expect(!CloudCleanupPreference.isEnabled(in: defaults, isolated: true))
    CloudCleanupPreference.setEnabled(false, in: defaults)
    #expect(!CloudCleanupPreference.isEnabled(in: defaults, isolated: false))
    try credential.remove()
    #expect(credential.read() == nil)
  }

  @Test func independentServiceAndIsolation() {
    #expect(CloudCleanupCredential.service != SystemScribeKeychain.service)
    let stored = MemoryKeychain("daily")
    let isolated = CloudCleanupCredential(keychain: stored, isolated: true)
    #expect(isolated.read() == nil)
    #expect(throws: (any Error).self) { try isolated.save("replacement") }
    #expect(throws: (any Error).self) { try isolated.remove() }
    #expect(stored.read() == "daily")
  }

  @Test func rejectsMalformedKeys() {
    let credential = CloudCleanupCredential(keychain: MemoryKeychain("bad\r\nkey"), isolated: false)
    #expect(credential.read() == nil)
    for key in ["", "   ", "bad key", "bad\r\nkey", "bad\u{7F}key"] {
      #expect(throws: (any Error).self) { try credential.save(key) }
    }
  }
}
