import Accelerate
import FluidAudio
import Foundation
import Testing
@testable import KhulumaDaemonKit

/// Which model a daemon request names, and the Cohere prompt language it
/// carries. No model is loaded here: these are the pure decisions the engine
/// makes before it touches FluidAudio.
struct CohereEngineTests {
  @Test func parsesKnownModelVersions() throws {
    #expect(try ASREngine.parseModelVersion("v2") == .parakeet(.v2))
    #expect(try ASREngine.parseModelVersion("v3") == .parakeet(.v3))
    #expect(try ASREngine.parseModelVersion("cohere-2-nano") == .cohereNano)
    // Case and stray whitespace from a hand-written request don't matter.
    #expect(try ASREngine.parseModelVersion(" V3 ") == .parakeet(.v3))
    #expect(try ASREngine.parseModelVersion("Cohere-2-Nano") == .cohereNano)
  }

  @Test func fastEnglishHasItsOwnModelKind() throws {
    let fast = DaemonInfo.fastNanoVersion
    #expect(try ASREngine.parseModelVersion(fast) == .fastNano)
    #expect(try ASREngine.parseModelVersion("ultra") == .parakeet(.ultra))
    #expect(try ASREngine.parseModelVersion(" Cohere-2-Nano-Fast ") == .fastNano)
    #expect(DaemonInfo.engineName(forModelVersion: fast) == DaemonInfo.cohereEngineName)
    #expect(DaemonInfo.modelName(forModelVersion: fast, path: "/Speech-v1") == DaemonInfo.fastNanoName)
  }

  @Test func fastRequestsCannotSelectMultilingualNano() async throws {
    let engine = ASREngine(useCompactDecoder: true)
    let path = FileManager.default.temporaryDirectory.appendingPathComponent("q8")
    for lang: String? in [nil, "auto", "fr", "zu", "", "english"] {
      do {
        _ = try await engine.transcribe(audioURL: path, modelURL: path,
                                        modelVersion: DaemonInfo.fastNanoVersion, language: lang)
        Issue.record("unexpected Fast recognition")
      } catch let error as DaemonServiceError {
        #expect(error.errorCode == "invalid_request")
      }
    }
    #expect(engine.loadedModel == nil)
  }

  @Test func ultraRequiresBothRealSilenceAndTheKnownPad() {
    let speech = [Float](repeating: 0.25, count: 16_000)
    let pad = [Float](repeating: 0, count: 8_000)
    #expect(!ShortUltra.hasQuietEnding(speech))
    #expect(!ShortUltra.hasQuietEnding(speech + pad))
    #expect(!ShortUltra.hasQuietEnding(pad + pad))
    #expect(!ShortUltra.hasQuietEnding(speech + [Float](repeating: 0, count: 320) + pad))
    #expect(ShortUltra.hasQuietEnding(speech + [Float](repeating: 0, count: 1_280) + pad))
    #expect(ShortUltra.bucket(samples: 76_000) == 63)
    #expect(ShortUltra.bucket(samples: 76_001) == 126)
    #expect(ShortUltra.bucket(samples: 156_000) == 126)
    #expect(ShortUltra.bucket(samples: 156_001) == nil)
  }

