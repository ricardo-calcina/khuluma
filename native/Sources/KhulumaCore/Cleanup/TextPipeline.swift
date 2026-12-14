import Darwin
import Foundation

/// Cleanup settings, built from settings.json (`AppConfig`).
///
/// Values stay raw strings and are interpreted here with the rules the retired
/// CLI used, so odd values ("2abc", "TRUE", "007") behave identically.
public struct CleanupSettings: Codable, Equatable, Sendable {
  public var configDir: String
  /// `KHULUMA_CLEAN` / `[clean] enabled`: fillers/repeats run only when exactly "1".
  public var clean: String
  /// `KHULUMA_REPEATS_LEVEL` / `[clean] repeats_level`.
  public var repeatsLevel: String
  /// `KHULUMA_VOCAB_CLEAN` (bool_is_on).
  public var vocabClean: String
  /// `KHULUMA_BRITISH_SPELLING`: off for 0/off/false/no.
  public var britishSpelling: String
  /// App-only (no CLI equivalent): "1" turns spoken "new line" / "new paragraph"
  /// into breaks, applied after this pipeline (`SpokenFormatting`). nil = off.
  public var spokenFormatting: String?
  /// App-only (no CLI equivalent): "1" runs every take through the local
  /// Smart cleanup tagger, between the first pass and `finish`. nil = off.
  public var smartCleanup: String?
  /// App-only, opt-in for English Parakeet prose.
  public var parakeetRestarts: String?

  public init(
    configDir: String, clean: String = "0", repeatsLevel: String = "1", vocabClean: String = "1",
    britishSpelling: String = "1"
  ) {
    self.configDir = configDir
    self.clean = clean
    self.repeatsLevel = repeatsLevel
    self.vocabClean = vocabClean
    self.britishSpelling = britishSpelling
  }

  enum CodingKeys: String, CodingKey {
    case configDir = "config_dir"
    case clean
    case repeatsLevel = "repeats_level"
    case vocabClean = "vocab_clean"
    case britishSpelling = "british_spelling"
    case spokenFormatting = "spoken_formatting"
    case smartCleanup = "smart_cleanup"
    case parakeetRestarts = "parakeet_restarts"
  }

  var fillersEnabled: Bool { clean == "1" }
  /// Any level other than the literal "0" runs the repeats filter, even one
  /// Perl reads as 0 (which still normalises whitespace).
  var repeatsFilterEnabled: Bool { repeatsLevel != "0" }
  var vocabEnabled: Bool { PerlText.boolIsOn(vocabClean) }
  public var spokenFormattingEnabled: Bool { spokenFormatting == "1" }
  public var smartCleanupEnabled: Bool { smartCleanup == "1" }
}

/// Result of cleaning one inline transcript.
public enum CleanupOutcome: Equatable, Sendable {
  /// `raw` is the text after the first pass (what history stores as raw);
  /// `text` is the final text to deliver.
  case text(raw: String, text: String)
  /// Nothing left after artefact/filler cleanup ("No speech detected").
  case noSpeech

  /// Applies `new line` / `new paragraph` first when spoken formatting is on,
  /// then spoken time formatting whenever cleanup or spoken formatting is on;
  /// `raw` is untouched. Breaks come first so a break placed before a spoken
  /// time is not rebuilt into more text ("eight am new line starts" stays one
  /// line).
  public func formatted(_ settings: CleanupSettings) -> CleanupOutcome {
    guard case .text(let raw, let text) = self else { return self }
    var out = text
    if settings.spokenFormattingEnabled {
      out = SpokenFormatting.apply(out)
    }
    if settings.fillersEnabled || settings.spokenFormattingEnabled {
      out = SpokenTimeFormatting.apply(out)
    }
    guard out != text else { return self }
    return .text(raw: raw, text: out)
  }
}

/// Precompiled filler regex and vocabulary corrector for one vocabulary
/// revision, reusable across transcripts, `failingExamples`, and `preview`.
public struct CompiledVocabulary: Sendable {
  let fillerRegex: ICURegex
  let corrector: VocabCorrector
  /// The vocabulary's own spellings (brands and words, both the heard and the
  /// written form): the tagger must never delete one as a filler or restart.
  let protectedTerms: [String]

  public init(sheet: VocabularySheet) {
    self.fillerRegex = TextCleanup.compileFillerRegex(words: sheet.fillers)
    self.corrector = VocabCorrector(sheet: sheet)
    self.protectedTerms = Self.surfaceForms(sheet)
  }

  init(fillerRegex: ICURegex, corrector: VocabCorrector, protectedTerms: [String] = []) {
    self.fillerRegex = fillerRegex
    self.corrector = corrector
    self.protectedTerms = protectedTerms
  }

