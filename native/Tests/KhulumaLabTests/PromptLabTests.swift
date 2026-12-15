import AppKit
@preconcurrency import AVFoundation
import Foundation
import KhulumaCore
import KhulumaDaemonKit
import KhulumaTestSupport
import Testing
@testable import KhulumaLab

private actor FakeSpeech: LabSpeechProvider {
  var responses: [SpeechChoice: String]
  var reads = [Int]()
  var discards = 0
  init(_ responses: [SpeechChoice: String]) { self.responses = responses }
  func prepare(_ model: SpeechChoice) async throws -> Double { 0 }
  func discard(_ take: UUID) { discards += 1 }
  func change(_ model: SpeechChoice, to text: String?) { responses[model] = text }
  func read(_ audio: [Float], model: SpeechChoice, take: UUID, final: Bool) throws -> LabRecognizer.Reading {
    reads.append(audio.count)
    guard let text = responses[model] else { throw LabRecognizer.Failure.notLoaded }
    var words = [LabRecognizer.Word]()
    if model != .nano {
      for (i, w) in text.split(separator: " ").enumerated() {
        words.append(.init(text: String(w), startMs: i * 100, endMs: i * 100 + 90,
                           confidence: w == "Friday." ? 0.25 : 0.95))
      }
    }
    return .init(text: text, words: words, inferenceMs: 150, reused: 0, decoded: 1,
                 draftModelLoaded: model == .fastNano ? false : nil)
  }
}

@Suite(TestFixtures())
@MainActor
struct PromptLabTests {
  private let rate = 16_000

  private func labelledTake(
    primary: String = "Do not send the draft before Friday.",
    alternative: String? = "Do send the draft before Tuesday.",
    padded: Bool = false
  ) throws -> (LabSession, FakeSpeech, URL) {
    let root = TestFixtures.root
    let paths = LabPaths(support: root)
    for model in [SpeechChoice.ultra, .parakeet, .nano] {
      let base = try #require(paths.models[model])
      try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
      let files = model == .nano
        ? ["cohere_decoder_cache_external_v3.mlmodelc", "cohere_encoder.mlmodelc", "vocab.json"]
        : ["Decoder.mlmodelc", "Preprocessor.mlmodelc", "Encoder.mlmodelc", "JointDecisionv3.mlmodelc", "parakeet_vocab.json"]
      for child in files { try Data().write(to: base.appendingPathComponent(child)) }
    }
    var results: [SpeechChoice: String] = [.ultra: primary, .parakeet: primary]
    results[.nano] = alternative
    let speech = FakeSpeech(results)
    let lab = LabSession(paths: paths, recognizer: speech)
    let url = root.appendingPathComponent("test.wav")
    let pcm = [Float](repeating: 0.25, count: rate) + (padded ? LabAudio.pad : [])
    try WAVEncoder.encode(samples: pcm).write(to: url)
    return (lab, speech, url)
  }

  private func settle(_ lab: LabSession) async throws {
    await lab.waitForReview()
    try #require(lab.idle)
  }

  @Test func aMissingDraftModelIsVisibleAndPreparationIsOutsideTheClock() async throws {
    let (lab, speech, url) = try labelledTake()
    defer { lab.shutdown() }
    lab.open(url)
    try await settle(lab)
    let prompt = try #require(lab.draft)
    await speech.change(.fastNano, to: prompt.text)
    let result = try await LabReplay.run(
      recording: [Float](repeating: 0.2, count: rate), baseline: prompt,
      paths: LabPaths(support: TestFixtures.root), hints: [], testing: .fastNano,
      preparationMs: 120_000, engine: speech
    ) { _ in }
    #expect(result.matches && result.draftModelLoaded == false)
    #expect(result.preparationMs == 120_000 && result.afterStopMs < result.preparationMs)
    lab.measure()
    try await settle(lab)
    #expect(lab.replay?.draftModelLoaded == nil)
  }

  @Test func simulationRoundsForwardToTheNextMicrophoneTick() {
    #expect(LabReplay.tick(after: 72_000, readyMs: 0, length: 150_000) == 72_000)
    #expect(LabReplay.tick(after: 72_000, readyMs: 4_501, length: 150_000) == 72_800)
    #expect(LabReplay.tick(after: 72_000, readyMs: 4_501, length: 72_100) == 72_100)
    #expect(LabReplay.tick(after: .max, readyMs: 0, length: 100_000) == 100_000)
    #expect(LabReplay.tick(after: 72_000, readyMs: .infinity, length: 100_000) == 100_000)
  }

