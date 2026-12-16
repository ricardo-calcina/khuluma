import KhulumaCore
import SwiftUI

extension SettingsView {
  @ViewBuilder var recording: some View {
    SettingsCard("Shortcuts") {
      SettingsRow("Dictation shortcut", footnote: "Press to start and stop. Control–Escape cancels.", first: true) {
        ShortcutRecorder("Dictation shortcut", value: model.config?.hotkey ?? "", isEnabled: model.editable,
                         onCapture: { model.save("app.hotkey", $0) },
                         onRecordingChange: model.onShortcutRecordingChange)
          .fixedSize()
      }
      .help("Click to record a shortcut. Press it once to start dictation, then again to finish. Control–Escape cancels dictation.")
      details("More shortcuts", summary: "Hold to talk, paste, cancel") {
        SettingsRow("Hold to talk", note: "Hold to record, release to finish.") {
          HStack(spacing: 8) {
            ShortcutRecorder("Hold to talk shortcut", value: model.holdHotkey, isEnabled: model.editable,
                             onCapture: { model.setHoldHotkey($0) },
                             onRecordingChange: model.onShortcutRecordingChange)
              .fixedSize()
            if !model.holdHotkey.isEmpty {
              Button("Clear") { model.setHoldHotkey("") }
                .accessibilityLabel("Clear hold to talk shortcut")
                .fixedSize()
            }
          }
        }
        .help("A second shortcut: hold it to record, release to finish. A quick tap discards the take.")
        // Disclosed: locking only means something once hold-to-talk is set.
        if !model.holdHotkey.isEmpty {
          SettingsRow("Double-tap to lock",
                      note: "Tap twice quickly to keep recording hands-free; press again to finish.",
                      child: true) {
            Toggle("Double-tap to lock", isOn: Binding(get: { model.holdDoubleTapLock },
                                                       set: model.setHoldDoubleTapLock))
              .labelsHidden()
          }
        }
        SettingsRow("Paste last dictation", note: "Paste again without sending.") {
          HStack(spacing: 8) {
            ShortcutRecorder("Paste last dictation shortcut", value: model.pasteLastHotkey, isEnabled: model.editable,
                             onCapture: { model.setPasteLastHotkey($0) },
                             onRecordingChange: model.onShortcutRecordingChange)
              .fixedSize()
            if !model.pasteLastHotkey.isEmpty {
              Button("Clear") { model.setPasteLastHotkey("") }
                .accessibilityLabel("Clear paste last dictation shortcut")
                .fixedSize()
            }
          }
        }
        SettingsRow("Cancel recording",
                    note: "Another shortcut to discard a take.") {
          HStack(spacing: 8) {
            ShortcutRecorder("Cancel recording shortcut", value: model.cancelHotkey, isEnabled: model.editable,
                             onCapture: { model.setCancelHotkey($0) },
                             onRecordingChange: model.onShortcutRecordingChange)
              .fixedSize()
            if !model.cancelHotkey.isEmpty {
              Button("Clear") { model.setCancelHotkey("") }
                .accessibilityLabel("Clear cancel recording shortcut")
                .fixedSize()
            }
          }
        }
      }
    }
    SettingsCard("Microphone") {
      microphoneRow
      Button { model.page = .experimental } label: {
        Label("Keep microphone ready in Experimental", systemImage: "arrow.right.circle")
          .font(.system(size: 12, weight: .medium))
      }
      .buttonStyle(.plain)
      .foregroundStyle(Ember.accentText)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 14).padding(.bottom, 10)
    }
    SettingsCard("While recording") {
      SettingsRow("Other audio", first: true, stacked: true) {
        KhulumaSegments(label: "Other audio while recording",
                        options: AudioDucking.allCases.map { (value: $0, title: $0 == .off ? "Keep playing" : $0.title) },
                        selection: Binding(get: { model.audioDucking }, set: model.selectAudioDucking),
                        compact: true, maxWidth: Self.controlWidth)
      }
      SettingsRow("Skip silent takes", note: "Discards takes with no speech before transcription.") {
        Toggle("Skip silent takes", isOn: Binding(get: { model.silenceGate }, set: model.setSilenceGate))
          .labelsHidden()
      }
      SettingsRow("Keep Mac awake") {
        Toggle("Keep Mac awake", isOn: Binding(get: { model.keepAwakeWhileRecording },
                                               set: model.setKeepAwakeWhileRecording))
          .labelsHidden()
      }
    }
  }

  /// The same choice as the menu's Microphone row, for when that is hidden:
  /// the pill names the input the next take uses.
  private var microphoneRow: some View {
    let choice = model.microphoneChoice
    let tag = choice.stored?.uid ?? ""
    var items: [DropdownItem] = []
    for (index, option) in choice.options.enumerated() {
      if index == 1, choice.options.count > 1 { items.append(.separator) }
      items.append(.choice(microphoneLabel(option), option.uid ?? "", enabled: option.connected))
    }
    let selected = choice.options.first { ($0.uid ?? "") == tag }
    return SettingsRow("", footnote: choice.note,
                       first: true, stacked: true) {
      KhulumaDropdown(selected.map { microphoneLabel($0) } ?? "System Default",
                      items: items, selected: tag, expands: true,
                      accessibilityLabel: "Microphone",
                      onSelect: { model.selectMicrophone(uid: $0.isEmpty ? nil : $0) })
        .help("Takes record from this input. A change applies from the next take.")
    }
  }

  private func microphoneLabel(_ option: MicrophoneChoice.Option) -> String {
    option.detail.map { "\(option.title) (\($0))" } ?? option.title
  }
}