  /// `heard` and `write` for every brand and word, first spelling wins.
  static func surfaceForms(_ sheet: VocabularySheet) -> [String] {
    var seen = Set<String>()
    return (sheet.brands + sheet.words)
      .flatMap { [$0.heard, $0.write] }
      .filter { !$0.isEmpty && seen.insert($0).inserted }
  }

  static let passthrough = CompiledVocabulary(
    fillerRegex: TextCleanup.defaultFillerRegex,
    corrector: .passthrough
  )
}

/// File metadata signature for vocabulary cache validation: captures device,
/// inode, size, mtime (ns), and ctime (ns) so external edits, atomic
/// replacements, and legacy text-vocabulary fallback transitions invalidate
/// immediately.
struct VocabularyFileSignature: Equatable, Sendable {
  struct Stamp: Equatable, Sendable {
    let dev: dev_t
    let ino: ino_t
    let size: off_t
    let mtimeSec: Int
    let mtimeNsec: Int
    let ctimeSec: Int
    let ctimeNsec: Int

    enum Probe: Equatable, Sendable {
      case missing
      case symlink
      case file(Stamp)
    }

    static func probe(_ path: String, followSymlinks: Bool) -> Probe {
      var st = stat()
      let ok = followSymlinks ? (stat(path, &st) == 0) : (lstat(path, &st) == 0)
      guard ok else { return .missing }
      if !followSymlinks && (st.st_mode & S_IFMT) == S_IFLNK { return .symlink }
      return .file(Stamp(
        dev: st.st_dev,
        ino: st.st_ino,
        size: st.st_size,
        mtimeSec: st.st_mtimespec.tv_sec,
        mtimeNsec: st.st_mtimespec.tv_nsec,
        ctimeSec: st.st_ctimespec.tv_sec,
        ctimeNsec: st.st_ctimespec.tv_nsec
      ))
    }
  }

  let jsonPath: String
  let json: Stamp.Probe
  let legacyPath: String
  let legacy: Stamp.Probe

  static func current(configDir: String) -> VocabularyFileSignature {
    let jsonPath = VocabularySheet.path(configDir: configDir)
    let legacyPath = configDir + "/vocab"
    // vocabulary.json forbids symlinks (`VocabularySheet.load`); legacy `vocab` follows symlinks (`PerlText.isFile`).
    let json = Stamp.probe(jsonPath, followSymlinks: false)
    let legacy: Stamp.Probe = (json == .missing) ? Stamp.probe(legacyPath, followSymlinks: true) : .missing
    return VocabularyFileSignature(jsonPath: jsonPath, json: json, legacyPath: legacyPath, legacy: legacy)
  }
}

/// Thread-safe cache of compiled vocabularies keyed by `configDir` and validated
/// by file signature so dictation takes compile rules once per revision.
final class CompiledVocabularyCache: @unchecked Sendable {
  static let shared = CompiledVocabularyCache()

  private struct Entry {
    let signature: VocabularyFileSignature
    let compiled: CompiledVocabulary
  }

  private let lock = NSLock()
  private var entries: [String: Entry] = [:]
  private let maxEntries = 32
  private var hitsCount = 0
  private var compilesCount = 0

  var stats: (hits: Int, compiles: Int) {
    lock.withLock { (hitsCount, compilesCount) }
  }

  func reset() {
    lock.withLock {
      entries.removeAll()
      hitsCount = 0
      compilesCount = 0
    }
  }

  func vocabulary(configDir: String, onInvalidVocabulary: @Sendable (Error) -> Void) -> CompiledVocabulary {
    let signature = VocabularyFileSignature.current(configDir: configDir)
    if signature.json != .symlink {
      if let cached = lock.withLock({ () -> CompiledVocabulary? in
        guard let entry = entries[configDir], entry.signature == signature else { return nil }
        hitsCount += 1
        return entry.compiled
      }) {
        return cached
      }
    }

    let compiled: CompiledVocabulary
    var cacheable = true
    do {
      if let sheet = try VocabularySheet.load(configDir: configDir) {
        compiled = CompiledVocabulary(sheet: sheet)
      } else {
        compiled = CompiledVocabulary(
          fillerRegex: TextCleanup.defaultFillerRegex,
          corrector: VocabCorrector(configDir: configDir)
        )
      }
    } catch {
      onInvalidVocabulary(error)
      cacheable = false
      compiled = .passthrough
    }

    // Only cache when the file did not change while we were reading it.
    let stable = cacheable && VocabularyFileSignature.current(configDir: configDir) == signature
    lock.withLock {
      compilesCount += 1
      if stable {
        if entries.count >= maxEntries, entries[configDir] == nil {
          entries.removeAll(keepingCapacity: true)
        }
        entries[configDir] = Entry(signature: signature, compiled: compiled)
      } else {
        entries.removeValue(forKey: configDir)
      }
    }
    return compiled
  }
}

