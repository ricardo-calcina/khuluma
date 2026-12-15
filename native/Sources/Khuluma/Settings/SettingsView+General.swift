import KhulumaCore
import SwiftUI

extension SettingsView {
  @ViewBuilder var general: some View {
    SettingsCard("Startup") {
      SettingsRow("Start at login", first: true) {
        Toggle("Start at login", isOn: Binding(
          get: { model.loginStatus == .enabled || model.loginStatus == .requiresApproval },
          set: { _ in model.onToggleLogin(); model.loginStatus = LoginItem.status }))
          .labelsHidden()
          .disabled(AppRuntimePaths.isolated || model.preview)
      }
      if model.loginStatus == .requiresApproval {
        SettingsRow("Needs approval",
                    note: "macOS asks you to allow Khuluma as a login item.",
                    child: true, stacked: true) {
          Button("Approve in System Settings") { model.onToggleLogin() }
        }
      }
      SettingsRow("Show app icon in Dock") {
        Toggle("Show app icon in Dock", isOn: Binding(
          get: { model.dockIconPreference == .always }, set: model.setShowDockIcon))
          .labelsHidden()
          .help("Keep Khuluma in the Dock when its window is closed.")
      }
    }
    SettingsCard("History") {
      SettingsRow("Keep history for", first: true) {
        KhulumaDropdown(Self.daysTitle(model.history.retentionDays),
                        items: Self.options([1, 7, 30, 90, 0], current: model.history.retentionDays)
                          .map { .choice(Self.daysTitle($0), String($0)) },
                        selected: String(model.history.retentionDays),
                        maxWidth: 130,
                        accessibilityLabel: "Keep history for",
                        onSelect: { model.save("history.retention_days", $0) })
          .disabled(!model.editable)
      }
      SettingsRow("Keep audio for",
                  note: "Requires Diagnostic logging. Audio expires with History or sooner.") {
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
    SettingsCard("Stats") {
      SettingsRow("Typing speed", note: "For time saved in Stats.", first: true) {
        TypingSpeedField(model: model)
      }
    }
  }

  /// The menu's choices plus a hand-set value from settings.json.
  private static func options(_ base: [Int], current: Int) -> [Int] {
    base.contains(current) ? base : base + [current]
  }

  private static func daysTitle(_ days: Int) -> String {
    days <= 0 ? "Forever" : days == 1 ? "1 day" : "\(days) days"
  }

  private static func audioDaysTitle(_ days: Int) -> String {
    days <= 0 ? "Off" : days == 1 ? "1 day" : "\(days) days"
  }
}
