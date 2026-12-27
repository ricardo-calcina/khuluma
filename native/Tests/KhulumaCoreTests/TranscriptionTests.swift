import Darwin
import Foundation
import Testing
import KhulumaTestSupport
@testable import KhulumaCore
import KhulumaDaemonKit

struct AudioPrepTests {
  @Test func padsTheTailThenToOneSecond() {
    let pcm = [Int16](repeating: 7, count: 20_000)
    let padded = AudioPrep.padded(pcm, tailPadMs: 500)
    #expect(padded.count == 28_000)
    #expect(Array(padded.prefix(20_000)) == pcm)
    #expect(padded.suffix(8_000).allSatisfy { $0 == 0 })
    // New in 3b: sub-second takes reach FluidAudio's 1 s minimum.
    #expect(AudioPrep.padded([1, 2, 3], tailPadMs: 500).count == 16_000)
    #expect(AudioPrep.padded([1, 2, 3], tailPadMs: 0).count == 16_000)
    #expect(AudioPrep.padded(pcm, tailPadMs: 10).count == 20_160)
  }

  @Test func durationRoundsLikeFfprobeAndAwk() {
    // ffprobe prints 15.812500 for 253000 samples; awk "%.0f" rounds half to even.
    #expect(AudioPrep.ffprobeDurationMs(sampleCount: 253_000) == 15_812)
    #expect(AudioPrep.ffprobeDurationMs(sampleCount: 199_999) == 12_500)
    #expect(AudioPrep.ffprobeDurationMs(sampleCount: 248_008) == 15_500)
    #expect(AudioPrep.ffprobeDurationMs(sampleCount: 20_345) == 1_272)
  }

  @Test func tailRescueWindowFollowsTheCLI() {
    let settings = TranscriptionSettings(socketPath: "/s", modelPath: "/m")
    #expect(AudioPrep.tailRescueWindowMs(paddedSampleCount: 16 * 12_000, settings: settings) == 8_000)
    #expect(AudioPrep.tailRescueWindowMs(paddedSampleCount: 16 * 11_999, settings: settings) == nil)
    var off = settings
    off.tailRescue = false
    #expect(AudioPrep.tailRescueWindowMs(paddedSampleCount: 16 * 30_000, settings: off) == nil)
    var short = settings
    short.tailRescueMs = "200"   // raised to 1 s
    short.tailRescueMinMs = "1500"
    #expect(AudioPrep.tailRescueWindowMs(paddedSampleCount: 16 * 2_001, settings: short) == 1_000)
    #expect(AudioPrep.tailRescueWindowMs(paddedSampleCount: 16 * 2_000, settings: short) == nil)
    var wide = settings
    wide.tailRescueMs = "11500"  // duration must exceed window + 1 s
    #expect(AudioPrep.tailRescueWindowMs(paddedSampleCount: 16 * 12_500, settings: wide) == nil)
    #expect(AudioPrep.tail([1, 2, 3, 4], windowMs: 0).isEmpty)
    #expect(AudioPrep.tail(Array(repeating: 1, count: 40_000), windowMs: 1_000).count == 16_000)
  }

  @Test func cohereNeverRescuesTheTail() {
    // The settings the app builds for Cohere already turn rescue off; a
    // directly built Cohere setting doesn't get a second pass either.
    var settings = TranscriptionSettings(socketPath: "/s", modelPath: "/m", provider: "cohere")
    settings.tailRescue = true
    #expect(AudioPrep.tailRescueWindowMs(paddedSampleCount: 16 * 30_000, settings: settings) == nil)
    #expect(AudioPrep.tailRescueWindowMs(paddedSampleCount: 16 * 12_000, settings: settings) == nil)
    settings.provider = "parakeet"
    #expect(AudioPrep.tailRescueWindowMs(paddedSampleCount: 16 * 30_000, settings: settings) == 8_000)
  }
}

struct TranscriptionSettingsTests {
  @Test func parsesNumbersLikeBash() {
    #expect(TranscriptionSettings.bashInt("", default: 8000) == 8000)
    #expect(TranscriptionSettings.bashInt("abc", default: 8000) == 8000)
    #expect(TranscriptionSettings.bashInt("-5", default: 8000) == 8000)
    #expect(TranscriptionSettings.bashInt("0", default: 8000) == 0)
    #expect(TranscriptionSettings.bashInt("250", default: 8000) == 250)
    #expect(TranscriptionSettings.bashInt("010", default: 8000) == 10)  // decimal: no bash anymore
    #expect(TranscriptionSettings.bashInt("99999999999999999999999", default: 1) == 1)
  }

  @Test func reportsWhyTakesCantBeTranscribedYet() {
    let base = TranscriptionSettings(socketPath: "/s", modelPath: "/m")
    #expect(base.blocker == nil)
    #expect(TranscriptionSettings(socketPath: "/s", modelPath: nil).blocker != nil)
    var octal = base
    octal.tailPadMs = "0500"
    #expect(octal.blocker == nil && octal.tailPad == 500)
    var keepLogs = base
    keepLogs.keepLogs = true
    #expect(keepLogs.blocker == nil)  // inline record writes the debug archive
    var noPad = base
    noPad.tailPadMs = "0"
    #expect(noPad.blocker == nil && noPad.tailPad == 0)
  }

