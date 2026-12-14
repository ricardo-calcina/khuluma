import Foundation
import KhulumaCore
import KhulumaDaemonKit

typealias SpeechChoice = LabRecognizer.Model

/// The daily app is only a source of existing model files and vocabulary.
/// No settings, history, logs, sockets or delivery code are opened here.
struct LabPaths: Sendable {
  let local: URL
  let vocabulary: URL
  let graphs: URL
  let models: [SpeechChoice: URL]

  init(support: URL = .applicationSupportDirectory) {
    local = support.appendingPathComponent("Khuluma Lab", isDirectory: true)
    vocabulary = support.appendingPathComponent("Khuluma", isDirectory: true)
    graphs = vocabulary.appendingPathComponent("models", isDirectory: true)
    let shared = support.appendingPathComponent("FluidAudio/Models", isDirectory: true)
    models = [
      .parakeet: shared.appendingPathComponent("parakeet-tdt-0.6b-v3"),
      .ultra: local.appendingPathComponent("Models/Parakeet-Ultra"),
      .nano: shared.appendingPathComponent("cohere-transcribe-2.0-nano/q8"),
      .fastNano: local.appendingPathComponent("Models/Nano-Fast"),
    ]
  }

  var available: [SpeechChoice] {
    [.fastNano, .ultra, .parakeet, .nano].filter { model in
      guard let directory = models[model] else { return false }
      return model.files.allSatisfy { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }
    }
  }

  func profile(_ name: String) -> Data? {
    let url = local.appendingPathComponent(name)
    guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]),
          values.isRegularFile == true, values.isSymbolicLink != true,
          let size = values.fileSize, size <= 4_096 else { return nil }
    return try? Data(contentsOf: url)
  }

  var voice: DeliveryProfile? { profile("Voice.json").flatMap(DeliveryProfile.init(data:)) }

  func restarts(_ model: SpeechChoice) -> PromptRestarts? {
    guard !model.isNano else { return nil }
    return profile("Restarts-\(model.rawValue).json").flatMap(PromptRestarts.init(data:))
  }

  func spellings(_ model: SpeechChoice) -> PromptSpellings? {
    guard !model.isNano else { return nil }
    return profile("Spellings-\(model.rawValue).json").flatMap(PromptSpellings.init(data:))
  }
}

struct PromptDraft: Sendable {
  let model: SpeechChoice
  /// Original wording for undo, excluding voice commands and discarded words.
  let original: String
  let text: String
  private(set) var words: [PromptComparison.TimedWord]
  let lessCertain: [Int]
  let inferenceMs: Double
  let cleanupMs: Double
  let reused: Int
  let edits: Int
  let localSpellings: Int
  let voiceEdited: Bool
  private(set) var vocalEvents: [VocalEvent]? = nil

  var canCompare: Bool { !text.isEmpty && !voiceEdited }

  /// Replay and delivery use this copy after the editor is already ready.
  /// Neither the words in the prompt nor their confidence can change.
  func aligned(using clock: LabWordClock, audio: [Float]) async -> Self {
    guard canCompare, !model.isNano, !words.isEmpty else { return self }
    let input = words.map {
      LabRecognizer.Word(text: $0.text, startMs: $0.startMs, endMs: $0.endMs, confidence: -1)
    }
    let result = await clock.refine(input, audio: audio)
    var copy = self
    copy.vocalEvents = result.events
    copy.words = result.words.map {
      PromptComparison.TimedWord(text: $0.text, startMs: $0.startMs, endMs: $0.endMs)
    }
    return copy
  }

