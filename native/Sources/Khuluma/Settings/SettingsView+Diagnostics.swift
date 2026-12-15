import KhulumaCore
import SwiftUI

extension SettingsView {
  @ViewBuilder var diagnostics: some View {
    SettingsCard("Logging") {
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
  }
}
