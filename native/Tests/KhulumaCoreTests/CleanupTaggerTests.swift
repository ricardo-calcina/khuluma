import Foundation
import Testing
@testable import KhulumaCore

/// Smart cleanup (the local CleanupTaggerV3.1): where the tagger sits in the
/// pipeline, what it is told, how a failure or a missing model fails open, which
/// formatting step owns spoken breaks and times, the settings key, and the
/// offline evaluation report.
@Suite struct CleanupTaggerTests {
  // MARK: - Fixtures

  /// Records what the pipeline asked of the tagger (the pipeline runs it
  /// synchronously, but tests may inspect from another task).
  final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [CleanupTaggerRequest] = []

    func append(_ request: CleanupTaggerRequest) {
      lock.withLock { stored.append(request) }
    }

    var requests: [CleanupTaggerRequest] { lock.withLock { stored } }
    var last: CleanupTaggerRequest? { lock.withLock { stored.last } }
    var count: Int { lock.withLock { stored.count } }
  }

  /// Accumulates what a command printed (the commands are synchronous).
  final class TextBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = ""

    func append(_ text: String) { lock.withLock { stored += text } }
    var text: String { lock.withLock { stored } }
  }

  static func step(
    _ recorder: Recorder,
    asr: CleanupTaggerASR = .qwen3,
    reply: @escaping @Sendable (CleanupTaggerRequest) -> CleanupTaggerReply
  ) -> CleanupTaggerStep {
    CleanupTaggerStep(asr: asr) { request in
      recorder.append(request)
      return reply(request)
    }
  }

  static func settings(
    smart: String? = "1",
    clean: String = "0",
    repeats: String = "1",
    spoken: String? = nil,
    vocabulary: String = "1",
    british: String = "1"
  ) -> CleanupSettings {
    var settings = CleanupSettings(
      configDir: "/nonexistent-khuluma-vocabulary",
      clean: clean,
      repeatsLevel: repeats,
      vocabClean: vocabulary,
      britishSpelling: british
    )
    settings.smartCleanup = smart
    settings.spokenFormatting = spoken
    return settings
  }

  static let sheet = VocabularySheet(
    fillers: ["um"],
    brands: [.init(heard: "hex", write: "Hex")],
    words: [.init(heard: "kuluma", write: "Khuluma")]
  )

  static let vocabulary = CompiledVocabulary(sheet: sheet)

  static func text(_ tagged: TaggedCleanup) -> (raw: String, text: String) {
    guard case .text(let raw, let text) = tagged.outcome else {
      Issue.record("expected text, got \(tagged.outcome)")
      return ("", "")
    }
    return (raw, text)
  }

  // MARK: - Placement

  @Test func taggerRunsAfterTheFirstPassAndBeforeVocabularyAndSpelling() throws {
    let recorder = Recorder()
    let step = Self.step(recorder) { request in
      // Appends a British word: only `finish` can turn it into "colour".
      CleanupTaggerReply(text: request.text + " and color", outcome: .ok, latencyMs: 12)
    }
    let pipeline = TextPipeline(settings: Self.settings(clean: "1"), tagger: step)
    let tagged = pipeline.processTagging(transcript: "um so we ship hex", vocabulary: Self.vocabulary)

    // It saw the first pass's text, so the filler was already gone.
    #expect(recorder.last?.text == "so we ship hex")
    #expect(tagged.tagger == CleanupTaggerReport(outcome: .ok, latencyMs: 12))

    let (raw, text) = Self.text(tagged)
    // History's raw is the first pass alone: the tagger never changes it.
    #expect(raw == "so we ship hex")
    // The tagger's own words survived, and vocabulary and British spelling ran
    // after it.
    #expect(text == "so we ship Hex and colour")
  }

  @Test func taggerNeverChangesRawWhenItEdits() throws {
    let recorder = Recorder()
    let step = Self.step(recorder) { _ in
      CleanupTaggerReply(text: "Only this.", outcome: .ok, latencyMs: 1)
    }
    let pipeline = TextPipeline(settings: Self.settings(clean: "1"), tagger: step)
    let (raw, text) = Self.text(pipeline.processTagging(
      transcript: "um so we ship hex", vocabulary: Self.vocabulary))
    #expect(raw == "so we ship hex")
    #expect(text == "Only this.")
  }

  @Test func firstPassEntryFeedsTheStoredRawWithoutCleaningItAgain() throws {
    let recorder = Recorder()
    let step = Self.step(recorder) { request in
      CleanupTaggerReply(text: request.text + " and color", outcome: .ok, latencyMs: 1)
    }
    let pipeline = TextPipeline(settings: Self.settings(clean: "1"), tagger: step)
    // The stored raw still holds a filler: a second cleanRaw would strip it.
    let (raw, text) = Self.text(pipeline.processTagging(
      firstPass: "um so we ship hex", vocabulary: Self.vocabulary))
    #expect(recorder.last?.text == "um so we ship hex")
    #expect(raw == "um so we ship hex")
    #expect(text == "um so we ship Hex and colour")
  }

  @Test func aFailedTagFailsOpenToTheUntaggedText() throws {
    for outcome in [CleanupTaggerOutcome.timeout, .failed, .unavailable] {
      let recorder = Recorder()
      let step = Self.step(recorder) { _ in
        CleanupTaggerReply(text: "never use this", outcome: outcome, latencyMs: 350)
      }
      let pipeline = TextPipeline(settings: Self.settings(), tagger: step)
      let tagged = pipeline.processTagging(transcript: "so we ship hex", vocabulary: Self.vocabulary)
      #expect(tagged.tagger.outcome == outcome)
      #expect(tagged.tagger.latencyMs == 350)
      #expect(recorder.count == 1)
      let (raw, text) = Self.text(tagged)
      #expect(raw == "so we ship hex")
      #expect(text == "so we ship Hex")
    }
  }

  @Test func smartCleanupOffNeverCallsTheTagger() throws {
    for smart in [nil, "0"] as [String?] {
      let recorder = Recorder()
      let step = Self.step(recorder) { _ in
        CleanupTaggerReply(text: "changed", outcome: .ok, latencyMs: 1)
      }
      let pipeline = TextPipeline(settings: Self.settings(smart: smart), tagger: step)
      let tagged = pipeline.processTagging(transcript: "so we ship hex", vocabulary: Self.vocabulary)
      #expect(recorder.count == 0)
      #expect(tagged.tagger == .off)
      #expect(Self.text(tagged).text == "so we ship Hex")
    }
  }

  @Test func noTaggerWiredKeepsTheExistingPipeline() throws {
    let pipeline = TextPipeline(settings: Self.settings())
    let tagged = pipeline.processTagging(transcript: "so we ship hex", vocabulary: Self.vocabulary)
    #expect(tagged.tagger == .off)
    #expect(Self.text(tagged).text == "so we ship Hex")
  }

  @Test func noSpeechSkipsTheTaggerEntirely() throws {
    let recorder = Recorder()
    let step = Self.step(recorder) { _ in
      CleanupTaggerReply(text: "changed", outcome: .ok, latencyMs: 1)
    }
    let pipeline = TextPipeline(settings: Self.settings(), tagger: step)
    let tagged = pipeline.processTagging(transcript: "  \n ", vocabulary: Self.vocabulary)
    #expect(tagged.outcome == .noSpeech)
    #expect(tagged.tagger == .off)
    #expect(recorder.count == 0)
  }

  // MARK: - What the tagger is told

  @Test func protectedTermsAreTheVocabularySurfaceForms() throws {
    let recorder = Recorder()
    let step = Self.step(recorder) { CleanupTaggerReply(text: $0.text, outcome: .ok, latencyMs: 1) }
    let pipeline = TextPipeline(settings: Self.settings(), tagger: step)
    _ = pipeline.processTagging(transcript: "so we ship hex with kuluma", vocabulary: Self.vocabulary)
    // Both spellings of every brand and word: whichever the ASR produced.
    #expect(recorder.last?.protectedTerms == ["hex", "Hex", "kuluma", "Khuluma"])
  }

  @Test func spokenFormattingPhrasesAreProtectedWhileItIsOn() throws {
    let recorder = Recorder()
    let step = Self.step(recorder) { CleanupTaggerReply(text: $0.text, outcome: .ok, latencyMs: 1) }
    let pipeline = TextPipeline(settings: Self.settings(spoken: "1"), tagger: step)
    _ = pipeline.processTagging(transcript: "ship it new line then stop", vocabulary: Self.vocabulary)
    let terms = recorder.last?.protectedTerms ?? []
    #expect(terms.contains("new line"))
    #expect(terms.contains("new paragraph"))
    // The vocabulary still comes first.
    #expect(terms.prefix(4) == ["hex", "Hex", "kuluma", "Khuluma"])
  }

  @Test func asrFamilyFollowsTheProvider() {
    #expect(CleanupTaggerASR(provider: "parakeet") == .parakeet)
    #expect(CleanupTaggerASR(provider: "cohere") == .qwen3)
    #expect(CleanupTaggerASR(provider: "elevenlabs") == .qwen3)
    #expect(CleanupTaggerASR(provider: "") == .qwen3)
    // A history record's model label, for the offline evaluation.
    #expect(CleanupTaggerASR(modelLabel: "parakeet-tdt-0.6b-v3") == .parakeet)
    #expect(CleanupTaggerASR(modelLabel: "cohere-transcribe-2.0-nano") == .qwen3)
    #expect(CleanupTaggerASR(modelLabel: "scribe_v2") == .qwen3)
    #expect(CleanupTaggerASR(modelLabel: nil) == .qwen3)
  }

  @Test func theStepCarriesItsAsrFamilyAndThePipelinePassesItAlong() throws {
    let recorder = Recorder()
    let step = Self.step(recorder, asr: .parakeet) { CleanupTaggerReply(text: $0.text, outcome: .ok, latencyMs: 1) }
    let pipeline = TextPipeline(settings: Self.settings(), tagger: step)
    _ = pipeline.processTagging(transcript: "so we ship hex", vocabulary: Self.vocabulary)
    #expect(recorder.last?.asr == .parakeet)
  }

  // MARK: - Deadlines

  @Test func theDeadlineIsWarm350msAndColdOneSecond() {
    #expect(CleanupTaggerBudget.deadline(loaded: true) == .milliseconds(350))
    #expect(CleanupTaggerBudget.deadline(loaded: false) == .seconds(1))
  }

  // MARK: - One owner per formatting concern

  @Test func aSpokenNewLineAndSpokenTimeAreFormattedExactlyOnce() throws {
    let recorder = Recorder()
    let step = Self.step(recorder) { CleanupTaggerReply(text: $0.text, outcome: .ok, latencyMs: 1) }
    let pipeline = TextPipeline(settings: Self.settings(clean: "1", spoken: "1"), tagger: step)
    let tagged = pipeline.processTagging(
      transcript: "um send it, new line then meet at two thirty pm",
      vocabulary: Self.vocabulary
    )
    let delivered = tagged.formatted(Self.settings(clean: "1", spoken: "1"))
    guard case .text(_, let text) = delivered else {
      Issue.record("expected text")
      return
    }
    // One break (SpokenFormatting) and one clock (SpokenTimeFormatting).
    #expect(text == "send it\nThen meet at 2:30 p.m.")
    #expect(text.components(separatedBy: "2:30 p.m.").count == 2)
    // And formatting a second time changes nothing.
    let again = delivered.formatted(Self.settings(clean: "1", spoken: "1"))
    #expect(again == delivered)
  }

  @Test func aSpokenClockWithoutAMeridiemIsLeftAsSpoken() throws {
    // The tagger no longer rewrites clocks (its use_itn is off in Khuluma), and
    // SpokenTimeFormatting needs a meridiem, so a bare spoken time stays as spoken.
    let recorder = Recorder()
    let step = Self.step(recorder) { _ in
      CleanupTaggerReply(text: "meet at eighteen thirty", outcome: .ok, latencyMs: 1)
    }
    let pipeline = TextPipeline(settings: Self.settings(clean: "1", spoken: "1"), tagger: step)
    let tagged = pipeline.processTagging(transcript: "um meet at eighteen thirty", vocabulary: Self.vocabulary)
    guard case .text(_, let text) = tagged.formatted(Self.settings(clean: "1", spoken: "1")) else {
      Issue.record("expected text")
      return
    }
    #expect(text == "meet at eighteen thirty")
  }

  @Test func aMeridiemClockFromTheTaggerIsNormalisedOnce() throws {
    // If the model emits a meridiem clock itself, SpokenTimeFormatting's own
    // form is the single output, and applying it again is a no-op.
    let recorder = Recorder()
    let step = Self.step(recorder) { _ in
      CleanupTaggerReply(text: "meet at 8:30 pm", outcome: .ok, latencyMs: 1)
    }
    let settings = Self.settings(clean: "1", spoken: "1")
    let pipeline = TextPipeline(settings: settings, tagger: step)
    guard case .text(_, let text) = pipeline.processTagging(
      transcript: "um meet at eight thirty pm", vocabulary: Self.vocabulary).formatted(settings) else {
      Issue.record("expected text")
      return
    }
    #expect(text == "meet at 8:30 p.m.")
    #expect(SpokenTimeFormatting.apply(text) == text)
  }

  @Test func aNewLineBreakFromTheTaggerIsNotDoubledBySpokenFormatting() throws {
    let recorder = Recorder()
    let step = Self.step(recorder) { _ in
      CleanupTaggerReply(text: "ship it\nand stop", outcome: .ok, latencyMs: 1)
    }
    let settings = Self.settings(clean: "1", spoken: "1")
    let pipeline = TextPipeline(settings: settings, tagger: step)
    guard case .text(_, let text) = pipeline.processTagging(
      transcript: "um ship it and stop", vocabulary: Self.vocabulary).formatted(settings) else {
      Issue.record("expected text")
      return
    }
    #expect(text == "ship it\nand stop")
    #expect(text.components(separatedBy: "\n").count == 2)
  }

  // MARK: - Settings

  @Test func smartCleanupDefaultsToOffAndRoundTrips() throws {
    // Absent key = off, and an existing file still loads.
    let absent = try SettingsStore.decode(Data(#"{"schema_version":1}"#.utf8))
    #expect(absent.cleanup.smartCleanup == false)

    let on = try SettingsStore.decode(Data(
      #"{"schema_version":1,"cleanup":{"smart_cleanup":true}}"#.utf8))
    #expect(on.cleanup.smartCleanup == true)
    let roundTrip = try SettingsStore.decode(try JSONEncoder().encode(on))
    #expect(roundTrip.cleanup.smartCleanup == true)

    // Defaults flow into the pipeline's own settings.
    let config = CleanupSettings(app: AppSettings(), configDir: "/tmp/app")
    #expect(config.smartCleanup == nil)
    #expect(!config.smartCleanupEnabled)
    var app = AppSettings()
    app.cleanup.smartCleanup = true
    let enabled = CleanupSettings(app: app, configDir: "/tmp/app")
    #expect(enabled.smartCleanup == "1")
    #expect(enabled.smartCleanupEnabled)
  }

  @Test func theSettingsKeyIsEditableThroughTheApp() throws {
    let apply = try SettingsStore.validate(
      "clean.smart_cleanup", "true", directoryExists: { _ in true }, home: "/tmp")
    var settings = AppSettings()
    apply(&settings)
    #expect(settings.cleanup.smartCleanup)
    let off = try SettingsStore.validate(
      "clean.smart_cleanup", "false", directoryExists: { _ in true }, home: "/tmp")
    off(&settings)
    #expect(!settings.cleanup.smartCleanup)
  }

  @Test func theModelFolderFollowsTheSupportOverride() {
    let overridden = AppRuntimePaths.cleanupModelDirectory(
      environment: ["KHULUMA_SUPPORT_DIR": "/private/tmp/fixture/support"],
      home: URL(fileURLWithPath: "/Users/nobody", isDirectory: true)
    )
    #expect(overridden.path == "/private/tmp/fixture/support/models/cleanup-v3")
    let ordinary = AppRuntimePaths.cleanupModelDirectory(
      environment: [:], home: URL(fileURLWithPath: "/Users/nobody", isDirectory: true))
    #expect(ordinary.path == "/Users/nobody/Library/Application Support/Khuluma/models/cleanup-v3")
  }

  // MARK: - The engine bridge

  /// The tagger's one log line, collected from a `@Sendable` closure.
  final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    func append(_ line: String) { lock.withLock { stored.append(line) } }
    var all: [String] { lock.withLock { stored } }
  }

  @Test func theEngineBridgeFailsOpenWithItsReason() throws {
    let engine = try CleanupV3Tests.engine(backend: CleanupV3Tests.StubBackend { _ in
      throw CleanupV3Tests.StubBackendError()
    })
    let lines = Lines()
    let tagger = CleanupV3Tagger(engine: engine) { lines.append($0) }
    let reply = tagger.tag(CleanupTaggerRequest(text: "So we ship.", asr: .qwen3))
    #expect(reply.text == "So we ship.")
    #expect(reply.outcome == .failed)
    #expect(lines.all.count == 1)
    #expect(lines.all.first?.contains("tagger failed") == true)
  }

  @Test func theEngineBridgeReportsAMissingModelAsUnavailable() throws {
    let lines = Lines()
    let tagger = CleanupV3Tagger(modelDirectory: URL(fileURLWithPath: "/nonexistent/cleanup-v3")) {
      lines.append($0)
    }
    let reply = tagger.tag(CleanupTaggerRequest(text: "So we ship.", asr: .parakeet))
    #expect(reply.text == "So we ship.")
    #expect(reply.outcome == .unavailable)
    #expect(lines.all.count == 1)
    #expect(lines.all.first?.contains("not installed") == true)
  }

  @Test func failuresMapToTheLoggedOutcomes() {
    #expect(CleanupV3Tagger.outcome(for: .deadlineExpired) == .timeout)
    #expect(CleanupV3Tagger.outcome(for: .notInstalled) == .unavailable)
    #expect(CleanupV3Tagger.outcome(for: .bundleInvalid("x")) == .unavailable)
    #expect(CleanupV3Tagger.outcome(for: .model("x")) == .failed)
    #expect(CleanupV3Tagger.outcome(for: .cancelled) == .failed)
  }

  // MARK: - The offline evaluation

  static func historyFolder(_ files: [String: String]) throws -> URL {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("khuluma-cleanup-eval-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for (name, body) in files {
      try Data(body.utf8).write(to: folder.appendingPathComponent(name))
    }
    return folder
  }

  @Test func evalReadsHistoryRecordsAndNeverWritesThem() throws {
    let folder = try Self.historyFolder([
      "2026-01-02T09-00-00.json": #"{"timestamp":"2026-01-02T09:00:00Z","raw":"um so we ship hex","processed":"so we ship hex","take_id":"b","model":"parakeet-tdt-0.6b-v3"}"#,
      "2026-01-01T09-00-00.json": #"{"timestamp":"2026-01-01T09:00:00Z","raw":"so we ship","processed":"so we ship","take_id":"a","model":"scribe_v2"}"#,
      "notes.txt": "not a record",
    ])
    defer { try? FileManager.default.removeItem(at: folder) }

    let before = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    let items = try CleanupEval.items(historyGlob: folder.appendingPathComponent("*.json").path)
    #expect(items.map(\.takeId) == ["a", "b"])

    let recorder = Recorder()
    let plain = CompiledVocabulary(sheet: VocabularySheet(fillers: [], brands: [], words: []))
    let report = CleanupEval.run(
      items: items,
      settings: Self.settings(smart: nil),
      vocabulary: plain,
      coldLoadMs: 812.5,
      memory: CleanupEval.Memory(beforeLoad: 100, afterLoad: 130, afterRun: 132, afterUnload: 104)
    ) { request in
      recorder.append(request)
      return CleanupTaggerReply(text: request.text.uppercased(), outcome: .ok, latencyMs: 40)
    }

    #expect(report.rows.map(\.takeId) == ["a", "b"])
    #expect(report.rows.map(\.asr) == [.qwen3, .parakeet])
    // The evaluation runs the tagger whatever settings.json says.
    #expect(recorder.count == 2)
    #expect(report.rows[0].tagged == "SO WE SHIP")
    #expect(report.rows[0].final == "SO WE SHIP")
    #expect(report.rows[0].changed)
    // The first pass keeps "um" (fillers are off in these settings), so the
    // tagger's own words change this one too.
    #expect(report.rows[1].tagged == "UM SO WE SHIP HEX")
    #expect(report.rows[1].changed)
    #expect(report.changedCount == report.rows.filter(\.changed).count)
    #expect(report.timeouts == 0)
    #expect(report.percentile(0.5) == 40)

    let json = try JSONSerialization.jsonObject(with: try report.json()) as? [String: Any]
    let summary = try #require(json?["summary"] as? [String: Any])
    #expect(summary["count"] as? Int == 2)
    #expect(summary["cold_load_ms"] as? Double == 812.5)
    #expect(summary["timeouts"] as? Int == 0)
    let rss = try #require(summary["peak_rss_mb"] as? [String: Any])
    #expect(rss["before_load"] as? Double == 100)
    #expect(summary["rss_after_unload_mb"] as? Double == 104)
    let rows = try #require(json?["items"] as? [[String: Any]])
    #expect(rows.first?["outcome"] as? String == "ok")
    #expect(rows.first?["latency_ms"] as? Double == 40)
    #expect(rows.first?["processed_at_the_time"] as? String == "so we ship")

    // Read-only: the folder is exactly as it was.
    let after = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    #expect(after == before)
  }

  @Test func evalReportsAFailedTagAsUnchanged() throws {
    let folder = try Self.historyFolder([
      "one.json": #"{"timestamp":"2026-01-01T09:00:00Z","raw":"um so we ship","processed":"so we ship","take_id":"a","model":"scribe_v2"}"#,
    ])
    defer { try? FileManager.default.removeItem(at: folder) }
    let items = try CleanupEval.items(historyGlob: folder.appendingPathComponent("*.json").path)
    let report = CleanupEval.run(items: items, settings: Self.settings(), vocabulary: Self.vocabulary) { request in
      CleanupTaggerReply(text: request.text, outcome: .timeout, latencyMs: 1000)
    }
    #expect(report.rows.first?.outcome == .timeout)
    #expect(report.rows.first?.tagged == "")
    #expect(report.rows.first?.final == "um so we ship")
    #expect(report.timeouts == 1)
  }

  @Test func cleanupEvalCommandParsesItsArguments() throws {
    guard case .run(let options) = try CleanupEvalCommand.parse([
      "--history-glob", "/tmp/history/*.json", "--model-dir", "/tmp/models/cleanup-v3", "--out", "/tmp/report.json",
    ]) else {
      Issue.record("expected a run")
      return
    }
    #expect(options.historyGlob == "/tmp/history/*.json")
    #expect(options.modelDirectory.path == "/tmp/models/cleanup-v3")
    #expect(options.out.path == "/tmp/report.json")
    #expect(options.vocabulary == nil)
    guard case .help = try CleanupEvalCommand.parse(["--help"]) else {
      Issue.record("expected help")
      return
    }
    for missing in [
      ["--model-dir", "/tmp/m", "--out", "/tmp/o.json"],
      ["--history-glob", "/tmp/h/*.json", "--out", "/tmp/o.json"],
      ["--history-glob", "/tmp/h/*.json", "--model-dir", "/tmp/m"],
    ] {
      #expect(throws: CleanupEvalCommand.UsageError.self) { _ = try CleanupEvalCommand.parse(missing) }
    }
  }

  @Test func cleanupEvalWritesItsReportPrivatelyAndAtomically() throws {
    let folder = try Self.historyFolder(["one.json": #"{"raw":"so we ship","take_id":"a"}"#])
    defer { try? FileManager.default.removeItem(at: folder) }
    let report = CleanupEval.run(
      items: try CleanupEval.items(historyGlob: folder.appendingPathComponent("*.json").path),
      settings: Self.settings(),
      vocabulary: Self.vocabulary
    ) { request in CleanupTaggerReply(text: request.text, outcome: .ok, latencyMs: 3) }
    let out = folder.appendingPathComponent("report.json")
    try CleanupEvalCommand.write(try report.json(), to: out)
    let attributes = try FileManager.default.attributesOfItem(atPath: out.path)
    #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    #expect(try CleanupEval.item(from: Data(contentsOf: out)) == nil)  // a report is not a history record
    let parsed = try JSONSerialization.jsonObject(with: Data(contentsOf: out)) as? [String: Any]
    #expect((parsed?["items"] as? [[String: Any]])?.count == 1)
  }

  @Test func evalRefusesToWriteItsReportOverAppData() throws {
    // Structured as the app's own folder: the report must never land there.
    let support = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
      .appendingPathComponent("khuluma-eval-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: support) }
    let inside = support.appendingPathComponent("history/report.json")
    // The app's folder exists and the report does not yet: still the app's folder.
    try FileManager.default.createDirectory(at: inside.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
    #expect(CleanupEvalCommand.insideAppData(inside, support: support))
    #expect(CleanupEvalCommand.insideAppData(support, support: support))
    #expect(!CleanupEvalCommand.insideAppData(
      URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("report.json"), support: support))
    // A sibling whose name merely starts with the same letters does not count.
    #expect(!CleanupEvalCommand.insideAppData(
      URL(fileURLWithPath: support.path + "-elsewhere/report.json"), support: support))

    let reported = TextBox()
    let command = CleanupEvalCommand(stdout: { _ in }, stderr: { reported.append($0) }, support: support)
    let code = command.run(.init(
      historyGlob: support.appendingPathComponent("history/*.json").path,
      modelDirectory: support.appendingPathComponent("models/cleanup-v3", isDirectory: true),
      vocabulary: nil,
      out: inside
    ))
    #expect(code == 2)
    #expect(reported.text.contains("refusing to write"))
    #expect(!FileManager.default.fileExists(atPath: inside.path))
  }

  @Test func evalNeedsMatchingHistoryFiles() throws {
    let folder = try Self.historyFolder(["notes.txt": "not a record"])
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(throws: CleanupEval.EvalError.self) {
      _ = try CleanupEval.items(historyGlob: folder.appendingPathComponent("*.json").path)
    }
  }
}
