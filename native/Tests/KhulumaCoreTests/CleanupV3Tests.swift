import CryptoKit
import Foundation
import Testing
import zlib
@testable import KhulumaCore

/// The Cleanup Tagger v3.1 port: tokenizer, atomizer, 15-state action CRF, span decoder,
/// survival readout, safety vetoes, ITN/clock/post passes, the archive installer and the
/// fail-open engine. Ported from anomalyco/hex's `ios/HEXMobileTests/CleanupV3Tests.swift`
/// (dev @ 25604a4dbf566393253c96e5c40076bfb2849bc5) with Khuluma's own additions: the
/// `I mean` veto, deadline/idle-unload behaviour and the install-path checks.
@Suite struct CleanupV3Tests {
  // MARK: - Fixtures & Helpers

  static func fixtureJSON(
    prefixTokens: Bool = false,
    deleteOpeners: Bool = true,
    minPunctEditProb: Double = 0.5
  ) -> String {
    let zeros15 = "[0,0,0,0,0,0,0,0,0,0,0,0,0,0,0]"
    let trans15 = "[" + Array(repeating: zeros15, count: 15).joined(separator: ",") + "]"
    let zeros131 = "[" + Array(repeating: "0", count: 131).joined(separator: ",") + "]"
    let weight9x131 = "[" + Array(repeating: zeros131, count: 9).joined(separator: ",") + "]"
    return """
      {
        "schema_version": 3,
        "max_seq_len": 512,
        "expected_folded_matmuls": 45,
        "prefix_tokens": \(prefixTokens ? "true" : "false"),
        "action_crf": {"start": \(zeros15), "end": \(zeros15), "trans": \(trans15)},
        "punct_pair": {"weight": \(weight9x131), "bias": [0,0,0,0,0,0,0,0,0]},
        "decode": {"delete_openers": \(deleteOpeners ? "true" : "false"), "min_punct_edit_prob": \(minPunctEditProb)},
        "schema": {
          "heads": {
            "action": ["KEEP","B_OPENER","I_OPENER","S_FILLER","B_FILLER","I_FILLER","E_FILLER","S_RESTART","B_RESTART","I_RESTART","E_RESTART","B_REPARANDUM","I_REPARANDUM","B_CUE","I_CUE"],
            "punct_edit": ["KEEP_RAW","STRIP_PUNCT","SET_COMMA","SET_PERIOD","SET_QUESTION","SET_EXCLAMATION","SET_COLON","SET_NEWLINE","SET_BULLET"],
            "case_edit": ["KEEP_RAW","CAP_FIRST","LOWER_FIRST","ALL_CAPS"],
            "span": ["O","B_NUMBER","I_NUMBER","B_EMAIL","I_EMAIL","B_URL","I_URL","B_CODE","I_CODE","B_UNIT","I_UNIT"]
          }
        }
      }
      """
  }

  static func testConfig(prefixTokens: Bool = false) throws -> CleanupV3Config {
    try CleanupV3Config.parse(fixtureJSON(prefixTokens: prefixTokens))
  }

  static func keepLogits(count: Int) -> [CleanupV3Logits] {
    (0..<count).map { _ in
      var row = CleanupV3Logits()
      row.action[0] = 20
      row.casing[0] = 20
      row.span[0] = 20
      return row
    }
  }

  static func tinyTokenizerJSON(prefixSpace: Bool = false, includePrefixTokens: Bool = true) throws -> String {
    var vocab: [String: Int] = [:]
    for (id, scalar) in BpeTokenizer.byteChars.enumerated() {
      vocab[String(scalar)] = id
    }
    var addedTokens: [[String: Any]] = []
    var nextID = 256
    for token in ["he", "hel", "lo", "hello"] {
      vocab[token] = nextID
      nextID += 1
    }
    for special in ["[CLS]", "[SEP]", "[MASK]"] {
      vocab[special] = nextID
      addedTokens.append(["id": nextID, "content": special])
      nextID += 1
    }
    if includePrefixTokens {
      for prefix in CleanupV3Config.requiredPrefixTokens {
        vocab[prefix] = nextID
        addedTokens.append(["id": nextID, "content": prefix])
        nextID += 1
      }
    }
    let payload: [String: Any] = [
      "added_tokens": addedTokens,
      "normalizer": ["type": "NFC"],
      "pre_tokenizer": [
        "type": "ByteLevel",
        "add_prefix_space": prefixSpace,
        "use_regex": true,
      ],
      "model": [
        "type": "BPE",
        "vocab": vocab,
        "merges": [["h", "e"], "he l", ["l", "o"], ["hel", "lo"]],
      ],
    ]
    let data = try JSONSerialization.data(withJSONObject: payload)
    return String(decoding: data, as: UTF8.self)
  }

  static func tempDir(_ suffix: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("khuluma-cleanup-v3-\(suffix)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  // MARK: - 1. Lossless Atomizer (`CleanupV3Atoms`)

  @Test func atomsSplitLosslesslyAcrossCJKUrlsEmailsFlagsAndDashes() {
    let cjk = CleanupV3Atoms("  你好，world—um  ")
    #expect(cjk.leading == "  ")
    #expect(cjk.items.map(\.core) == ["你", "好", "，", "world", "um"])
    #expect(cjk.items.map(\.trailingSep) == ["", "", "", "—", "  "])
    #expect(cjk.modelWords() == ["你", "好", "，", "world—", "um"])

    let opaque = CleanupV3Atoms("--no-verify https://x.test/a--b a@b--c.io word--next")
    #expect(opaque.items.map(\.core) == ["--no-verify", "https://x.test/a--b", "a@b--c.io", "word", "next"])
    #expect(opaque.items[3].trailingSep == "--")

    // The contract's own example: an attached dash belongs to the preceding atom's separator.
    let dashed = CleanupV3Atoms("So—um—the")
    #expect(dashed.leading.isEmpty)
    #expect(dashed.items.map(\.core) == ["So", "um", "the"])
    #expect(dashed.items.map(\.trailingSep) == ["—", "—", ""])

    for sample in [
      "",
      "   \t  ",
      "  So—um—the “useState”\t",
      "中文 and English。",
      "--no-verify  https://x.test/a--b",
      "“hi,” she said.",
    ] {
      let atoms = CleanupV3Atoms(sample)
      let rebuilt = atoms.leading + atoms.items.map { $0.core + $0.trailingSep }.joined()
      // Byte-identical, never String equality (canonically equivalent is still different bytes).
      #expect(Array(rebuilt.utf8) == Array(sample.utf8), "\(sample)")
      #expect(rebuilt == sample, "\(sample)")
    }
  }

  // MARK: - 2. Byte-Level BPE, Prefix Tokens & Central-Margin Window Stitching

  @Test func bpeTokenizerPrefixTokensAndOverlappingCentralStitching() throws {
    let bpe = try BpeTokenizer.fromJSON(Self.tinyTokenizerJSON())
    #expect(bpe.encodeWord("hello") == [259])
    #expect(bpe.encodeWord("helo") == [257, UInt32(UInt8(ascii: "o"))])
    #expect(
      bpe.encodeWord("hello's,") == [
        259, UInt32(UInt8(ascii: "'")), UInt32(UInt8(ascii: "s")), UInt32(UInt8(ascii: ",")),
      ])
    // NFC happens only inside BPE: the decomposed and composed spellings are the same token.
    #expect(bpe.encodeWord("e\u{301}") == [0xC3, 0xA9])
    #expect(bpe.encodeWord("hello[MASK]lo") == [259, 262, 258])

    #expect(throws: BpeTokenizer.TokenizerError.unsupported("pre-tokenizer")) {
      try BpeTokenizer.fromJSON(Self.tinyTokenizerJSON(prefixSpace: true))
    }
    #expect(throws: (any Error).self) { try BpeTokenizer.fromJSON("{}") }

    let config = try CleanupV3Config.parse(Self.fixtureJSON(prefixTokens: true))
    var smallMaxConfig = config
    smallMaxConfig.maxSeqLen = 36

    let words = Array(repeating: "hello", count: 64)
    var windowRuns = 0
    var seenFirstWindowPrefix: [Int32] = []
    let stitched = try CleanupV3Engine.scoreWords(
      words,
      tokenizer: bpe,
      config: smallMaxConfig,
      asr: .apple,
      casual: true
    ) { ids in
      if windowRuns == 0 {
        seenFirstWindowPrefix = Array(ids.prefix(3))
      }
      windowRuns += 1
      return CleanupV3Config.widths.enumerated().map { headIdx, width in
        var flat = [Float](repeating: 0, count: ids.count * width)
        if headIdx == 0 {
          for pos in 0..<ids.count {
            flat[pos * width] = Float(pos)
          }
        }
        return flat
      }
    }

    let appleID = try bpe.prefixID("<asr:apple>")
    let casualID = try bpe.prefixID("<style:casual>")
    #expect(seenFirstWindowPrefix == [Int32(bpe.clsID), appleID, casualID])
    #expect(windowRuns == 3)
    #expect(stitched.count == 64)
    // With 2 prefix tokens + CLS + SEP inside maxSeqLen=36 (room=32), local index i maps to token pos i+3.
    #expect(stitched[23].action[0] == 26)
    #expect(stitched[24].action[0] == 11)
    #expect(stitched[40].action[0] == 11)
  }

