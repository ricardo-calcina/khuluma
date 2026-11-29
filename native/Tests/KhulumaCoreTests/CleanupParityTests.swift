import Foundation
import Testing
@testable import KhulumaCore

/// Differential tests: TextPipeline must reproduce the retired CLI's bash/Perl
/// cleanup byte for byte. Expected outputs live in tests/fixtures/cleanup/expected.json,
/// frozen golden output from the real bash functions (generator in git history).
/// Strings are compared as UTF-8 bytes, never with String == (which treats
/// canonically equivalent strings as equal).
struct CleanupParityTests {
  @Test func hesitationCleanupPreservesIntentAndQuotedWords() {
    #expect(TextCleanup.cleanFillers("Um, I think this is right, uh but I believe we should check.") ==
      "I think this is right, but I believe we should check.")
    #expect(TextCleanup.cleanFillers(#"The word "um", `uh`, /um/file and um.txt stay."#) ==
      #"The word "um", `uh`, /um/file and um.txt stay."#)
  }

  @Test func sentenceCleanupIsConservativeAndOptIn() {
    let sentence = "Please use the existing local app."
    #expect(TextCleanup.cleanRepeats(sentence + " " + sentence, level: 3) == sentence)
    #expect(TextCleanup.cleanRepeats(sentence + " " + sentence, level: 2) == sentence + " " + sentence)
    let correction = sentence + " Please use the newer local app."
    #expect(TextCleanup.cleanRepeats(correction, level: 3) == correction)
    #expect(TextCleanup.cleanRepeats("Do it now. Do it now.", level: 3) == "Do it now. Do it now.")
    #expect(TextCleanup.cleanRepeats("I had had enough. That is very very good.", level: 3) ==
      "I had had enough. That is very very good.")
  }

  @Test func configuredBrandSheetAppliesAfterHesitationAndSentenceCleanup() {
    let settings = CleanupSettings(configDir: Self.configPath("dictation"), clean: "1", repeatsLevel: "3")
    let result = TextPipeline(settings: settings).process(transcript:
      "Um, I think we should use PN PM. I think we should use PN PM. Then open Kaluma in X code.")
    #expect(result == .text(
      raw: "I think we should use PN PM. Then open Kaluma in X code.",
      text: "I think we should use pnpm. Then open Khuluma in Xcode."))
  }

  static let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // KhulumaCoreTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // native
    .deletingLastPathComponent()
  static let fixtures = repoRoot.appendingPathComponent("tests/fixtures/cleanup")

  struct StageCase: Decodable {
    let id: String
    let fn: String
    let args: [String]
    let input: String
    let output: String
  }

  /// The CLI's effective LC_CTYPE / LC_COLLATE when bash produced a case
  /// ("" when unset). The app always cleans in the C locale, so only C-locale
  /// cases have bash output to match.
  struct CaseLocale: Decodable {
    let ctype: String?
    let collate: String?

    enum CodingKeys: String, CodingKey {
      case ctype = "locale_ctype"
      case collate = "locale_collate"
    }

    static func isC(_ value: String?) -> Bool { ["", "C", "POSIX"].contains(value ?? "") }
    var isC: Bool { Self.isC(ctype) && Self.isC(collate) }
  }

  struct PipelineCase: Decodable {
    let id: String
    let config: String
    let input: String
    let settings: CleanupSettings
    let locale: CaseLocale
    let status: String
    let rawText: String
    let text: String

    enum CodingKeys: String, CodingKey {
      case id, config, input, settings, status, text
      case rawText = "raw_text"
    }

    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      id = try c.decode(String.self, forKey: .id)
      config = try c.decode(String.self, forKey: .config)
      input = try c.decode(String.self, forKey: .input)
      settings = try c.decode(CleanupSettings.self, forKey: .settings)
      locale = try c.decode(CaseLocale.self, forKey: .settings)
      status = try c.decode(String.self, forKey: .status)
      rawText = try c.decode(String.self, forKey: .rawText)
      text = try c.decode(String.self, forKey: .text)
    }
  }

  struct Expected: Decodable {
    let stage: [StageCase]
    let pipeline: [PipelineCase]
  }

  /// JSONDecoder, not JSONSerialization: the latter drops U+FEFF in strings.
  static func loadExpected() throws -> Expected {
    let data = try Data(contentsOf: fixtures.appendingPathComponent("expected.json"))
    return try JSONDecoder().decode(Expected.self, from: data)
  }

  static func configPath(_ name: String) -> String {
    // "repo" is a frozen copy of the CLI's shipped defaults (config/ until it was retired).
    fixtures.appendingPathComponent("configs/\(name)").path
  }

  /// Records a byte mismatch with enough context to debug it.
  static func check(_ id: String, _ what: String, actual: String, expected: String, failures: inout Int) {
    let a = Array(actual.utf8)
    let e = Array(expected.utf8)
    guard a != e else { return }
    failures += 1
    guard failures <= 25 else { return }
    let firstDiff = (0..<min(a.count, e.count)).first { a[$0] != e[$0] } ?? min(a.count, e.count)
    Issue.record("""
      \(id) \(what) differs at byte \(firstDiff)
        expected: \(expected.debugDescription)
        actual:   \(actual.debugDescription)
      """)
  }

  @Test func stageFunctionsMatchBash() throws {
    let cases = try Self.loadExpected().stage
    #expect(cases.count > 500)
    var failures = 0
    for item in cases {
      let arg0 = item.args.first ?? ""
      let actual: String
      switch item.fn {
      case "sanitize": actual = TextCleanup.sanitizeArtifacts(item.input)
      case "fillers":
        let words = arg0.isEmpty ? nil : try VocabularySheet.load(configDir: Self.configPath(arg0))?.fillers
        actual = TextCleanup.cleanFillers(item.input, words: words)
      case "repeats":
        // khuluma_lib_clean_repeats defaults an empty level to 1.
        actual = TextCleanup.cleanRepeats(item.input, level: PerlText.perlInt(arg0.isEmpty ? "1" : arg0))
      case "british": actual = TextCleanup.normalizeBritishSpelling(item.input, enabled: arg0)
      case "vocab": actual = VocabCorrector(configDir: Self.configPath(arg0)).apply(item.input)
      default:
        Issue.record("\(item.id): unknown stage \(item.fn)")
        continue
      }
      Self.check(item.id, item.fn, actual: actual, expected: item.output, failures: &failures)
    }
    #expect(failures == 0, "\(failures) stage cases differ from bash")
  }

  @Test func pipelineMatchesInlineCleanup() throws {
    let cases = try Self.loadExpected().pipeline
    #expect(cases.count > 40)
    let fm = FileManager.default
    let scratch = fm.temporaryDirectory.appendingPathComponent("khuluma-cleanup-parity-\(UUID().uuidString)")
    try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
    var failures = 0
    var sawLocale = false
    for (index, item) in cases.enumerated() {
      let configDir = scratch.appendingPathComponent("\(index)").path
      try fm.copyItem(atPath: Self.configPath(item.config), toPath: configDir)

      var settings = item.settings
      #expect(settings.configDir == "@config")
      settings.configDir = configDir
      let outcome = TextPipeline(settings: settings).process(transcript: item.input)

      if !item.locale.isC {
        // bash ran these in a non-C locale; the app always cleans in C now
        // (slice C3), so there's no bash output to match. It must still run.
        sawLocale = true
        _ = outcome
        continue
      }
      switch (item.status, outcome) {
      case ("no_speech", .noSpeech):
        break
      case ("ok", .text(let raw, let text)):
        Self.check(item.id, "raw_text", actual: raw, expected: item.rawText, failures: &failures)
        Self.check(item.id, "text", actual: text, expected: item.text, failures: &failures)
      default:
        failures += 1
        Issue.record("\(item.id): bash status \(item.status) but Swift gave \(outcome)")
      }
    }
    #expect(sawLocale, "the corpus should cover the non-C locale fallback")
    #expect(failures == 0, "\(failures) pipeline cases differ from bash")
  }

  /// An invalid vocabulary file must not keep every take forever: the take
  /// is cleaned without it and the problem is reported.
  @Test func invalidVocabularyCleansWithoutItAndReports() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("khuluma-vocab-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try Data("{not json".utf8).write(to: dir.appendingPathComponent("vocabulary.json"))
    let reported = LockedFlag()
    let pipeline = TextPipeline(settings: CleanupSettings(configDir: dir.path), onInvalidVocabulary: { _ in reported.set() })
    let outcome = pipeline.process(transcript: "hello there")
    guard case .text(_, let text) = outcome else { Issue.record("expected text, got \(outcome)"); return }
    #expect(text.lowercased().contains("hello there"))
    #expect(reported.value)
  }

  @Test func appConfigCleanupSectionDecodes() throws {
    let json = """
      {"config_dir": "/tmp/x", "clean": "1", "repeats_level": "2", "vocab_clean": "1",
       "british_spelling": "0", "locale_ctype": "C", "locale_collate": ""}
      """
    let settings = try JSONDecoder().decode(CleanupSettings.self, from: Data(json.utf8))
    // The retired CLI's locale keys are still accepted and ignored.
    #expect(settings == CleanupSettings(configDir: "/tmp/x", clean: "1", repeatsLevel: "2", britishSpelling: "0"))
  }

  @Test func compiledVocabularyCacheHitsInvalidatesAndMatchesUncached() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("khuluma-vocab-cache-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let cache = CompiledVocabularyCache()
    let invalidReports = LockedCounter()
    let settings = CleanupSettings(configDir: dir.path, clean: "1", repeatsLevel: "3")
    let pipeline = TextPipeline(settings: settings, cache: cache, onInvalidVocabulary: { _ in invalidReports.increment() })

    let v1 = VocabularySheet(
      fillers: ["um", "ahhh"],
      brands: [.init(heard: "kaluma", write: "Khuluma")],
      words: [.init(heard: "color", write: "hue")]
    )
    let vocabURL = dir.appendingPathComponent("vocabulary.json")
    try v1.encoded().write(to: vocabURL, options: .atomic)

    // First take compiles; second take hits cache and gives byte-identical output.
    let directV1 = CompiledVocabulary(sheet: v1)
    let first = pipeline.process(transcript: "Ahhh, open kaluma in color.")
    let second = pipeline.process(transcript: "Ahhh, open kaluma in color.")
    let expectedV1 = pipeline.process(transcript: "Ahhh, open kaluma in color.", vocabulary: directV1)
    #expect(first == expectedV1)
    #expect(second == expectedV1)
    #expect(first == .text(raw: "open kaluma in color.", text: "open Khuluma in hue."))
    #expect(cache.stats.compiles == 1)
    #expect(cache.stats.hits == 1)

    // External edit invalidates cache immediately (atomic write changes inode + mtime/size).
    let v2 = VocabularySheet(
      fillers: ["uh"],
      brands: [.init(heard: "kaluma", write: "KHULUMA")],
      words: []
    )
    try v2.encoded().write(to: vocabURL, options: .atomic)
    let third = pipeline.process(transcript: "Ahhh, uh open kaluma.")
    let fourth = pipeline.process(transcript: "Ahhh, uh open kaluma.")
    #expect(third == .text(raw: "Ahhh, open kaluma.", text: "Ahhh, open KHULUMA."))
    #expect(fourth == third)
    #expect(cache.stats.compiles == 2)
    #expect(cache.stats.hits == 2)

    // Removing vocabulary.json falls back cleanly to legacy `vocab` file and caches it.
    try FileManager.default.removeItem(at: vocabURL)
    let legacyURL = dir.appendingPathComponent("vocab")
    try Data("kaluma -> LegacyKhuluma\n".utf8).write(to: legacyURL, options: .atomic)
    let legacy1 = pipeline.process(transcript: "Um, open kaluma.")
    let legacy2 = pipeline.process(transcript: "Um, open kaluma.")
    #expect(legacy1 == .text(raw: "open kaluma.", text: "open LegacyKhuluma."))
    #expect(legacy2 == legacy1)
    #expect(cache.stats.compiles == 3)
    #expect(cache.stats.hits == 3)

    // Editing legacy `vocab` invalidates cache.
    try Data("kaluma -> UpdatedLegacy\n".utf8).write(to: legacyURL, options: .atomic)
    let legacy3 = pipeline.process(transcript: "Um, open kaluma.")
    #expect(legacy3 == .text(raw: "open kaluma.", text: "open UpdatedLegacy."))
    #expect(cache.stats.compiles == 4)

    // Invalid vocabulary.json is never cached: reported on every take until fixed.
    try Data("{bad json".utf8).write(to: vocabURL, options: .atomic)
    _ = pipeline.process(transcript: "Um, open kaluma.")
    _ = pipeline.process(transcript: "Um, open kaluma.")
    #expect(invalidReports.value == 2)
  }

  @Test func compiledVocabularyPreviewAndFailingExamplesMatchSheetOverloads() {
    var sheet = VocabularySheet(
      fillers: ["um", "ahhh", "er"],
      brands: [.init(heard: "x code", write: "Xcode"), .init(heard: "kaluma", write: "Khuluma")],
      words: [.init(heard: "pn pm", write: "pnpm")]
    )
    sheet.examples = [
      .init(said: "Ahhh, open kaluma in x code with pn pm.", expect: "open Khuluma in Xcode with pnpm."),
      .init(said: "Er, café color in kaluma.", expect: "wrong expectation"),
    ]
    let pipeline = TextPipeline(settings: CleanupSettings(configDir: "/nonexistent", clean: "1", repeatsLevel: "3"))
    let compiled = CompiledVocabulary(sheet: sheet)

    let uncachedFailures = pipeline.failingExamples(sheet)
    let compiledFailures = pipeline.failingExamples(sheet, vocabulary: compiled)
    #expect(uncachedFailures.count == 1)
    #expect(compiledFailures.count == 1)
    #expect(compiledFailures[0].example == uncachedFailures[0].example)
    #expect(Array(compiledFailures[0].got.utf8) == Array(uncachedFailures[0].got.utf8))

    for sample in ["Ahhh, open kaluma in x code.", "Um, er.", "café color"] {
      let a = pipeline.preview(transcript: sample, sheet: sheet)
      let b = pipeline.preview(transcript: sample, vocabulary: compiled)
      #expect(a == b)
      if case .text(let ra, let ta) = a, case .text(let rb, let tb) = b {
        #expect(Array(ra.utf8) == Array(rb.utf8))
        #expect(Array(ta.utf8) == Array(tb.utf8))
      }
    }
  }
}