  static func make(
    _ reading: LabRecognizer.Reading, model: SpeechChoice, paths: LabPaths, hints: [String]
  ) -> Self {
    let start = DispatchTime.now().uptimeNanoseconds
    var cleanup = CleanupSettings(configDir: paths.vocabulary.path, clean: "1", repeatsLevel: "3")
    cleanup.parakeetRestarts = "1"
    let settings = TranscriptionSettings(
      socketPath: "", modelPath: nil, provider: model.isNano ? "cohere" : "parakeet")
    var record = TakeRecord(takeId: "preview", status: "ok", delivered: false)
    _ = TextPipeline(settings: cleanup).processDictation(
      transcript: reading.text, voiceEditing: true, record: &record, transcription: settings)

    // Corrections are final text only. Never reinterpret them as commands.
    let spoken = VoiceEditing.apply(reading.text)
    let edited = spoken != reading.text
    let base = record.text
    let mapped = PromptIdentifiers.apply(hints, to: base)
    let spellings = mapped.applied > 0 ? mapped.text : base
    var prompt = spellings
    var edits = 0
    var applied = mapped.applied
    let restarts = paths.restarts(model), aliases = paths.spellings(model)
    if !edited, restarts != nil || aliases != nil {
      let sheet = try? VocabularySheet.load(configDir: paths.vocabulary.path)
      let terms = (sheet?.brands ?? []) + (sheet?.words ?? [])
      if let restarts {
        var blocked = Set(hints.flatMap { $0.lowercased().split(separator: " ").map(String.init) })
        for rule in terms {
          for word in rule.write.lowercased().split(separator: " ") { blocked.insert(String(word)) }
        }
        (prompt, edits) = restarts.apply(spellings, protecting: blocked)
      }
      if let aliases {
        let correction = aliases.apply(prompt, vocabulary: terms.map(\.write), protecting: hints)
        prompt = correction.text
        applied += correction.edits
      }
    }
    let words = reading.words.map {
      PromptComparison.TimedWord(text: $0.text, startMs: $0.startMs, endMs: $0.endMs)
    }
    // Rank within the selected recogniser only. A small gap between
    // competing Nano tokens suggests a replay, never a replacement.
    let lessCertain = reading.words.indices.compactMap { i -> (Int, Float)? in
      let word = reading.words[i]
      let value = word.text.lowercased().filter { $0.isLetter || $0.isNumber }
      guard !value.isEmpty, !["and", "the", "for", "umm", "erm", "uhh"].contains(value) else { return nil }
      if model == .fastNano {
        guard let gap = word.reviewMargin, gap.isFinite, (0...1).contains(gap),
              value.count >= 3 || value.allSatisfy(\.isNumber) || ["no", "on", "go"].contains(value)
        else { return nil }
        return (i, gap)
      }
      guard !model.isNano, (0...0.5).contains(word.confidence), word.text.count >= 3 else { return nil }
      return (i, word.confidence)
    }.sorted { $0.1 < $1.1 }
    return Self(
      model: model, original: prompt.isEmpty ? "" : spoken, text: prompt, words: words,
      lessCertain: lessCertain.prefix(12).map(\.0),
      inferenceMs: reading.inferenceMs, cleanupMs: Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6,
      reused: reading.reused, edits: edits, localSpellings: applied, voiceEdited: edited,
      vocalEvents: reading.vocalEvents)
  }
}

struct LabReview: Sendable {
  struct Passage: Identifiable, Equatable, Sendable {
    let id: Int
    let label: String
    let range: NSRange
    let time: ClosedRange<Int>
  }

  let timing: PromptComparison
  let words: [PromptComparison.TimedWord]
  let passages: [Passage]
  let moments: [AudibleMoment]
  let phrases: [PromptFeeling.Phrase]

  init(samples: [Float], draft: PromptDraft, profile: DeliveryProfile?) {
    words = draft.words
    let map = PromptComparison(primary: draft.text, alternative: "", timedWords: draft.words)
    timing = map
    var picks: [Passage] = []
    if draft.canCompare {
      for i in draft.lessCertain {
        guard let word = map.wordLabel(at: i), word.count <= 50,
              let range = map.selection(forTimedWord: i), let time = map.playback(for: range),
              !picks.contains(where: { abs($0.time.lowerBound - time.lowerBound) < 1_000 })
        else { continue }
        picks.append(Passage(id: i, label: word, range: range, time: time))
        if picks.count == 3 { break }
      }
    }
    phrases = draft.canCompare ? map.feelingPhrases() : []
    passages = picks.sorted { $0.time.lowerBound < $1.time.lowerBound }
    moments = AudibleMoment.select(samples: samples, draft: draft, profile: profile, timing: map)
  }
}

struct AudibleMoment: Identifiable, Equatable, Sendable {
  let startMs: Int
  let endMs: Int
  let name: String
  let note: String
  var range: NSRange?
  var emphasis = false
  var id: String { "\(startMs)-\(endMs)-\(name)" }

