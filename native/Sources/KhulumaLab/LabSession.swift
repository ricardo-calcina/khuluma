import AppKit
@preconcurrency import AVFoundation
import KhulumaCore
import KhulumaDaemonKit
import SwiftUI
import UniformTypeIdentifiers

protocol LabSpeechProvider: Actor {
  func prepare(_ model: SpeechChoice) async throws -> Double
  func read(_ audio: [Float], model: SpeechChoice, take: UUID, final: Bool) async throws -> LabRecognizer.Reading
  func discard(_ take: UUID)
}

extension LabRecognizer: LabSpeechProvider {}

enum LabExample: String, CaseIterable {
  case pause, laugh, sigh, game

  var url: URL? {
    let name = switch self {
    case .game: "Game-Sounds"
    case .pause: "Sample"
    case .laugh: "Example-Laugh"
    case .sigh: "Example-Sigh"
    }
    return Bundle.main.url(forResource: name, withExtension: "wav")
  }

  static let hasPair = Self.laugh.url != nil && Self.sigh.url != nil
}

/// One take, one in-memory audio buffer, one loaded recogniser at a time.
/// There is deliberately no paste, send, global shortcut or recording history.
@MainActor final class LabSession: ObservableObject {
  enum Phase: Equatable {
    case ready, asking, listening, opening, finishing, comparing, measuring
  }

  struct SpellingSelection {
    let id = UUID()
    let range: NSRange
    let names: [String]
  }

  @Published private(set) var phase: Phase = .ready
  @Published private(set) var draft: PromptDraft?
  @Published private(set) var other: PromptDraft?
  @Published private(set) var comparison: PromptComparison?
  @Published private(set) var preview = ""
  @Published private var review: LabReview?
  @Published private(set) var focus: (id: UUID, range: NSRange)?
  @Published private var selectedRange: NSRange?
  @Published private(set) var duration = 0.0
  @Published private(set) var position = 0.0
  @Published private(set) var waveform = [Float]()
  @Published private(set) var playing = false
  private(set) var setupStarted = Date()
  @Published private(set) var preparing: SpeechChoice? {
    willSet { if newValue != preparing { setupStarted = Date() } }
  }
  @Published private(set) var elapsedMs: Double?
  @Published private(set) var setupMs = 0.0
  @Published private(set) var selection: String?
  @Published private(set) var undoText: String?
  @Published private(set) var copied = false
  @Published private(set) var isFile = false
  @Published var error: String?
  @Published var text = "" {
    didSet {
      if !text.utf8.elementsEqual(oldValue.utf8) {
        selection = nil
        selectedRange = nil
        spellingSelection = nil
        invalidSelection = false
        focus = nil
        copied = false
        if !assigning {
          undoText = nil
          swapped = nil
          if !text.hasSuffix(noteSuffix) { noteSuffix = "" }
        }
      }
    }
  }
  @Published var selected: SpeechChoice
  @Published var showTiming = false
  @Published private(set) var replay: LabReplay?
  @Published private(set) var timings: [LabReplay] = []
  @Published private(set) var timingModel: SpeechChoice?
  @Published private(set) var replayProgress = 0.0
  @Published var showComparison = false
  @Published var showFull = false
  @Published var showCues = true
  @Published var pendingSpellings = ""
  @Published var showSpellings = false
  @Published private(set) var spellings = ""
  @Published private(set) var spellingSelection: SpellingSelection?
  @Published var showDiscard = false
  @Published var showReplacement = false
  @Published private(set) var invalidSelection = false

  private let paths: LabPaths
  private let engine: any LabSpeechProvider
  private let clock: LabWordClock
  let choices: [SpeechChoice]
  let profile: DeliveryProfile?
  private var mic: LabMic?
  private(set) var samples = [Float]() {
    didSet { game = nil }
  }
  @Published private(set) var markStart: Int?
  @Published private(set) var marks = [Range<Int>]()
  private var savedMarks = [Range<Int>]()
  var game: GameSounds?

  func markSound() {
    guard recording, let mic, marks.count < 12 else { return }
    let now = mic.pcm.count / 16
    if let start = markStart {
      if now - start >= 50 { marks.append(start..<now) }
      markStart = nil
    } else { markStart = now }
  }
  @Published var showGame = false

