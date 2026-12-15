import AppKit
import AVFoundation
import KhulumaCore
import SwiftUI

/// One immutable local recording. A review has no link to dictation, History,
/// automatic submission, or the previous destination.
@MainActor
package final class ReviewAudio: ObservableObject {
  package let samples: [Float]
  let waveform: [Float]
  let sendDelayMs: Int
  @Published var message = ""
  @Published private(set) var playing = false
  @Published private(set) var position = 0.0
  @Published var busy = false
  @Published private(set) var waiting = false
  @Published private(set) var handedOff = false
  private var delivery: Task<Void, Never>?
  private var player: AVAudioPlayer?
  private var timer: Timer?

  package init(_ samples: [Float], sendDelayMs: Int = 300) {
    self.samples = samples
    self.sendDelayMs = sendDelayMs
    let width = max(1, (samples.count + 259) / 260)
    let peaks = stride(from: 0, to: samples.count, by: width).map { i in
      samples[i..<min(i + width, samples.count)].reduce(Float.zero) { max($0, abs($1)) }
    }
    let scale = max(0.01, peaks.max() ?? 0)
    waveform = peaks.map { $0 / scale }
  }

  func play(from start: Int = 0, to end: Int? = nil) {
    stopPlaying()
    let a = start * 16, b = end.map { $0 * 16 } ?? samples.count
    guard a >= 0, b <= samples.count, b > a else { return }
    do {
      let sound = try AVAudioPlayer(data: WAVEncoder.encode(samples: Array(samples[a..<b])))
      guard sound.play() else { throw CocoaError(.fileReadUnknown) }
      player = sound
      playing = true
      position = Double(start) / 1000
      let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] timer in
        MainActor.assumeIsolated {
          guard let self else { timer.invalidate(); return }
          guard let player = self.player, player.isPlaying else { self.stopPlaying(); return }
          self.position = Double(start) / 1000 + player.currentTime
        }
      }
      self.timer = timer
      RunLoop.main.add(timer, forMode: .common)
    } catch {
      message = "Couldn’t play this take. Check your audio output."
    }
  }

  func stopPlaying() {
    timer?.invalidate()
    timer = nil
    player?.stop()
    player = nil
    playing = false
    position = 0
  }

  package func cancel() {
    stopPlaying()
    delivery?.cancel()
  }

  enum Mode { case copy, draft, send }

  func deliver(_ mode: Mode, project: GameSounds) {
    guard !busy, project.problem == nil, mode == .copy || !handedOff else { return }
    stopPlaying()
    busy = true
    delivery = Task { @MainActor in
      defer { busy = false; waiting = false; delivery = nil }
      do {
        var destination: GameComposer?
        defer { destination?.finish() }
        if mode != .copy {
          guard GameComposer.requestAccess() else {
            message = "Allow Khuluma in System Settings → Privacy & Security → Accessibility, then try again."
            return
          }
          message = mode == .send
            ? "Click an empty T3 Code message box within 20 seconds to attach the audio and send."
            : "Click an empty T3 Code message box within 20 seconds to attach the audio as a draft."
          waiting = true
          destination = try await GameComposer.waitForClick()
          message = "Attaching audio in T3 Code…"
        }
        let audio = samples
        let urls = try await Task.detached {
          let folder = try project.export(audio: audio, to: AppRuntimePaths.temporary, includePrompt: false)
          return project.clips.map { folder.appendingPathComponent($0.name + ".wav") }
        }.value
        try Task.checkCancellation()
        if let destination {
          try await GameDelivery.deliver(prompt: project.prompt, urls: urls, to: destination,
                                         autoSend: mode == .send, board: .general, sendDelayMs: sendDelayMs)
          handedOff = true
          message = mode == .send ? "Pressed Send once. Check T3 Code for delivery."
            : "Draft ready in T3 Code. Review the attachments before sending."
        } else {
          _ = try GameDelivery.writeFiles(urls, board: .general)
          message = "Audio copied. Paste it before copying anything else."
        }
      } catch GameDelivery.Failure.uncertain {
        handedOff = true
        message = GameDelivery.Failure.uncertain.localizedDescription
      } catch is CancellationError {
        message = "Cancelled. Check T3 Code for a partial draft."
      } catch {
        message = error.localizedDescription
      }
    }
  }
}

struct ReviewGuard: ViewModifier {
  @ObservedObject var audio: ReviewAudio

  func body(content: Content) -> some View {
    content
      .disabled(audio.busy)
      .interactiveDismissDisabled(audio.busy)
      .overlay {
        if audio.waiting {
          VStack(spacing: 12) {
            Text(audio.message).font(.headline).multilineTextAlignment(.center)
            Button("Cancel") { audio.cancel() }.keyboardShortcut(.cancelAction)
          }
          .padding(22).frame(maxWidth: 410).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
          .shadow(color: .black.opacity(0.15), radius: 10)
        }
      }
      .onDisappear { audio.cancel() }
  }
}

struct ReviewWave: View {
  @ObservedObject var audio: ReviewAudio
  var body: some View {
    Canvas { context, size in
      let step = size.width / CGFloat(max(1, audio.waveform.count))
      for (i, value) in audio.waveform.enumerated() {
        let h = max(2, CGFloat(value) * size.height * 0.86)
        context.fill(Path(CGRect(x: CGFloat(i) * step, y: (size.height - h) / 2, width: step * 0.62, height: h)),
                     with: .color(.primary.opacity(0.65)))
      }
      if audio.playing {
        let x = size.width * audio.position * 16_000 / CGFloat(max(1, audio.samples.count))
        context.fill(Path(CGRect(x: x, y: 0, width: 2, height: size.height)), with: .color(LabPalette.flame))
      }
    }
  }
}