  @Test(arguments: [false, true]) func timingNeverReplacesAnEditOrAddsAnotherPad(padded: Bool) async throws {
    let (lab, speech, url) = try labelledTake(padded: padded)
    defer { lab.shutdown() }
    lab.open(url)
    try await settle(lab)
    let elapsed = lab.elapsedMs
    let original = lab.text
    lab.text = "Keep my edits."
    lab.measure()
    #expect(lab.phase == .measuring && lab.showTiming)
    try await settle(lab)
    let check = try #require(lab.replay)
    #expect(check.matches && check.afterStopMs > 0 && check.previewPasses == 0)
    #expect(check.queuedMs == 0 && check.previewWorkMs == 0)
    #expect(await speech.reads == [24_000, 24_000])
    await speech.change(.ultra, to: "A different model reading.")
    lab.measure()
    try await settle(lab)
    #expect(lab.replay?.matches == false)
    #expect(lab.text == "Keep my edits." && lab.draft?.text == original && lab.elapsedMs == elapsed)
    await speech.change(.ultra, to: nil)
    lab.measure()
    try await settle(lab)
    #expect(lab.replay == nil && lab.error != nil && lab.text == "Keep my edits.")
    #expect(await speech.discards == 1)
    lab.clear()
    #expect(lab.replay == nil && !lab.showTiming && !lab.hasTake)
  }

  @Test func aSpeedComparisonKeepsTheEditorAndMeasuresAllModelsAgainstOneReading() async throws {
    let (lab, speech, url) = try labelledTake()
    defer { lab.shutdown() }
    lab.open(url)
    try await settle(lab)
    let original = lab.text
    lab.appendNote("I was excited.")
    let edited = lab.text
    lab.measure()
    try await settle(lab)
    let selected = lab.selected
    lab.measure(.nano)
    try await settle(lab)
    #expect(lab.replay?.model == .nano && lab.replay?.matches == false)
    #expect(lab.selected == selected && lab.draft?.text == original && lab.text == edited)
    try #require(lab.timings.count == 2)
    #expect(lab.timings.first?.model != lab.timings.last?.model)
    #expect(lab.timings[0].afterStopMs <= lab.timings[1].afterStopMs)
    await speech.change(.nano, to: original)
    lab.measure(.nano)
    try await settle(lab)
    #expect(lab.timings.count == 2 && lab.timings.allSatisfy(\.matches))
    lab.measure(.fastNano)
    #expect(lab.idle && lab.timings.count == 2)
    lab.pendingSpellings = "LabReplay"
    lab.applySpellings()
    #expect(lab.timings.isEmpty && lab.replay == nil)
    lab.measure()
    try await settle(lab)
    #expect(lab.timings.count == 1)
    lab.clear()
    #expect(lab.timings.isEmpty && lab.timingModel == nil && lab.replay == nil)
  }

  @Test func simulationUsesOneRecordingForPreviewsAndFinalAndSupportsCancellation() async throws {
    let (lab, speech, url) = try labelledTake()
    defer { lab.shutdown() }
    let samples = [Float](repeating: 0.2, count: 18 * rate)
    try WAVEncoder.encode(samples: samples + LabAudio.pad).write(to: url)
    lab.open(url)
    try await settle(lab)
    lab.measure()
    try await settle(lab)
    #expect(lab.replay?.previewPasses == 1 && lab.replay?.matches == true)
    #expect(await speech.reads == [296_000, 246_400, 296_000])
    let text = lab.text
    lab.measure()
    lab.cancelMeasurement()
    try await settle(lab)
    #expect(lab.text == text && lab.replay == nil && lab.error == nil)
  }

