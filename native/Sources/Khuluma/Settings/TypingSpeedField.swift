import SwiftUI

/// An explicitly committed assumption for Stats, independent of measured speaking pace.
struct TypingSpeedField: View {
  @ObservedObject var model: SettingsModel
  // Command Line Tools ship without the SwiftUI State macro.
  private final class Draft: ObservableObject {
    @Published var value: String?
  }
  @StateObject private var draft = Draft()

  var body: some View {
    HStack(spacing: 6) {
      TextField("Typing speed in words per minute", text: Binding(
        get: { draft.value ?? String(model.history.typingWpm) },
        set: { draft.value = $0 }))
        .labelsHidden()
        .accessibilityLabel("Typing speed in words per minute")
        .textFieldStyle(.roundedBorder)
        .multilineTextAlignment(.trailing)
        .frame(width: 60)
        .onSubmit(apply)
      Text("WPM")
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
      if let draft = draft.value, draft != String(model.history.typingWpm) {
        Button("Apply", action: apply)
          .accessibilityLabel("Apply typing speed")
      }
    }
    .disabled(!model.editable)
    .onChange(of: model.history.typingWpm) { _, _ in draft.value = nil }
  }

  private func apply() {
    guard model.editable, let draft = draft.value else { return }
    guard let speed = Int(draft.trimmingCharacters(in: .whitespacesAndNewlines)), speed > 0 else {
      model.showError("Enter a positive whole number for typing speed.")
      return
    }
    if speed == model.history.typingWpm {
      self.draft.value = nil
      model.clearStatusMessage()
      return
    }
    model.save("history.typing_wpm", String(speed))
  }
}