  func openGame() {
    guard canListen, samples.count >= 1600 else { return }
    stopPlaying()
    if game == nil {
      game = GameSounds(text, words: draft?.words ?? [], audio: samples, marks: savedMarks)
    }
    showGame = true
  }
  private var player: AVAudioPlayer?
  private var playbackTimer: Timer?
  private var playbackStart = 0.0
  private var operation: Task<Void, Never>?
  private var prefixJob: Task<Void, Never>?
  private var discarded: Task<Void, Never>?
  private var voiceJob: Task<Void, Never>?
  private var warming: Task<Void, Never>?
  private var copiedTask: Task<Void, Never>?
  private var nextPrefix = 0
  private var take = UUID()
  private var assigning = false
  private var comparedText = ""
  private var noteSuffix = ""
  private var previousSuffix = ""
  private var swapped: (original: PromptDraft, elapsed: Double?, setup: Double, file: Bool)?
  private var lastCopy: String?
  private var replacement: (() -> Void)?
  private var sourceEnvelope = [Float]()
  private var previousDuration = 0.0
  private var loaded: SpeechChoice?

  init(paths: LabPaths = LabPaths(), recognizer: (any LabSpeechProvider)? = nil) {
    self.paths = paths
    choices = paths.available
    selected = choices.first ?? .parakeet
    engine = recognizer ?? LabRecognizer(locations: paths.models, nanoGraphs: paths.graphs)
    clock = LabWordClock(directory: paths.models[.fastNano])
    profile = paths.voice
  }

  private var hints: [String] { PromptIdentifiers.parse(spellings).names }

