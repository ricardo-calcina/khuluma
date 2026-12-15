import KhulumaCore
import SwiftUI

extension SettingsView {
  @ViewBuilder var advanced: some View {
    SettingsCard("Diagnostics") {
      SettingsRow("Diagnostic logging",
                  note: "Keeps recording audio and debug files. Audio follows your history retention settings.",
                  first: true) {
        Toggle("Diagnostic logging", isOn: setting("debug.keep_logs", model.config?.transcription.keepLogs ?? false))
          .labelsHidden()
          .disabled(!model.editable)
      }
    }
    SettingsCard("Files") {
      SettingsRow("Log", note: "Usage stats contain counts and durations, never dictated text.", first: true) {
        Button("Open Log") { model.onOpenLog() }
          .help("Open Khuluma’s diagnostic log. Usage stats contain counts and durations, never dictated text.")
      }
      SettingsRow("Configuration", note: "The configuration file, for advanced settings.") {
        Button("Open Config") { model.onOpenConfig() }.disabled(model.config == nil)
          .help("Open the configuration file for advanced settings.")
      }
      SettingsRow("Reload", note: "Read changes to your configuration and shell environment.") {
        Button("Reload Settings") { model.onReload() }.disabled(model.saving)
          .help("Read changes to your configuration and shell environment.")
      }
    }
    SettingsCard("Labs") {
      SettingsRow("Game mode", note: "Record one prompt with imitated sounds. Review the cuts and named WAVs before pasting into T3 Code.", first: true) {
        Button("Record…") { model.onAudioExperiment(.game) }.disabled(model.recording || model.saving)
          .accessibilityLabel("Record game sounds")
      }
      SettingsRow("Whole WAV", note: "Record and review a single audio file. Skip transcription and sound detection.") {
        Button("Record…") { model.onAudioExperiment(.whole) }.disabled(model.recording || model.saving)
          .accessibilityLabel("Record whole WAV")
      }
    }
    SettingsCard("Experiments") {
      SettingsRow("Keep microphone ready",
                  note: "Starts recording instantly and keeps the first word. The microphone indicator stays on while Khuluma runs.",
                  first: true) {
        Toggle("Keep microphone ready", isOn: Binding(get: { model.keepMicReady }, set: model.setKeepMicReady))
          .labelsHidden()
      }
    }
  }
}