/// Swift port of the inline cleanup in `process_inline_recording`
/// (`cleanup_raw_transcript`, `finish_transcript_text`),
/// stage for stage, including bash's `$(...)` newline stripping between
/// stages. Proven byte-identical by tests/fixtures/cleanup.
public struct TextPipeline: Sendable {
  public let settings: CleanupSettings
  /// Told when the saved vocabulary file can't be read; the take is then
  /// cleaned without it rather than kept forever (the user fixes the file
  /// in the Vocabulary editor).
  public let onInvalidVocabulary: @Sendable (Error) -> Void
  /// Smart cleanup's local tagger, injected by the app (or a test). nil keeps
  /// every stage byte-identical to the CLI's, whatever the settings say.
  public let tagger: CleanupTaggerStep?
  let cache: CompiledVocabularyCache

  public init(settings: CleanupSettings, tagger: CleanupTaggerStep? = nil,
              onInvalidVocabulary: @escaping @Sendable (Error) -> Void = TextPipeline.reportInvalidVocabulary) {
    self.settings = settings
    self.tagger = tagger
    self.onInvalidVocabulary = onInvalidVocabulary
    self.cache = .shared
  }

  init(settings: CleanupSettings,
       cache: CompiledVocabularyCache,
       tagger: CleanupTaggerStep? = nil,
       onInvalidVocabulary: @escaping @Sendable (Error) -> Void = TextPipeline.reportInvalidVocabulary) {
    self.settings = settings
    self.tagger = tagger
    self.onInvalidVocabulary = onInvalidVocabulary
    self.cache = cache
  }

  /// Where an invalid vocabulary file is reported by default. The app sets
  /// it once at launch (to its log); set before any take runs.
  nonisolated(unsafe) public static var reportInvalidVocabulary: @Sendable (Error) -> Void = { _ in }

  /// `transcript` is the transcriber's output.
  public func process(transcript: String) -> CleanupOutcome {
    processTagging(transcript: transcript).outcome
  }

  /// Cleans with a precompiled vocabulary, skipping disk reads and regex recompilation.
  public func process(transcript: String, vocabulary: CompiledVocabulary) -> CleanupOutcome {
    processTagging(transcript: transcript, vocabulary: vocabulary).outcome
  }

  /// Voice commands operate only on the current live take, before the tagger
  /// or vocabulary can remove a command or manufacture one from another phrase.
  /// For an edit, preserve exactly what was recognised, even on a full undo.
  public func processDictation(transcript: String, voiceEditing: Bool, record: inout TakeRecord,
                               transcription: TranscriptionSettings? = nil, developerMode: Bool = false) -> TaggedCleanup {
    let input = voiceEditing ? VoiceEditing.apply(transcript) : transcript
    let vocabulary = cache.vocabulary(configDir: settings.configDir, onInvalidVocabulary: onInvalidVocabulary)
    let tagged = processTagging(transcript: input, vocabulary: vocabulary)
    let outcome = tagged.formatted(settings)
    let edited = input != transcript
    if edited { record.rawText = transcript }
    if case .text(let raw, let text) = outcome, !PerlText.isBlank(text) {
      if !edited { record.rawText = raw }
      if settings.parakeetRestarts == "1", settings.fillersEnabled, !settings.smartCleanupEnabled,
         !developerMode, transcription?.provider == "parakeet", transcription?.language == "en" {
        record.text = ParakeetRestarts.apply(text, protectedTerms: vocabulary.protectedTerms)
      } else {
        record.text = text
      }
      return TaggedCleanup(outcome: .text(raw: record.rawText, text: record.text), tagger: tagged.tagger)
    }
    record.status = edited ? "voice_cleared" : "no_speech"
    return TaggedCleanup(outcome: .noSpeech, tagger: tagged.tagger)
  }

  /// The take's cleaned text plus what the tagger did, for the `take:` log line.
  public func processTagging(transcript: String) -> TaggedCleanup {
    let vocabulary = cache.vocabulary(configDir: settings.configDir, onInvalidVocabulary: onInvalidVocabulary)
    return processTagging(transcript: transcript, vocabulary: vocabulary)
  }

  /// One shared path for every take: first pass (History's `raw`), then the
  /// local tagger, then vocabulary and British spelling. `raw` is only ever
  /// the first pass's text, so Smart cleanup never changes what History keeps.
  public func processTagging(transcript: String, vocabulary: CompiledVocabulary) -> TaggedCleanup {
    taggingRaw(cleanRaw(PerlText.bashCapture(transcript), vocabulary: vocabulary), vocabulary: vocabulary)
  }