  var recording: Bool { phase == .listening }
  private var currentReview: LabReview? {
    guard let draft, !draft.voiceEdited,
          text.utf16.elementsEqual((draft.text + noteSuffix).utf16) else { return nil }
    return review
  }
  var passages: [LabReview.Passage] { currentReview?.passages ?? [] }
  var phrases: [PromptFeeling.Phrase] {
    currentReview?.phrases.filter { !noteSuffix.contains("“\($0.words)”") } ?? []
  }
  var moments: [AudibleMoment] {
    let shown = phrases
    let candidates = currentReview?.moments.filter { item in
      guard let range = item.range, item.emphasis else { return true }
      return !shown.contains { NSIntersectionRange($0.range, range).length > 0 }
    } ?? []
    return Array(candidates.prefix(3 - shown.count))
  }
  var hasCues: Bool { !phrases.isEmpty || !moments.isEmpty }
  var checkingDelivery: Bool { review == nil && draft?.canCompare == true && idle && text == draft?.text }
  var playbackSelection: ClosedRange<Int>? {
    guard let selectedRange else { return nil }
    return currentReview?.timing.playback(for: selectedRange)
  }
  var undoTitle: String? {
    guard let undoText else { return nil }
    if let draft, undoText == draft.original, text == draft.text, swapped == nil {
      return "Undo cleanup"
    }
    return noteSuffix != previousSuffix ? "Undo note" : "Undo change"
  }
  var idle: Bool { phase == .ready }
  var canSelectModel: Bool { idle && !choices.isEmpty && draft?.voiceEdited != true }
  var canListen: Bool { idle && !samples.isEmpty }
  var copyable: Bool { idle && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
  var canCompare: Bool { idle && draft?.canCompare == true && choices.count > 1 && copyable }
  var edited: Bool { text != draft?.text && !text.isEmpty && lastCopy != text }
  var hasTake: Bool { !samples.isEmpty || draft != nil }
  var status: String {
    if let preparing { return "Preparing \(preparing.name)…" }
    switch phase {
    case .measuring: return "Timing this recording…"
    case .asking: return "Waiting for microphone access…"
    case .listening: return "Listening"
    case .opening: return "Opening audio…"
    case .finishing: return "Finishing your prompt…"
    case .comparing: return "Checking the same recording…"
    case .ready:
      guard let draft else { return choices.isEmpty ? "No local speech models found" : "On this Mac · English" }
      if draft.voiceEdited { return "Voice edit applied · comparison paused" }
      if draft.text.isEmpty { return "No speech recognised" }
      let total = elapsedMs ?? draft.inferenceMs
      let timing = Self.time(isFile ? max(0, total - setupMs) : total)
      let setup = setupMs >= 100 && isFile ? " · \(Self.time(setupMs)) setup" : ""
      return "\(draft.model.name) · \(timing) \(isFile ? "for audio" : "after Stop")\(setup)"
    }
  }

  static func time(_ milliseconds: Double) -> String {
    if milliseconds >= 1000 { return String(format: "%.1f s", milliseconds / 1000) }
    return "\(Int(milliseconds.rounded())) ms"
  }

  func prepare() {
    guard !choices.isEmpty, idle, warming == nil, loaded != selected else { return }
    let model = selected
    preparing = model
    warming = Task { [weak self, engine, discarded] in
      await discarded?.value
      guard !Task.isCancelled else { return }
      let ready = (try? await engine.prepare(model)) != nil
      guard let self, !Task.isCancelled else { return }
      self.loaded = ready ? model : nil
      self.warming = nil
      self.preparing = nil
      if !ready && self.idle { self.error = "Couldn’t prepare \(model.name). Choose another local model or retry." }
      if self.selected != model { self.prepare() }
    }
  }

  func select(_ model: SpeechChoice) {
    guard canSelectModel, choices.contains(model) else { return }
    error = nil
    selected = model
    if hasTake, draft?.model != model {
      replacing { [weak self] in self?.rerun(model) }
    } else {
      prepare()
    }
  }

  private func replacing(_ action: @escaping () -> Void) {
    if edited || game?.clips.isEmpty == false {
      replacement = action
      showReplacement = true
    } else {
      action()
    }
  }

  func confirmReplacement(_ yes: Bool) {
    let action = replacement
    replacement = nil
    if yes { action?() }
    else if let model = draft?.model { selected = model }
  }

  func toggleMic() {
    if recording { finishMic(); return }
    guard idle, !choices.isEmpty else { return }
    replacing { [weak self] in self?.beginMic() }
  }

  private func beginMic() {
    stopPlaying()
    prepare()
    phase = .asking
    error = nil
    operation = Task { [self] in
      let granted = await AVCaptureDevice.requestAccess(for: .audio)
      guard !Task.isCancelled else { return }
      guard granted else { fail(LabAudioError.permission); return }
      let input = LabMic()
      do {
        try input.start { [weak self] error in self?.tick(error: error) }
        mic = input
        take = UUID()
        previousDuration = duration
        duration = 0
        preview = ""
        waveform = []
        nextPrefix = LabRecognizer.firstPreview(for: selected)
        marks = []
        markStart = nil
        phase = .listening
      } catch { fail(LabAudioError.format) }
    }
  }

  private func tick(error: Error?) {
    guard let mic, recording else { return }
    if let error {
      cancelRecording()
      fail(error)
      return
    }
    let count = mic.pcm.count
    duration = Double(count) / Double(LabAudio.rate)
    if count >= LabAudio.maximum - LabAudio.rate / 4 { finishMic(); return }
    let recent = mic.pcm.suffix(800)
    let level = recent.reduce(Float.zero) { $0 + $1 * $1 } / Float(max(1, recent.count))
    waveform = Array(waveform.suffix(179)) + [min(1, max(0, (10 * log10(max(level, 1e-8)) + 60) / 42))]
    guard count >= nextPrefix, prefixJob == nil, warming == nil, loaded == selected else { return }
    let buffer = mic.pcm, model = selected, id = take
    nextPrefix = count + 12 * LabAudio.rate
    prefixJob = Task { [weak self, engine] in
      // Failed previews are optional. Finish always uses the complete audio.
      let pass = try? await engine.read(buffer, model: model, take: id, final: false)
      guard let self, self.take == id else { return }
      if self.recording, let pass {
        self.nextPrefix = pass.nextPreview ?? Int.max
        if !pass.text.isEmpty { self.preview = String(pass.text.suffix(1200)) }
      }
      self.prefixJob = nil
    }
  }

  func cancelRecording() {
    guard recording else { return }
    _ = try? mic?.stop()
    mic = nil
    let id = take, pending = prefixJob
    take = UUID()
    prefixJob = nil
    pending?.cancel()
    discarded = Task { [engine] in
      await pending?.value
      await engine.discard(id)
    }
    duration = previousDuration
    waveform = sourceEnvelope
    phase = .ready
    preview = ""
    if review == nil, let draft { analyze(samples, draft: draft, id: take) }
  }

  private func finishMic() {
    let time = DispatchTime.now().uptimeNanoseconds
    guard let mic else { return }
    do {
      if markStart != nil { markSound() }
      let audio = try mic.stop()
      guard audio.count >= 8000 else { throw LabAudioError.tooShort }
      self.mic = nil
      run(audio: audio, model: selected, id: take, file: false, start: time, soundMarks: marks)
    } catch {
      cancelRecording()
      fail(error)
    }
  }

  func openAudio() {
    guard idle else { return }
    stopPlaying()
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.audio]
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.prompt = "Open audio"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    open(url)
  }

