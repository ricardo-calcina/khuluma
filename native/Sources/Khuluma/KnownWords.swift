import Foundation

/// The system word list (/usr/share/dict/words), lowercased, for Words on
/// screen: a heard word that is a real word is never respelled to a name.
/// Loaded once in the background when a take starts with the feature on;
/// until it has loaded, near-miss respelling is skipped (fail closed).
enum KnownWords {
  private static let path = "/usr/share/dict/words"
  private static let lock = NSLock()
  private static var words: Set<String>?
  private static var started = false
  private static let loading = DispatchGroup()

  /// The word list, or nil while it is still loading or couldn't be read.
  static var loaded: Set<String>? {
    lock.lock(); defer { lock.unlock() }
    return words
  }

  /// Starts loading the list once; later calls do nothing.
  static func prepare() {
    lock.lock()
    let first = !started
    started = true
    if first { loading.enter() }
    lock.unlock()
    guard first else { return }
    DispatchQueue.global(qos: .utility).async {
      defer { loading.leave() }
      guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
        Log.write("known words: unavailable")
        return
      }
      var set = Set<String>(minimumCapacity: 240_000)
      for line in text.split(whereSeparator: \.isNewline) { set.insert(line.lowercased()) }
      lock.lock(); words = set; lock.unlock()
    }
  }

  /// Whether `word` (lowercase) is in `words`, directly or as a plural or an
  /// -ed/-ing form of one ("prospects", "scheduled", "planning"): the system
  /// list holds base forms only.
  static func isKnown(_ word: String, in words: Set<String>) -> Bool {
    if words.contains(word) { return true }
    func base(_ suffix: String, _ replacement: String = "") -> Bool {
      guard word.hasSuffix(suffix), word.count > suffix.count + 2 else { return false }
      let stem = String(word.dropLast(suffix.count))
      if words.contains(stem + replacement) { return true }
      // "planned" → "plan", "running" → "run".
      if replacement.isEmpty, let last = stem.last, stem.dropLast().last == last,
         words.contains(String(stem.dropLast())) { return true }
      return false
    }
    return base("ies", "y") || base("es") || base("s") || base("ied", "y") || base("ed") || base("d")
      || base("ing") || base("ing", "e")
  }

  /// The word list, waiting up to `seconds` for a load `prepare()` started.
  /// Only for background work: never call it where a person is waiting.
  static func wait(seconds: Double) -> Set<String>? {
    _ = loading.wait(timeout: .now() + seconds)
    return loaded
  }
}