  @Test func prioritiseNanoFastOnlyWhenItsCompleteExportIsPresent() throws {
    let paths = LabPaths(support: TestFixtures.root)
    let folder = try #require(paths.models[.fastNano])
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let files = SpeechChoice.fastNano.files
    for file in files.dropLast() { try Data().write(to: folder.appendingPathComponent(file)) }
    #expect(!paths.available.contains(.fastNano))
    try Data().write(to: folder.appendingPathComponent(try #require(files.last)))
    let other = try #require(paths.models[.ultra])
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    for file in SpeechChoice.ultra.files { try Data().write(to: other.appendingPathComponent(file)) }
    let lab = LabSession(paths: paths, recognizer: FakeSpeech([:]))
    #expect(lab.choices == [.fastNano, .ultra])
    #expect(lab.selected == .fastNano)
    lab.shutdown()
  }

  @Test func fileAndMicrophoneRoundTripsHaveTheExpectedRate() throws {
    let (_, _, audio) = try labelledTake()
    let mono = try LabAudio.load(audio)
    #expect(mono.count == rate)
    #expect(abs(mono[7999] - 0.25) < 0.001)
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
    let ring = try #require(CaptureRing(format: format, capacity: 8192))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800))
    buffer.frameLength = 4800
    for c in 0..<2 {
      for i in 0..<4800 { buffer.floatChannelData![c][i] = 0.1 }
    }
    let pipeline = try LabAudio(format: format)
    ring.arm()
    for _ in 0..<10 {
      ring.receive(buffer.audioBufferList, frameCount: buffer.frameLength)
      try pipeline.drain(ring)
    }
    ring.disarm()
    try pipeline.drain(ring, final: true)
    #expect(abs(pipeline.samples.count - rate) <= 1)
    #expect(abs(pipeline.samples[7999] - 0.1) < 0.001)
    let bars = LabAudio.envelope(pipeline.samples)
    #expect(!bars.isEmpty && bars.count <= 180 && bars.allSatisfy { (0...1).contains($0) })
    #expect(LabAudio.envelope([]).isEmpty)
  }

  @Test(arguments: [false, true]) func sameAudioGetsOneTailAndNeverWritesHistory(padded: Bool) async throws {
    let (lab, speech, url) = try labelledTake(padded: padded)
    defer { lab.shutdown() }
    #expect(lab.choices == [.ultra, .parakeet, .nano])
    let path = TestFixtures.root.appendingPathComponent("Khuluma")
    #expect(!FileManager.default.fileExists(atPath: path.path))
    lab.open(url)
    try await settle(lab)
    try #require(lab.error == nil && lab.canCompare)
    let original = lab.text
    lab.compare(.nano)
    try await settle(lab)
    #expect(lab.text == original && lab.showComparison)
    #expect(await speech.reads == [24_000, 24_000])
    #expect(!FileManager.default.fileExists(atPath: path.path))
    lab.clear()
    #expect(!lab.hasTake && !lab.canListen && !lab.copyable && !lab.showComparison)
    #expect(lab.other == nil && lab.comparison == nil && lab.text.isEmpty && lab.moments.isEmpty)
  }

  @Test func declineAlternativeAndUseOnlyOneChangeKeepingDelivery() async throws {
    let (lab, _, url) = try labelledTake()
    defer { lab.shutdown() }
    lab.open(url)
    try await settle(lab)
    let line = "I meant that as praise."
    lab.appendNote(line)
    lab.appendNote(line)
    let prior = lab.text
    lab.compare(.nano)
    try await settle(lab)
    let changes = try #require(lab.comparison?.differences)
    #expect(changes.contains { $0.isCritical })
    #expect(!changes.contains { $0.original.contains("Delivery") })
    let day = try #require(changes.first { $0.replacement.contains("Tuesday") })
    lab.use(day)
    #expect(lab.text.contains("not") && lab.text.contains("Tuesday"))
    #expect(lab.text.components(separatedBy: "Delivery").count == 2)
    lab.undoEdit()
    #expect(lab.text == prior)
    lab.useOther()
    #expect(lab.selected == .nano && lab.draft?.model == .nano && lab.text.contains("Tuesday"))
    #expect(lab.text.hasSuffix("[Delivery — \(line)]"))
    lab.undoEdit()
    #expect(lab.text == prior && lab.selected == .ultra && lab.draft?.model == .ultra)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    lab.copyPrompt(to: board)
    #expect(board.string(forType: .string) == prior && lab.copied)
    lab.text += " No exceptions."
    #expect(!lab.copied && lab.undoText == nil)
    lab.select(.parakeet)
    try #require(lab.showReplacement)
    lab.confirmReplacement(false)
    #expect(lab.selected == .ultra && lab.text.hasSuffix("No exceptions."))
  }

  @Test func failedReadingCanBeRetriedWithoutLosingAudio() async throws {
    let (lab, _, url) = try labelledTake(alternative: nil)
    defer { lab.shutdown() }
    lab.open(url)
    try await settle(lab)
    let first = lab.text
    lab.compare(.nano)
    try await settle(lab)
    #expect(lab.error != nil && lab.text == first && lab.hasTake && !lab.showComparison)
    lab.select(.nano)
    try await settle(lab)
    #expect(lab.error != nil && lab.canListen && !lab.canCompare && !lab.copyable)
    lab.select(.parakeet)
    try await settle(lab)
    #expect(lab.error == nil && lab.text == first)
    lab.open(TestFixtures.root.appendingPathComponent("missing.wav"))
    try await settle(lab)
    #expect(lab.error != nil && lab.text == first)
  }

  @Test func fileNamesApplyToThePromptAndNextReadingButNeverANote() async throws {
    let (lab, speech, url) = try labelledTake(primary: "Open prompt view dot swift.",
                                              alternative: "Check prompt view dot swift.")
    defer { lab.shutdown() }
    lab.open(url)
    try await settle(lab)
    lab.compare(.nano)
    try await settle(lab)
    lab.showComparison = false
    let note = "I stressed “prompt view dot swift”."
    lab.appendNote(note)
    lab.addFilenames([TestFixtures.root.appendingPathComponent("Nonexistent/PromptView.swift")])
    #expect(lab.pendingSpellings == "PromptView.swift")
    lab.applySpellings()
    #expect(lab.other == nil && lab.comparison == nil)
    #expect(lab.text == "Open PromptView.swift.\n\n[Delivery — \(note)]")
    #expect(lab.spellings == "PromptView.swift" && lab.pendingSpellings.isEmpty)
    lab.compare(.nano)
    try await settle(lab)
    #expect(lab.other?.text == "Check PromptView.swift.")
    #expect(await speech.reads.count == 3)
    lab.undoEdit()
    #expect(lab.text == "Open prompt view dot swift.\n\n[Delivery — \(note)]")
  }

  @Test func useASpellingOnlyAtTheCurrentSelectionKeepingNotesAndPunctuation() async throws {
    let (lab, speech, url) = try labelledTake(primary: "Open test slash lab. Keep test slash lab.")
    defer { lab.shutdown() }
    lab.pendingSpellings = "tests/lab"
    lab.applySpellings()
    lab.open(url)
    try await settle(lab)
    lab.appendNote("I stressed “test slash lab”.")
    let before = lab.text
    let text = before as NSString
    let first = text.range(of: "test slash lab")
    lab.selectWords(first)
    let stale = try #require(lab.spellingSelection)
    let next = text.range(of: " test slash lab.", options: .backwards)
    lab.selectWords(next)
    let option = try #require(lab.spellingSelection)
    #expect(option.names == ["tests/lab"])
    lab.useSpelling("tests/lab", for: stale)
    lab.useSpelling("another/path", for: option)
    #expect(lab.text == before)
    lab.useSpelling("tests/lab", for: option)
    #expect(lab.text == "Open test slash lab. Keep tests/lab.\n\n[Delivery — I stressed “test slash lab”.]")
    #expect(lab.spellingSelection == nil)
    lab.undoEdit()
    #expect(lab.text == before)
    lab.selectWords(text.range(of: "test slash lab", options: .backwards))
    #expect(lab.spellingSelection == nil)
    #expect(await speech.reads.count == 1)
  }

  @Test func onlyWholeNamesFromCurrentSpellingsCanBeChosen() async throws {
    let (lab, _, url) = try labelledTake()
    defer { lab.shutdown() }
    lab.open(url)
    try await settle(lab)
    lab.text = "⚡️ Read test/lab.swift, xtest/lab and test/lab."
    let text = lab.text as NSString
    lab.selectWords(text.range(of: "test/lab"))
    lab.pendingSpellings = "tests/lab"
    lab.applySpellings()
    #expect(lab.spellingSelection == nil)
    let partial = try #require(lab.text.range(of: "xtest/lab"))
    lab.selectWords(NSRange(lab.text.index(after: partial.lowerBound)..<partial.upperBound, in: lab.text))
    #expect(lab.spellingSelection == nil)
    let last = text.range(of: "test/lab", options: .backwards)
    lab.selectWords(last)
    let stale = try #require(lab.spellingSelection)
    lab.pendingSpellings = ""
    lab.applySpellings()
    lab.useSpelling("tests/lab", for: stale)
    #expect(lab.spellingSelection == nil && lab.text == String(text))
    lab.pendingSpellings = "tests/lab"
    lab.applySpellings()
    let choice = try #require(lab.spellingSelection)
    lab.text += " Extra."
    lab.useSpelling("tests/lab", for: choice)
    #expect(lab.spellingSelection == nil && lab.text == String(text) + " Extra.")
  }

  @Test func spokenUndoPausesComparisonAndSuppressesMoments() async throws {
    let (lab, _, url) = try labelledTake(primary: "Keep this. Remove this. Dictation undo.")
    defer { lab.shutdown() }
    lab.open(url)
    try await settle(lab)
    #expect(lab.text == "Keep this." && lab.draft?.voiceEdited == true)
    #expect(!lab.canCompare && lab.moments.isEmpty)
    lab.compare(.nano)
    #expect(lab.idle && !lab.showComparison)
    lab.select(.nano)
    lab.retry()
    #expect(lab.selected == .ultra && lab.idle && !lab.canSelectModel)
    #expect(lab.draft?.original == "Keep this.")
    lab.clear()
    #expect(lab.canSelectModel)
  }

  @Test func cleanupCanRestoreAnIntentionalRepeat() async throws {
    let before = "Could you, could you wait?"
    let (lab, _, url) = try labelledTake(primary: before)
    defer { lab.shutdown() }
    lab.open(url)
    try await settle(lab)
    #expect(lab.text == "Could you wait?" && lab.undoTitle == "Undo cleanup")
    lab.undoEdit()
    #expect(lab.text == before && lab.undoTitle == nil)
  }

  @Test func nanoCanSuggestAReplayWithoutGuessingAnEdit() {
    let paths = LabPaths(support: TestFixtures.root)
    let text = "No. Keep the line at 7."
    let gaps: [Float] = [0.65, .nan, 0.1, 1.01, 0.25, 0.31]
    let words = zip(text.split(separator: " "), gaps).enumerated().map { i, pair in
      LabRecognizer.Word(text: String(pair.0), startMs: i * 400, endMs: i * 400 + 240,
                         confidence: -1, reviewMargin: pair.1)
    }
    let reading = LabRecognizer.Reading(text: text, words: words, inferenceMs: 5, reused: 0, decoded: 1)
    let prompt = PromptDraft.make(reading, model: .fastNano, paths: paths, hints: [])
    #expect(prompt.text == text && prompt.lessCertain == [5, 0])
    #expect(PromptDraft.make(reading, model: .nano, paths: paths, hints: []).lessCertain.isEmpty)
    let review = LabReview(samples: [], draft: prompt, profile: nil)
    #expect(review.passages.map(\.label) == ["No", "7"])
    #expect(review.passages.map(\.id) == [0, 5])
  }

  @Test func uncertaintyOnlyOffersPlaybackOfTheAlignedWords() async throws {
    let (lab, _, url) = try labelledTake()
    defer { lab.shutdown() }
    lab.open(url)
    try await settle(lab)
    let passage = try #require(lab.passages.first)
    #expect(lab.text == "Do not send the draft before Friday.")
    #expect(lab.passages.count == 1 && passage.label == "Friday")
    #expect(passage.time == 600...690)
    lab.selectWords(passage.range)
    #expect(lab.selection == "Friday" && lab.playbackSelection == passage.time)
    lab.addFeeling(.surprise)
    #expect(lab.undoTitle == "Undo note" && lab.passages == [passage])
    lab.undoEdit()
    lab.text = "Wait until Friday."
    lab.selectWords((lab.text as NSString).range(of: "Friday"))
    #expect(lab.passages.isEmpty && lab.playbackSelection == nil)
  }

  @Test func voiceClearedAudioCannotSendOrResurface() async throws {
    let (lab, _, url) = try labelledTake(primary: "Remove this. Dictation undo.")
    defer { lab.shutdown() }
    lab.open(url)
    try await settle(lab)
    #expect(lab.text.isEmpty && !lab.copyable && !lab.canCompare && lab.moments.isEmpty)
    lab.appendNote("No prompt exists.")
    #expect(lab.text.isEmpty)
  }

  @Test func twoReactionsInOneTakeCanMeanDifferentThings() async throws {
    let (lab, _, url) = try labelledTake(primary: "That's fucking brilliant. The agent fucked up.")
    defer { lab.shutdown() }
    lab.open(url)
    try await settle(lab)
    let original = lab.text
    let phrases = lab.phrases
    try #require(phrases.map(\.words) == ["fucking brilliant", "fucked up"])
    lab.addFeeling(.praise, for: phrases[0])
    let praise = original + "\n\n[Delivery — I meant “fucking brilliant” as praise.]"
    #expect(lab.text == praise)
    #expect(lab.phrases == [phrases[1]])
    lab.addFeeling(.frustration, for: phrases[0])
    #expect(lab.text == praise)
    lab.addFeeling(.frustration, for: phrases[1])
    #expect(lab.text == praise + "\n\n[Delivery — When I said “fucked up”, I felt frustrated.]")
    #expect(lab.phrases.isEmpty)
    lab.undoEdit()
    #expect(lab.text == praise && lab.phrases == [phrases[1]])
    lab.text = "A completely new prompt."
    lab.addFeeling(.anger, for: phrases[1])
    #expect(lab.text == "A completely new prompt." && lab.phrases.isEmpty)
  }

  @Test func changingQuotedWordsLeavesANoteForReviewAndRemovalIsUndoable() async throws {
    let (lab, _, url) = try labelledTake()
    defer { lab.shutdown() }
    lab.open(url)
    try await settle(lab)
    lab.addFeeling(.excitement)
    lab.selectWords((lab.text as NSString).range(of: "Friday"))
    lab.stressSelection()
    #expect(lab.noteToCheck == nil)
    lab.compare(.nano)
    try await settle(lab)
    let day = try #require(lab.comparison?.differences.first { $0.replacement.contains("Tuesday") })
    lab.use(day)
    let changed = lab.text
    let note = try #require(lab.noteToCheck)
    #expect(note == "[Delivery — I stressed “Friday”.]")
    #expect(changed.contains("Tuesday") && changed.contains(note))
    lab.removeNote(note)
    #expect(!lab.text.contains("Friday") && lab.text.contains("I was excited."))
    lab.undoEdit()
    #expect(lab.text == changed && lab.noteToCheck == note)
    lab.useOther()
    #expect(lab.noteToCheck == note && lab.text.contains("Tuesday"))
    lab.text = "User replaced everything."
    lab.removeNote(note)
    #expect(lab.text == "User replaced everything.")
  }

  @Test func feelingsAttachToTheSpeakersChosenWordsOnly() async throws {
    let (lab, _, url) = try labelledTake(primary: "That's fucking brilliant. Keep both versions.")
    defer { lab.shutdown() }
    lab.open(url)
    try await settle(lab)
    let before = lab.text
    let range = (before as NSString).range(of: "fucking brilliant")
    lab.selectWords(range)
    try #require(lab.selection == "fucking brilliant")
    lab.addFeeling(.praise)
    #expect(lab.text == before + "\n\n[Delivery — I meant “fucking brilliant” as praise.]")
    #expect(lab.selection == nil)
    lab.selectWords((lab.text as NSString).range(of: "praise"))
    #expect(lab.selection == nil && lab.invalidSelection)
    lab.addFeeling(.joking)
    #expect(!lab.text.contains("joking"))
    lab.undoEdit()
    #expect(lab.text == before && !lab.invalidSelection)
    lab.selectWords(range)
    lab.stressSelection()
    #expect(lab.text == before + "\n\n[Delivery — I stressed “fucking brilliant”.]")
    lab.clear()
    #expect(lab.selection == nil)
  }

  @Test func onlyReplayableSoundsBecomeOptionalNotesAndNeverChangeThePrompt() {
    let text = "Check this. Please keep the old one."
    let words = text.split(separator: " ").enumerated().map { i, word in
      let t = 500 * i + (i >= 2 ? 2_000 : 0)
      return LabRecognizer.Word(text: String(word), startMs: t, endMs: t + 400, confidence: -1)
    }
    let reading = LabRecognizer.Reading(
      text: text, words: words, inferenceMs: 120, reused: 0, decoded: 1, vocalEvents: [
        .init(kind: .sigh, startMs: 0, endMs: 400),  // overlaps a word
        .init(kind: .sigh, startMs: 1_950, endMs: 2_900),
        .init(kind: .laugh, startMs: 4_050, endMs: 4_450),
        .init(kind: .laugh, startMs: -1, endMs: 40),
        .init(kind: .sigh, startMs: 5_450, endMs: 7_000),
      ])
    let draft = PromptDraft.make(reading, model: .fastNano, paths: LabPaths(support: TestFixtures.root), hints: [])
    let review = LabReview(samples: [Float](repeating: 0, count: rate * 6), draft: draft, profile: nil)
    #expect(review.moments.map(\.name) == ["Possible sigh", "Possible laugh"])
    #expect(review.moments.first?.note == "I sighed before “Please keep the”.")
    #expect(review.moments.last?.note.hasPrefix("I laughed") == true)
    #expect(draft.text == text && draft.original == text)
  }

  @Test func deliveryNotesUseAUniqueQuoteInTheVisiblePrompt() throws {
    let text = "Check this. Please keep the old one."
    let words = text.split(separator: " ").enumerated().map { i, word in
      let t = 500 * i + (i >= 2 ? 2_000 : 0)
      return PromptComparison.TimedWord(text: String(word), startMs: t, endMs: t + 400)
    }
    let timing = PromptComparison(primary: text, alternative: "", timedWords: words)
    let pause = AudibleMoment(startMs: 950, endMs: 2_950, name: "Long pause", note: "I paused here.")
    let located = pause.located(in: timing, duration: 5_500, pause: true)
    #expect(located.note == "I paused before “Please keep the”.")
    let selection = try #require(located.range)
    #expect(PromptFeeling.excerpt(selection, in: text) == "Please keep the")
    #expect(PromptFeeling.disappointment.note(for: PromptFeeling.excerpt(selection, in: text))
            == "When I said “Please keep the”, I was disappointed.")
    let untimed = PromptComparison(primary: text, alternative: "")
    #expect(pause.located(in: untimed, duration: 5_500, pause: true).note == "I paused.")
    let unplaced = pause.located(in: untimed, duration: 15_000, pause: true)
    #expect(unplaced.note == "I paused early in the prompt." && unplaced.range == nil)
  }

  @Test func noModelIsDownloadedWhenARequiredFileIsMissing() {
    let paths = LabPaths(support: TestFixtures.root)
    let lab = LabSession(paths: paths)
    lab.prepare()
    #expect(lab.choices.isEmpty && lab.idle && lab.preparing == nil)
    #expect(!FileManager.default.fileExists(atPath: paths.local.path))
  }

  @Test func verifierIsSeparateAndNeverUsesParakeetEditsOrConfidence() throws {
    let paths = LabPaths(support: TestFixtures.root)
    let base = try #require(paths.models[.fastNano])
    #expect(base.path.hasPrefix(paths.local.path + "/"))
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    for file in SpeechChoice.fastNano.files {
      #expect(!paths.available.contains(.fastNano))
      try Data().write(to: base.appendingPathComponent(file))
    }
    #expect(paths.available == [.fastNano])
    #expect(paths.restarts(.fastNano) == nil && paths.spellings(.fastNano) == nil)
    let reading = LabRecognizer.Reading(
      text: "I, I think this matters.", words: [.init(text: "think", startMs: 400, endMs: 600, confidence: -1)],
      inferenceMs: 102, reused: 1, decoded: 1)
    let baseline = PromptDraft.make(reading, model: .nano, paths: paths, hints: [])
    let checked = PromptDraft.make(reading, model: .fastNano, paths: paths, hints: [])
    #expect(checked.text == baseline.text && checked.words.count == 1)
    #expect(checked.lessCertain.isEmpty)
  }
}