  func example(_ kind: LabExample = .pause) {
    guard let url = kind.url else {
      error = "Example audio is missing from this build."
      return
    }
    open(url, gameExample: kind == .game)
  }

  func open(_ url: URL, gameExample: Bool = false) {
    guard idle, !choices.isEmpty else { return }
    replacing { [weak self] in
      guard let self else { return }
      self.stopPlaying()
      self.phase = .opening
      self.error = nil
      self.operation = Task {
        do {
          let audio = try await Task.detached { try LabAudio.load(url) }.value
          guard !Task.isCancelled else { return }
          self.run(audio: audio, model: self.selected, id: UUID(), file: true,
                   start: DispatchTime.now().uptimeNanoseconds, gameExample: gameExample)
        } catch { self.fail(error) }
      }
    }
  }

  private func rerun(_ model: SpeechChoice) {
    guard canSelectModel, !samples.isEmpty else { return }
    run(audio: samples, model: model, id: UUID(), file: true, start: DispatchTime.now().uptimeNanoseconds, soundMarks: savedMarks)
  }

  func compare(_ model: SpeechChoice) {
    guard canCompare, model != draft?.model else { return }
    showFull = false
    if other?.model == model {
      refreshComparison()
      showComparison = true
      return
    }
    run(audio: samples, model: model, id: UUID(), file: true,
        start: DispatchTime.now().uptimeNanoseconds, comparing: true)
  }

  private func run(
    audio: [Float], model: SpeechChoice, id: UUID, file: Bool, start: UInt64, comparing: Bool = false, gameExample: Bool = false,
    soundMarks: [Range<Int>] = []
  ) {
    stopPlaying()
    error = nil
    phase = comparing ? .comparing : .finishing
    let warm = warming
    let prefix = prefixJob
    let context = hints
    let paths = paths
    if !comparing {
      take = id
      waveform = LabAudio.envelope(audio)
      duration = Double(audio.count) / Double(LabAudio.rate)
    }
    let preparingModel = loaded != model || warm != nil
    operation = Task { [engine, discarded] in
      await discarded?.value
      await warm?.value
      await prefix?.value
      guard !Task.isCancelled else { return }
      do {
        if loaded != model { preparing = model }
        _ = try await engine.prepare(model)
        let setup = preparingModel ? Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6 : 0
        loaded = model
        preparing = nil
        let prepared = try await Task.detached { () -> PromptDraft in
          let padded = LabAudio.padded(audio)
          let pass = try await engine.read(padded, model: model, take: id, final: true)
          return PromptDraft.make(pass, model: model, paths: paths, hints: context)
        }.value
        guard !Task.isCancelled else { return }
        if comparing {
          guard prepared.canCompare else {
            error = "This reading was empty or included a voice edit. Your prompt is unchanged."
            phase = .ready
            return
          }
          other = prepared
          refreshComparison()
          showComparison = true
        } else {
          voiceJob?.cancel()
          resetTimings()
          savedMarks = soundMarks
          samples = audio
          sourceEnvelope = waveform
          draft = prepared
          selected = model
          other = nil
          comparison = nil
          comparedText = ""
          preview = ""
          review = nil
          lastCopy = nil
          isFile = file
          setupMs = setup
          replaceText(prepared.text, suffix: "")
          undoText = nil
          previousSuffix = ""
          elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
          if prepared.original != prepared.text { undoText = prepared.original }
          analyze(audio, draft: prepared, id: id)
        }
        phase = .ready
        if gameExample || !soundMarks.isEmpty { openGame() }
      } catch {
        loaded = nil
        preparing = nil
        if !comparing {
          // Keep the recording available for another local recogniser.
          resetTimings()
          savedMarks = soundMarks
          samples = audio
          sourceEnvelope = waveform
          draft = nil
          other = nil
          review = nil
          comparison = nil
          comparedText = ""
          lastCopy = nil
          replaceText("", suffix: "")
          undoText = nil
          previousSuffix = ""
        }
        fail(error)
      }
    }
  }