  /// The same path from a first pass that already ran (History's stored `raw`):
  /// the tagger and the tail, without cleaning the text a second time.
  public func processTagging(firstPass raw: String, vocabulary: CompiledVocabulary) -> TaggedCleanup {
    taggingRaw(raw, vocabulary: vocabulary)
  }

  private func taggingRaw(_ raw: String, vocabulary: CompiledVocabulary) -> TaggedCleanup {
    if PerlText.isBlank(raw) { return TaggedCleanup(outcome: .noSpeech, tagger: .off) }
    let tagged = tag(raw, vocabulary: vocabulary)
    return TaggedCleanup(outcome: .text(raw: raw, text: finish(tagged.text, vocabulary: vocabulary)),
                         tagger: tagged.report)
  }

  /// Runs the tagger on the first pass's text. A reply is only trusted when it
  /// says it ran (`ok`); anything else keeps the untagged text.
  private func tag(_ raw: String, vocabulary: CompiledVocabulary) -> (text: String, report: CleanupTaggerReport) {
    guard settings.smartCleanupEnabled, let tagger else { return (raw, .off) }
    let terms = protectedTerms(vocabulary)
    let reply = tagger.run(CleanupTaggerRequest(text: raw, asr: tagger.asr, protectedTerms: terms))
    let report = CleanupTaggerReport(outcome: reply.outcome, latencyMs: reply.latencyMs)
    guard reply.outcome == .ok else { return (raw, report) }
    return (CleanupCaseRepair.apply(raw: raw, tagged: reply.text, protectedTerms: terms), report)
  }

  /// The vocabulary's spellings, plus any phrase another cleanup step owns and
  /// so must still see after the tagger.
  private func protectedTerms(_ vocabulary: CompiledVocabulary) -> [String] {
    guard settings.spokenFormattingEnabled else { return vocabulary.protectedTerms }
    return vocabulary.protectedTerms + SpokenFormatting.protectedPhrases
  }

  /// Cleans with `sheet` rather than the saved file: the vocabulary editor's
  /// preview of a draft, using the same stages as a take.
  public func preview(transcript: String, sheet: VocabularySheet) -> CleanupOutcome {
    process(transcript: transcript, vocabulary: CompiledVocabulary(sheet: sheet))
  }

  /// Cleans with an already-compiled draft vocabulary.
  public func preview(transcript: String, vocabulary: CompiledVocabulary) -> CleanupOutcome {
    process(transcript: transcript, vocabulary: vocabulary)
  }

  /// The sheet's examples whose cleanup no longer gives the expected text,
  /// with what it gives now ("" for no speech).
  public func failingExamples(_ sheet: VocabularySheet) -> [(rowID: String, example: VocabularySheet.Example, got: String)] {
    failingExamples(sheet, vocabulary: CompiledVocabulary(sheet: sheet))
  }

  /// Evaluates the sheet's examples using an already-compiled vocabulary.
  public func failingExamples(_ sheet: VocabularySheet,
                              vocabulary: CompiledVocabulary) -> [(rowID: String, example: VocabularySheet.Example, got: String)] {
    var failures: [(rowID: String, example: VocabularySheet.Example, got: String)] = []
    for (index, example) in (sheet.examples ?? []).enumerated() {
      let got: String
      switch preview(transcript: example.said, vocabulary: vocabulary) {
      case .noSpeech: got = ""
      case .text(_, let text): got = text
      }
      // Byte comparison, as the parity tests do: what gets pasted.
      if !got.utf8.elementsEqual(example.expect.utf8) {
        failures.append((VocabularySheet.Row.exampleID(index), example, got))
      }
    }
    return failures
  }

  /// `cleanup_raw_transcript`.
  func cleanRaw(_ text: String, vocabulary: CompiledVocabulary) -> String {
    var out = PerlText.bashCapture(TextCleanup.sanitizeArtifacts(text))
    if settings.fillersEnabled {
      out = PerlText.bashCapture(TextCleanup.cleanFillers(out, regex: vocabulary.fillerRegex))
      if settings.repeatsFilterEnabled {
        let level = PerlText.perlInt(settings.repeatsLevel)
        out = PerlText.bashCapture(TextCleanup.cleanRepeats(out, level: level))
      }
    }
    return out
  }

  /// `finish_transcript_text`.
  func finish(_ text: String, vocabulary: CompiledVocabulary) -> String {
    var out = text
    if settings.vocabEnabled {
      out = PerlText.bashCapture(vocabulary.corrector.apply(out))
    }
    return PerlText.bashCapture(TextCleanup.normalizeBritishSpelling(out, enabled: settings.britishSpelling))
  }
}
