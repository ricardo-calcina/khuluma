import AppKit
import KhulumaCore
import SwiftUI
import UniformTypeIdentifiers

/// No prompt editor, sound analysis or automatic submission.
package struct WholeWAVView: View {
  @ObservedObject private var audio: ReviewAudio
  private let done: () -> Void

  package init(audio: ReviewAudio, done: @escaping () -> Void) {
    self.audio = audio
    self.done = done
  }

  package var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Label("Whole WAV", systemImage: "waveform")
          .font(.system(size: 20, weight: .semibold, design: .rounded))
        Spacer()
        Button(audio.playing ? "Stop" : "Play take") { audio.playing ? audio.stopPlaying() : audio.play() }
        Button("Done", action: done).keyboardShortcut(.cancelAction)
      }
      HStack {
        Text("One audio file · No transcript")
        Spacer()
        Text(String(format: "%.2f s", Double(audio.samples.count) / 16_000)).monospacedDigit()
      }.foregroundStyle(.secondary)
      ReviewWave(audio: audio).frame(height: 76)
        .background(LabPalette.well, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel("Entire recording")
      Text("Pasting may upload the whole recording immediately, even in a draft.").font(.callout.weight(.medium))
      Text(audio.message.isEmpty ? "Choose Paste, then click an empty T3 Code message box." : audio.message)
        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      HStack {
        Button("Save WAV…") { save() }
        Button("Copy WAV") { audio.deliver(.copy, attachment: .whole) }
        Spacer()
        Button("Paste to T3") { audio.deliver(.draft, attachment: .whole) }.disabled(audio.handedOff)
        Button("Paste & Send") { audio.deliver(.send, attachment: .whole) }.disabled(audio.handedOff)
          .buttonStyle(.borderedProminent).tint(LabPalette.mainButton)
      }
    }
    .padding(22).frame(width: 570).background(LabPalette.canvas)
    .modifier(ReviewGuard(audio: audio))
  }

  private func save() {
    audio.stopPlaying()
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "Take.wav"
    panel.allowedContentTypes = [.wav]
    guard panel.runModal() == .OK, let url = panel.url else { return }
    let samples = audio.samples
    audio.busy = true
    Task {
      defer { audio.busy = false }
      do {
        try await Task.detached { try WAVEncoder.encode(samples: samples).write(to: url, options: .atomic) }.value
        audio.message = "Saved " + url.lastPathComponent
      } catch { audio.message = "Couldn’t save the WAV. " + error.localizedDescription }
    }
  }
}
