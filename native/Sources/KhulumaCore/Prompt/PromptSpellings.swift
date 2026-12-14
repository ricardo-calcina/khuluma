import CryptoKit
import Foundation

/// A narrow personal alias learned offline. Even an exact profile hit
/// cannot introduce a name: its approved spelling must already occur as
/// a separate word in this take and still be in the current vocabulary.
public struct PromptSpellings: Sendable {
  private struct Rule: Decodable {
    let source: String
    let term: String
    let length: Int
  }

  private struct File: Decodable {
    let version: Int
    let rules: [Rule]
  }

  private let alias: [String: String]
  private let sizes: Set<Int>

  public init?(data: Data) {
    guard data.count <= 4096, let decoded = try? JSONDecoder().decode(File.self, from: data),
          decoded.version == 1, (1...20).contains(decoded.rules.count) else { return nil }
    var entries = [String: String]()
    for rule in decoded.rules {
      guard (4...32).contains(rule.length), rule.source != rule.term, entries[rule.source] == nil,
            Self.valid(rule.source), Self.valid(rule.term) else { return nil }
      entries[rule.source] = rule.term
    }
    alias = entries
    sizes = Set(decoded.rules.map(\.length))
  }

  private static func valid(_ digest: String) -> Bool {
    digest.utf8.count == 64 && digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
  }

  // Hashes keep the literal terms out of the profile. The profile is
  // still private data, and must be stored only in the lab's local folder.
  static func digest(_ token: String) -> String {
    let digest = SHA256.hash(data: Data(("khuluma-spelling-v1/" + token).utf8))
    let hex = Array("0123456789abcdef".utf8)
    return String(decoding: digest.flatMap { [hex[Int($0 >> 4)], hex[Int($0 & 15)]] }, as: UTF8.self)
  }

  private static let word = try! NSRegularExpression(pattern: #"(?<!\S)[A-Za-z]{4,32}(?=[.,?!]?(?:\s|$))"#)
  private static let bounded = CharacterSet(charactersIn: "\n\r\"“”‘\u{0060}<>[]{}|@/\\=$#%*")
  private static let reserved = Set("""
    cannot dont didnt wont cant never nothing neither without only wait stop until hold pause unless
    except undo cancel abort keep ship delete drop break edit revert send save remove reset skip run start
    enable disable launch publish release allow reject approve decline always must should would could
    fuck fucking shit shitty damn crap hell
    """.split(whereSeparator: \.isWhitespace).map(String.init))

  public func apply(
    _ text: String, vocabulary: [String], protecting hints: [String] = []
  ) -> (text: String, edits: Int) {
    guard !vocabulary.isEmpty, text.utf8.count <= 65_536, text.rangeOfCharacter(from: Self.bounded) == nil
    else { return (text, 0) }
    let original = text as NSString
    let matches = Self.word.matches(in: text, range: NSRange(location: 0, length: original.length))
    let candidates = matches.map { original.substring(with: $0.range) }
    let present = Set(candidates)
    let targets = Set(alias.values)
    var allowed = [String: String]()
    var blocked = Self.reserved
    for spelling in vocabulary + hints {
      for part in spelling.split(whereSeparator: { !$0.isLetter }) { blocked.insert(part.lowercased()) }
    }
    for name in vocabulary where present.contains(name) {
      let lower = name.lowercased()
      guard !Self.reserved.contains(lower) else { continue }
      let hash = Self.digest(lower)
      if targets.contains(hash) { allowed[hash] = name }
    }
    guard !allowed.isEmpty else { return (text, 0) }
    let out = NSMutableString(string: text)
    var count = 0
    for i in matches.indices.reversed() where sizes.contains(matches[i].range.length) {
      let source = candidates[i].lowercased()
      guard !blocked.contains(source), let target = alias[Self.digest(source)], let name = allowed[target],
            source.first == name.lowercased().first else { continue }
      out.replaceCharacters(in: matches[i].range, with: name)
      count += 1
    }
    return (count == 0 ? text : String(out), count)
  }
}
