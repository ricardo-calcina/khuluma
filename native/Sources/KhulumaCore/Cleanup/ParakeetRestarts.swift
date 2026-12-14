import Foundation

/// A conservative English dictation pass. Only the Parakeet prose route
/// supplies context. Never reinterpret the result as a command or snippet.
enum ParakeetRestarts {
  // A repeated start with a continuation. A multiword phrase MUST have
  // punctuation between copies ("I think I think differently" can be valid).
  private static let restart = try! NSRegularExpression(
    pattern:
      #"(?i)(^|[.!?] |\bso )((?:I|we|you|they|he|she|it)(?: (?:think|want to|need to|was|were|would|should|can|have to|will|need))?|(?:can|could|would|will|do|did|should) (?:you|we|i)|(?:is|are) there|let['’]s)(?:[—,–-] \2){1,2}(?= [a-z])"#
  )
  private static let bare = try! NSRegularExpression(
    pattern:
      #"(^|[.!?] )((?:I|[Ww]e|[Yy]ou|[Tt]hey|[Hh]e|[Ss]he|[Ii]t)) (?i:\2)(?= [a-z])"#)
  private static let article = try! NSRegularExpression(
    pattern:
      #"(^| )([Tt]he),? the(?= [a-z])"#)
  // Only common English openers, in complete sentences. Protect mixed case
  // like "iOS" and skip common signs of code, addresses and fragments.
  private static let opener = try! NSRegularExpression(
    pattern:
      #"^(?:we|he|she|it|they|you|the|a|an|this|that|there|these|those|my|your|our|can|could|would|should|do|did|is|are|please|let|send|check|open|make|move|add|when|how|what|why|where|who|just|on|at|by|in|from|to|for|with|if|so|but|and|near|after|before|now|then|as|of|mister) [a-zA-Z]"#
  )
  private static let protected = try! NSRegularExpression(
    pattern: #"[\n\r`"“”/=@<>\[\]{}_*\\:;|#$%]|(?:^| )'[A-Za-z]|[‘’](?: |$)"#)

  static func apply(_ text: String, protectedTerms: [String] = []) -> String {
    guard !text.isEmpty, text.utf8.count <= 16384,
      protected.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) == nil
    else { return text }
    var out = text
    for pattern in [restart, bare, article] {
      out = pattern.stringByReplacingMatches(
        in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "$1$2")
    }
    if let first = out.first, first.isLowercase, let last = out.last, ".?!".contains(last),
      out.split(separator: " ", maxSplits: 3).count == 4,
      opener.firstMatch(in: out, range: NSRange(out.startIndex..., in: out)) != nil
    {
      out = first.uppercased() + out.dropFirst()
    }
    guard out != text else { return text }
    // Only pay for this check on a proposed edit. Preserve every occurrence
    // of literal vocabulary spellings, including intentionally lowercase ones.
    let source = text as NSString
    for term in protectedTerms where source.range(of: term).location != NSNotFound {
      if text.ranges(of: term).count > out.ranges(of: term).count { return text }
    }
    return out
  }
}