  // MARK: - 3. Schema-3 Config, Head Validation & Span-CRF Posterior Gating

  @Test func schema3ConfigValidationAndHardCRFConstraints() throws {
    let config = try Self.testConfig()
    #expect(config.expectedFoldedMatmuls == 45)
    #expect(!CleanupV3AsrFamily.parakeet.punctuated)
    #expect(CleanupV3AsrFamily.apple.punctuated)
    #expect(CleanupV3AsrFamily.qwen3.punctuated)

    for (from, to) in [
      ("\"schema_version\": 3", "\"schema_version\": 4"),
      ("B_OPENER", "DELETE_OPENER"),
      ("\"max_seq_len\": 512", "\"max_seq_len\": 2"),
    ] {
      #expect(throws: CleanupV3Config.ConfigError.self) {
        try CleanupV3Config.parse(Self.fixtureJSON().replacingOccurrences(of: from, with: to))
      }
    }
    #expect(throws: CleanupV3Config.ConfigError.self) {
      try CleanupV3Config.parse(
        Self.fixtureJSON().replacingOccurrences(
          of: "\"min_punct_edit_prob\": 0.5",
          with: "\"min_punct_edit_prob\": 1.5"
        ))
    }
    #expect(throws: CleanupV3Config.ConfigError.self) {
      try CleanupV3Logits.fromHeads([[Float](repeating: 0, count: 15)], count: 1)
    }
    let validHeads = CleanupV3Config.widths.map { [Float](repeating: 0, count: 2 * $0) }
    #expect(try CleanupV3Logits.fromHeads(validHeads, count: 2).count == 2)
    var nanHeads = validHeads
    nanHeads[0][0] = .nan
    #expect(throws: CleanupV3Config.ConfigError.self) {
      try CleanupV3Logits.fromHeads(nanHeads, count: 2)
    }

    // Learned weights, then the hard constraints laid over them.
    var weights = CleanupV3CRF.zeros(size: 15)
    weights.start[4] = 1
    weights.trans[0][3] = 2
    weights.trans[4][5] = 3
    let crf = CleanupV3CRF.actionCRF(weights, keepBias: 0.2)

    // Valid starts: KEEP, B_OPENER, S_FILLER, B_FILLER, S_RESTART, B_RESTART, B_REPARANDUM.
    let validStarts: Set<Int> = [0, 1, 3, 4, 7, 8, 11]
    for state in 0..<15 {
      #expect((crf.start[state] != -Double.infinity) == validStarts.contains(state), "start \(state)")
    }
    // A filler, restart or reparandum still open at EOS cannot end a sequence.
    for state in 0..<15 {
      let ends = crf.end[state] != -Double.infinity
      // B_FILLER, I_FILLER, B_RESTART, I_RESTART, B_REPARANDUM and I_REPARANDUM are open at EOS.
      #expect(ends == ![4, 5, 8, 9, 11, 12].contains(state), "end \(state)")
    }
    #expect(crf.end[6] == 0, "E_FILLER ends a filler")
    #expect(crf.end[10] == 0, "E_RESTART ends a restart")
    #expect(crf.end[13] == 0, "B_CUE ends a reparandum")
    // keep_bias is subtracted once, only on KEEP -> non-KEEP, and at a non-KEEP start.
    #expect(abs(crf.trans[0][3] - 1.8) < 1e-9)
    #expect(abs(crf.start[4] - 0.8) < 1e-9)
    #expect(abs(crf.trans[4][5] - 3.0) < 1e-9)
    #expect(crf.trans[1][0] == 0)
    // Hard constraints: illegal transitions are negative infinity.
    #expect(crf.trans[4][4] == -Double.infinity, "B_FILLER cannot continue as B_FILLER")
    #expect(crf.trans[5][3] == -Double.infinity, "I_FILLER cannot jump to S_FILLER")
    #expect(crf.trans[8][8] == -Double.infinity, "B_RESTART cannot continue as B_RESTART")
    #expect(crf.trans[11][12] != -Double.infinity, "reparandum continues into I_REPARANDUM")
    #expect(crf.trans[11][13] != -Double.infinity, "reparandum advances to its cue")
    #expect(crf.trans[11][11] == -Double.infinity, "B_REPARANDUM cannot repeat itself")
    #expect(crf.trans[12][11] == -Double.infinity, "I_REPARANDUM cannot fall back to B_REPARANDUM")
    #expect(crf.trans[13][0] == 0, "a cue can return to a valid start")
    #expect(crf.trans[2][1] != -Double.infinity, "I_OPENER can start again")

    // Span-CRF gates whole contiguous non-KEEP spans by exact forward-backward posterior mass.
    let plain = CleanupV3CRF.actionCRF(CleanupV3CRF.zeros(size: 15), keepBias: 0)
    var e1 = [Float](repeating: -20, count: 15)
    var e2 = [Float](repeating: -20, count: 15)
    e1[0] = 0
    e1[4] = 0.2  // B_FILLER
    e2[0] = 0
    e2[6] = 0.2  // E_FILLER
    #expect(plain.viterbi([e1, e2]) == [4, 6])
    #expect(plain.gated([e1, e2], floor: 0.70) == [0, 0], "below joint posterior floor reverts whole span")
    #expect(plain.gated([e1, e2], floor: 0.55) == [4, 6], "above joint posterior floor keeps whole span")
  }

  // MARK: - 4. Pure Safety Kernel & Surviving-Pair Delta Renderer

  @Test func allKeepByteIdentitySafetyVetoesAndSurvivingPairReadout() throws {
    var config = try Self.testConfig()
    config.punctPair.bias[0] = 20

    for text in [
      "  So—um—the “useState”\t",
      "中文 and English。",
      "--no-verify  https://x.test/a--b",
      "“hi,” she said.",
    ] {
      let atoms = CleanupV3Atoms(text)
      let logits = Self.keepLogits(count: atoms.items.count)
      for asr in [CleanupV3AsrFamily.qwen3, .apple] {
        let decoded = try CleanupV3Decoder.decode(
          atoms: atoms,
          logits: logits,
          config: config,
          asr: asr,
          protectedTerms: CleanupV3ProtectedTerms()
        )
        #expect(decoded.rendered == text)
      }
    }

    // Surviving pair strips comma at deletion seam while locking camelCase identifier case/punct.
    do {
      let atoms = CleanupV3Atoms("We can, uh, ship")
      var logits = Self.keepLogits(count: 4)
      logits[2].action[0] = 0
      logits[2].action[3] = 20
      var c = try Self.testConfig()
      c.punctPair.bias[1] = 20
      let result = try CleanupV3Decoder.decode(
        atoms: atoms,
        logits: logits,
        config: c,
        asr: .qwen3,
        protectedTerms: CleanupV3ProtectedTerms()
      )
      #expect(result.rendered == "We can ship")
      #expect(result.states == [0, 0, 3, 0])

      let codeAtoms = CleanupV3Atoms("useState uh, works")
      var codeLogits = Self.keepLogits(count: 3)
      codeLogits[1].action[0] = 0
      codeLogits[1].action[3] = 20
      codeLogits[0].casing[0] = 0
      codeLogits[0].casing[3] = 20
      c.punctPair.bias[1] = 0
      c.punctPair.bias[3] = 20
      let codeResult = try CleanupV3Decoder.decode(
        atoms: codeAtoms,
        logits: codeLogits,
        config: c,
        asr: .qwen3,
        protectedTerms: CleanupV3ProtectedTerms()
      )
      #expect(codeResult.rendered == "useState works")
    }

    // Protected atom inside an unpaired restart restores the entire structural span.
    do {
      let atoms = CleanupV3Atoms("I useState now")
      var logits = Self.keepLogits(count: 3)
      logits[0].action = [Float](repeating: 0, count: 15)
      logits[0].action[8] = 20
      logits[1].action = [Float](repeating: 0, count: 15)
      logits[1].action[10] = 20
      let result = try CleanupV3Decoder.decode(
        atoms: atoms,
        logits: logits,
        config: try Self.testConfig(),
        asr: .qwen3,
        protectedTerms: CleanupV3ProtectedTerms()
      )
      #expect(result.rendered == "I useState now")
      #expect(result.states == [0, 0, 0])
      #expect(result.restored == 2)
    }

    // Tail terminal migration and intact-only ITN spans.
    do {
      let atoms = CleanupV3Atoms("two hundred uh.")
      var logits = Self.keepLogits(count: 3)
      logits[0].span[0] = 0
      logits[0].span[1] = 20
      logits[1].span[0] = 0
      logits[1].span[2] = 20
      logits[2].action = [Float](repeating: 0, count: 15)
      logits[2].action[3] = 20
      var c = try Self.testConfig()
      c.punctPair.bias[3] = 20
      #expect(
        try CleanupV3Decoder.decode(
          atoms: atoms,
          logits: logits,
          config: c,
          asr: .qwen3,
          protectedTerms: CleanupV3ProtectedTerms()
        ).rendered == "200.")

      // Deleting half of the BIO run cancels ITN formatting for the remainder.
      logits[1].action = [Float](repeating: 0, count: 15)
      logits[1].action[3] = 20
      c.punctPair.bias[3] = 0
      c.punctPair.bias[0] = 20
      #expect(
        try CleanupV3Decoder.decode(
          atoms: atoms,
          logits: logits,
          config: c,
          asr: .qwen3,
          protectedTerms: CleanupV3ProtectedTerms()
        ).rendered == "two")
    }
  }

  @Test func cleanupPreservesRepeatedLaughter() {
    for words in [["Ho,", "ho,", "HO!"], ["Ha", "ha", "ha."], ["“Heh,", "heh,", "heh!”"]] {
      for gap in [0..<2, 1..<2, 2..<3] {
        var actions = words.indices.map { gap.contains($0) ? CleanupV3Action.deleteRestart : .keep }
        let restored = CleanupV3Safety.enforce(
          words: words, actions: &actions, paired: [false, false, false], terms: CleanupV3ProtectedTerms()
        )
        #expect(restored == gap.count)
        #expect(actions == [.keep, .keep, .keep])
      }
    }
  }

  @Test func cleanupOnlyFillsClearMissedRestarts() throws {
    var config = try Self.testConfig()
    config.punctPair.bias[0] = 20
    func render(_ text: String, protecting terms: [String] = []) throws -> String {
      let atoms = CleanupV3Atoms(text)
      return try CleanupV3Decoder.decode(
        atoms: atoms, logits: Self.keepLogits(count: atoms.items.count), config: config,
        asr: .qwen3, protectedTerms: CleanupV3ProtectedTerms(terms)
      ).rendered
    }
    #expect(try render("Don't open the the file.") == "Don't open the file.")
    #expect(try render("Open the the file.") == "Open the file.")
    #expect(try render("We need a a plan.") == "We need a plan.")
    #expect(try render("Use my my laptop.") == "Use my laptop.")
    #expect(try render("I want to to go.") == "I want to go.")
    #expect(try render("Open the the file.", protecting: ["the"]) == "Open the the file.")
    #expect(try render("I need a a plan.", protecting: ["a"]) == "I need a a plan.")
    for text in [
      "Someone to talk to to get help.", "Give A a chance.", "I need a a b.",
      "My my what a day.", "I had had enough.", "Go very very fast.",
      "Open the, the file.", "Open the—the file.", "Open the\nthe file.",
      "Open the the the file.", "“Please open the the file.”", "Say 'open the the file.'",
    ] {
      #expect(try render(text) == text)
    }
  }

  @Test func cleanupPreservesVerbalLikeAndNegatedCorrections() {
    func checked(_ text: String, deleting gap: Range<Int>, as action: CleanupV3Action) -> Int {
      let words = text.components(separatedBy: " ")
      var actions = words.indices.map { gap.contains($0) ? action : .keep }
      let restored = CleanupV3Safety.enforce(
        words: words, actions: &actions, paired: actions.map { $0 == .deleteCorrection },
        terms: CleanupV3ProtectedTerms()
      )
      #expect(actions.filter(\.isDelete).count == gap.count - restored)
      return restored
    }

    #expect(checked("Explain dictation undo please", deleting: 1..<3, as: .deleteCorrection) == 2)
    #expect(checked("Explain what scratch that means", deleting: 1..<4, as: .deleteCorrection) == 3)
    #expect(checked("Scratch that.", deleting: 0..<1, as: .deleteFiller) == 1)
    #expect(checked("Keep “Delete the last sentence.”", deleting: 3..<5, as: .deleteRestart) == 2)
    #expect(checked("Make it red, or rather, make it blue.", deleting: 2..<5, as: .deleteCorrection) == 3)
    #expect(checked("Make it red, or rather, make it blue.", deleting: 0..<5, as: .deleteCorrection) == 0)
    #expect(checked("Not Tuesday, or rather, Wednesday", deleting: 1..<4, as: .deleteCorrection) == 3)
    #expect(checked("I do like that", deleting: 2..<3, as: .deleteFiller) == 1)
    #expect(checked("I don’t like that", deleting: 2..<3, as: .deleteFiller) == 1)
    #expect(checked("I do, like, three a day", deleting: 2..<3, as: .deleteFiller) == 0)
    #expect(checked("I do like like that", deleting: 2..<3, as: .deleteRestart) == 0)
    #expect(checked("Not Tuesday, sorry, Wednesday", deleting: 1..<3, as: .deleteCorrection) == 2)
    #expect(checked("“Not Tuesday, sorry, Wednesday”", deleting: 1..<3, as: .deleteCorrection) == 2)
    #expect(checked("not this week sorry next week", deleting: 1..<4, as: .deleteRestart) == 3)
    #expect(checked("on Tuesday, sorry, Wednesday", deleting: 1..<3, as: .deleteCorrection) == 0)
  }

  @Test func permanentSafetyVetoesRestoreProtectedWordsAndSubordinateIMean() {
    let none = CleanupV3ProtectedTerms()
    let paired = { (count: Int) in [Bool](repeating: false, count: count) }

    // The `I mean` after a subordinator is the clause's subject and verb, never a filler.
    do {
      let words = ["when", "I", "mean", "best", "flight"]
      var actions: [CleanupV3Action] = [.keep, .deleteFiller, .deleteFiller, .keep, .keep]
      let restored = CleanupV3Safety.enforce(words: words, actions: &actions, paired: paired(5), terms: none)
      #expect(restored == 2)
      #expect(actions == [.keep, .keep, .keep, .keep, .keep])
    }
    // Punctuation after the subordinator leaves it a discourse filler.
    do {
      let words = ["when,", "I", "mean,", "best", "flight"]
      var actions: [CleanupV3Action] = [.keep, .deleteFiller, .deleteFiller, .keep, .keep]
      _ = CleanupV3Safety.enforce(words: words, actions: &actions, paired: paired(5), terms: none)
      #expect(actions == [.keep, .deleteFiller, .deleteFiller, .keep, .keep])
    }
    // A deletable filler "I mean" after an ordinary word still goes.
    do {
      let words = ["so", "I", "mean", "uh", "ship"]
      var actions: [CleanupV3Action] = [.keep, .deleteFiller, .deleteFiller, .deleteFiller, .keep]
      let restored = CleanupV3Safety.enforce(words: words, actions: &actions, paired: paired(5), terms: none)
      #expect(restored == 0)
      #expect(actions == [.keep, .deleteFiller, .deleteFiller, .deleteFiller, .keep])
    }
    // Right-context quotative "like" is kept; "was like super flaky" is not quotative.
    do {
      let words = ["it", "was", "like", "wow"]
      var actions: [CleanupV3Action] = [.keep, .keep, .deleteFiller, .keep]
      _ = CleanupV3Safety.enforce(words: words, actions: &actions, paired: paired(4), terms: none)
      #expect(actions == [.keep, .keep, .keep, .keep])

      let flaky = ["it", "was", "like", "super", "flaky"]
      var flakyActions: [CleanupV3Action] = [.keep, .keep, .deleteFiller, .keep, .keep]
      _ = CleanupV3Safety.enforce(words: flaky, actions: &flakyActions, paired: paired(5), terms: none)
      #expect(flakyActions == [.keep, .keep, .deleteFiller, .keep, .keep])
    }
    // Protected terms, digits and negations restore the whole proposed gap.
    do {
      let cases: [([String], Int)] = [
        (["the", "useState", "now"], 1),
        (["send", "42", "copies"], 1),
        (["do", "not", "ship"], 1),
      ]
      for (words, index) in cases {
        var actions: [CleanupV3Action] = [.keep, .deleteFiller, .keep]
        let terms = CleanupV3ProtectedTerms(["useState"])
        let restored = CleanupV3Safety.enforce(
          words: words,
          actions: &actions,
          paired: paired(3),
          terms: terms
        )
        #expect(restored == 1, "\(words)")
        #expect(actions[index] == .keep, "\(words)")
      }
    }
    // An all-delete line is restored.
    do {
      let words = ["um", "uh"]
      var actions: [CleanupV3Action] = [.deleteFiller, .deleteFiller]
      let restored = CleanupV3Safety.enforce(words: words, actions: &actions, paired: paired(2), terms: none)
      #expect(restored == 2)
      #expect(actions == [.keep, .keep])
    }
  }

  // MARK: - 5. ITN, 24-Hour Clocks, Split Ranges & Post Passes

  @Test func itn24HourClocksSplitRangesAndDeveloperPostPasses() {
    for (words, expected) in [
      (["twenty", "thirty", "hours"], "20:30"),
      (["twenty", "three", "thirty"], "23:30"),
      (["23", "59"], "23:59"),
      (["zero", "30"], "0:30"),
      (["18", "05"], "18:05"),
      (["18", "00"], "18:00"),
      (["seven", "thirty", "a.m."], "7:30 am"),
      (["seven", "thirty", "p.m."], "7:30 pm"),
    ] {
      #expect(CleanupV3ITN.number(words) == expected, "\(words)")
    }
    #expect(CleanupV3ITN.number(["twenty", "one"]) == "21")
    #expect(CleanupV3ITN.number(["twenty", "thirty", "pm"]) == nil)
    for yearWords in [["twenty", "twenty", "six"], ["nineteen", "forty", "five"], ["twenty", "twenty"]] {
      #expect(CleanupV3ITN.number(yearWords)?.contains(":") != true)
    }

    for (heard, want) in [
      ("Let's meet on Thursday at 2.30.", "Let's meet on Thursday at 2:30."),
      ("from 09 to\t08,  30", "from 09:00 to\t08:30"),
      ("from 10 to 12, 15 to 17, 30 local", "from 10:00 to 12:15 to 17, 30 local"),
      ("at 0000", "at 00:00"),
      ("before 1800?", "before 18:00?"),
      ("2030 your time", "20:30 your time"),
      ("between 0 through 23, 05 utc", "between 0:00 through 23:05 utc"),
    ] {
      #expect(CleanupV3Clock.formatText(heard) == want, "\(heard)")
    }
    for kept in [
      "in 2026",
      "by 2030",
      "since 1800",
      "port 1800",
      "at 1800 ms",
      "trading at 2.30 today",
      "Upgrade to version 2.30 today",
      "from 18 to 20, 30 people",
    ] {
      #expect(CleanupV3Clock.formatText(kept) == kept, "\(kept)")
    }

    let vocab = CleanupV3Post.CompoundVocabulary(terms: [
      "CloudSync", "stream-kit", "NaN", "gRPC", "GPT4", "iOS", "InAn", "OnA",
    ])
    #expect(
      vocab.join("Handle n a n in g rpc on i os with gpt 4 and Cloud sync on stream kit.") ==
        "Handle NaN in gRPC on iOS with GPT4 and CloudSync on stream-kit.")
    #expect(vocab.join("Wait in an hour and put it on a shelf.") == "Wait in an hour and put it on a shelf.")

    #expect(
      CleanupV3Post.finish("Hi Elena Morales, edit `src/rune_hud dot wgsl` on v two dot one and email Elena.morals at example dot com.")
        == "Hi Elena Morales, edit `src/rune_hud.wgsl` on v2.1 and email elena.morales@example.com.")
    for proseTrap in ["put a dot on it", "section two dot one of the doc", "Check billing.ts at github.com"] {
      #expect(CleanupV3Post.finish(proseTrap) == proseTrap, "\(proseTrap)")
    }
  }

  @Test func budgetSizesDeadlinesForWarmAndLoadingModels() {
    #expect(CleanupV3Budget.seconds(for: "um so we ship", loaded: false) == CleanupV3Budget.loadingCap)
    #expect(CleanupV3Budget.seconds(for: "um so we ship", loaded: true) == CleanupV3Budget.warmFirstWindow)
    let twoWindows = Array(repeating: "word", count: 301).joined(separator: " ")
    #expect(abs(CleanupV3Budget.seconds(for: twoWindows, loaded: true) - 0.600) < 1e-9)
    #expect(CleanupV3Budget.deadline(for: "um so we ship", loaded: true) == .milliseconds(350))
  }

  // MARK: - 6. Safe Zip Unpacker & Pinned Model Store

  struct PackedEntry {
    var name: Data
    var contents: Data
    var deflate: Bool = true
    var mode: UInt32 = CleanupV3Archive.regularFileMode | 0o644
    var declaredSize: UInt32?
    var crcOverride: UInt32?
    var flags: UInt16 = 0
  }

  static func rawDeflate(_ data: Data) throws -> Data {
    var stream = z_stream()
    let initRes = deflateInit2_(
      &stream,
      Z_DEFAULT_COMPRESSION,
      Z_DEFLATED,
      -MAX_WBITS,
      8,
      Z_DEFAULT_STRATEGY,
      ZLIB_VERSION,
      Int32(MemoryLayout<z_stream>.size)
    )
    #expect(initRes == Z_OK)
    defer { deflateEnd(&stream) }

    var out = Data()
    let chunkSize = 16 * 1024
    var buffer = [UInt8](repeating: 0, count: chunkSize)
    data.withUnsafeBytes { rawIn in
      stream.next_in = UnsafeMutablePointer<Bytef>(mutating: rawIn.bindMemory(to: Bytef.self).baseAddress)
      stream.avail_in = uInt(rawIn.count)
      var status: Int32 = Z_OK
      while status != Z_STREAM_END {
        var produced = 0
        buffer.withUnsafeMutableBufferPointer { outPtr in
          stream.next_out = outPtr.baseAddress
          stream.avail_out = uInt(chunkSize)
          status = zlib.deflate(&stream, Z_FINISH)
          produced = chunkSize - Int(stream.avail_out)
        }
        if produced > 0 {
          out.append(contentsOf: buffer[0..<produced])
        }
      }
    }
    return out
  }

  static func buildZip(_ entries: [PackedEntry]) throws -> Data {
    func appendLE16(_ v: UInt16, to d: inout Data) {
      d.append(UInt8(truncatingIfNeeded: v))
      d.append(UInt8(truncatingIfNeeded: v >> 8))
    }
    func appendLE32(_ v: UInt32, to d: inout Data) {
      d.append(UInt8(truncatingIfNeeded: v))
      d.append(UInt8(truncatingIfNeeded: v >> 8))
      d.append(UInt8(truncatingIfNeeded: v >> 16))
      d.append(UInt8(truncatingIfNeeded: v >> 24))
    }

    var out = Data()
    var directory = Data()
    for entry in entries {
      let packed = entry.deflate ? try rawDeflate(entry.contents) : entry.contents
      let crc = entry.crcOverride ?? CleanupV3Archive.computeCRC32(entry.contents)
      let size = entry.declaredSize ?? UInt32(entry.contents.count)
      let method = entry.deflate ? CleanupV3Archive.deflated : CleanupV3Archive.stored
      let offset = UInt32(out.count)

      var shared = Data()
      appendLE16(20, to: &shared)
      appendLE16(entry.flags, to: &shared)
      appendLE16(method, to: &shared)
      appendLE32(0, to: &shared)
      appendLE32(crc, to: &shared)
      appendLE32(UInt32(packed.count), to: &shared)
      appendLE32(size, to: &shared)
      appendLE16(UInt16(entry.name.count), to: &shared)
      appendLE16(0, to: &shared)

      appendLE32(CleanupV3Archive.localHeader, to: &out)
      out.append(shared)
      out.append(entry.name)
      out.append(packed)

      appendLE32(CleanupV3Archive.centralHeader, to: &directory)
      appendLE16((CleanupV3Archive.unixCreator << 8) | 20, to: &directory)
      directory.append(shared)
      appendLE16(0, to: &directory)
      appendLE16(0, to: &directory)
      appendLE16(0, to: &directory)
      appendLE32(entry.mode << 16, to: &directory)
      appendLE32(offset, to: &directory)
      directory.append(entry.name)
    }

    let cdStart = UInt32(out.count)
    out.append(directory)
    appendLE32(CleanupV3Archive.endOfCentral, to: &out)
    appendLE16(0, to: &out)
    appendLE16(0, to: &out)
    appendLE16(UInt16(entries.count), to: &out)
    appendLE16(UInt16(entries.count), to: &out)
    appendLE32(UInt32(directory.count), to: &out)
    appendLE32(cdStart, to: &out)
    appendLE16(0, to: &out)
    return out
  }

  @Test func safeZipUnpackerAndAtomicModelStoreInstallation() async throws {
    let scratch = try Self.tempDir("archive")
    defer { try? FileManager.default.removeItem(at: scratch) }

    let limits = CleanupV3Archive.Limits(entries: 16, bytes: 1 << 20)
    for badName in [
      "../evil",
      "cleanup-v3/../../evil",
      "cleanup-v3/./evil",
      "cleanup-v3//evil",
      "/tmp/evil",
      "cleanup-v3\\..\\evil",
      "other/evil",
      "cleanup-v3/nul\0byte",
    ] {
      #expect(CleanupV3Archive.pathUnder(badName, root: "cleanup-v3") == nil, "\(badName)")
    }

    // Reject symlink, encrypted entry, zip bomb, and CRC mismatch.
    let symlinkZip = try Self.buildZip([
      PackedEntry(name: Data("cleanup-v3/link".utf8), contents: Data("/etc/passwd".utf8), deflate: false, mode: 0o120_777),
    ])
    let bombZip = try Self.buildZip([
      PackedEntry(name: Data("cleanup-v3/bomb".utf8), contents: Data(repeating: 0, count: 20_000), declaredSize: 10),
    ])
    let crcZip = try Self.buildZip([
      PackedEntry(name: Data("cleanup-v3/file".utf8), contents: Data("weights".utf8), crcOverride: 1),
    ])
    for (idx, badData) in [symlinkZip, bombZip, crcZip].enumerated() {
      let zipURL = scratch.appendingPathComponent("bad-\(idx).zip")
      let outURL = scratch.appendingPathComponent("out-\(idx)", isDirectory: true)
      try badData.write(to: zipURL)
      try FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)
      #expect(throws: CleanupV3Archive.ArchiveError.self) {
        try CleanupV3Archive.unpack(
          archive: zipURL,
          destination: outURL,
          root: "cleanup-v3",
          limits: limits
        )
      }
    }

    // Resumable `.partial` install + `.pin` receipt + recursive weight-hash `.mlmodelc` invalidation.
    let tokJSON = try Self.tinyTokenizerJSON()
    let runJSON = Self.fixtureJSON(prefixTokens: true)
    let validZip = try Self.buildZip([
      PackedEntry(name: Data("cleanup-v3/".utf8), contents: Data(), deflate: false, mode: CleanupV3Archive.directoryMode | 0o755),
      PackedEntry(name: Data("cleanup-v3/tokenizer.json".utf8), contents: Data(tokJSON.utf8)),
      PackedEntry(name: Data("cleanup-v3/runtime.json".utf8), contents: Data(runJSON.utf8)),
      PackedEntry(
        name: Data("cleanup-v3/CleanupTaggerV3.mlpackage/".utf8),
        contents: Data(),
        deflate: false,
        mode: CleanupV3Archive.directoryMode | 0o755
      ),
      PackedEntry(
        name: Data("cleanup-v3/CleanupTaggerV3.mlpackage/Manifest.json".utf8),
        contents: Data("{\"v\":1}".utf8),
        deflate: false
      ),
      PackedEntry(
        name: Data("cleanup-v3/CleanupTaggerV3.mlpackage/weights.bin".utf8),
        contents: Data(repeating: 7, count: 4096)
      ),
    ])
    let sha = SHA256.hash(data: validZip).map { String(format: "%02x", $0) }.joined()
    let artifact = CleanupV3ModelStore.Artifact(
      tag: "model-cleanup-tagger-3",
      asset: "HexCleanupTagger-3-macos.zip",
      bytes: Int64(validZip.count),
      sha256: sha,
      root: "cleanup-v3",
      name: "HexCleanupTagger-3-macos"
    )
    let modelsDir = scratch.appendingPathComponent("models", isDirectory: true)
    let destination = modelsDir.appendingPathComponent("cleanup-v3", isDirectory: true)
    let isReady: (URL) -> Bool = {
      CleanupV3ModelStore.isInstalled(in: $0, requirePin: true, artifact: artifact)
    }

    // 1. Offline failure leaves `.partial` on disk and the install folder absent.
    struct OfflineError: Error {}
    await #expect(throws: OfflineError.self) {
      try await CleanupV3ModelStore.install(artifact: artifact, destination: destination, isReady: isReady) { partial in
        try validZip.prefix(64).write(to: partial)
        throw OfflineError()
      }
    }
    #expect(!CleanupV3ModelStore.isInstalled(in: destination, requirePin: true, artifact: artifact))
    #expect(CleanupV3ModelStore.fileSize(of: artifact.partialURL(destination: destination)) == 64)

    // 2. Resumed install sees the 64-byte `.partial`, completes, writes `.pin`, removes `.partial`.
    let installed = try await CleanupV3ModelStore.install(
      artifact: artifact,
      destination: destination,
      isReady: isReady
    ) { partial in
      #expect(CleanupV3ModelStore.fileSize(of: partial) == 64)
      try validZip.write(to: partial)
    }
    #expect(installed == destination)
    #expect(CleanupV3ModelStore.isInstalled(in: installed, requirePin: true, artifact: artifact))
    #expect(!FileManager.default.fileExists(atPath: artifact.partialURL(destination: destination).path))
    #expect(FileManager.default.fileExists(atPath: destination.appendingPathComponent(".pin").path))
    #expect(try String(contentsOf: destination.appendingPathComponent(".pin"), encoding: .utf8) == sha)

    // 3. Updating `weights.bin` alone (with identical `Manifest.json`) invalidates cached `.mlmodelc`.
    var compiles = 0
    let compileStub: ((URL, URL) throws -> Void) = { _, staging in
      compiles += 1
      try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
    }
    let firstCompiled = try CleanupV3ModelStore.resolveCompiledModelURL(in: installed, compile: compileStub)
    let cachedCompiled = try CleanupV3ModelStore.resolveCompiledModelURL(in: installed, compile: compileStub)
    #expect(firstCompiled == cachedCompiled)
    #expect(compiles == 1)

    try Data(repeating: 9, count: 4096).write(
      to: installed.appendingPathComponent("CleanupTaggerV3.mlpackage/weights.bin")
    )
    let secondCompiled = try CleanupV3ModelStore.resolveCompiledModelURL(in: installed, compile: compileStub)
    #expect(firstCompiled != secondCompiled)
    #expect(compiles == 2)
    #expect(!FileManager.default.fileExists(atPath: firstCompiled.path))
  }

  @Test func archiveWithAnotherDigestIsRejectedBeforeAnythingIsInstalled() async throws {
    let scratch = try Self.tempDir("checksum")
    defer { try? FileManager.default.removeItem(at: scratch) }

    let zip = try Self.buildZip([
      PackedEntry(name: Data("cleanup-v3/runtime.json".utf8), contents: Data(Self.fixtureJSON().utf8)),
      PackedEntry(name: Data("cleanup-v3/tokenizer.json".utf8), contents: Data(try Self.tinyTokenizerJSON().utf8)),
      PackedEntry(
        name: Data("cleanup-v3/CleanupTaggerV3.mlpackage/".utf8),
        contents: Data(),
        deflate: false,
        mode: CleanupV3Archive.directoryMode | 0o755
      ),
    ])
    let goodSHA = SHA256.hash(data: zip).map { String(format: "%02x", $0) }.joined()
    let wrongSHA = String(repeating: "0", count: 64)
    let artifact = CleanupV3ModelStore.Artifact(
      tag: "model-cleanup-tagger-3",
      asset: "HexCleanupTagger-3-macos.zip",
      bytes: Int64(zip.count),
      sha256: wrongSHA,
      root: "cleanup-v3",
      name: "HexCleanupTagger-3-macos"
    )
    let modelsDir = scratch.appendingPathComponent("models", isDirectory: true)
    let destination = modelsDir.appendingPathComponent("cleanup-v3", isDirectory: true)

    await #expect(throws: CleanupV3ModelStore.StoreError.checksumMismatch) {
      try await CleanupV3ModelStore.install(artifact: artifact, destination: destination) { partial in
        try zip.write(to: partial)
      }
    }
    #expect(!FileManager.default.fileExists(atPath: destination.path))
    #expect(CleanupV3ModelStore.fileSize(of: artifact.partialURL(destination: destination)) == nil)

    // The same archive with its real digest installs, so the rejection was the digest alone.
    let good = CleanupV3ModelStore.Artifact(
      tag: artifact.tag,
      asset: artifact.asset,
      bytes: artifact.bytes,
      sha256: goodSHA,
      root: artifact.root,
      name: artifact.name
    )
    let installed = try await CleanupV3ModelStore.install(artifact: good, destination: destination) { partial in
      try zip.write(to: partial)
    }
    #expect(CleanupV3ModelStore.isInstalled(in: installed, requirePin: true, artifact: good))
  }

  // MARK: - 7. Engine: Fail-Open, All-Delete Restore & Idle Unload

  struct StubBackend: CleanupV3WindowBackend {
    let emit: @Sendable ([Int32]) throws -> [[Float]]

    func heads(inputIDs: [Int32]) throws -> [[Float]] {
      try emit(inputIDs)
    }
  }

  struct StubBackendError: Error {}

  /// Flat five-head emissions choosing one action class for every position.
  static func flatHeads(
    count: Int,
    actionIndex: Int = 0,
    actionScore: Float = 20
  ) -> [[Float]] {
    let action = (0..<count).flatMap { _ -> [Float] in
      var row = [Float](repeating: 0, count: 15)
      row[actionIndex] = actionScore
      return row
    }
    let casing = (0..<count).flatMap { _ -> [Float] in
      var row = [Float](repeating: 0, count: 4)
      row[0] = 20
      return row
    }
    let span = (0..<count).flatMap { _ -> [Float] in
      var row = [Float](repeating: 0, count: 11)
      row[0] = 20
      return row
    }
    let zeros = [Float](repeating: 0, count: count * 64)
    return [action, zeros, zeros, casing, span]
  }

  static func engine(
    backend: StubBackend,
    idleInterval: Duration? = nil,
    timeSource: any CleanupV3TimeSource = CleanupV3SystemTimeSource()
  ) throws -> CleanupV3Engine {
    let bundle = CleanupV3Bundle.inMemory(
      tokenizer: try BpeTokenizer.fromJSON(Self.tinyTokenizerJSON()),
      config: try Self.testConfig(),
      backend: backend
    )
    return CleanupV3Engine(bundle: bundle, idleInterval: idleInterval, timeSource: timeSource)
  }

  @Test func engineFailsOpenOnDeadlineModelErrorAndMissingModel() async throws {
    let allKeep = StubBackend { ids in Self.flatHeads(count: ids.count) }

    // A deadline shorter than the model needs returns the original text with the reason.
    let slow = try Self.engine(backend: StubBackend { ids in
      Thread.sleep(forTimeInterval: 0.080)
      return Self.flatHeads(count: ids.count)
    })
    let timedOut = await slow.clean("Um, so we ship.", asr: .qwen3, deadline: .milliseconds(5))
    #expect(timedOut.text == "Um, so we ship.")
    #expect(timedOut.failure == .deadlineExpired)
    #expect(!timedOut.didChange)

    // A thrown backend error keeps the whole transcript.
    let failing = try Self.engine(backend: StubBackend { _ in throw StubBackendError() })
    let failed = await failing.clean("Um, so we ship.\nAnd again.", asr: .qwen3, deadline: .seconds(1))
    #expect(failed.text == "Um, so we ship.\nAnd again.")
    if case .model = failed.failure {} else {
      Issue.record("expected a model failure, got \(String(describing: failed.failure))")
    }

    // Non-finite head values are a failure, not output.
    let nan = try Self.engine(backend: StubBackend { ids in
      var heads = Self.flatHeads(count: ids.count)
      heads[0][0] = .nan
      return heads
    })
    let nanResult = await nan.clean("Um, so we ship.", asr: .qwen3, deadline: .seconds(1))
    #expect(nanResult.text == "Um, so we ship.")
    #expect(nanResult.failure != nil)

    // No model folder: fail open, never throw.
    let missing = CleanupV3Engine(modelDirectory: URL(fileURLWithPath: "/nonexistent/cleanup-v3"))
    #expect(!missing.isInstalled)
    let missingResult = await missing.clean("Um, so we ship.", asr: .qwen3, deadline: .seconds(1))
    #expect(missingResult.text == "Um, so we ship.")
    #expect(missingResult.failure == .notInstalled)

    // Installed but malformed: the folder passes the install check, the tokenizer does not parse.
    let scratch = try Self.tempDir("malformed")
    defer { try? FileManager.default.removeItem(at: scratch) }
    try Data("{}".utf8).write(to: scratch.appendingPathComponent(CleanupV3ModelStore.tokenizerName))
    try Data(Self.fixtureJSON().utf8).write(to: scratch.appendingPathComponent(CleanupV3ModelStore.runtimeName))
    try FileManager.default.createDirectory(
      at: scratch.appendingPathComponent(CleanupV3ModelStore.precompiledName),
      withIntermediateDirectories: true
    )
    try Data(CleanupV3ModelStore.pinned.sha256.utf8)
      .write(to: scratch.appendingPathComponent(CleanupV3ModelStore.pinName))
    #expect(CleanupV3ModelStore.isInstalled(in: scratch))
    let malformed = CleanupV3Engine(modelDirectory: scratch)
    let malformedResult = await malformed.clean("Um, so we ship.", asr: .qwen3, deadline: .seconds(1))
    #expect(malformedResult.text == "Um, so we ship.")
    if case .bundleInvalid = malformedResult.failure {} else {
      Issue.record("expected a bundle failure, got \(String(describing: malformedResult.failure))")
    }

    // An ordinary all-keep run leaves the transcript byte-identical.
    let plain = "  So—um—the “useState”\t\nNext line."
    let allKeepEngine = try Self.engine(backend: allKeep)
    let kept = await allKeepEngine.clean(plain, asr: .qwen3, deadline: .seconds(1))
    #expect(kept.failure == nil)
    #expect(kept.text == plain)
    #expect(!kept.didChange)
  }

  @Test func engineRestoresAnAllDeleteLine() async throws {
    // Every atom tagged S_FILLER: the whole line is deletable, so safety restores it.
    let engine = try Self.engine(backend: StubBackend { ids in
      Self.flatHeads(count: ids.count, actionIndex: 3)
    })
    let text = "Um, so we ship."
    let result = await engine.clean(text, asr: .qwen3, deadline: .seconds(1))
    #expect(result.failure == nil)
    #expect(result.text == text)

    // A protected term inside the same all-delete run is restored too, through the engine.
    let protectedText = "Refactor useState uh today."
    let protected = await engine.clean(
      protectedText,
      asr: .qwen3,
      protectedTerms: ["useState"],
      deadline: .seconds(1)
    )
    #expect(protected.failure == nil)
    #expect(protected.text == protectedText)
  }

  @Test func theVerbatimEngineNeverRewritesSurvivingWords() async throws {
    // Khuluma keeps ITN, clock, developer-token and vocabulary joins off: Khuluma's own
    // VocabCorrector, SpokenFormatting and SpokenTimeFormatting own those rewrites.
    let keepAll = StubBackend { ids in Self.flatHeads(count: ids.count) }
    let bundle = CleanupV3Bundle.inMemory(
      tokenizer: try BpeTokenizer.fromJSON(Self.tinyTokenizerJSON()),
      config: try Self.testConfig(),
      backend: keepAll
    )
    let verbatim = CleanupV3Engine(bundle: bundle, verbatim: true)
    let ported = CleanupV3Engine(bundle: bundle)
    let samples = [
      "It has a dot matrix style and my dot configs are here",
      "I was charging around 1200 actually in pounds",
      "Write to elena at example dot com about section two dot one",
    ]
    var portedRewrites = 0
    for sample in samples {
      let kept = await verbatim.clean(sample, asr: .qwen3, protectedTerms: ["matrix-style"], deadline: .seconds(1))
      #expect(kept.failure == nil)
      #expect(kept.text == sample)
      if await ported.clean(sample, asr: .qwen3, deadline: .seconds(1)).text != sample { portedRewrites += 1 }
    }
    #expect(portedRewrites > 0)
  }

  /// A time source the test advances by hand; `sleep` waits for the advance and respects
  /// cancellation, so idle sweeps are deterministic and leave no task behind.
  final class FakeTimeSource: CleanupV3TimeSource, @unchecked Sendable {
    private struct Waiter {
      let id: UUID
      let deadline: ContinuousClock.Instant
      let continuation: CheckedContinuation<Void, Never>
    }

    private let lock = NSLock()
    private var instant: ContinuousClock.Instant
    private var waiters: [Waiter] = []

    init() {
      self.instant = ContinuousClock.now
    }

    var now: ContinuousClock.Instant {
      lock.withLock { instant }
    }

    var waiterCount: Int {
      lock.withLock { waiters.count }
    }

    func sleep(for duration: Duration) async {
      let id = UUID()
      await withTaskCancellationHandler {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
          let arrived = lock.withLock { () -> Bool in
            if duration <= .zero {
              instant = instant.advanced(by: duration)
              return true
            }
            waiters.append(Waiter(id: id, deadline: instant.advanced(by: duration), continuation: continuation))
            return false
          }
          if arrived {
            continuation.resume()
          }
        }
      } onCancel: {
        let continuation = self.lock.withLock { () -> CheckedContinuation<Void, Never>? in
          guard let index = self.waiters.firstIndex(where: { $0.id == id }) else { return nil }
          return self.waiters.remove(at: index).continuation
        }
        continuation?.resume()
      }
    }

    /// Moves the clock and wakes every sleeper whose deadline has arrived.
    func advance(by duration: Duration) {
      let ready: [CheckedContinuation<Void, Never>] = lock.withLock {
        instant = instant.advanced(by: duration)
        var ready: [CheckedContinuation<Void, Never>] = []
        waiters.removeAll { waiter in
          guard waiter.deadline <= instant else { return false }
          ready.append(waiter.continuation)
          return true
        }
        return ready
      }
      for continuation in ready {
        continuation.resume()
      }
    }

    func cancelAll() {
      let all = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
        let all = waiters.map(\.continuation)
        waiters = []
        return all
      }
      for continuation in all {
        continuation.resume()
      }
    }
  }

  static func waitUntil(
    _ what: String,
    timeout: Duration = .seconds(5),
    _ condition: @Sendable () async -> Bool
  ) async throws {
    let deadline = ContinuousClock.now.advanced(by: timeout)
    while ContinuousClock.now < deadline {
      if await condition() { return }
      try await Task.sleep(for: .milliseconds(2))
    }
    Issue.record("timed out waiting for \(what)")
  }

  @Test func idleIntervalReleasesTheModelFromMemory() async throws {
    let time = FakeTimeSource()
    let engine = try Self.engine(
      backend: StubBackend { ids in Self.flatHeads(count: ids.count) },
      idleInterval: .seconds(5),
      timeSource: time
    )
    defer { time.cancelAll() }

    #expect(await engine.load() == nil)
    #expect(engine.isLoaded)
    try await Self.waitUntil("the idle sweep to start") { time.waiterCount > 0 }

    // One interval without a request releases the weights.
    time.advance(by: .seconds(5))
    try await Self.waitUntil("the model to unload") { !engine.isLoaded }

    // A later request reloads on demand, and unload is explicit too.
    let result = await engine.clean("Um, so we ship.", asr: .qwen3, deadline: .seconds(1))
    #expect(result.failure == nil)
    #expect(engine.isLoaded)
    engine.unload()
    try await Self.waitUntil("an explicit unload") { !engine.isLoaded }
  }

  @Test func everyEngineFailureCasePassesThroughUnchanged() {
    let cases: [CleanupV3Failure] = [
      .notInstalled, .bundleInvalid("x"), .deadlineExpired, .cancelled, .model("y"),
    ]
    for failure in cases {
      #expect(CleanupV3Engine.failure(for: failure) == failure)
    }
  }

  // MARK: - 8. Opt-in: the real pinned bundle

  /// Opt-in end-to-end install of the pinned release archive:
  /// `KHULUMA_CLEANUP_V3_ZIP=<HexCleanupTagger-3-macos.zip>`. Checks the pinned size and digest,
  /// safe unpacking, the `.pin` receipt, and that the package compiles into its cached
  /// `.mlmodelc`.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["KHULUMA_CLEANUP_V3_ZIP"] != nil))
  func realArchiveInstallsAndCompilesIntoAFreshFolder() async throws {
    let zip = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["KHULUMA_CLEANUP_V3_ZIP"]))
    let scratch = try Self.tempDir("release")
    defer { try? FileManager.default.removeItem(at: scratch) }
    let destination = scratch.appendingPathComponent("models/cleanup-v3", isDirectory: true)

    let installed = try await CleanupV3ModelStore.install(destination: destination) { partial in
      try FileManager.default.copyItem(at: zip, to: partial)
    }
    #expect(installed == destination)
    #expect(CleanupV3ModelStore.isInstalled(in: installed))
    #expect(!FileManager.default.fileExists(atPath: CleanupV3ModelStore.pinned.partialURL(destination: destination).path))

    let started = ContinuousClock.now
    let compiled = try CleanupV3ModelStore.resolveCompiledModelURL(in: installed)
    let compileTime = ContinuousClock.now - started
    #expect(compiled.lastPathComponent.hasPrefix("CleanupTaggerV3."))
    #expect(compiled.lastPathComponent.hasSuffix(".mlmodelc"))
    // A second lookup reuses the compiled copy instead of compiling again.
    let again = ContinuousClock.now
    #expect(try CleanupV3ModelStore.resolveCompiledModelURL(in: installed) == compiled)
    print("CLEANUP-V3 install+compile \(compileTime), cached lookup \(ContinuousClock.now - again)")
  }

  /// Opt-in end-to-end check against a real installed bundle:
  /// `KHULUMA_CLEANUP_V3_DIR=<folder with runtime.json, tokenizer.json and CleanupTaggerV3.mlpackage>`.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["KHULUMA_CLEANUP_V3_DIR"] != nil))
  func realBundleLoadsAndCleansATranscript() async throws {
    let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["KHULUMA_CLEANUP_V3_DIR"]))
    let engine = CleanupV3Engine(modelDirectory: directory, idleInterval: nil)
    #expect(engine.isInstalled)

    let coldStarted = ContinuousClock.now
    let loaded = await engine.load()
    let coldLoad = ContinuousClock.now - coldStarted
    print("CLEANUP-V3 cold load \(coldLoad) failure=\(String(describing: loaded))")
    #expect(loaded == nil)

    let transcript = "Um, so I was going to send the notes at two thirty, actually let's meet tomorrow."
    let warmStarted = ContinuousClock.now
    let result = await engine.clean(
      transcript,
      asr: .qwen3,
      protectedTerms: ["useState"],
      style: .prose,
      deadline: .seconds(5)
    )
    let elapsed = ContinuousClock.now - warmStarted
    #expect(result.failure == nil)
    #expect(!result.text.lowercased().contains("um,"))
    #expect(!result.text.isEmpty)
    print("CLEANUP-V3 warm clean \(elapsed) -> \(result.text)")
    print("CLEANUP-V3 model kept=\(engine.isLoaded)")

    let protected = await engine.clean(
      "Refactor the useState hook, uh, today.",
      asr: .qwen3,
      protectedTerms: ["useState"],
      style: .prose,
      deadline: .seconds(5)
    )
    #expect(protected.failure == nil)
    #expect(protected.text.contains("useState"))

    // A paragraph long enough for several windows, for the wiring track's timing.
    let paragraph = Array(repeating: "Um, so we can, uh, ship the notes at two thirty.", count: 30)
      .joined(separator: " ")
    let longStarted = ContinuousClock.now
    let long = await engine.clean(paragraph, asr: .parakeet, deadline: .seconds(5))
    #expect(long.failure == nil)
    print("CLEANUP-V3 warm clean \(paragraph.count) chars / parakeet \(ContinuousClock.now - longStarted)")
    engine.unload()
  }
}
