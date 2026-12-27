import AppKit
import KhulumaAudioLab
import KhulumaCore
import SwiftUI
import os

/// One explicit recording. No ordinary Take, live spool, History write,
/// clipboard action or remembered delivery target at record/stop time.
@MainActor
final class AudioExperimentWindow: NSWindowController, NSWindowDelegate {
  private let kind: AudioExperiment
  private let recorder: AudioRecorder
  private let config: AppConfig?
  private let stopped: () -> Void
  private let closed: () -> Void
  private var preparing: Task<Void, Never>?
  private var review: ReviewAudio?
  private var capturing = true
  private let markers = SoundMarks()

  init(kind: AudioExperiment, recorder: AudioRecorder, config: AppConfig?,
       stopped: @escaping () -> Void, closed: @escaping () -> Void) {
    self.kind = kind
    self.recorder = recorder
    self.config = config
    self.stopped = stopped
    self.closed = closed
    let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.isRestorable = false
    window.title = "Khuluma Experimental"
    super.init(window: window)
    window.delegate = self
    display(ExperimentCapture(kind: kind, elapsed: { [weak self] in self?.elapsed ?? 0 },
      markers: markers, stop: { [weak self] in self?.stop() },
      cancel: { [weak self] in self?.close() }))
  }

  required init?(coder: NSCoder) { nil }

  func bringForward() {
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
  }

  private func display<Content: View>(_ view: Content) {
    guard let window else { return }
    let host = NSHostingView(rootView: view.tint(LabPalette.accent))
    window.contentView = host
    window.setContentSize(host.fittingSize)
    window.center()
    bringForward()
  }

  private var elapsed: Int { max(0, recorder.capturedSamples - recorder.prerollSamples) / 16 }

  func stop(interrupted: Bool = false) {
    guard capturing else { return }
    capturing = false
    // The warm mic ring predates the explicit recording action.
    let preRoll = recorder.prerollSamples
    let samples = Array(recorder.stop().dropFirst(preRoll))
    if markers.start != nil { markers.toggle(samples.count / 16) }
    let incomplete = interrupted || recorder.lastStopConversionFailed
    stopped()
    guard !incomplete, samples.count >= (kind == .game ? 1600 : 1) else {
      display(VStack(spacing: 14) {
        Text(incomplete ? "Recording interrupted. Please record again." : "No audio captured. Please record again.")
        Button("Close") { [weak self] in self?.close() }
      }.padding(24))
      return
    }
    let audio = ReviewAudio(samples, sendDelayMs: config?.inline.sendDelayMs ?? 300)
    review = audio
    if kind == .game {
      display(ProgressView("Preparing your sounds on this Mac…").padding(30).frame(width: 440))
    }
    let job = Task.detached(priority: .userInitiated) { [kind, marks = markers.marks, config] in
      kind.prepare(samples: samples, marks: marks) { Self.readGame(samples, config: config) }
    }
    preparing = Task { [weak self] in
      let attachment = await job.value
      guard !Task.isCancelled, let self else { return }
      self.preparing = nil
      switch attachment {
      case .whole:
        self.display(WholeWAVView(audio: audio, done: { [weak self] in self?.close() }))
      case .sounds(let game):
        self.display(GameSoundView(audio: audio, project: game, done: { [weak self] in self?.close() }))
      }
    }
  }

  /// Use the already selected local recogniser on the original timeline.
  /// With cloud selected or ASR unavailable, cuts and typing still work.
  private nonisolated static func readGame(_ samples: [Float], config: AppConfig?) -> NativeTranscriber.Pass {
    let empty = NativeTranscriber.Pass(text: "")
    guard let config, config.transcription.isLocalProvider, let native = config.native else { return empty }
    var settings = native.transcription
    settings.tailRescue = false
    let answer = OSAllocatedUnfairLock<NativeTranscriber.Pass?>(initialState: nil)
    let client = DaemonClient(socketPath: settings.socketPath)
    let timeout = TakePipeline.timeout(settings, sampleCount: samples.count)
    do {
      _ = try NativeTranscriber(settings: settings).transcribeTimed(
        samples: samples,
        pcmPasses: { pcm, flow in
          let pass = try client.transcribePass(
            samples: pcm, language: native.transcription.language, flow: flow,
            modelPath: native.modelPath, modelVersion: native.transcription.modelVersion, timeout: timeout)
          answer.withLock { $0 = pass }
          return pass
        },
        wavFallback: { wav, flow in
          let pass = try client.transcribePass(
            wav: wav, language: native.transcription.language, flow: flow,
            modelPath: native.modelPath, modelVersion: native.transcription.modelVersion, timeout: timeout)
          answer.withLock { $0 = pass }
          return pass
        }
      )
      return answer.withLock { $0 } ?? empty
    } catch { return empty }
  }

  func windowWillClose(_ notification: Notification) {
    preparing?.cancel()
    review?.cancel()
    if capturing {
      capturing = false
      _ = recorder.stop()
      stopped()
    }
    closed()
  }

  func confirmQuit() -> Bool {
    let alert = NSAlert()
    alert.messageText = "Close this audio experiment and quit?"
    alert.informativeText = "The recording and unsaved edits will be discarded. Check T3 Code for any draft you already pasted."
    alert.addButton(withTitle: "Keep reviewing")
    alert.addButton(withTitle: "Discard & Quit")
    guard alert.runModal() == .alertSecondButtonReturn else { return false }
    close()
    return true
  }
}

final class SoundMarks: ObservableObject {
  @Published private(set) var marks = [Range<Int>]()
  @Published private(set) var start: Int?

  func toggle(_ now: Int) {
    guard marks.count < 12 else { return }
    if let start {
      if now - start >= 50 { marks.append(start..<now) }
      self.start = nil
    } else { start = now }
  }
}

struct ExperimentCapture: View {
  let kind: AudioExperiment
  let elapsed: () -> Int
  @ObservedObject var markers: SoundMarks
  let stop: () -> Void
  let cancel: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Circle().fill(.red).frame(width: 9, height: 9)
        Text(kind.rawValue).font(.system(size: 19, weight: .semibold, design: .rounded))
        Spacer()
        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
          let seconds = elapsed() / 1000
          Text(String(format: "%d:%02d", seconds / 60, seconds % 60)).monospacedDigit()
        }
      }
      Text(kind == .game
        ? "Say “when I jump”, pause, then imitate the sound. For exact cuts, mark each sound as you record."
        : "The entire recording becomes one WAV. Khuluma skips transcription and sound detection.")
        .fixedSize(horizontal: false, vertical: true)
      Text("Review before pasting. Close this window to return to dictation.")
        .foregroundStyle(.secondary).font(.callout)
      HStack {
        Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
        Spacer()
        if kind == .game {
          Button(markers.start != nil ? "End sound" : "Mark sound") {
            markers.toggle(elapsed())
          }.disabled(markers.marks.count == 12)
        }
        Button("Stop & Review", action: stop).buttonStyle(.borderedProminent)
      }
    }
    .padding(22).frame(width: 458).background(LabPalette.canvas)
  }
}
