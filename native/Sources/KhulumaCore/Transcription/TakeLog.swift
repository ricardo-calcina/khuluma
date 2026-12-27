import Foundation

/// The one transcript-free `take:` line each take writes to app.log, read by
/// tools/khuluma-report.sh: space-separated `key=value` pairs. A value with a
/// space, quote, backslash or `=` is double-quoted, with `\"` and `\\`
/// escapes. Nil values are left out.
public struct TakeLog: Sendable {
  public struct Field: Equatable, Sendable {
    public let key: String
    public let value: String
  }

  public private(set) var fields: [Field] = []

  public init() {}

  public mutating func add(_ key: String, _ value: String?) {
    guard let value else { return }
    fields.append(Field(key: key, value: value))
  }

  public mutating func add(_ key: String, _ value: Int?) {
    add(key, value.map(String.init))
  }

  /// Milliseconds, rounded to whole ms.
  public mutating func add(_ key: String, ms value: Double?) {
    add(key, value.map { Int($0.rounded()) })
  }

  public var line: String {
    (["take:"] + fields.map { "\($0.key)=\(Self.quoted($0.value))" }).joined(separator: " ")
  }

  static func quoted(_ value: String) -> String {
    let plain = !value.isEmpty && !value.unicodeScalars.contains {
      $0 == " " || $0 == "\"" || $0 == "\\" || $0 == "=" || CharacterSet.whitespacesAndNewlines.contains($0)
    }
    if plain { return value }
    var out = "\""
    for scalar in value.unicodeScalars {
      switch scalar {
      case "\"": out += "\\\""
      case "\\": out += "\\\\"
      case "\n", "\r", "\t": out += " "
      default: out.unicodeScalars.append(scalar)
      }
    }
    return out + "\""
  }
}

/// What the daemon was doing when a take arrived, reported by `khulumad` on
/// the transcribe response (since 0.5.0).
public enum TakeDaemonState: String, Sendable {
  /// Our model loaded, nothing else in flight.
  case warm
  /// Not answering, or our model not loaded: this take pays the load.
  case cold
  /// Our model loaded, but another warmup or transcription was in flight.
  case contended
  /// Older daemon (< 0.5.0), timed-out take, or unrecognized value.
  case unknown

  public static func parse(_ raw: String?) -> Self {
    raw.flatMap(Self.init(rawValue:)) ?? .unknown
  }
}
