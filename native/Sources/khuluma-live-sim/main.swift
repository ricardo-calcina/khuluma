import Foundation
import KhulumaCLIKit
import KhulumaCore
import KhulumaDaemonKit

// khuluma-live-sim: a dev-only experiment, never bundled into Khuluma.app.
// The same file-transcription command as the shipping `khuluma` helper
// (khuluma-cli), but every file goes through the "transcribe while
// recording" simulation below, always on the in-process engine (never the
// daemon). Run it from the build folder:
//
//   native/.build/debug/khuluma-live-sim transcribe <file>...
//
// Tuning knobs (milliseconds, parsed as ints when present; the defaults are
// the selected provider's live cuts, `PauseSegmenter.Config.live`):
// KHULUMA_LIVE_MIN_MS, KHULUMA_LIVE_MAX_MS, KHULUMA_LIVE_PAUSE_MS;
// KHULUMA_LIVE_NO_SEGMENT_TAIL=1 and KHULUMA_LIVE_TAIL_ONLY=1 as below.
// stderr gains a `live:` line of per-file figures after each `Done in`.

/// Live-transcription simulation (experiment only):
/// one in-process engine, the file cut at pauses with `PauseSegmenter`, each
/// segment through the normal `NativeTranscriber` path, joined; the whole
/// file also transcribed for comparison into `<input>.whole.txt`.
final class LiveSim: @unchecked Sendable {
  static let shared = LiveSim()
  /// KHULUMA_LIVE_NO_SEGMENT_TAIL=1: non-final segments skip tail rescue.
  var noSegmentTail = false
  /// KHULUMA_LIVE_TAIL_ONLY=1: the last open segment transcribed alone (pre-FinalPass).
  var tailOnly = false
  var finalFallback = false
  /// The provider the run resolved (settings.json): its cuts and its final
  /// pass window decide what the simulation measures.
  var provider = "parakeet"
  var config = PauseSegmenter.Config()
  // KHULUMA_LIVE_*_MS overrides, applied after the provider's cuts.
  var minMs: Int?
  var maxMs: Int?
  var pauseMs: Int?
  var engine: ASREngine?
  var modelURL: URL?
  var modelVersion = ""
  var warmed = false

  /// The provider's live cuts, then the experiment's env overrides.
  func configure(provider name: String) {
    provider = name
    config = PauseSegmenter.Config.live(provider: name)
    if let minMs { config.minSegmentMs = minMs }
    if let maxMs { config.maxSegmentMs = maxMs }
    if let pauseMs { config.pauseMs = pauseMs }
  }

  // Per-file figures for the `live:` stderr line.
  var input = ""
  var audioMs = 0
  var segments = 0
  var forced = 0
  var segMs: [Int] = []
  var segAsrMs: [Int] = []
  var wholeAsrMs = 0
  var inlineSpans: [[Int]]?

  /// `Transcribing <input> (<dur>)...` (or `[i/n] ` prefixed) resets the
  /// per-file figures and learns the input path for `.whole.txt`.
  func note(_ line: String) {
    guard let range = line.range(of: "Transcribing ") else { return }
    let rest = line[range.upperBound...]
    if let open = rest.range(of: " (", options: .backwards) {
      input = String(rest[..<open.lowerBound])
    }
    audioMs = 0; segments = 0; forced = 0; finalFallback = false
    segMs = []; segAsrMs = []; wholeAsrMs = 0
  }

  func line() -> String {
    let seg = segMs.map(String.init).joined(separator: ",")
    let asr = segAsrMs.map(String.init).joined(separator: ",")
    return "live: audio_ms=\(audioMs) segments=\(segments) forced=\(forced)"
      + " seg_ms=\(seg) seg_asr_ms=\(asr)"
      + " last_asr_ms=\(segAsrMs.last ?? 0) whole_asr_ms=\(wholeAsrMs)"
      + (finalFallback ? " final=tail_only" : "")
  }

  /// 16-bit PCM RIFF → Float samples: finds the "data" chunk and reads LE.
  static func wavFloats(_ url: URL) throws -> [Float] {
    let data = try Data(contentsOf: url)
    var offset = 12
    while offset + 8 <= data.count {
      let tag = String(decoding: data[offset..<offset + 4], as: UTF8.self)
      let size = Int(data[offset + 4]) | Int(data[offset + 5]) << 8
        | Int(data[offset + 6]) << 16 | Int(data[offset + 7]) << 24
      if tag == "data" {
        let end = min(offset + 8 + size, data.count)
        var samples: [Float] = []
        samples.reserveCapacity((end - offset - 8) / 2)
        var index = offset + 8
        while index + 1 < end {
          let pcm = Int16(bitPattern: UInt16(data[index]) | UInt16(data[index + 1]) << 8)
          samples.append(Float(pcm) / 32768)
          index += 2
        }
        return samples
      }
      offset += 8 + size + (size & 1)
    }
    return []
  }

  private static func wallMs(_ start: ContinuousClock.Instant) -> Int {
    let elapsed = start.duration(to: ContinuousClock.now)
    return Int(elapsed.components.seconds * 1000)
      + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
  }

