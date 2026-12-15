import KhulumaCore
import SwiftUI

extension SettingsView {
  @ViewBuilder var cloud: some View {
    Text("Audio only leaves this Mac when you choose Scribe or Transcribe with Cloud.")
      .font(.system(size: 12)).foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.top, 8)
    SettingsCard("Cloud transcription") {
      let available = model.config?.transcription.keyAvailable == true
      SettingsRow("ElevenLabs key", note: Self.keyStatus(model.keySource, available: available),
                  footnote: "Used for Scribe dictation and Finder's Transcribe with Cloud. Saved keys go in Keychain.",
                  first: true, stacked: true) {
        HStack(spacing: 8) {
          // Flexible, so Save and Remove always fit beside it.
          SecureField("API key", text: $model.keyDraft)
            .labelsHidden().frame(minWidth: 72, maxWidth: 110)
            .accessibilityLabel("ElevenLabs API key")
            .onSubmit { model.saveKey() }
          Button("Save") { model.saveKey() }
            .fixedSize()
            .disabled(model.keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          if model.keySource == .keychain {
            Button("Remove") { model.removeKey() }
              .fixedSize()
          }
          Spacer(minLength: 0)
        }
      }
    }
  }

  private static func keyStatus(_ source: ScribeCredential.Source?, available: Bool) -> String {
    switch source {
    case .keychain?: return "In Keychain"
    case .environment?, .shellSettings?: return "From shell settings"
    case nil: return available ? "Available" : "Missing"
    }
  }
}
