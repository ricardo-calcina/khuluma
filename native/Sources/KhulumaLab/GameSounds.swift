import Foundation
import KhulumaCore

/// A separate editable copy. Positions are milliseconds in the unpadded 16 kHz take.
struct GameSounds {
  struct Clip: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var span: Range<Int>
    var tag: String { "[\(name).wav]" }
  }

  var prompt: String
  var clips: [Clip] = []
  let length: Int
  static let actions = Set("block hit kick jump land dash dodge punch swing throw bounce crash zap growl roar explode shoot click pickup collect sound like".split(separator: " ").map(String.init))

  init(_ text: String, words: [PromptComparison.TimedWord], audio: [Float], marks: [Range<Int>] = []) {
    prompt = text
    length = audio.count / 16
    if !marks.isEmpty {
      // Align to the unmodified transcript first. Keep uncertain words for review.
      var cursor = text.startIndex
      var anchors = [(endMs: Int, offset: Int)]()
      for word in words {
        let token = word.text.trimmingCharacters(in: .alphanumerics.inverted)
        guard !token.isEmpty, let range = text.range(of: token, options: .caseInsensitive,
          range: cursor..<text.endIndex) else { continue }
        cursor = range.upperBound
        anchors.append((word.endMs, cursor.utf16Offset(in: text)))
      }
      var inserted = 0
      for span in marks.prefix(12) where span.lowerBound >= 0 && span.upperBound <= length && span.count >= 50 {
        let offset = anchors.last { $0.endMs <= span.lowerBound + 60 }?.offset ?? (anchors.isEmpty ? text.utf16.count : 0)
        let position = String.Index(utf16Offset: offset + inserted, in: prompt)
        let clip = add(span, at: position)
        inserted += clip.tag.utf16.count + 1
      }
      return
    }
    let bursts = Self.bursts(audio)
    // Long imitations can pull the last word timestamp into the effect.
    // Use alternating speech / sound groups only when all cues fit that rhythm.
    let cueCount = words.filter {
      Self.actions.contains($0.text.lowercased().trimmingCharacters(in: .alphanumerics.inverted))
    }.count
    let alternating = cueCount > 0 && bursts.count == cueCount * 2
      && stride(from: 0, to: bursts.count, by: 2).allSatisfy {
        let gap = bursts[$0 + 1].lowerBound - bursts[$0].upperBound
        return (140...1300).contains(gap) && bursts[$0 + 1].count <= 6000
      }
    var cueIndex = 0
    var cursor = prompt.startIndex
    for word in words {
      let name = word.text.lowercased().trimmingCharacters(in: .alphanumerics.inverted)
      guard Self.actions.contains(name) else { continue }
      defer { cueIndex += 1 }
      guard let anchor = prompt.range(of: "\\b" + name + "\\b", options: [.regularExpression, .caseInsensitive],
                                      range: cursor..<prompt.endIndex) else { continue }
      cursor = anchor.upperBound
      // A short pause after a cue and before more speech. A guess, never an automatic send.
      let candidate = alternating ? bursts[cueIndex * 2 + 1] : bursts.first { $0.lowerBound >= word.endMs - 65 }
      guard let burst = candidate,
            burst.lowerBound <= word.endMs + 1300, burst.count <= 6000,
            burst.lowerBound >= (clips.last?.span.upperBound ?? 0) else { continue }
      let distance = prompt.distance(from: prompt.startIndex, to: cursor)
      let clip = add(burst, base: name == "like" ? "sound" : name, at: cursor)
      cursor = prompt.index(prompt.startIndex, offsetBy: distance + clip.tag.count + 1)
      if clips.count == 12 { break }
    }
  }

  static func bursts(_ samples: [Float]) -> [Range<Int>] {
    let powers: [Float] = stride(from: 0, to: samples.count, by: 160).map { i in
      let part = samples[i..<min(i + 160, samples.count)]
      return part.reduce(Float.zero) { $0 + $1 * $1 } / Float(part.count)
    }
    let sorted = powers.sorted()
    guard !sorted.isEmpty else { return [] }
    let peak = sorted[(sorted.count - 1) * 98 / 100]
    let floor = sorted[sorted.count / 10]
    let gate = max(0.000004, peak * 0.004, min(peak * 0.12, floor * 9))
    var spans = [Range<Int>]()
    for i in powers.indices where powers[i] > gate {
      if let last = spans.last, i - last.upperBound < 22 {
        spans[spans.count - 1] = last.lowerBound..<(i + 1)
      } else { spans.append(i..<(i + 1)) }
    }
    return spans.filter { $0.count >= 7 }.map {
      max(0, $0.lowerBound * 10 - 40)..<min(samples.count / 16, $0.upperBound * 10 + 60)
    }
  }

  @discardableResult
  mutating func add(_ span: Range<Int>, base: String = "sound", at index: String.Index? = nil) -> Clip {
    var clip = Clip(name: base, span: span)
    var n = 1
    while clips.contains(where: { $0.name == clip.name }) || prompt.contains(clip.tag) {
      n += 1
      clip.name = "\(base)-\(n)"
    }
    prompt.insert(contentsOf: " " + clip.tag, at: index ?? prompt.endIndex)
    clips.append(clip)
    return clip
  }

  mutating func rename(_ id: UUID, to name: String) -> Bool {
    guard let i = clips.firstIndex(where: { $0.id == id }),
          Self.valid(name), !clips.contains(where: { $0.id != id && $0.name == name }) else { return false }
    let tag = clips[i].tag
    clips[i].name = name
    prompt = prompt.replacingOccurrences(of: tag, with: clips[i].tag)
    return true
  }

  mutating func remove(_ clip: Clip) {
    clips.removeAll { $0.id == clip.id }
    prompt = prompt.replacingOccurrences(of: " " + clip.tag, with: "").replacingOccurrences(of: clip.tag, with: "")
  }

  static func valid(_ name: String) -> Bool {
    name.wholeMatch(of: #/[a-z0-9][a-z0-9_-]{0,39}/#) != nil
  }

  var problem: String? {
    if clips.isEmpty { return "Drag across the waveform to select a sound." }
    for clip in clips {
      if !Self.valid(clip.name) || clip.span.isEmpty || clip.span.lowerBound < 0 || clip.span.upperBound > length {
        return "Check the clip name and selection."
      }
      if !prompt.contains(clip.tag) { return "Add \(clip.tag) to your prompt or remove the clip." }
    }
    for match in prompt.matches(of: #/\[[^\[\]\n]+\.wav\]/#) where !clips.contains(where: { $0.tag == match.output }) {
      return "No clip matches \(match.output)."
    }
    return nil
  }

  func export(audio: [Float], to parent: URL, includePrompt: Bool = true) throws -> URL {
    guard problem == nil, length == audio.count / 16 else { throw CocoaError(.fileWriteInvalidFileName) }
    let folder = parent.appendingPathComponent("Game sounds " + UUID().uuidString.prefix(8), isDirectory: true)
    let fm = FileManager.default
    try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    do {
      for clip in clips {
        let range = (clip.span.lowerBound * 16)..<(clip.span.upperBound * 16)
        try WAVEncoder.encode(samples: Array(audio[range]))
          .write(to: folder.appendingPathComponent(clip.name + ".wav"), options: .withoutOverwriting)
      }
      if includePrompt {
        try Data(prompt.utf8).write(to: folder.appendingPathComponent("Prompt.txt"), options: .withoutOverwriting)
      }
      return folder
    } catch {
      try? fm.trashItem(at: folder, resultingItemURL: nil)
      throw error
    }
  }
}
