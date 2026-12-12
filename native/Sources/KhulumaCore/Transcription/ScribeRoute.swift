import Foundation

/// A take through ElevenLabs Scribe: the take's WAV, the
/// transport, then the same cleanup as Parakeet takes. Delivery and
/// persistence stay with the app, which fills in what only it knows.
public struct ScribeRoute: Sendable {
  public enum Outcome: Equatable, Sendable {
    /// Cleaned text to deliver. `record` is the take so far (not delivered).
    case text(String, TakeRecord)
    /// Nothing to say after cleanup; `record` is the no-speech record.
    case noSpeech(TakeRecord)
    /// The take is kept and nothing is counted: the CLI's wording, no record.
    case failed(String)
  }

  public let client: ScribeClient
  public let cleanup: CleanupSettings
  public let language: String
  public let tagAudioEvents: Bool
  /// Keep the WAV for the `[debug] keep_logs` archive (the recorder removes it).
  public let keepWAV: Bool
  public let directory: URL
  /// Smart cleanup's local tagger for a Scribe take, or nil when it is off.
  public let tagger: CleanupTaggerStep?
  /// What the tagger did, for the take log (called on the route's own thread).
  public var onTagger: @Sendable (CleanupTaggerReport) -> Void = { _ in }

  public init(client: ScribeClient = ScribeClient(), cleanup: CleanupSettings, language: String,
              tagAudioEvents: Bool = true, keepWAV: Bool = false, directory: URL = AppRuntimePaths.temporary,
              tagger: CleanupTaggerStep? = nil) {
    self.client = client
    self.cleanup = cleanup
    self.language = language
    self.tagAudioEvents = tagAudioEvents
    self.keepWAV = keepWAV
    self.directory = directory
    self.tagger = tagger
  }

  /// `status` is "ok" for a live take and "recovered" for a saved one.
  public func run(samples: [Float], takeId: String, status: String = "ok", app: String?, recordMs: Int,
                  startupMs: Int, startedAtMs: Int?, resolveCleanup: (() -> CleanupSettings)? = nil,
                  onTranscript: (String) -> Void = { _ in }) -> Outcome {
    let startedAt = Self.nowMs()
    let wav = directory.appendingPathComponent("khuluma-\(UUID().uuidString).wav")
    guard FileManager.default.createFile(atPath: wav.path, contents: WAVEncoder.encode(samples: samples),
                                         attributes: [.posixPermissions: 0o600]) else {
      return .failed(ScribeClient.Failure.fileMissing.localizedDescription)
    }
    var keep = false
    defer { if !keep { try? FileManager.default.removeItem(at: wav) } }

    let transcript: String
    let speechMs: Int?
    do {
      let answer = try client.transcribeMeasured(wav: wav, language: language, tagAudioEvents: tagAudioEvents)
      transcript = PerlText.bashCapture(answer.text)
      speechMs = answer.speechMs
    } catch let failure as ScribeClient.Failure {
      return .failed(failure.localizedDescription)
    } catch {
      return .failed(ScribeClient.Failure.couldNotComplete.localizedDescription)
    }
    let transcribedAt = Self.nowMs()
    onTranscript(transcript)

    var record = TakeRecord(takeId: takeId, status: status, delivered: false)
    record.app = app
    record.model = ScribeClient.model
    record.recordMs = recordMs
    record.speechMs = speechMs.map { min($0, recordMs) }
    record.startupMs = startupMs
    record.startedAtMs = startedAtMs
    record.captureWavMs = AudioPrep.ffprobeDurationMs(sampleCount: samples.count)
    record.captureWavBytes = 44 + 2 * samples.count
    record.transcribeMs = Int(transcribedAt - startedAt)
    if keepWAV { keep = true; record.wavPath = wav.path }

    // Live dictation resolves its target after the network wait. Recovered takes use global settings.
    let cleanup = resolveCleanup?() ?? self.cleanup
    let tagged = TextPipeline(settings: cleanup, tagger: tagger).processTagging(transcript: transcript)
    onTagger(tagged.tagger)
    let outcome = tagged.formatted(cleanup)
    record.cleanMs = Int(Self.nowMs() - transcribedAt)
    switch outcome {
    case .noSpeech:
      record.status = "no_speech"
      return .noSpeech(record)
    case .text(let raw, let text):
      record.rawText = raw
      record.text = text
      return .text(text, record)
    }
  }

  private static func nowMs() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000 }
}