  private func analyze(_ audio: [Float], draft: PromptDraft, id: UUID) {
    voiceJob = Task { [weak self, profile, clock] in
      let worker = Task.detached(priority: .utility) { () -> LabReview? in
        if draft.model.isNano { await clock.release() }
        let timed = await draft.aligned(using: clock, audio: audio)
        guard !Task.isCancelled else { return nil }
        return LabReview(samples: audio, draft: timed, profile: profile)
      }
      let found = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
      guard let self, !Task.isCancelled, self.take == id else { return }
      self.review = found
      if self.showComparison { self.refreshComparison() }
    }
  }

  private func resetTimings() {
    replay = nil
    timings = []
    timingModel = nil
  }

  func measure(_ requested: SpeechChoice? = nil) {
    guard idle, let draft, !draft.text.isEmpty, !samples.isEmpty else { return }
    let model = requested ?? draft.model
    guard choices.contains(model), model == draft.model || draft.canCompare else { return }
    timingModel = model
    stopPlaying()
    replay = nil
    replayProgress = 0
    error = nil
    phase = .measuring
    showTiming = true
    let recording = samples, context = hints
    operation = Task { [self] in
      await discarded?.value
      await warming?.value
      await voiceJob?.value
      defer {
        preparing = nil
        phase = .ready
      }
      do {
        try Task.checkCancellation()
        if loaded != model { preparing = model }
        loaded = nil
        let setup = try await engine.prepare(model)
        loaded = model
        preparing = nil
        try Task.checkCancellation()
        let result = try await LabReplay.run(
          recording: recording, baseline: draft, paths: paths, hints: context,
          testing: model, preparationMs: setup, engine: engine
        ) { [weak self] value in self?.replayProgress = value }
        try Task.checkCancellation()
        timings = (timings.filter { $0.model != model } + [result]).sorted { $0.afterStopMs < $1.afterStopMs }
        replay = result
      } catch {
        if !Task.isCancelled { self.error = "Couldn’t time this recording. Your prompt is unchanged." }
      }
    }
  }

  func cancelMeasurement() {
    guard phase == .measuring else { return }
    operation?.cancel()
  }

  func retry() { rerun(selected) }

  /// File loading hands off to a new transcription task, then review
  /// finishes independently. A replay can await all three without polling
  /// the main actor or assuming how fast the machine is.
  func waitForReview() async {
    if phase == .opening { await operation?.value }
    await operation?.value
    await voiceJob?.value
  }

  private func refreshComparison() {
    guard let other else { return }
    // A delivery note is never part of a recogniser disagreement.
    comparedText = String(text.dropLast(noteSuffix.count))
    let timing = review?.words ?? draft?.words ?? []
    comparison = PromptComparison(primary: comparedText, alternative: other.text, timedWords: timing)
  }

  func use(_ change: PromptComparison.Difference) {
    guard text == comparedText + noteSuffix, let changed = comparison?.applying(change, to: comparedText) else {
      refreshComparison()
      return
    }
    replaceText(changed + noteSuffix)
    refreshComparison()
  }

  var alternative: String { (other?.text ?? "") + noteSuffix }

  func useOther() {
    guard let second = other, let first = draft, second.canCompare, alternative != text else { return }
    showComparison = false
    stopPlaying()
    replaceText(alternative)
    swapped = (first, elapsedMs, setupMs, isFile)
    other = first
    adopt(second, elapsed: second.inferenceMs + second.cleanupMs, file: true)
  }

  private func adopt(_ reading: PromptDraft, elapsed: Double?, file: Bool) {
    selected = reading.model
    draft = reading
    resetTimings()
    isFile = file
    elapsedMs = elapsed
    setupMs = 0
    voiceJob?.cancel()
    review = nil
    analyze(samples, draft: reading, id: take)
  }

  func replaceText(_ value: String, suffix: String? = nil) {
    assigning = true
    undoText = text
    swapped = nil
    previousSuffix = noteSuffix
    if let suffix { noteSuffix = suffix }
    text = value
    assigning = false
  }

