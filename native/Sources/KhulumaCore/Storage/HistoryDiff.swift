/// Changed words in the original strings, so selection preserves punctuation
/// and spacing. A nil comparison still allows both texts to be displayed.
public struct HistoryDiff {
  public let removed: [Substring]
  public let added: [Substring]

  public init?(raw: String, cleaned: String) {
    // Bound tokenisation and the worst-case quadratic collection diff.
    guard raw.utf8.count <= 32_768, cleaned.utf8.count <= 32_768 else { return nil }
    let before = raw.split(maxSplits: 512, whereSeparator: \.isWhitespace)
    let after = cleaned.split(maxSplits: 512, whereSeparator: \.isWhitespace)
    guard before.count <= 512, after.count <= 512 else { return nil }

    let changes = after.difference(from: before)
    var removed: [Substring] = [], added: [Substring] = []
    for change in changes {
      switch change {
      case .remove(_, let word, _): removed.append(word)
      case .insert(_, let word, _): added.append(word)
      }
    }
    self.removed = removed.reversed()
    self.added = added
  }
}
