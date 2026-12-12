import Foundation

/// A separate opt-in from both local cleanup and cloud transcription.
public enum CloudCleanupPreference {
  private static let key = "cloudCleanupEnabled"

  public static var isEnabled: Bool {
    isEnabled(in: AppRuntimePaths.defaults, isolated: AppRuntimePaths.isolated)
  }

  public static func isEnabled(in defaults: UserDefaults, isolated: Bool) -> Bool {
    !isolated && (defaults.object(forKey: key) as? Bool == true)
  }

  public static func setEnabled(_ enabled: Bool, in defaults: UserDefaults) {
    defaults.set(enabled, forKey: key)
  }
}

/// Keychain only. An inherited OpenAI key is never consent to share dictations.
public struct CloudCleanupCredential: Sendable {
  static let service = "app.khuluma.openai.cleanup"
  private let keychain: ScribeKeychain?

  public init() {
    self.init(keychain: SystemScribeKeychain(service: Self.service), isolated: AppRuntimePaths.isolated)
  }

  init(keychain: ScribeKeychain, isolated: Bool) {
    self.keychain = isolated ? nil : keychain
  }

  public func read() -> String? {
    keychain?.read().flatMap(Self.validKey)
  }

  public func save(_ typed: String) throws {
    guard let keychain, let key = Self.validKey(typed) else { throw Invalid() }
    try keychain.save(key)
  }

  public func remove() throws {
    guard let keychain else { throw Invalid() }
    try keychain.remove()
  }

  private static func validKey(_ typed: String) -> String? {
    let key = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
    return key
  }

  private struct Invalid: LocalizedError {
    var errorDescription: String? { "Couldn’t use this OpenAI API key." }
  }
}
