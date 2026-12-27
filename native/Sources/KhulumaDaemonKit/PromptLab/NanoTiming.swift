import Accelerate
@preconcurrency import CoreML
import Foundation

/// Approximate the location of the *decoded* English words in the
/// encoder's layer 8 output (zero-based). No free transcription from this head.
/// Use only rows for the proposed transcript and the CTC blank. Subtracting
/// a common normalizer at every frame cannot change the best path.
struct NanoTiming {
  struct Table: Decodable {
    let vocabulary: [String: Int]
    let merges: [[String]]
  }

  private static let blank = 14_964
  private static let columns = 768
  private let vocabulary: [String: Int]
  private let ranks: [String: Int]
  private let weights: Data

  init(directory: URL) throws {
    guard NanoModelFiles.matches(directory, "timing.json", "4dde992cadd0f8f63500592e62a45d309dfb35fb3d2f068f925d444b98311958"),
          NanoModelFiles.matches(directory, "timing.f16", "ed6de648674063ae779b03aae1c694cfd90987073e0581ebe991a6ca8b837f5b")
    else { throw NanoBlockError.invalidModel }
    let table = try JSONDecoder().decode(Table.self, from: Data(contentsOf: directory.appendingPathComponent("timing.json")))
    let data = try Data(contentsOf: directory.appendingPathComponent("timing.f16"), options: .mappedIfSafe)
    guard data.count == (Self.blank + 1) * (Self.columns + 1) * 2, table.vocabulary["▁"] == Self.blank else {
      throw NanoBlockError.invalidModel
    }
    self.weights = data
    self.vocabulary = table.vocabulary
    var ranks = [String: Int]()
    for (n, parts) in table.merges.enumerated() where parts.count == 2 {
      ranks[parts[0] + "\u{0}" + parts[1]] = n
    }
    self.ranks = ranks
  }

  private func labels(_ original: String) -> [Int] {
    // Names with punctuation, contractions and sentence-initial capitals
    // are matched to the speech-only vocabulary. Keep the display word.
    guard original.utf8.count <= 100 else { return [] }
    let s = original.precomposedStringWithCompatibilityMapping
      .folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
    let chars = Array(s)
    var normalized = ""
    for (i, c) in chars.enumerated() {
      if c.isLetter || c.isNumber || (c == "." && i > 0 && i + 1 < chars.count &&
                                      chars[i - 1].isNumber && chars[i + 1].isNumber) {
        normalized.append(c)
      }
    }
    guard !normalized.isEmpty else { return [] }
    var pieces = ["▁"] + normalized.map(String.init)
    while pieces.count > 1 {
      var best = Int.max, split: Int?
      for i in 1..<pieces.count {
        if let rank = ranks[pieces[i-1] + "\u{0}" + pieces[i]], rank < best {
          best = rank
          split = i
        }
      }
      guard let split else { break }
      let right = pieces.remove(at: split)
      pieces[split - 1] += right
    }
    var labels = [Int]()
    for piece in pieces where piece != "▁" {
      if let code = vocabulary[piece], (0..<Self.blank).contains(code) { labels.append(code) }
      else {
        for byte in piece.utf8 {
          guard let code = vocabulary[String(format: "<0x%02X>", byte)] else { return [] }
          labels.append(code)
        }
      }
    }
    return labels
  }

  /// Monotone CTC alignment on a matrix of frame scores. A state
  /// either stays, advances once, or skips the blank between unlike
  /// labels. Two adjacent copies of a label must be separated.
  static func path(
    scores: [Float], columns: Int, labels: [Int], blank: Int
  ) -> [ClosedRange<Int>]? {
    guard columns > 0, columns <= 878, scores.count.isMultiple(of: columns),
          !labels.isEmpty, labels.count <= 876, (0..<columns).contains(blank),
          labels.allSatisfy({ $0 != blank && (0..<columns).contains($0) }) else { return nil }
    let frames = scores.count / columns
    guard labels.count <= frames, frames <= 876 else { return nil }
    let count = labels.count * 2 + 1
    var history = [UInt8](repeating: 0, count: frames * count)
    var prev = [Float](repeating: -.infinity, count: count)
    var step = prev
    prev[0] = 0
    for frame in 0..<frames {
      for state in 0..<count {
        var score = prev[state], stride: UInt8 = 0
        let label = state / 2
        let space = state.isMultiple(of: 2)
        if state > 0 && prev[state-1] > score { stride = 1; score = prev[state-1] }
        if !space && label > 0 && labels[label] != labels[label-1] && prev[state-2] > score {
          stride = 2
          score = prev[state-2]
        }
        history[frame*count+state] = stride
        step[state] = score + scores[frame * columns + (space ? blank : labels[label])]
      }
      swap(&prev, &step)
    }
    var state = prev[count - 1] > prev[count - 2] ? count - 1 : count - 2
    guard prev[state].isFinite else { return nil }
    var lower = [Int](repeating: frames, count: labels.count)
    var upper = [Int](repeating: -1, count: labels.count)
    for t in (0..<frames).reversed() {
      if !state.isMultiple(of: 2) {
        lower[state / 2] = t
        upper[state / 2] = max(upper[state / 2], t)
      }
      state -= Int(history[t * count + state])
    }
    guard state == 0, zip(lower, upper).allSatisfy({ $0 <= $1 }) else { return nil }
    return zip(lower, upper).map { $0...$1 }
  }