  @Test func decodesTheAppConfigSections() throws {
    var config = try AppConfigFixture.decode()
    #expect(config.nativePipelineBlocker == nil)
    #expect(config.native?.modelPath == "/m")
    #expect(config.transcription.socketPath == "/s.sock")
    #expect(config.delivery.sendDelayMs == 35)
    #expect(config.usage.summaryPath == "/c/usage.json")
    #expect(config.transcription.provider == "parakeet")
    #expect(config.transcription.keyAvailable == false)
    #expect(config.soundsEnabled)
    let muted = try AppConfigFixture.decode(AppConfigFixture.json.replacingOccurrences(
      of: #""hotkey":"ctrl+option+space""#, with: #""sounds_enabled":false,"hotkey":"ctrl+option+space""#))
    #expect(!muted.soundsEnabled)
  }

  @Test func cloudProviderNeverUsesTheLocalDaemon() throws {
    let cloud = try AppConfigFixture.decode(AppConfigFixture.json.replacingOccurrences(
      of: #""transcription":{"socket_path""#,
      with: #""transcription":{"provider":"elevenlabs","key_available":true,"socket_path""#))
    #expect(cloud.transcription.provider == "elevenlabs")
    #expect(cloud.transcription.keyAvailable)
    #expect(cloud.nativePipelineBlocker == nil && cloud.scribe != nil)
    #expect(cloud.native == nil)
    #expect(cloud.supervisionBlocker != nil)
    #expect(DaemonSupervisor.Target(config: cloud) == nil)
  }

  @Test func unknownProviderNeverUsesTheLocalDaemon() throws {
    let unknown = try AppConfigFixture.decode(AppConfigFixture.json.replacingOccurrences(
      of: #""transcription":{"socket_path""#,
      with: #""transcription":{"provider":"unknown","socket_path""#))
    #expect(unknown.native == nil)
    #expect(unknown.nativePipelineBlocker == "unsupported transcription provider")
    #expect(DaemonSupervisor.Target(config: unknown) == nil)
  }

  @Test func invalidConfigNeverSendsWithFallbackDefaults() throws {
    func config(_ status: String) throws -> AppConfig {
      try AppConfigFixture.decode(AppConfigFixture.json.replacingOccurrences(
        of: #""config":{"error":null,"source":"file"}"#, with: #""config":"# + status))
    }
    let valid = try config(#"{"error":null,"source":"file"}"#)
    #expect(!valid.usingFallbackDefaults && valid.delivery.autosend)
    let lastGood = try config(#"{"error":"Invalid value (at line 3)","source":"last_good"}"#)
    #expect(!lastGood.usingFallbackDefaults && lastGood.delivery.autosend)
    let defaults = try config(#"{"error":"Invalid value (at line 3)","source":"defaults"}"#)
    #expect(defaults.usingFallbackDefaults)
    #expect(defaults.delivery.autosend == false)
    #expect(defaults.delivery.sendMode == "enter" && defaults.delivery.sendDelayMs == 35)
  }
}

/// Records what the fake daemon was asked to transcribe.
private final class CallLog: @unchecked Sendable {
  private let lock = NSLock()
  private var calls: [(flow: String, samples: [Int16])] = []

  func add(flow: String, samples: [Int16]) { lock.withLock { calls.append((flow, samples)) } }
  var all: [(flow: String, samples: [Int16])] { lock.withLock { calls } }
}

private func readPCM(_ url: URL) throws -> [Int16] {
  let data = try Data(contentsOf: url)
  return data.dropFirst(44).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
}

@Suite(TestFixtures())
struct NativeTranscriberTests {
  private let settings = TranscriptionSettings(socketPath: "/s", modelPath: "/m")

  @Test func shortTakeIsPaddedAndTranscribedOnce() throws {
    let log = CallLog()
    let samples = [Float](repeating: 0.25, count: 32_000)
    let result = try NativeTranscriber(settings: settings).transcribe(samples: samples) { wav, flow in
      log.add(flow: flow, samples: try readPCM(wav))
      return "hello world\n\n"
    }
    #expect(result.transcript == "hello world")
    #expect(result.tailRescueMs == nil)
    #expect(log.all.map(\.flow) == ["inline"])
    #expect(log.all[0].samples.count == 40_000)
    #expect(log.all[0].samples.prefix(32_000).allSatisfy { $0 == 8192 })
    #expect(result.captureSamples == 32_000)
  }

  @Test func longTakeRescuesTheTail() throws {
    let log = CallLog()
    let samples = (0..<(16_000 * 13)).map { Float($0 % 100) / 100 }
    let result = try NativeTranscriber(settings: settings).transcribe(samples: samples) { wav, flow in
      log.add(flow: flow, samples: try readPCM(wav))
      return flow == "inline" ? "so the plan is to ship it" : "ship it today\nand test"
    }
    let calls = log.all
    #expect(calls.map(\.flow) == ["inline", "inline-tail"])
    #expect(calls[1].samples.count == 128_000)
    #expect(Array(calls[1].samples) == Array(calls[0].samples.suffix(128_000)))
    #expect(result.tailRescueMs == 8_000)
    // Anchored merge: "ship it" is only a 2-word run, so the diverging tail
    // is dropped rather than appended over the overlap.
    #expect(result.transcript == "so the plan is to ship it")
  }

  /// Cohere takes get one pass: the 8 s tail re-pass is Parakeet's, and a
  /// second Cohere request over the same audio only costs time.
  @Test func cohereTakesASinglePass() throws {
    let cohere = TranscriptionSettings(socketPath: "/s", modelPath: "/m", tailRescue: true, provider: "cohere")
    let log = CallLog()
    let result = try NativeTranscriber(settings: cohere)
      .transcribe(samples: [Float](repeating: 0.1, count: 16_000 * 15)) { wav, flow in
        log.add(flow: flow, samples: try readPCM(wav))
        return flow == "inline" ? "one pass over fifteen seconds" : "tail"
      }
    #expect(log.all.map(\.flow) == ["inline"])
    #expect(result.tailRescueMs == nil)
    #expect(!result.tailRescueFailed)
    #expect(result.timings.passes.map(\.flow) == ["inline"])
    #expect(result.transcript == "one pass over fifteen seconds")
  }

  @Test func failedOrBlankTailKeepsTheFullTranscript() throws {
    let samples = [Float](repeating: 0, count: 16_000 * 13)
    let failing = try NativeTranscriber(settings: settings).transcribe(samples: samples) { _, flow in
      if flow == "inline-tail" { throw DaemonClient.ClientError.daemon(code: "x", message: "y") }
      return "full text"
    }
    #expect(failing.transcript == "full text" && failing.tailRescueFailed)
    let blank = try NativeTranscriber(settings: settings).transcribe(samples: samples) { _, flow in
      flow == "inline" ? "full text" : " \n "
    }
    #expect(blank.transcript == "full text" && !blank.tailRescueFailed)
  }

  @Test func keepsThePaddedWAVOnlyWhenAsked() throws {
    let kept = try NativeTranscriber(settings: settings, directory: TestFixtures.root, keepWAV: true).transcribe(samples: [0.1]) { _, _ in "x" }
    let url = try #require(kept.keptWAV)
    #expect(try readPCM(url).count == 16_000)
    let dropped = try NativeTranscriber(settings: settings).transcribe(samples: [0.1]) { _, _ in "x" }
    #expect(dropped.keptWAV == nil)
  }

  @Test func fullTranscriptionErrorsPropagateWithTheKeptWAV() throws {
    do {
      _ = try NativeTranscriber(settings: settings).transcribe(samples: [0]) { _, _ in
        throw DaemonClient.ClientError.unreachable("x")
      }
      Issue.record("expected a failure")
    } catch let failure as NativeTranscriber.Failure {
      #expect(failure.underlying as? DaemonClient.ClientError == .unreachable("x"))
      #expect(failure.keptWAV == nil)
    }
    do {
      _ = try NativeTranscriber(settings: settings, directory: TestFixtures.root, keepWAV: true).transcribe(samples: [0]) { _, _ in
        throw DaemonClient.ClientError.timedOut(1)
      }
      Issue.record("expected a failure")
    } catch let failure as NativeTranscriber.Failure {
      let url = try #require(failure.keptWAV)
      #expect(FileManager.default.fileExists(atPath: url.path))
    }
  }

  @Test func inlinePCMSkipsTempWAVsAndFallsBackForOlderDaemons() throws {
    let dir = TestFixtures.root.appendingPathComponent("inline-pcm-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let samples = [Float](repeating: 0.25, count: 16_000 * 13)

    final class Seen: @unchecked Sendable {
      var pcmFlows: [(String, Int)] = []
      var wavFlows: [String] = []
    }
    let seen = Seen()
    let result = try NativeTranscriber(settings: settings, directory: dir).transcribeTimed(
      samples: samples,
      pcmPasses: { pcm, flow in
        seen.pcmFlows.append((flow, pcm.count))
        return NativeTranscriber.Pass(text: flow == "inline" ? "one two three four" : "two three four five", daemonMs: 12)
      },
      wavFallback: { _, flow in
        seen.wavFlows.append(flow)
        return NativeTranscriber.Pass(text: "wav")
      }
    )
    #expect(result.transcript == "one two three four five")
    #expect(seen.pcmFlows.map(\.0) == ["inline", "inline-tail"])
    #expect(seen.pcmFlows[0].1 == 16_000 * 13 + 500 * 16)
    #expect(seen.pcmFlows[1].1 == 8_000 * 16)
    #expect(seen.wavFlows.isEmpty)
    // No temp WAV files were created on disk.
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)

    // If an older daemon rejects inline PCM with wav_path_missing, fall back to WAV.
    let fallbackSeen = Seen()
    let fallback = try NativeTranscriber(settings: settings, directory: dir).transcribeTimed(
      samples: [0.1, 0.2],
      pcmPasses: { _, _ in
        throw DaemonClient.ClientError.daemon(code: "wav_path_missing", message: "missing wav_path")
      },
      wavFallback: { wav, flow in
        fallbackSeen.wavFlows.append(flow)
        #expect(FileManager.default.fileExists(atPath: wav.path))
        return NativeTranscriber.Pass(text: "from wav", daemonMs: 9)
      }
    )
    #expect(fallback.transcript == "from wav")
    #expect(fallbackSeen.wavFlows == ["inline"])
  }
}

/// Answers like khulumad without a model, recording requests.
private actor FakeDaemon: DaemonRequestHandling {
  var requests: [DaemonRequest] = []
  var lastPCM: [Float]?
  let delay: Duration

  init(delay: Duration = .zero) { self.delay = delay }

  func handle(_ request: DaemonRequest) async -> DaemonResponse {
    await handle(request, pcmSamples: nil)
  }

  func handle(_ request: DaemonRequest, pcmSamples: [Float]?) async -> DaemonResponse {
    requests.append(request)
    lastPCM = pcmSamples
    switch request.op {
    case .ping:
      return DaemonResponse(id: request.id, ok: true, message: "ok", version: DaemonInfo.daemonVersion)
    case .transcribe:
      try? await Task.sleep(for: delay)
      if request.flow == "fail" {
        return .failure(id: request.id, code: "model_path_invalid", message: "bad model")
      }
      if request.flow == "missing-text" { return DaemonResponse(id: request.id, ok: true) }
      if request.flow == "empty-text" { return DaemonResponse(id: request.id, ok: true, text: "") }
      return DaemonResponse(id: request.id, ok: true, text: "café \u{1F600} transcript", durationMs: 42)
    case .warmup:
      return DaemonResponse(id: request.id, ok: true)
    }
  }
}

/// Runs blocking client code on a GCD thread, as the app does. Blocking a
/// Swift concurrency thread instead can starve the in-process server's
/// handler on small CI runners.
private func offPool<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
  try await withCheckedThrowingContinuation { continuation in
    DispatchQueue.global().async {
      continuation.resume(with: Result { try body() })
    }
  }
}

struct DaemonClientTests {
  private func socketPath() -> String {
    NSTemporaryDirectory() + "khuluma-\(UUID().uuidString.prefix(8)).sock"
  }

  @Test func talksToTheRealServer() async throws {
    let path = socketPath()
    let daemon = FakeDaemon()
    let server = UnixSocketServer(socketPath: path, handler: daemon)
    try server.start()
    defer { server.stop() }

    let client = DaemonClient(socketPath: path)
    #expect(try await offPool { client.ping(timeout: 5) } == DaemonInfo.daemonVersion)
    let text = try await offPool {
      try client.transcribe(
        wav: URL(fileURLWithPath: "/tmp/take.wav"), language: "en", flow: "inline",
        modelPath: "/models/parakeet", modelVersion: "v3", timeout: 5)
    }
    #expect(Array(text.utf8) == Array("café \u{1F600} transcript".utf8))
    let pass = try await offPool {
      try client.transcribePass(
        wav: URL(fileURLWithPath: "/tmp/take.wav"), language: "en", flow: "inline",
        modelPath: "/models/parakeet", modelVersion: "v3", timeout: 5)
    }
    #expect(pass == NativeTranscriber.Pass(text: "café \u{1F600} transcript", daemonMs: 42))

    let request = try #require(await daemon.requests.last)
    #expect(request.op == .transcribe)
    #expect(request.wavPath == "/tmp/take.wav")
    #expect(request.flow == "inline")
    #expect(request.language == "en")
    #expect(request.modelPath == "/models/parakeet")
    #expect(request.modelVersion == "v3")

    let pcmInput: [Float] = (0..<4096).map { Float($0 % 31 - 15) / 16.0 }
    let pcmPass = try await offPool {
      try client.transcribePass(
        samples: pcmInput, language: "en", flow: "inline",
        modelPath: "/models/parakeet", modelVersion: "v3", timeout: 5)
    }
    #expect(pcmPass == NativeTranscriber.Pass(text: "café \u{1F600} transcript", daemonMs: 42))
    let pcmRequest = try #require(await daemon.requests.last)
    #expect(pcmRequest.wavPath == nil && pcmRequest.pcmBytes == pcmInput.count * 4)
    #expect(await daemon.lastPCM == pcmInput)

    await #expect(throws: DaemonClient.ClientError.daemon(code: "model_path_invalid", message: "bad model")) {
      _ = try await offPool {
        try client.transcribe(wav: URL(fileURLWithPath: "/tmp/x.wav"), language: "en", flow: "fail",
                              modelPath: "/m", modelVersion: nil, timeout: 5)
      }
    }
  }

  @Test func aSuccessfulTranscriptionRequiresTextButAcceptsEmptyText() async throws {
    let path = socketPath()
    let server = UnixSocketServer(socketPath: path, handler: FakeDaemon())
    try server.start()
    defer { server.stop() }
    let client = DaemonClient(socketPath: path)

    await #expect(throws: DaemonClient.ClientError.protocolError("missing transcript")) {
      _ = try await offPool {
        try client.transcribePass(wav: URL(fileURLWithPath: "/tmp/take.wav"), language: "en", flow: "missing-text",
                                  modelPath: "/m", modelVersion: nil, timeout: 5)
      }
    }
    let pass = try await offPool {
      try client.transcribePass(wav: URL(fileURLWithPath: "/tmp/take.wav"), language: "en", flow: "empty-text",
                                modelPath: "/m", modelVersion: nil, timeout: 5)
    }
    #expect(pass.text.isEmpty)
  }

  @Test func aMalformedResponseDoesNotExposeItsTranscript() {
    let response = Data(#"{"id":"test","ok":"invalid","text":"private dictation"}"#.utf8)
    #expect(throws: DaemonClient.ClientError.protocolError("bad response")) {
      _ = try DaemonClient.decodeResponse(response)
    }
  }

  /// Fast replies (errors, pings) can arrive and close before the client
  /// shortens its receive timeout; that must not look like a protocol error.
  @Test func fastRepliesAreNeverProtocolErrors() async throws {
    let path = socketPath()
    let server = UnixSocketServer(socketPath: path, handler: FakeDaemon())
    try server.start()
    defer { server.stop() }
    let client = DaemonClient(socketPath: path)
    let outcomes = try await offPool { () -> [String] in
      (0..<200).map { _ in
        do {
          _ = try client.transcribe(wav: URL(fileURLWithPath: "/tmp/x.wav"), language: "en", flow: "fail",
                                    modelPath: "/m", modelVersion: nil, timeout: 5)
          return "ok"
        } catch DaemonClient.ClientError.daemon {
          return "daemon"
        } catch {
          return "\(error)"
        }
      }
    }
    #expect(outcomes.allSatisfy { $0 == "daemon" }, "\(Set(outcomes))")
    #expect(try await offPool { (0..<200).allSatisfy { _ in client.ping(timeout: 5) != nil } })
  }

  @Test func statusReportsTheDaemonsIdentity() async throws {
    let path = socketPath()
    let server = UnixSocketServer(socketPath: path, handler: TranscriptionService())
    try server.start()
    defer { server.stop() }
    let client = DaemonClient(socketPath: path)
    let status = try #require(try await offPool { client.status(timeout: 5) })
    #expect(status.version == DaemonInfo.daemonVersion)
    #expect(status.pid == Int(getpid()))
    #expect(status.generation?.isEmpty == false)
    #expect(status.activeRequests == 0)
    // Nothing loaded yet: not ready for any model.
    #expect(status.modelLoaded == nil)
    #expect(!status.holds(path: "/m", version: "v3"))
    let loaded = DaemonStatus(version: "0.3.0", modelLoaded: .init(path: "/m", version: "v3"))
    #expect(loaded.holds(path: "/m", version: "v3"))
    #expect(!loaded.holds(path: "/m", version: "v2"))
    #expect(!loaded.holds(path: "/m/", version: "v3"))
    let live = try await offPool { client.status(timeout: 0.2) }
    #expect(live != nil)
    #expect(DaemonClient(socketPath: socketPath()).status(timeout: 0.2) == nil)
  }

  @Test func reportsAnUnreachableDaemonAfterOneRetry() {
    var client = DaemonClient(socketPath: socketPath())
    client.retryDelay = 0.01
    #expect(client.ping(timeout: 0.5) == nil)
    #expect {
      _ = try client.transcribe(wav: URL(fileURLWithPath: "/tmp/x.wav"), language: "en", flow: "inline",
                                modelPath: "/m", modelVersion: nil, timeout: 1)
    } throws: { error in
      if case DaemonClient.ClientError.unreachable = error { return true }
      return false
    }
  }

  @Test func timesOutOnASlowDaemon() async throws {
    let path = socketPath()
    // The daemon answers after 10 s; the client must give up at its 0.3 s
    // timeout. The bound is loose because CI runners can stall threads for
    // a second or two.
    let server = UnixSocketServer(socketPath: path, handler: FakeDaemon(delay: .seconds(10)))
    try server.start()
    defer { server.stop() }
    // Timed inside the GCD closure: the test task's own resumption can lag
    // by many seconds on a loaded runner, which says nothing about the client.
    let outcome = try await offPool { () -> (timedOut: Bool, unexpected: String?, elapsed: TimeInterval) in
      let started = Date()
      do {
        _ = try DaemonClient(socketPath: path).transcribe(
          wav: URL(fileURLWithPath: "/tmp/x.wav"), language: "en", flow: "inline", modelPath: "/m",
          modelVersion: nil, timeout: 0.3)
        return (false, "request returned successfully", Date().timeIntervalSince(started))
      } catch DaemonClient.ClientError.timedOut(let seconds) {
        return (seconds == 0.3, nil, Date().timeIntervalSince(started))
      } catch {
        return (false, String(describing: error), Date().timeIntervalSince(started))
      }
    }
    #expect(outcome.unexpected == nil)
    #expect(outcome.timedOut)
    #expect(outcome.elapsed < 5)
  }
}

@Suite(TestFixtures())
struct RecoveredTakesTests {
  @Test func dropsAnIncompleteSampleAtTheEndOfAWAV() throws {
    let directory = TestFixtures.root
    let url = directory.appendingPathComponent("partial.wav")
    var wav = WAVEncoder.encode(pcm: [123, -456, 789])
    wav.removeLast()
    try wav.write(to: url)

    #expect(WAVEncoder.pcm16(try RecoveredTakes.samples(at: url)) == [123, -456])
  }

  @Test func savesListsAndReloadsTakes() throws {
    let dir = TestFixtures.root.appendingPathComponent("khuluma-recovered-\(UUID().uuidString)")
    let store = RecoveredTakes(directory: dir)
    let samples: [Float] = [0, 0.5, -0.5, 0.25]
    let now = Date()
    let second = try store.save(samples: samples, takeId: "b-2", at: now)
    let first = try store.save(samples: [0.1], takeId: "a-1", at: now.addingTimeInterval(-5))
    #expect(store.all() == [first, second])
    #expect(RecoveredTakes.takeId(of: second) == "b-2")
    let attrs = try FileManager.default.attributesOfItem(atPath: second.path)
    #expect((attrs[.posixPermissions] as? Int) == 0o600)
    // Round-trips through the same 16-bit quantization the pipeline uses.
    #expect(WAVEncoder.pcm16(try RecoveredTakes.samples(at: second)) == WAVEncoder.pcm16(samples))
    store.remove(first)
    #expect(store.all() == [second])
  }
}

@Suite(TestFixtures())
struct InFlightTakesTests {
  private func makeStore() -> RecoveredTakes {
    RecoveredTakes(directory: TestFixtures.root.appendingPathComponent("khuluma-inflight-\(UUID().uuidString)"))
  }

  @Test func quitSavesEveryTakeOnceAndLeavesItForTheNextLaunch() throws {
    let store = makeStore()
    let takes = InFlightTakes(store: store)
    let samples: [Float] = [0, 0.5, -0.5]
    let queued = takes.add(samples: samples, takeId: "queued-1")
    takes.add(samples: [0.25], takeId: "transcribing-2")
    #expect(store.all().isEmpty) // nothing is written before Quit

    #expect(takes.saveAll() == (saved: 2, failed: 0))
    #expect(takes.saveAll() == (saved: 0, failed: 0)) // a second Quit writes nothing new
    let files = store.all()
    #expect(files.count == 2)
    #expect(Set(files.map(RecoveredTakes.takeId(of:))) == ["queued-1", "transcribing-2"])
    #expect(takes.savedFiles() == Set(files))
    // The drain ran out: the copies are what the next launch transcribes.
    let copy = try #require(files.first { RecoveredTakes.takeId(of: $0) == queued })
    #expect(WAVEncoder.pcm16(try RecoveredTakes.samples(at: copy)) == WAVEncoder.pcm16(samples))
  }

  /// A paste that fails during Quit: once its record is spooled the Quit copy
  /// goes (recovery would transcribe and save the take a second time); if the
  /// record isn't spooled the copy stays for recovery.
  @Test(arguments: [true, false])
  func pasteFailedDuringQuitSettlesTheCopyOnlyWhenRecorded(recorded: Bool) {
    let store = makeStore()
    let takes = InFlightTakes(store: store)
    takes.add(samples: [0.5], takeId: "pf")
    takes.saveAll()
    #expect(store.all().count == 1)
    if TakeResult.pasteFailed("x", recorded: recorded).settlesAudio { takes.finish("pf") } else { takes.release("pf") }
    #expect(store.all().count == (recorded ? 0 : 1))
  }

  @Test func aTakeThatFinishesDuringTheDrainDropsItsCopy() {
    let store = makeStore()
    let takes = InFlightTakes(store: store)
    let done = takes.add(samples: [0.1])
    let slow = takes.add(samples: [0.2])
    takes.saveAll()
    takes.finish(done)
    // Only the take still transcribing is left to recover.
    #expect(store.all().map(RecoveredTakes.takeId(of:)) == [slow])
    #expect(takes.count == 1)
    takes.finish(slow)
    #expect(store.all().isEmpty)
    #expect(takes.savedFiles().isEmpty)
    takes.finish(slow) // finishing twice is harmless
  }

  @Test func aTakeThatFailsDuringTheDrainLeavesItsCopyForTheNextLaunch() {
    let store = makeStore()
    let takes = InFlightTakes(store: store)
    // E.g. delivery failed, or it timed out and Retry couldn't keep it.
    let failed = takes.add(samples: [0.1], takeId: "failed")
    takes.saveAll()
    takes.release(failed)
    #expect(takes.count == 0)
    #expect(takes.savedFiles().isEmpty) // a leftover now, for the recovery pass
    #expect(store.all().map(RecoveredTakes.takeId(of:)) == ["failed"])
    // Once Quit has begun, a take that fails before its copy exists is held,
    // and Quit's last check writes it.
    takes.release(takes.add(samples: [0.2]))
    #expect(takes.held == 1)
    #expect(takes.saveAll() == (saved: 1, failed: 0))
    #expect(takes.count == 0)
    #expect(store.all().count == 2)
  }

  @Test func aTakeFinishedBeforeQuitIsNeverSaved() {
    let store = makeStore()
    let takes = InFlightTakes(store: store)
    takes.finish(takes.add(samples: [0.1]))
    #expect(takes.saveAll() == (saved: 0, failed: 0))
    #expect(store.all().isEmpty)
  }

  @Test func keepHandsTheAudioOverWithoutASecondCopy() throws {
    let store = makeStore()
    let takes = InFlightTakes(store: store)
    // Kept before Quit: written now.
    let early = takes.add(samples: [0.1], takeId: "early")
    let earlyURL = try takes.keep(early)
    // Saved at Quit, then kept (a CLI mismatch found during the drain): the
    // Quit copy is reused.
    let late = takes.add(samples: [0.2], takeId: "late")
    takes.saveAll()
    let lateCopy = try #require(takes.savedFiles().first)
    #expect(try takes.keep(late) == lateCopy)
    // The take's own end (finish or release, it always runs) leaves kept audio alone.
    takes.finish(early)
    takes.release(late)
    #expect(store.all() == [earlyURL, lateCopy].sorted { $0.lastPathComponent < $1.lastPathComponent })
    #expect(takes.count == 0)
    #expect(throws: (any Error).self) { try takes.keep("unknown") }
  }

  @Test func aTakeThatCannotBeWrittenStaysForTheNextTry() throws {
    let parent = TestFixtures.root.appendingPathComponent("khuluma-inflight-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    // A file where the store's directory should be: every write fails.
    let blocked = parent.appendingPathComponent("recovered")
    try Data().write(to: blocked)
    let takes = InFlightTakes(store: RecoveredTakes(directory: blocked))
    let running = takes.add(samples: [0.1])
    let mismatched = takes.add(samples: [0.2])
    #expect(takes.saveAll() == (saved: 0, failed: 2))
    #expect(takes.activeIds() == [running, mismatched])
    // A CLI mismatch found during the drain: still can't write it, so it's held.
    #expect(throws: (any Error).self) { try takes.keep(mismatched) }
    takes.release(mismatched) // the take's own end leaves it held
    #expect(takes.activeIds() == [running])
    #expect(takes.activeCount == 1)
    // The other fails during the drain: no copy, so it's held too.
    takes.release(running)
    #expect(takes.held == 2)
    #expect(takes.activeCount == 0)
    try FileManager.default.moveItem(at: blocked, to: parent.appendingPathComponent("original"))
    // Quit's last check writes both; they now belong to the store.
    #expect(takes.saveAll() == (saved: 2, failed: 0))
    #expect(takes.count == 0)
    #expect(takes.held == 0)
    #expect(RecoveredTakes(directory: blocked).all().count == 2)
  }

  @Test func heldAudioGoesOnlyWhenDiscarded() throws {
    let parent = TestFixtures.root.appendingPathComponent("khuluma-inflight-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    let blocked = parent.appendingPathComponent("recovered")
    try Data().write(to: blocked)
    let takes = InFlightTakes(store: RecoveredTakes(directory: blocked))
    // Before Quit, a failed take's audio goes, as it always has.
    takes.release(takes.add(samples: [0.1]))
    #expect(takes.count == 0)
    // A mismatch that can't write is held even before Quit.
    let mismatched = takes.add(samples: [0.2])
    #expect(throws: (any Error).self) { try takes.keep(mismatched) }
    #expect(takes.held == 1)
    #expect(takes.saveAll().failed == 1)
    #expect(takes.discardHeld() == 1)
    #expect(takes.count == 0)
  }

  @Test func takesFinishingWhileQuitSavesLeaveNothingBehind() async {
    let store = makeStore()
    let takes = InFlightTakes(store: store)
    let ids = (0..<40).map { takes.add(samples: [Float($0) / 40], takeId: "take-\($0)") }
    await withTaskGroup(of: Void.self) { group in
      group.addTask { takes.saveAll() }
      for id in ids { group.addTask { takes.finish(id) } }
    }
    #expect(takes.count == 0)
    #expect(store.all().isEmpty)
  }

  /// Deterministically pauses `saveAll()` mid-write to verify `finish` does not
  /// block on disk I/O and the reconciled orphan copy is deleted.
  @Test func finishDuringSaveAllDoesNotBlockAndRemovesOrphanCopy() async throws {
    let store = makeStore()
    try await offPool {
      let takes = InFlightTakes(store: store)
      let entered = DispatchSemaphore(value: 0)
      let proceed = DispatchSemaphore(value: 0)
      defer { proceed.signal() }
      takes.writeAudio = { samples, takeId, date in
        entered.signal()
        _ = proceed.wait(timeout: .now() + 5)
        return try store.save(samples: samples, takeId: takeId, at: date)
      }
      let id = takes.add(samples: [0.25, -0.25], takeId: "mid-finish")
      let resultBox = SaveResultBox()
      let done = DispatchSemaphore(value: 0)
      DispatchQueue(label: "khuluma.test.in-flight.mid-finish").async {
        resultBox.set(takes.saveAll())
        done.signal()
      }
      #expect(entered.wait(timeout: .now() + 5) == .success)
      // Must complete immediately while `saveAll` is paused mid-write (lock not held).
      takes.finish(id)
      #expect(takes.count == 0)
      proceed.signal()
      #expect(done.wait(timeout: .now() + 5) == .success)
      #expect(resultBox.value == (saved: 0, failed: 0))
      #expect(takes.count == 0)
      #expect(store.all().isEmpty)
    }
  }

  /// The take is visible by id after publication but before its copy is
  /// registered. Releasing it then leaves the copy for recovery.
  @Test func releaseDuringSaveAllHoldsThenPreservesWrittenCopy() async throws {
    let store = makeStore()
    try await offPool {
      let takes = InFlightTakes(store: store)
      let entered = DispatchSemaphore(value: 0)
      let proceed = DispatchSemaphore(value: 0)
      defer { proceed.signal() }
      takes.writeAudio = { samples, takeId, date in
        let url = try store.save(samples: samples, takeId: takeId, at: date)
        entered.signal()
        _ = proceed.wait(timeout: .now() + 5)
        return url
      }
      let id = takes.add(samples: [0.5], takeId: "mid-release")
      let resultBox = SaveResultBox()
      let done = DispatchSemaphore(value: 0)
      DispatchQueue(label: "khuluma.test.in-flight.mid-release").async {
        resultBox.set(takes.saveAll())
        done.signal()
      }
      #expect(entered.wait(timeout: .now() + 5) == .success)
      #expect(store.all().map(RecoveredTakes.takeId(of:)) == [id])
      #expect(takes.savedFiles().isEmpty)
      #expect(takes.activeIds() == [id])
      takes.release(id)
      #expect(takes.held == 1)
      #expect(takes.activeIds().isEmpty)
      proceed.signal()
      #expect(done.wait(timeout: .now() + 5) == .success)
      #expect(resultBox.value == (saved: 1, failed: 0))
      #expect(takes.count == 0)
      #expect(takes.held == 0)
      #expect(store.all().map(RecoveredTakes.takeId(of:)) == ["mid-release"])
    }
  }

  /// If a take finishes concurrently while its `saveAll()` disk write fails,
  /// reconciliation does not report it as a quit-blocking failure.
  @Test func finishDuringFailedSaveAllDoesNotCountAsFailure() async throws {
    let store = makeStore()
    try await offPool {
      let takes = InFlightTakes(store: store)
      let entered = DispatchSemaphore(value: 0)
      let proceed = DispatchSemaphore(value: 0)
      defer { proceed.signal() }
      takes.writeAudio = { _, _, _ in
        entered.signal()
        _ = proceed.wait(timeout: .now() + 5)
        throw CocoaError(.fileWriteOutOfSpace)
      }
      let id = takes.add(samples: [0.5], takeId: "mid-fail-finish")
      let resultBox = SaveResultBox()
      let done = DispatchSemaphore(value: 0)
      DispatchQueue(label: "khuluma.test.in-flight.mid-fail-finish").async {
        resultBox.set(takes.saveAll())
        done.signal()
      }
      #expect(entered.wait(timeout: .now() + 5) == .success)
      takes.finish(id)
      proceed.signal()
      #expect(done.wait(timeout: .now() + 5) == .success)
      #expect(resultBox.value == (saved: 0, failed: 0))
      #expect(takes.count == 0)
      #expect(takes.held == 0)
    }
  }

  /// Discarding a held take while `saveAll()` is writing it drops the orphan WAV.
  @Test func discardHeldDuringSaveAllDropsOrphanCopy() async throws {
    let store = makeStore()
    try await offPool {
      let takes = InFlightTakes(store: store)
      let id = takes.add(samples: [0.3], takeId: "mid-discard")
      takes.writeAudio = { _, _, _ in throw CocoaError(.fileWriteOutOfSpace) }
      #expect(throws: (any Error).self) { try takes.keep(id) }
      #expect(takes.held == 1)

      let entered = DispatchSemaphore(value: 0)
      let proceed = DispatchSemaphore(value: 0)
      defer { proceed.signal() }
      takes.writeAudio = { samples, takeId, date in
        entered.signal()
        _ = proceed.wait(timeout: .now() + 5)
        return try store.save(samples: samples, takeId: takeId, at: date)
      }
      let resultBox = SaveResultBox()
      let done = DispatchSemaphore(value: 0)
      DispatchQueue(label: "khuluma.test.in-flight.mid-discard").async {
        resultBox.set(takes.saveAll())
        done.signal()
      }
      #expect(entered.wait(timeout: .now() + 5) == .success)
      #expect(takes.discardHeld() == 1)
      proceed.signal()
      #expect(done.wait(timeout: .now() + 5) == .success)
      #expect(resultBox.value == (saved: 0, failed: 0))
      #expect(takes.count == 0)
      #expect(store.all().isEmpty)
    }
  }
}

private final class SaveResultBox: @unchecked Sendable {
  private let lock = NSLock()
  private var stored: (saved: Int, failed: Int) = (-1, -1)
  func set(_ value: (saved: Int, failed: Int)) { lock.withLock { stored = value } }
  var value: (saved: Int, failed: Int) { lock.withLock { stored } }
}

struct TakeResultTests {
  @Test func onlySettledTakesGiveUpTheirQuitCopy() {
    #expect(TakeResult.delivered(recorded: true).settlesAudio)
    #expect(!TakeResult.delivered(recorded: false).settlesAudio) // not spooled: history would miss it
    #expect(TakeResult.noSpeech.settlesAudio)
    #expect(TakeResult.timedOut("timed out", kept: true).settlesAudio) // Retry holds the audio
    #expect(!TakeResult.timedOut("timed out", kept: false).settlesAudio)
    #expect(!TakeResult.failed("paste failed").settlesAudio)
    #expect(TakeResult.pasteFailed("paste failed", recorded: true).settlesAudio) // the history entry has the text
    #expect(!TakeResult.pasteFailed("paste failed", recorded: false).settlesAudio) // clipboard only: keep the audio
  }
}

struct TakeRecordTests {
  @Test func encodesTheInlineRecordPayload() throws {
    var record = TakeRecord(takeId: "t1", status: "ok", delivered: true)
    record.rawText = "open ai"
    record.text = "OpenAI"
    record.recordMs = 3000
    let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
    #expect(object["take_id"] as? String == "t1")
    #expect(object["raw_text"] as? String == "open ai")
    #expect(object["record_ms"] as? Int == 3000)
    #expect(object["delivered"] as? Bool == true)
    // Unset optional fields stay out, so older CLIs see the payload unchanged.
    #expect(object["delivered_local_date"] == nil)
    #expect(object["mode"] == nil)
  }

  @Test func encodesTheDeliveryDate() throws {
    var record = TakeRecord(takeId: "t2", status: "ok", delivered: true)
    record.deliveredLocalDate = "2026-10-15"
    let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
    #expect(object["delivered_local_date"] as? String == "2026-10-15")
  }
}