  /// Only quote words still in the editor. Give a rough location on a
  /// long take when the recogniser provided no usable timing.
  func located(in timing: PromptComparison, duration: Int, pause: Bool) -> Self {
    guard note.hasSuffix(" here."), startMs >= 0, endMs >= startMs else { return self }
    let base = String(note.dropLast(" here.".count))
    let suffix: String
    let anchor = timing.anchor(for: startMs...endMs, pause: pause)
    if let anchor {
      let whereHeard: String = switch anchor.position {
      case .during: "around"
      case .before: "before"
      case .after: "after"
      }
      suffix = " \(whereHeard) “\(anchor.text)”"
    } else if duration > 10_000 {
      let at = Double(startMs + (endMs - startMs) / 2) / Double(duration)
      suffix = at < 0.33 ? " early in the prompt" : at < 0.67 ? " near the middle of the prompt" : " near the end of the prompt"
    } else {
      suffix = ""
    }
    return Self(
      startMs: startMs, endMs: endMs, name: name, note: base + suffix + ".", range: anchor?.range)
  }

  static func select(
    samples: [Float], draft: PromptDraft, profile: DeliveryProfile?, timing: PromptComparison
  ) -> [Self] {
    // Removed words must not surface as a cue or its playback snippet.
    guard !draft.voiceEdited, !draft.text.isEmpty else { return [] }
    let analysis = DeliveryCues.analyzeWithDiagnostics(
      samples: samples, wordSpansMs: draft.words.map { [$0.startMs, $0.endMs] }, collectWindows: profile != nil)
    var candidates = [(Int, Double, Self, Bool)]()
    for sound in draft.vocalEvents ?? [] {
      guard sound.startMs >= 0, sound.startMs < sound.endMs, sound.endMs <= samples.count / 16 else { continue }
      let laugh = sound.kind == .laugh
      if !laugh {
        // Some breathy speech resembles a sigh. Skip candidates covered by
        // spoken words, while tolerating small errors at word boundaries.
        let overlap = draft.words.reduce(0) {
          $0 + max(0, min(sound.endMs, $1.endMs) - max(sound.startMs, $1.startMs))
        }
        guard 3 * overlap <= sound.endMs - sound.startMs else { continue }
      }
      candidates.append((0, 1, Self(
        startMs: sound.startMs, endMs: sound.endMs, name: laugh ? "Possible laugh" : "Possible sigh",
        note: laugh ? "I laughed here." : "I sighed here."), true))
    }
    if let highlight = profile?.highlight(analysis) {
      candidates.append((1, 1, Self(
        startMs: highlight.startMs, endMs: highlight.endMs, name: "More animated than usual",
        note: "My voice got louder and higher here."), false))
    }
    for cue in analysis.cues {
      let label = cue.wordIndex.flatMap { timing.wordLabel(at: $0) }
      var range: NSRange?
      let description: String
      let phrase: String
      let priority: Int
      switch cue.kind {
      case .sigh where draft.vocalEvents == nil:
        description = "Possible sigh"
        phrase = "I sighed here."
        priority = 0
      case .sustainedLoud where !cue.tentative:
        description = "Raised voice"
        phrase = "I raised my voice here."
        priority = 2
      case .sustainedSoft where !cue.tentative:
        description = "Quieter voice"
        phrase = "I lowered my voice here."
        priority = 3
      case .emphasis where cue.strength >= 0.75 && !cue.tentative:
        guard let word = label, word.count <= 38, word.count > 1,
              !["the", "and", "to", "of", "in", "an", "is"].contains(word.lowercased()) else { continue }
        guard let index = cue.wordIndex, let focus = timing.selection(forTimedWord: index),
              PromptFeeling.excerpt(focus, in: draft.text) == word else { continue }
        range = focus
        description = "Emphasis on “\(word)”"
        phrase = "I stressed “\(word)”."
        priority = 3
      case .pitchRise where cue.strength >= 0.8 && !cue.tentative:
        description = "Pitch lifted"
        phrase = "My pitch rose here."
        priority = 4
      case .pause where cue.endMs - cue.startMs >= 1600:
        description = "Long pause"
        phrase = "I paused here."
        priority = 5
      default: continue
      }
      candidates.append((priority, cue.strength, Self(
        startMs: cue.startMs, endMs: cue.endMs, name: description, note: phrase, range: range, emphasis: cue.kind == .emphasis),
        cue.kind == .pause || cue.kind == .sigh))
    }
    let ranked = candidates.sorted { a, b in
      if a.0 != b.0 { return a.0 < b.0 }
      if a.1 != b.1 { return a.1 > b.1 }
      return a.2.startMs < b.2.startMs
    }
    var selection = [Self]()
    for (_, _, item, pause) in ranked {
      if !selection.contains(where: { $0.name == item.name || abs($0.startMs - item.startMs) < 900 }) {
        selection.append(item.located(in: timing, duration: samples.count / 16, pause: pause))
        if selection.count == 3 { break }
      }
    }
    return selection
  }
}
