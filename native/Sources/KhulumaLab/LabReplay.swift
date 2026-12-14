import Foundation
import KhulumaDaemonKit

/// Simulate recording a file on the lab's 50 ms microphone timer. Advance
/// the audio clock without sleeping, but charge the measured cost of every
/// pass. A busy preview delays the next one and may still be running at Stop.
/// The result contains no audio, words or file references.
struct LabReplay: Sendable {
  let model: SpeechChoice
  let afterStopMs: Double
  let queuedMs: Double
  let previewWorkMs: Double
  let previewPasses: Int
  let matches: Bool
  let draftModelLoaded: Bool?
  let preparationMs: Double

  static func tick(after sample: Int, readyMs: Double, length: Int) -> Int {
    guard sample > 0, sample < length, readyMs.isFinite, readyMs < Double(length) / 16 else { return length }
    let due = max(sample, Int((max(readyMs, 0) * 16).rounded(.up)))
    return min(length, ((due + 799) / 800) * 800)
  }

  static func run(
    recording: [Float], baseline: PromptDraft, paths: LabPaths, hints: [String],
    testing modelOverride: SpeechChoice? = nil, preparationMs: Double = 0, engine: any LabSpeechProvider,
    progress: @MainActor @Sendable (Double) -> Void
  ) async throws -> LabReplay {
    let id = UUID(), model = modelOverride ?? baseline.model
    // Captured history WAVs already include the digital pad. Keep at least
    // half a second of samples, even in a deliberately silent fixture.
    let audio = recording.count >= 16_000 && recording.suffix(8000).allSatisfy({ $0 == 0 })
      ? Array(recording.dropLast(8000)) : recording
    let stopMs = Double(audio.count) / 16
    var next = LabRecognizer.firstPreview(for: model)
    var readyMs = 0.0, workMs = 0.0, passes = 0
    func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }

    do {
      while true {
        try Task.checkCancellation()
        let due = tick(after: next, readyMs: readyMs, length: audio.count)
        guard due < audio.count else { break }
        let start = now()
        let pass = try await engine.read(Array(audio.prefix(due)), model: model, take: id, final: false)
        let elapsed = now() - start
        passes += 1
        workMs += elapsed
        readyMs = Double(due) / 16 + elapsed
        await progress(Double(due) / Double(audio.count))
        guard let following = pass.nextPreview, following > due else { break }
        next = following
      }

      try Task.checkCancellation()
      let start = now()
      // The UI draws the waveform while an outstanding prediction ends.
      let waveform = LabAudio.envelope(audio)
      guard !waveform.isEmpty else { throw LabAudioError.tooShort }
      let queued = max(0, readyMs - stopMs - (now() - start))
      _ = try await engine.prepare(model)
      let pass = try await engine.read(LabAudio.padded(recording), model: model, take: id, final: true)
      let clean = PromptDraft.make(pass, model: model, paths: paths, hints: hints)
      let interval = now() - start
      try Task.checkCancellation()
      return LabReplay(
        model: model, afterStopMs: queued + interval, queuedMs: queued,
        previewWorkMs: workMs, previewPasses: passes, matches: clean.text.utf8.elementsEqual(baseline.text.utf8),
        draftModelLoaded: pass.draftModelLoaded, preparationMs: preparationMs)
    } catch {
      await engine.discard(id)
      throw error
    }
  }
}