struct ShadowCompareTests {
  @Test func agreesOnIdenticalResults() {
    let native = CleanupOutcome.text(raw: "open ai", text: "OpenAI")
    #expect(ShadowCompare.mismatch(native: native, cliStatus: "ok", cliRawText: "open ai", cliText: "OpenAI") == nil)
    #expect(ShadowCompare.mismatch(native: .noSpeech, cliStatus: "no_speech", cliRawText: "", cliText: "") == nil)
  }

  @Test func reportsCanonicallyEquivalentButDifferentBytes() {
    let native = CleanupOutcome.text(raw: "cafe\u{301}", text: "cafe\u{301}")
    let report = ShadowCompare.mismatch(native: native, cliStatus: "ok", cliRawText: "caf\u{E9}", cliText: "caf\u{E9}")
    #expect(report?.contains("raw native=") == true)
    #expect(report?.contains("text native=") == true)
  }

  @Test func reportsStatusDifferences() {
    let native = CleanupOutcome.text(raw: "hi", text: "hi")
    #expect(ShadowCompare.mismatch(native: native, cliStatus: "no_speech", cliRawText: "", cliText: "")?
      .contains("cli=no_speech") == true)
  }
}

struct PerlTextTests {
  @Test func perlIntFollowsPerlNumification() {
    #expect(PerlText.perlInt("2") == 2)
    #expect(PerlText.perlInt(" 2") == 2)
    #expect(PerlText.perlInt("2abc") == 2)
    #expect(PerlText.perlInt("1e1") == 10)
    #expect(PerlText.perlInt("1.9") == 1)
    #expect(PerlText.perlInt("2.") == 2)
    #expect(PerlText.perlInt(".5") == 0)
    #expect(PerlText.perlInt("-1") == -1)
    #expect(PerlText.perlInt("abc") == 0)
    #expect(PerlText.perlInt("") == 0)
    #expect(PerlText.perlInt("0x10") == 0)
    #expect(PerlText.perlInt("Inf") == .infinity)
    #expect(PerlText.perlInt("nan").isNaN)
  }

  @Test func eachLineKeepsTerminators() {
    var lines: [String] = []
    _ = PerlText.eachLine("a\r\nb\n\nc") { lines.append($0); return $0 }
    #expect(lines == ["a\r\n", "b\n", "\n", "c"])
  }

  @Test func bashCaptureDropsTrailingNewlinesOnly() {
    #expect(PerlText.bashCapture("a\n\n") == "a")
    #expect(PerlText.bashCapture("a\r\n") == "a\r")
    #expect(PerlText.bashCapture("\na\0b ") == "\nab ")
  }

  @Test func byteModeRoundTripsUnicode() {
    let text = "café \u{212A} 日本 😀 e\u{301}"
    #expect(Array(PerlText.byteMode(text) { $0 }.utf8) == Array(text.utf8))
  }
}

private final class LockedFlag: @unchecked Sendable {
  private let lock = NSLock()
  private var flag = false
  func set() { lock.withLock { flag = true } }
  var value: Bool { lock.withLock { flag } }
}

private final class LockedCounter: @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0
  func increment() { lock.withLock { count += 1 } }
  var value: Int { lock.withLock { count } }
}
