import KhulumaCore
import SwiftUI

extension SettingsView {
  @ViewBuilder var cloud: some View {
    Text("Audio only leaves this Mac when you choose Scribe or Transcribe with Cloud.")
      .font(.system(size: 12)).foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.top, 8)
    SettingsCard("OpenAI") {
      SettingsRow("Cloud cleanup", note: "Uses your paid OpenAI API key.",
                  footnote: "Sends only the locally processed text of new dictations to OpenAI (gpt-4.1-mini). "
                    + "No audio goes to OpenAI. If cleanup fails, Khuluma uses the local text.",
                  first: true) {
        Toggle("Cloud cleanup", isOn: Binding(get: { model.cloudCleanupEnabled }, set: model.setCloudCleanup))
          .labelsHidden()
          .disabled(!model.cloudKeyAvailable && !model.cloudCleanupEnabled)
      }
      SettingsRow("OpenAI key", note: model.cloudKeyAvailable ? "In Keychain" : "Save a key to enable cleanup.",
                  stacked: true) {
        HStack(spacing: 8) {
          SecureField("API key", text: $model.cloudKeyDraft)
            .labelsHidden().frame(minWidth: 72, maxWidth: 110)
            .accessibilityLabel("OpenAI API key")
            .onSubmit { model.saveCloudKey() }
          Button("Save") { model.saveCloudKey() }
            .fixedSize()
            .disabled(model.cloudKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          if model.cloudKeyAvailable {
            Button("Remove") { model.removeCloudKey() }
              .fixedSize()
          }
          Spacer(minLength: 0)
        }
      }
    }
    .disabled(!model.cloudCleanupAvailable)
    .onAppear { model.refreshCloudKey() }
    SettingsCard("ElevenLabs") {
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
