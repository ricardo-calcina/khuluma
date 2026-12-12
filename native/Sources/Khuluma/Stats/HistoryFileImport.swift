import AppKit
import KhulumaCore
import SwiftUI

struct HistoryFileImport: View {
  @ObservedObject var model: HistoryModel
  private final class Interaction: ObservableObject {
    @Published var targeted = false
    @Published var showingFailures = false
  }
  @StateObject private var interaction = Interaction()

  var body: some View {
    VStack(spacing: 8) {
      if model.importingCount > 0 {
        HStack {
          ProgressView().controlSize(.small)
          Text(model.importingCount == 1 ? "Transcribing a file locally…"
               : "Transcribing \(model.importingCount) files locally…")
          Spacer()
        }
        .frame(minHeight: 32)
      } else {
        HStack {
          Image(systemName: "waveform").foregroundStyle(Ember.accent)
          VStack(alignment: .leading, spacing: 2) {
            Text("Drop audio or video to transcribe locally").fontWeight(.medium)
            Text("Saves a new .txt beside each file.").font(.caption).foregroundStyle(.secondary)
          }
          Spacer(minLength: 0)
          Button("Choose Files…", action: chooseFiles).fixedSize()
        }
        if let result = model.fileResult { feedback(result) }
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 9)
    .background {
      let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
      shape.fill(interaction.targeted ? Ember.selection : Surface.well)
      shape.strokeBorder(interaction.targeted ? Ember.accent : Surface.controlBorder,
                         style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
    }
    .contentShape(Rectangle())
    .dropDestination(for: URL.self) { urls, _ in
      model.importFiles(urls)
    } isTargeted: { over in
      interaction.targeted = over && model.importingCount == 0
    }
  }

  private func feedback(_ result: FileImportResult) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack {
        Text(result.summary).lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 0)
        if !result.files.isEmpty {
          Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(result.files) }
            .buttonStyle(.plain).foregroundStyle(Ember.accentText).fixedSize()
        }
        Button { model.fileResult = nil } label: { Image(systemName: "xmark") }
          .buttonStyle(KhulumaIconButtonStyle())
          .accessibilityLabel("Dismiss file transcription results")
      }
      if let failure = result.failures.first {
        Button { interaction.showingFailures = true } label: {
          Label(failure, systemImage: "exclamationmark.triangle")
            .lineLimit(2).truncationMode(.middle)
        }
        .buttonStyle(.plain).foregroundStyle(Ember.accentText)
        .help("Show all errors")
        .popover(isPresented: $interaction.showingFailures) {
          ScrollView {
            Text(result.failures.joined(separator: "\n\n"))
              .textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding()
          }
          .frame(width: 340, height: 160)
        }
      }
    }
    .font(.callout)
  }

  private func chooseFiles() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = FileImportResult.mediaTypes
    panel.allowsMultipleSelection = true
    panel.message = "Transcribe locally and save a new .txt beside each file."
    panel.prompt = "Transcribe"
    guard panel.runModal() == .OK else { return }
    model.importFiles(panel.urls)
  }
}