  @Test func rejectsUnknownModelVersions() {
    for raw in ["", "v1", "v4", "cohere", "cohere-2", "parakeet", "whisper"] {
      #expect(throws: DaemonServiceError.self, "\(raw)") {
        try ASREngine.parseModelVersion(raw)
      }
    }
  }

  @Test func cohereLanguageMapsCodesAndFallsBackToDetection() {
    // Every language Cohere 2.0 Nano recognises is passed through as the
    // prompt's language.
    for language in CohereAsrConfig.Language.allCases {
      #expect(ASREngine.cohereLanguage(language.rawValue) == language, "\(language.rawValue)")
    }
    // Missing, "auto" and anything the model doesn't know detect instead.
    #expect(ASREngine.cohereLanguage(nil) == nil)
    #expect(ASREngine.cohereLanguage("") == nil)
    #expect(ASREngine.cohereLanguage("auto") == nil)
    #expect(ASREngine.cohereLanguage("AUTO") == nil)
    #expect(ASREngine.cohereLanguage("zu") == nil)
    #expect(ASREngine.cohereLanguage("english") == nil)
    // Case and whitespace are ignored, as in the settings' own codes.
    #expect(ASREngine.cohereLanguage(" FR ")?.rawValue == "fr")
  }

  /// The app's own picker offers the same 14 languages the model understands.
  @Test func modelHasFourteenLanguages() {
    #expect(CohereAsrConfig.Language.allCases.map(\.rawValue).sorted()
            == ["ar", "de", "el", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt", "vi", "zh"])
  }

  /// A folder without the `q8/` export's files is reported as an invalid
  /// model path rather than handed to FluidAudio.
  @Test func cohereFolderMustHoldTheExportsFiles() async throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("cohere-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    #expect(!ASREngine.cohereFilesExist(at: root))

    for name in ModelNames.CohereTranscribe.requiredModels where name.hasSuffix(".mlmodelc") {
      try FileManager.default.createDirectory(
        at: root.appendingPathComponent(name), withIntermediateDirectories: true)
    }
    #expect(!ASREngine.cohereFilesExist(at: root), "the vocabulary is missing")

    try Data("{}".utf8).write(to: root.appendingPathComponent(ModelNames.CohereTranscribe.vocab))
    #expect(ASREngine.cohereFilesExist(at: root))
    let engine = ASREngine(useCompactDecoder: true)
    do {
      _ = try await engine.warmup(modelURL: root, modelVersion: DaemonInfo.fastNanoVersion)
      Issue.record("Fast accepted the standard Nano directory")
    } catch let error as DaemonServiceError {
      #expect(error.errorCode == "model_path_invalid")
    }
    #expect(engine.loadedModel == nil)
  }

  /// The daemon names the engine that ran, so a take log or a `--format json`
  /// line is not labelled `swift_parakeet` after a Cohere take.
  @Test func engineNameFollowsTheModelVersion() {
    #expect(DaemonInfo.engineName(forModelVersion: "v3") == "swift_parakeet")
    #expect(DaemonInfo.engineName(forModelVersion: "v2") == "swift_parakeet")
    #expect(DaemonInfo.engineName(forModelVersion: nil) == "swift_parakeet")
    #expect(DaemonInfo.engineName(forModelVersion: "cohere-2-nano") == "swift_cohere")
    // Stray whitespace and case read as the same version, as in the engine.
    #expect(DaemonInfo.engineName(forModelVersion: " Cohere-2-Nano ") == "swift_cohere")
  }

  /// Cohere's cache folder is only `q8`, which says nothing in a transcript
  /// JSON line or the take log: output names the model instead.
  @Test func modelNameIsReadableForEveryModel() {
    #expect(DaemonInfo.modelName(forModelVersion: "cohere-2-nano", path: "/models/cohere-transcribe-2.0-nano/q8")
            == "cohere-transcribe-2.0-nano")
    #expect(DaemonInfo.modelName(forModelVersion: " Cohere-2-Nano ", path: "/m/q8")
            == "cohere-transcribe-2.0-nano")
    // Parakeet keeps reporting its cache folder, exactly as before.
    #expect(DaemonInfo.modelName(forModelVersion: "v3", path: "/models/parakeet-tdt-0.6b-v3")
            == "parakeet-tdt-0.6b-v3")
    #expect(DaemonInfo.modelName(forModelVersion: nil, path: "/m/parakeet-tdt-0.6b-v3")
            == "parakeet-tdt-0.6b-v3")
  }

  /// A Cohere request whose model folder doesn't exist is refused with the
  /// wire protocol's own error, and leaves the engine empty.
  @Test func warmupRejectsAnEmptyModelFolder() async {
    let engine = ASREngine()
    let missing = FileManager.default.temporaryDirectory
      .appendingPathComponent("cohere-missing-\(UUID().uuidString)", isDirectory: true)
    do {
      _ = try await engine.warmup(modelURL: missing, modelVersion: "cohere-2-nano")
      Issue.record("expected a model path failure")
    } catch let error as DaemonServiceError {
      #expect(error.errorCode == "model_path_invalid")
    } catch {
      Issue.record("unexpected error: \(error)")
    }
    #expect(engine.loadedModel == nil)
  }

  @Test func warmupRejectsAnUnknownVersionBeforeTouchingTheDisk() async {
    let engine = ASREngine()
    do {
      _ = try await engine.warmup(modelURL: URL(fileURLWithPath: "/nope"), modelVersion: "v9")
      Issue.record("expected an unsupported version")
    } catch let error as DaemonServiceError {
      #expect(error.errorCode == "unsupported_model_version")
    } catch {
      Issue.record("unexpected error: \(error)")
    }
  }

  /// Vectorized sparse mel frontend must match FluidAudio's reference
  /// `CohereMelSpectrogram` across broadband speech-like audio, 1-frame audio,
  /// pure silence, and too-short inputs.
  @Test func fastMelMatchesFluidAudioReference() {
    let reference = CohereMelSpectrogram()
    let fast = CohereMelFrontend()
    let nMels = CohereMelFrontend.nMels
    let fixedFrames = CohereMelFrontend.fixedFrames
    var dest = [Float](repeating: -999, count: nMels * fixedFrames)

    func checkParity(_ audio: [Float], tolerance: Float, label: String) {
      let refOut = reference.compute(audio: audio)
      let (refPadded, refLen) = CohereMelSpectrogram.padOrTruncate(
        mel: refOut.mel, validFrames: refOut.validFrames, fixedFrames: fixedFrames)
      let fastLen = dest.withUnsafeMutableBufferPointer { buf in
        fast.computeInto(audio: audio, dest: buf.baseAddress!)
      }
      #expect(fastLen == refLen, "\(label): featureLength mismatch")
      var maxDiff: Float = 0
      for m in 0..<nMels {
        let row = refPadded[m]
        let base = m * fixedFrames
        for f in 0..<fixedFrames {
          maxDiff = max(maxDiff, abs(row[f] - dest[base + f]))
        }
      }
      #expect(maxDiff < tolerance, "\(label): maxDiff=\(maxDiff)")
    }

    // Broadband speech-like signal (multi-tone + deterministic low-level dither
    // so every mel bin has realistic non-zero variance rather than 0 / 1e-5).
    var state: UInt64 = 0x1234_5678_9ABC_DEF0
    let speech = (0..<24_000).map { i -> Float in
      state = state &* 6364136223846793005 &+ 1442695040888963407
      let dither = (Float(state >> 40) / Float(1 << 24) - 0.5) * 0.01
      let t = Float(i) / 16_000
      return 0.3 * sin(2 * .pi * 220 * t) + 0.15 * sin(2 * .pi * 1320 * t)
        + 0.05 * cos(2 * .pi * 3100 * t) + dither
    }
    checkParity(speech, tolerance: 1.5e-4, label: "speech-1.5s")
    checkParity(Array(speech.prefix(200)), tolerance: 1.5e-4, label: "one-frame")

    // Pure silence has zero variance across every mel bin, so 1 ULP of FP32
    // summation order in CMVN divides by 1e-5; verify finite near-zero valid
    // frames and exact-zero trailing pad.
    let silenceLen = dest.withUnsafeMutableBufferPointer { buf in
      fast.computeInto(audio: [Float](repeating: 0, count: 16_000), dest: buf.baseAddress!)
    }
    #expect(silenceLen == 100)
    for m in 0..<nMels {
      let base = m * fixedFrames
      for f in 0..<silenceLen {
        #expect(dest[base + f].isFinite && abs(dest[base + f]) < 0.25)
      }
      for f in silenceLen..<fixedFrames {
        #expect(dest[base + f] == 0)
      }
    }

    let zeroLen = dest.withUnsafeMutableBufferPointer { buf in
      fast.computeInto(audio: Array(speech.prefix(100)), dest: buf.baseAddress!)
    }
    #expect(zeroLen == 0)
    #expect(dest.allSatisfy { $0 == 0 })
  }

  /// Fast 16 kHz mono PCM16 WAV reader must match `AudioConverter` bit-for-bit
  /// (including extra chunks such as `FLLR`/odd-sized `JUNK`) and return nil
  /// for every non-matching or malformed input so the caller falls back safely.
  @Test func fastWavReaderMatchesAudioConverterAndFallsBackOnOtherFormats() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("cohere-wav-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    func le16(_ v: UInt16) -> Data { var x = v.littleEndian; return Data(bytes: &x, count: 2) }
    func le32(_ v: UInt32) -> Data { var x = v.littleEndian; return Data(bytes: &x, count: 4) }

    func makeWAV(
      audioFormat: UInt16 = 1, channels: UInt16 = 1, sampleRate: UInt32 = 16_000,
      bitsPerSample: UInt16 = 16, extraChunk: Data = Data(), pcm: [Int16]
    ) -> Data {
      let blockAlign = channels * (bitsPerSample / 8)
      let byteRate = sampleRate * UInt32(blockAlign)
      var pcmData = Data(capacity: pcm.count * 2)
      for s in pcm { pcmData.append(le16(UInt16(bitPattern: s))) }
      var body = Data()
      body.append(contentsOf: "WAVE".utf8)
      body.append(contentsOf: "fmt ".utf8)
      body.append(le32(16))
      body.append(le16(audioFormat))
      body.append(le16(channels))
      body.append(le32(sampleRate))
      body.append(le32(byteRate))
      body.append(le16(blockAlign))
      body.append(le16(bitsPerSample))
      body.append(extraChunk)
      body.append(contentsOf: "data".utf8)
      body.append(le32(UInt32(pcmData.count)))
      body.append(pcmData)
      var riff = Data()
      riff.append(contentsOf: "RIFF".utf8)
      riff.append(le32(UInt32(body.count)))
      riff.append(body)
      return riff
    }

    let pcm: [Int16] = [0, 1, -1, 16_384, -16_384, 32_767, -32_768, 12_345, -23_456]

    let standardURL = dir.appendingPathComponent("standard.wav")
    try makeWAV(pcm: pcm).write(to: standardURL)
    let direct = try #require(CohereNanoRunner.fastReadPCM16Mono16kWAV(standardURL))
    let converted = try AudioConverter().resampleAudioFile(standardURL)
    #expect(direct == converted)

    // Never accept just the first audio block of a multipart file.
    var multipart = makeWAV(pcm: pcm)
    multipart.append(contentsOf: "data".utf8)
    multipart.append(le32(2))
    multipart.append(le16(1))
    multipart.replaceSubrange(4..<8, with: le32(UInt32(multipart.count - 8)))
    try multipart.write(to: standardURL)
    #expect(CohereNanoRunner.fastReadPCM16Mono16kWAV(standardURL) == nil)

    var junk = Data("JUNK".utf8)
    junk.append(le32(3))
    junk.append(contentsOf: [0x01, 0x02, 0x03, 0x00])  // 3 bytes + 1 pad byte
    let extraURL = dir.appendingPathComponent("extra.wav")
    try makeWAV(extraChunk: junk, pcm: pcm).write(to: extraURL)
    #expect(CohereNanoRunner.fastReadPCM16Mono16kWAV(extraURL) == converted)

    let stereoURL = dir.appendingPathComponent("stereo.wav")
    try makeWAV(channels: 2, pcm: pcm + [0]).write(to: stereoURL)
    #expect(CohereNanoRunner.fastReadPCM16Mono16kWAV(stereoURL) == nil)

    let rate48kURL = dir.appendingPathComponent("48k.wav")
    try makeWAV(sampleRate: 48_000, pcm: pcm).write(to: rate48kURL)
    #expect(CohereNanoRunner.fastReadPCM16Mono16kWAV(rate48kURL) == nil)

    let floatURL = dir.appendingPathComponent("float.wav")
    try makeWAV(audioFormat: 3, bitsPerSample: 32, pcm: pcm + pcm).write(to: floatURL)
    #expect(CohereNanoRunner.fastReadPCM16Mono16kWAV(floatURL) == nil)

    var truncated = makeWAV(pcm: pcm)
    truncated.removeLast(4)
    let truncURL = dir.appendingPathComponent("truncated.wav")
    try truncated.write(to: truncURL)
    #expect(CohereNanoRunner.fastReadPCM16Mono16kWAV(truncURL) == nil)

    let garbageURL = dir.appendingPathComponent("garbage.bin")
    try Data("not a wav file at all, just plain bytes to reject".utf8).write(to: garbageURL)
    #expect(CohereNanoRunner.fastReadPCM16Mono16kWAV(garbageURL) == nil)
  }

  @Test func repeatedPhraseOutsideOverlapDoesNotHideExactBoundary() {
    let repeated = [10, 11, 12, 13, 14]
    let boundary = [21, 22, 23, 24]
    let prefix = repeated + boundary
    let suffix = boundary + repeated
    #expect(CohereNanoRunner.mergeTokenStreams(prefix: prefix, suffix: suffix, windowTokens: 9)
      == prefix + repeated)
    let vocabulary = [10: "▁a", 11: "▁different", 12: "▁longer", 13: "▁repeated", 14: "▁phrase",
                      21: "▁control", 22: "▁ends", 23: "▁the", 24: "▁section.", 25: "▁Control"]
    let capitalized = [25, 22, 23, 24] + repeated
    #expect(CohereNanoRunner.mergeTokenStreams(prefix: prefix, suffix: capitalized,
                                                vocabulary: vocabulary, windowTokens: 9) == prefix + repeated)
    var splitWord = vocabulary
    splitWord[21] = "control"
    #expect(CohereNanoRunner.mergeTokenStreams(prefix: prefix, suffix: capitalized,
                                                vocabulary: splitWord, windowTokens: 9) == prefix + capitalized)
    let unrelated = [31, 32, 33, 34] + repeated
    #expect(CohereNanoRunner.mergeTokenStreams(prefix: prefix, suffix: unrelated, windowTokens: 9)
      == prefix + unrelated)
  }

  @Test func longFormMergePauseChunksAndDetokenizeMatchExpectedBehavior() {
    let merged = CohereNanoRunner.mergeTokenStreams(
      prefix: [10, 11, 12, 13, 14, 15, 16],
      suffix: [13, 14, 15, 16, 17, 18])
    #expect(merged == [10, 11, 12, 13, 14, 15, 16, 17, 18])
    #expect(CohereNanoRunner.mergeTokenStreams(prefix: [10, 11, 12], suffix: [11, 12, 13])
            == [10, 11, 12, 11, 12, 13])

    var audio = [Float](repeating: 0.5, count: 30 * 16_000)
    for i in (14 * 16_000)..<(15 * 16_000) { audio[i] = 0.0 }
    let chunks = CohereNanoRunner.pauseAlignedChunks(
      audio, maxChunkSamples: 20 * 16_000, searchSamples: 10 * 16_000, windowSamples: 1_600)
    #expect(chunks.count == 2)
    #expect(chunks[0].upperBound >= 14 * 16_000 && chunks[0].upperBound < 15 * 16_000)
    #expect(chunks[1].lowerBound == chunks[0].upperBound && chunks[1].upperBound == audio.count)

    let vocab: [Int: String] = [
      3: "<|endoftext|>",
      10: "\u{2581}caf",
      11: "<0xC3>",
      12: "<0xA9>",
      13: "<|en|>",
      14: "\u{2581}ok",
    ]
    #expect(CohereNanoRunner.convertTokensToText([10, 11, 12, 13, 14, 3], vocabulary: vocab) == "café ok")
  }
}