  func locate(
    text: String, layer: MLMultiArray, frames: Int, durationMs: Int, reviewMargins: [Int: Float] = [:]
  ) -> [NanoRolling.Mark] {
    guard (1...438).contains(frames), layer.dataType == .float16,
          layer.shape.count == 3, layer.shape[0] == 1, layer.shape[1].intValue >= frames,
          layer.shape[2].intValue == Self.columns, layer.strides[1].intValue == Self.columns,
          layer.strides[2] == 1, !text.isEmpty, text.utf8.count <= 8192 else { return [] }

    var rows = [Self.blank], byLabel = [Self.blank: 0]
    var spans = [(String, Int, Int, Float?)]()
    var sequence = [Int]()
    for (index, part) in text.split(whereSeparator: \.isWhitespace).enumerated() {
      let word = String(part)
      let start = sequence.count
      for code in labels(word) {
        if byLabel[code] == nil { byLabel[code] = rows.count; rows.append(code) }
        if let row = byLabel[code] { sequence.append(row) }
      }
      guard sequence.count <= 2 * frames else { return [] }
      if sequence.count > start { spans.append((word, start, sequence.count - 1, reviewMargins[index])) }
    }
    guard !sequence.isEmpty else { return [] }
    let repeats = zip(sequence, sequence.dropFirst()).filter(==).count
    let copies = sequence.count + repeats > frames ? 2 : 1
    guard frames * copies >= sequence.count + repeats else { return [] }
    let width = Self.columns, n = rows.count
    var matrix = [Float](unsafeUninitializedCapacity: n * width) { dst, initializedCount in
      dst.initialize(repeating: 0)
      initializedCount = n * width
    }
    var bias = [Float](repeating: 0, count: n)
    weights.withUnsafeBytes { bytes in
      let all = bytes.bindMemory(to: Float16.self)
      guard let allBase = all.baseAddress else { return }
      matrix.withUnsafeMutableBufferPointer { dst in
        let dstBase = dst.baseAddress!
        for (j, row) in rows.enumerated() {
          let base = (width + 1) * row
          var src = vImage_Buffer(
            data: UnsafeMutableRawPointer(mutating: allBase.advanced(by: base)),
            height: 1,
            width: vImagePixelCount(width),
            rowBytes: width * MemoryLayout<Float16>.stride
          )
          var out = vImage_Buffer(
            data: dstBase.advanced(by: j * width),
            height: 1,
            width: vImagePixelCount(width),
            rowBytes: width * MemoryLayout<Float>.stride
          )
          if vImageConvert_Planar16FtoPlanarF(&src, &out, 0) != kvImageNoError {
            for i in 0..<width { dstBase[j * width + i] = Float(all[base + i]) }
          }
          bias[j] = Float(all[base + width])
        }
      }
    }
    let ptr = layer.dataPointer.assumingMemoryBound(to: Float16.self)
    let x = NanoWeights.float16ToFloat(ptr, count: frames * width)
    let biasBytes = n * MemoryLayout<Float>.stride
    var scores = [Float](unsafeUninitializedCapacity: frames * n) { dst, initializedCount in
      let outBase = dst.baseAddress!
      bias.withUnsafeBufferPointer { biasBuf in
        let biasBase = biasBuf.baseAddress!
        for t in 0..<frames {
          memcpy(outBase.advanced(by: t * n), biasBase, biasBytes)
        }
      }
      initializedCount = frames * n
    }
    cblas_sgemm(
      CblasRowMajor, CblasNoTrans, CblasTrans,
      Int32(frames), Int32(n), Int32(width),
      1.0,
      x, Int32(width),
      matrix, Int32(width),
      1.0,
      &scores, Int32(n)
    )
    if copies == 2 {
      var pairs = [Float]()
      pairs.reserveCapacity(scores.count * 2)
      for t in 0..<frames {
        let row = scores[(t*n)..<((t+1)*n)]
        pairs.append(contentsOf: row)
        pairs.append(contentsOf: row)
      }
      scores = pairs
    }
    guard let align = Self.path(scores: scores, columns: n, labels: sequence, blank: 0) else { return [] }
    let length = 80 / copies
    return spans.compactMap { word, first, last, gap in
      let a = align[first].lowerBound * length
      let b = min(durationMs, (align[last].upperBound + 1) * length)
      guard a < b, b - a <= 2000 else { return nil }
      return NanoRolling.Mark(text: word, startMs: a, endMs: b, reviewMargin: gap)
    }
  }
}
