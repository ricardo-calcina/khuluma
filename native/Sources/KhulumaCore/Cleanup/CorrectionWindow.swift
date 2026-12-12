import Foundation

/// Accessibility offsets and character counts are UTF-16. Require a paste at
/// the end of the field so a shorter correction cannot expose following text.
public struct CorrectionWindow: Sendable {
  public let original: String
  private let start: Int
  private var entered = false
  private var previousEnd: Int?

  public init?(text: String, count: Int, selection: CFRange) {
    guard (1...2000).contains(text.utf16.count), selection.location >= 0,
          selection.location <= count, selection.length == count - selection.location,
          selection.location <= Int.max - 2000 else { return nil }
    original = text
    start = selection.location
  }

  /// Nil ends the watch. An empty range means wait without reading text.
  public mutating func range(count: Int, selection: CFRange, verifyingPaste: Bool) -> CFRange? {
    guard count > start, selection.location >= start, selection.location <= count,
          selection.length >= 0, selection.length <= count - selection.location else { return nil }
    let length = count - start
    let initial = original.utf16.count
    guard length <= 2000, abs(length - initial) <= 40 else { return nil }
    // Once the cursor returns to the end, never follow ordinary typing
    // past that point, even if we saw a selection inside the paste earlier.
    if let previousEnd, count > previousEnd { return nil }
    previousEnd = selection.location == count ? count : nil
    if verifyingPaste {
      guard length == initial, selection.location == count else { return nil }
    } else if !entered {
      // Ordinary typing after the paste is outside the observation window.
      guard length <= initial else { return nil }
      if selection.location == count && length == initial { return CFRange(location: start, length: 0) }
      entered = true
    }
    return CFRange(location: start, length: length)
  }

  public func suggestion(for edited: String) -> VocabularySheet.Correction? {
    guard edited != original, edited.utf16.count <= 2000,
          let rule = Self.singleReplacement(original, edited),
          [rule.heard, rule.write].allSatisfy({ (2...40).contains($0.count) && $0.allSatisfy(\.isLetter) }),
          !rule.write.hasPrefix(rule.heard),
          let span = original.range(of: rule.heard),
          original.replacingCharacters(in: span, with: rule.write) == edited else { return nil }
    return rule
  }

  private static func singleReplacement(_ before: String, _ after: String) -> VocabularySheet.Correction? {
    let lhs = before.split(whereSeparator: \.isWhitespace)
    let rhs = after.split(whereSeparator: \.isWhitespace)
    guard lhs.count == rhs.count else { return nil }
    let changes = zip(lhs, rhs).filter { $0 != $1 }
    guard changes.count == 1, let (old, new) = changes.first else { return nil }
    return TextChange.suggestedRule(got: String(old), expected: String(new))
  }
}