  func undoEdit() {
    guard let previous = undoText else { return }
    let undo = swapped
    replaceText(previous, suffix: previousSuffix)
    if let undo {
      if other != nil { other = draft }
      adopt(undo.original, elapsed: undo.elapsed, file: undo.file)
      setupMs = undo.setup
    }
    undoText = nil
    if showComparison { refreshComparison() }
  }

  func selectWords(_ range: NSRange) {
    let spoken = String(text.dropLast(noteSuffix.count))
    let words = PromptFeeling.excerpt(range, in: spoken)
    let rejected = words == nil && range.location != NSNotFound && range.length > 0
    if invalidSelection != rejected { invalidSelection = rejected }
    if selection != words { selection = words }
    let newRange = words == nil ? nil : range
    if selectedRange != newRange {
      selectedRange = newRange
      spellingSelection = spellingOptions()
    }
  }

  /// Keep whitespace, sentence punctuation and delivery notes outside
  /// the replacement. Never turn a partial selection into a different path.
  private func spellingOptions() -> SpellingSelection? {
    guard !spellings.isEmpty, draft?.canCompare == true, let selectedRange, var phrase = selection
    else { return nil }
    if let last = phrase.last, ".,!?;:".contains(last) { phrase.removeLast() }
    let names = PromptIdentifiers.choices(for: phrase, from: hints)
    guard !names.isEmpty, let bounds = Range(selectedRange, in: text),
          let span = text.range(of: phrase, options: .literal, range: bounds) else { return nil }
    let before = text[..<span.lowerBound].last
    var after = text[span.upperBound...]
    if let first = after.first, ".,!?;:".contains(first) { after = after.dropFirst() }
    if let before, !before.isWhitespace && !"([\"“".contains(before) { return nil }
    if let next = after.first, !next.isWhitespace && !")]\"”".contains(next) { return nil }
    return SpellingSelection(range: NSRange(span, in: text), names: names)
  }

  func useSpelling(_ name: String, for choice: SpellingSelection) {
    guard idle, let current = spellingSelection, current.id == choice.id,
          current.names.contains(name), let range = Range(current.range, in: text) else { return }
    replaceText(text.replacingCharacters(in: range, with: name))
  }

  func hear(_ passage: LabReview.Passage) {
    guard canListen, passages.contains(passage) else { return }
    selectWords(passage.range)
    focus = (UUID(), passage.range)
    replay(passage.time.lowerBound, passage.time.upperBound)
  }

  func hear(_ phrase: PromptFeeling.Phrase) {
    guard canListen, phrases.contains(phrase) else { return }
    selectWords(phrase.range)
    focus = (UUID(), phrase.range)
    replay(phrase.time.lowerBound, phrase.time.upperBound)
  }

  func addFeeling(_ feeling: PromptFeeling, for phrase: PromptFeeling.Phrase) {
    guard phrases.contains(phrase) else { return }
    appendNote(feeling.note(for: phrase.words))
  }

  func hear(_ moment: AudibleMoment) {
    guard canListen, moments.contains(moment) else { return }
    // A cue without word timing must not leave another phrase selected.
    let range = moment.range ?? NSRange(location: 0, length: 0)
    selectWords(range)
    focus = (UUID(), range)
    replay(moment.startMs, moment.endMs)
  }

  func addFeeling(_ feeling: PromptFeeling) {
    guard !invalidSelection else { return }
    appendNote(feeling.note(for: selection))
  }

  var noteToCheck: String? { PromptFeeling.unmatchedNote(in: text, generated: noteSuffix) }

  func removeNote(_ note: String) {
    guard idle, note == noteToCheck else { return }
    let body = String(text.dropLast(noteSuffix.count))
    let kept = noteSuffix.replacingOccurrences(of: "\n\n" + note, with: "")
    replaceText(body + kept, suffix: kept)
  }

  func stressSelection() {
    guard let selection else { return }
    appendNote("I stressed “\(selection)”.")
  }

  func appendNote(_ note: String) {
    guard copyable else { return }
    let written = "[Delivery — \(note)]"
    guard !text.contains(written) else { return }
    let addition = "\n\n" + written
    replaceText(text + addition, suffix: noteSuffix + addition)
  }

