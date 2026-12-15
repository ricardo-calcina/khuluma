import KhulumaCore
import SwiftUI

extension SettingsView {
  @ViewBuilder var diagnostics: some View {
    SettingsCard("Logging") {
      SettingsRow("Diagnostic logging",
                  note: "Keep debug files and choose whether to save audio.",
                  first: true) {
        Toggle("Diagnostic logging", isOn: setting("debug.keep_logs", model.config?.transcription.keepLogs ?? false))
          .labelsHidden()
          .disabled(!model.editable)
      }
      if model.config?.transcription.keepLogs == true {
        SettingsRow("Keep audio for",
                    note: "Audio expires with History or sooner.") {
          KhulumaDropdown(Self.audioDaysTitle(model.history.audioRetentionDays),
                          items: Self.options([0, 1, 2, 7], current: model.history.audioRetentionDays).map { days in
                            .choice(Self.audioDaysTitle(days), String(days),
                                    enabled: HistoryRetention.clampedAudio(days, history: model.history.retentionDays) == days)
                          },
                          selected: String(model.history.audioRetentionDays),
                          maxWidth: 130,
                          accessibilityLabel: "Keep audio for",
                          onSelect: { model.save("history.audio_retention_days", $0) })
            .disabled(!model.editable)
        }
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
