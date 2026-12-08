import FluidAudio
import Foundation
import Testing
@testable import KhulumaDaemonKit

/// Which model a daemon request names, and the Cohere prompt language it
/// carries. No model is loaded here: these are the pure decisions the engine
/// makes before it touches FluidAudio.
struct CohereEngineTests {
  @Test func parsesTheThreeKnownModelVersions() throws {
    #expect(try ASREngine.parseModelVersion("v2") == .parakeet(.v2))
    #expect(try ASREngine.parseModelVersion("v3") == .parakeet(.v3))
    #expect(try ASREngine.parseModelVersion("cohere-2-nano") == .cohereNano)
    // Case and stray whitespace from a hand-written request don't matter.
    #expect(try ASREngine.parseModelVersion(" V3 ") == .parakeet(.v3))
    #expect(try ASREngine.parseModelVersion("Cohere-2-Nano") == .cohereNano)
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
  @Test func cohereFolderMustHoldTheExportsFiles() throws {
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
}