  func chooseFilenames() {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = false
    panel.resolvesAliases = false
    panel.prompt = "Add names"
    panel.message = "Use just the filenames as spelling hints. File contents stay closed."
    if panel.runModal() == .OK { addFilenames(panel.urls) }
  }

  func addFilenames(_ urls: [URL]) {
    let names = urls.map(\.lastPathComponent).filter { name in
      !name.contains(",") && !name.contains(where: \.isNewline)
    }
    pendingSpellings = ([pendingSpellings] + names).filter { !$0.isEmpty }.joined(separator: "\n")
  }

  func applySpellings() {
    showSpellings = false
    let updated = PromptIdentifiers.parse(pendingSpellings).names.joined(separator: "\n")
    if spellings != updated {
      spellings = updated
      spellingSelection = spellingOptions()
      resetTimings()
      other = nil
      comparison = nil
      comparedText = ""
    }
    pendingSpellings = ""
    guard !text.isEmpty else { return }
    let result = PromptIdentifiers.apply(hints, to: String(text.dropLast(noteSuffix.count)))
    if result.applied > 0 { replaceText(result.text + noteSuffix) }
  }

  func copyPrompt(to board: NSPasteboard = .general) {
    guard copyable else { return }
    // An explicit lab copy belongs on this Mac. The editor remains
    // unchanged if the pasteboard rejects the write.
    board.prepareForNewContents(with: .currentHostOnly)
    guard board.setString(text, forType: .string) else {
      error = "Couldn’t copy the prompt. Select the text and try again."
      return
    }
    lastCopy = text
    copied = true
    copiedTask?.cancel()
    copiedTask = Task {
      try? await Task.sleep(for: .seconds(4))
      if !Task.isCancelled { copied = false }
    }
  }

  func play(from start: Int = 0, to end: Int? = nil) {
    guard canListen else { return }
    stopPlaying()
    let a = min(samples.count / 16, max(0, start)) * 16
    let b = end.map { min(samples.count / 16, max(0, $0)) * 16 } ?? samples.count
    guard b > a else { return }
    do {
      let data = WAVEncoder.encode(samples: Array(samples[a..<b]))
      let sound = try AVAudioPlayer(data: data)
      guard sound.play() else { throw LabAudioError.playback }
      player = sound
      playing = true
      playbackStart = Double(a) / 16000
      position = playbackStart
      let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated {
          guard let self, let sound = self.player, sound.isPlaying else { self?.stopPlaying(); return }
          self.position = self.playbackStart + sound.currentTime
        }
      }
      playbackTimer = timer
      RunLoop.main.add(timer, forMode: .common)
    } catch { fail(LabAudioError.playback) }
  }

  func replay(_ start: Int, _ end: Int) {
    guard start >= 0, end > start, start < samples.count / 16 else { return }
    play(from: max(0, start - 700), to: min(end, samples.count / 16) + 850)
  }

  func stopPlaying() {
    playbackTimer?.invalidate()
    playbackTimer = nil
    player?.stop()
    player = nil
    playing = false
    position = 0
  }

  func clear() {
    guard idle else { return }
    stopPlaying()
    voiceJob?.cancel()
    savedMarks = []
    samples = []
    showTiming = false
    resetTimings()
    sourceEnvelope = []
    waveform = []
    duration = 0
    draft = nil
    other = nil
    showComparison = false
    showDiscard = false
    showReplacement = false
    replacement = nil
    comparison = nil
    comparedText = ""
    noteSuffix = ""
    previousSuffix = ""
    swapped = nil
    review = nil
    preview = ""
    text = ""
    undoText = nil
    error = nil
    lastCopy = nil
    elapsedMs = nil
    setupMs = 0
    selection = nil
    take = UUID()
    prepare()
  }

  func shutdown() {
    warming?.cancel()
    prefixJob?.cancel()
    discarded?.cancel()
    voiceJob?.cancel()
    operation?.cancel()
    copiedTask?.cancel()
    _ = try? mic?.stop()
    mic = nil
    stopPlaying()
    replacement = nil
  }

  private func fail(_ issue: Error) {
    phase = .ready
    error = (issue as? LabAudioError)?.errorDescription
      ?? "Couldn’t process this audio. Retry or choose another local model."
  }
}