  /// One decoded WAV through the whole + segmented paths; returns the LIVE
  /// joined text (the file's normal output is this text).
  func transcribeSimulated(wav: URL) throws -> String {
    guard let engine, let modelURL else { throw FileTranscriber.Failure("live simulation is not set up") }
    let samples = try Self.wavFloats(wav)
    audioMs = samples.count * 1000 / 16_000
    if !warmed {
      warmed = true
      _ = try FileCommandRunner.runBlocking { try await engine.warmup(modelURL: modelURL, modelVersion: self.modelVersion) }
    }
    let transcriber = NativeTranscriber(
      settings: TranscriptionSettings(socketPath: "", modelPath: nil,
                                      tailRescue: provider != "cohere", provider: provider))
    // KHULUMA_LIVE_NO_SEGMENT_TAIL: finished segments skip the tail pass;
    // the last open one and WHOLE keep it.
    let noTailSettings = TranscriptionSettings(socketPath: "", modelPath: nil, tailRescue: false,
                                               provider: provider)
    let noTailTranscriber = NativeTranscriber(settings: noTailSettings)
    let pass: NativeTranscriber.TranscribePass = { url, flow in
      let result = try FileCommandRunner.runBlocking {
        try await engine.transcribe(audioURL: url, modelURL: modelURL, modelVersion: self.modelVersion)
      }
      if flow == "inline" { self.inlineSpans = result.wordSpansMs }
      return .init(text: result.text, daemonMs: result.durationMs, wordSpansMs: result.wordSpansMs)
    }

    // WHOLE: the take as one transcription, for comparison.
    var mark = ContinuousClock.now
    let whole = try transcriber.transcribeTimed(samples: samples, passes: pass)
    wholeAsrMs = Self.wallMs(mark)
    try? (whole.transcript + "\n").write(
      toFile: input + ".whole.txt", atomically: true, encoding: .utf8)

    // LIVE: feed the audio in 250 ms chunks, cut at pauses, transcribe each
    // finished segment and the last open one, join.
    var segmenter = PauseSegmenter(config: config)
    var cuts: [PauseSegmenter.Cut] = []
    var offset = 0
    while offset < samples.count {
      cuts.append(contentsOf: segmenter.feed(Array(samples[offset..<min(offset + 4_000, samples.count)])))
      offset += 4_000
    }
    forced = cuts.filter { $0.forced }.count
    var bounds: [(Int, Int)] = []
    var start = 0
    for cut in cuts {
      bounds.append((start, cut.sample))
      start = cut.sample
    }
    bounds.append((start, samples.count))
    segments = bounds.count
    var parts: [LiveTranscript.Part] = []
    for (index, (from, to)) in bounds.enumerated() {
      inlineSpans = nil
      mark = ContinuousClock.now
      let last = index == bounds.count - 1
      // The app's final pass: the open tail with covered audio before it,
      // merged on shared words (KHULUMA_LIVE_TAIL_ONLY=1: the old tail alone).
      if last, !tailOnly, !parts.isEmpty, from < to {
        let windowStart = LiveTranscript.FinalPass.windowStart(
          coveredSamples: from, totalSamples: to,
          maxWindowMs: LiveTranscript.FinalPass.maxWindowMs(provider: provider))
        let result = try noTailTranscriber.transcribeTimed(samples: Array(samples[windowStart..<to]), passes: pass)
        let prefix = LiveTranscript.join(parts).text
        if let merged = LiveTranscript.FinalPass.merge(prefix: prefix, window: result.transcript) {
          segMs.append((to - from) * 1000 / 16_000)
          segAsrMs.append(Self.wallMs(mark))
          return merged
        }
        // The tail alone below; last_asr_ms counts both passes.
        finalFallback = true
      }
      let segmentTranscriber = noSegmentTail && !last ? noTailTranscriber : transcriber
      let result = try segmentTranscriber.transcribeTimed(samples: Array(samples[from..<to]), passes: pass)
      segMs.append((to - from) * 1000 / 16_000)
      segAsrMs.append(Self.wallMs(mark))
      parts.append(.init(text: result.transcript, wordSpansMs: inlineSpans, startMs: from * 1000 / 16_000))
    }
    return LiveTranscript.join(parts).text
  }
}

/// The simulation always runs the in-process engine (never the daemon).
func liveEngine(path: String, version: String) -> FileTranscriber.Engine {
  let live = LiveSim.shared
  let engine = ASREngine()
  live.engine = engine
  live.modelURL = URL(fileURLWithPath: path, isDirectory: true)
  live.modelVersion = version
  return FileTranscriber.Engine(name: DaemonInfo.engineName(forModelVersion: version),
                                model: live.modelURL!.lastPathComponent) { wav, _, _ in
    try live.transcribeSimulated(wav: wav)
  }
}

let liveEnvironment = ProcessInfo.processInfo.environment
let live = LiveSim.shared
live.minMs = liveEnvironment["KHULUMA_LIVE_MIN_MS"].flatMap(Int.init)
live.maxMs = liveEnvironment["KHULUMA_LIVE_MAX_MS"].flatMap(Int.init)
live.pauseMs = liveEnvironment["KHULUMA_LIVE_PAUSE_MS"].flatMap(Int.init)
if liveEnvironment["KHULUMA_LIVE_NO_SEGMENT_TAIL"] == "1" { live.noSegmentTail = true }
if liveEnvironment["KHULUMA_LIVE_TAIL_ONLY"] == "1" { live.tailOnly = true }

FileCommandRunner.run(
  makeEngine: {
    let (settings, model) = try FileCommandRunner.resolveModel()
    // The simulation's cuts and windows follow the provider the app resolved.
    live.configure(provider: settings.transcription.provider)
    return liveEngine(path: model.path, version: model.version)
  },
  stderrLine: { line, write in
    live.note(line)
    write(line)
    if line.hasPrefix("Done in ") { write(live.line() + "\n") }
  },
  configure: { command in
    // The simulation does its own segmentation; a second "file-tail" pass
    // per file would double-transcribe the last segment.
    command.transcriber.tailRescueMinMs = .max
  })
