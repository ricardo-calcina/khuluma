import Foundation

/// The draft proposes future decoder inputs. Only the greedy answer of
/// the audio-conditioned decoder can be accepted. Every prediction after
/// a mismatch depends on an unconfirmed guess and must be discarded.
struct NanoDraft {
  /// A prior reading can be extended from the current audio. A complete
  /// proposal goes straight to the verifier, including in parity checks.
  enum Source {
    case prefix([Int])
    case fixed([Int])

    func guesses(acoustic: () -> [Int]) -> [Int] {
      switch self {
      case .fixed(let ids): ids
      case .prefix(let earlier): NanoDraft.extend(earlier, using: acoustic())
      }
    }
  }

  private let prompt: [Int]
  private let eos: Int
  private let guesses: [Int]
  var narrow = false
  private var estimate = 0
  private(set) var consumed = 0
  private(set) var tokens: [Int] = []
  private(set) var finished = false

  init(prompt: [Int], eos: Int, guesses: [Int]) {
    self.prompt = prompt
    self.eos = eos
    self.guesses = guesses
  }

  func inputs(width: Int) -> [Int] {
    var block: [Int] = []
    block.reserveCapacity(width)
    if consumed < prompt.count {
      block.append(contentsOf: prompt.dropFirst(consumed).prefix(width))
    } else if let last = tokens.last {
      block.append(last)
    }
    block.append(contentsOf: guesses.dropFirst(estimate).prefix(width - block.count))
    while block.count < width { block.append(eos) }
    return block
  }

  /// A score row has 16,384 entries. Only the live portion of the
  /// block can affect the answer or suggest a word for replay.
  mutating func accept(
    for block: [Int], available: Int, prediction: (_ row: Int, _ tokenIndex: Int) throws -> Int
  ) rethrows {
    for i in 0..<min(available, block.count) {
      consumed += 1
      if consumed < prompt.count { continue }
      let token = try prediction(i, tokens.count)
      if token == eos {
        finished = true
        break
      }
      tokens.append(token)
      estimate += 1
      if i + 1 < block.count, token != block[i + 1] { break }
    }
    estimate = Self.resync(tokens, in: guesses, expected: estimate, penalty: narrow ? 5 : 3)
  }

  /// After a disagreement, resume at a matching suffix near the expected
  /// position. A bad alignment only costs calls, never changes the answer.
  static func resync(_ tokens: [Int], in draft: [Int], expected: Int, penalty: Int = 3) -> Int {
    guard let last = tokens.last, !draft.isEmpty else { return 0 }
    var best = min(expected, draft.count)
    let low = max(0, expected - 14), high = min(draft.count, expected + 17)
    guard low < high else { return best }
    var score = 0
    for i in low..<high where draft[i] == last {
      var length = 1
      while length < min(10, tokens.count, i + 1), tokens[tokens.count - 1 - length] == draft[i - length] {
        length += 1
      }
      let weight = length * 16 - abs(i + 1 - expected) * penalty
      if weight > score {
        best = i + 1
        score = weight
      }
    }
    return best
  }

  /// Prefer the previous reading of this exact window. Extend it with
  /// new audio when the proposals agree on a recent phrase.
  static func extend(_ earlier: [Int], using acoustic: [Int]) -> [Int] {
    guard earlier.count >= 3 else { return acoustic }
    // On a trailing pause the acoustic model often omits the final
    // punctuation. Keep the stronger reading when there is no new tail.
    guard acoustic.count > earlier.count else { return earlier }
    for n in stride(from: min(6, earlier.count, acoustic.count), through: 3, by: -1) {
      for trim in 0...min(earlier.count - n, 6) {
        let end = earlier.count - trim
        let prior = earlier[(end - n)..<end]
        for cut in stride(from: acoustic.count, through: max(n, acoustic.count - 44), by: -1) {
          if acoustic.count - cut > trim, prior.elementsEqual(acoustic[(cut - n)..<cut]) {
            return Array(earlier[..<end]) + acoustic[cut...]
          }
        }
      }
    }
    return earlier
  }
}
