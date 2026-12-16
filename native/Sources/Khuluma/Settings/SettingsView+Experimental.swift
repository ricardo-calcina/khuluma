import KhulumaCore
import SwiftUI

extension SettingsView {
  /// Cards closest to the top are the likeliest to become defaults.
  @ViewBuilder var experimental: some View {
    SettingsCard("Spelling") {
      SettingsRow("Words on screen",
                  note: "Reads the text of the window you dictate into and fixes names heard a letter off, such as Telnix for Telnyx. Needs Accessibility. What it reads is never stored or sent.",
                  first: true) {
        Toggle("Words on screen", isOn: Binding(get: { model.screenWords }, set: model.setScreenWords))
          .labelsHidden()
      }
    }
    SettingsCard("Microphone") {
      SettingsRow("Keep microphone ready",
                  note: "Starts recording instantly and keeps the first word. The microphone indicator stays on while Khuluma runs.",
                  first: true) {
        Toggle("Keep microphone ready", isOn: Binding(get: { model.keepMicReady }, set: model.setKeepMicReady))
          .labelsHidden()
      }
    }
    SettingsCard("Dictation tools") {
      SettingsRow("Scratchpad", note: "Draft before pasting. Originals stay in History. Edits expire on close. No Auto-send.", first: true) {
        Button("Open") { ScratchpadController.shared.show() }.disabled(model.preview)
        Toggle("Scratchpad", isOn: Binding(get: { model.scratchpadEnabled }, set: model.setScratchpadEnabled))
          .labelsHidden().disabled(!model.editable)
      }
      SettingsRow("Developer mode", note: "Say “camel case user profile” on its own. Skips screen hints and Auto-send.") {
        Toggle("Developer mode", isOn: Binding(get: { model.developerMode }, set: model.setDeveloperMode))
          .labelsHidden().disabled(!model.editable)
      }
    }
    SettingsCard("One-off recordings") {
      SettingsRow("Game mode", note: "Record one prompt with imitated sounds. Review the cuts and named WAVs before pasting into T3 Code. Draft attachments may upload immediately.", first: true) {
        Button("Record…") { model.onAudioExperiment(.game) }.disabled(model.recording || model.saving)
          .accessibilityLabel("Record game sounds")
      }
      SettingsRow("Whole WAV", note: "Record and review a single audio file. Skip transcription and sound detection. Draft attachments may upload immediately.") {
        Button("Record…") { model.onAudioExperiment(.whole) }.disabled(model.recording || model.saving)
          .accessibilityLabel("Record whole WAV")
      }
    }
  }
}
