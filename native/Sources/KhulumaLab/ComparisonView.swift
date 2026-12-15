import KhulumaAudioLab
import KhulumaCore
import SwiftUI

/// A second opinion is optional. Never resolve two readings by silently
/// favouring the more fluent one. Changes are computed against the editor.
struct ComparisonView: View {
  @ObservedObject var lab: LabSession

  private var differences: [PromptComparison.Difference] {
    let all = lab.comparison?.differences ?? []
    return all.filter(\.isCritical) + all.filter { !$0.isCritical }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        VStack(alignment: .leading, spacing: 5) {
          Text("Compare readings").font(.system(size: 20, weight: .semibold, design: .rounded))
          Text("One recording · \(lab.draft?.model.name ?? "Prompt") and \(lab.other?.model.name ?? "alternative")")
            .foregroundStyle(.secondary)
        }
        Spacer()
        Picker("Compare", selection: $lab.showFull) {
          Text("Differences").tag(false)
          Text("Full text").tag(true)
        }.pickerStyle(.segmented).labelsHidden().frame(width: 205)
      }.padding(22)
      Divider()
      if lab.showFull {
        ScrollView {
          VStack(alignment: .leading, spacing: 20) {
            reading("Your prompt", text: lab.text)
            Divider()
            reading(lab.other?.model.name ?? "Second reading", text: lab.alternative)
          }.padding(22).textSelection(.enabled)
        }
      } else if differences.isEmpty {
        VStack(spacing: 12) {
          Text("No more suggested changes").font(.headline)
          Text("Some differences, such as punctuation and repeated words, only appear in the full text.")
            .multilineTextAlignment(.center).frame(maxWidth: 340).foregroundStyle(.secondary)
          Button("See both readings") { lab.showFull = true }
        }.frame(maxHeight: .infinity)
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(differences) { change in
              difference(change)
              Divider()
            }
          }
          .padding(.horizontal, 22)
        }
      }
      Divider()
      HStack(spacing: 10) {
        if lab.playing { Button("Stop replay") { lab.stopPlaying() } }
        if let title = lab.undoTitle {
          Button(title) { lab.undoEdit() }
        }
        Spacer()
        if lab.showFull {
          Button("Use \(lab.other?.model.name ?? "second reading")") { lab.useOther() }
            .disabled(lab.text == lab.alternative)
            .help("Replace the whole wording. You can undo this change.")
        }
        Button("Done") { lab.showComparison = false }
          .keyboardShortcut(.defaultAction).frame(minWidth: 70)
      }
      .controlSize(.large).padding(18)
    }
    .frame(width: 600, height: 445)
    .background(LabPalette.canvas)
    .tint(LabPalette.accent)
    .onDisappear { lab.stopPlaying() }
    .onExitCommand { lab.showComparison = false }
  }

  private func reading(_ name: String, text: String) -> some View {
    VStack(alignment: .leading, spacing: 9) {
      Text(name).font(.headline).foregroundStyle(LabPalette.accent)
      Text(verbatim: text).font(.system(size: 15)).lineSpacing(4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private func difference(_ change: PromptComparison.Difference) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        if change.isCritical {
          Image(systemName: "exclamationmark.circle.fill").foregroundStyle(LabPalette.accent)
            .accessibilityLabel("Check this detail")
            .help("A number, negation, instruction or code spelling may differ.")
        }
        Text(change.original.isEmpty ? "Missing here" : change.original)
          .fontWeight(.medium)
        Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
        Text(change.replacement.isEmpty ? "Omitted" : change.replacement)
          .fontWeight(.semibold).foregroundStyle(LabPalette.accent)
        Spacer(minLength: 12)
        if let a = change.startMs, let b = change.endMs {
          Button { lab.replay(a, b) } label: {
            Image(systemName: "play.fill").frame(width: 16)
          }
          .help("Replay this passage").accessibilityLabel("Replay this passage")
        }
        Button(change.replacement.isEmpty ? "Remove" : change.original.isEmpty ? "Insert" : "Use wording") {
          lab.use(change)
        }
      }.font(.system(size: 14))
      Text(verbatim: change.context).foregroundStyle(.secondary).lineSpacing(2)
    }
    .fixedSize(horizontal: false, vertical: true).padding(.vertical, 15)
  }
}
