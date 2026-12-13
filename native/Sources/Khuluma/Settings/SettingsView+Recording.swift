import KhulumaCore
import SwiftUI

extension SettingsView {
  private var indicatorSummary: String {
    let hud = model.hud
    let style: String
    switch hud.style {
    case .hearthBlueCore: style = "Blue core"
    case .hearthBlue: style = "Blue flame"
    default: style = hud.style.title
    }
    return style + " · " + hud.position.title + (hud.showTimer ? " · Timer" : "")
  }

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
    }
    SettingsCard("While recording") {
      SettingsRow("Other audio", first: true) {
        KhulumaSegments(label: "Other audio while recording",
                        options: AudioDucking.allCases.map { (value: $0, title: $0.title) },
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
    SettingsCard("On-screen indicator") {
      SettingsRow("Show on-screen indicator", first: true) {
        Toggle("Show on-screen indicator", isOn: Binding(get: { model.showRecordingHUD },
                                                         set: model.setShowRecordingHUD))
          .labelsHidden()
      }
      // Disclosed: position, style and timer only apply to a visible indicator.
      if model.showRecordingHUD {
        details("Appearance and position", summary: indicatorSummary) {
          SettingsRow("Show elapsed time", first: true) {
            Toggle("Show elapsed time", isOn: setting("hud.show_timer", model.hud.showTimer))
              .labelsHidden()
              .disabled(!model.editable)
          }
          SettingsRow("Indicator position", child: true, stacked: true) {
            KhulumaSegments(label: "Indicator position",
                            options: HUDPosition.allCases.map { (value: $0, title: $0.title) },
                            selection: Binding(get: { model.hud.position },
                                               set: { model.save("hud.position", $0.rawValue) }),
                            compact: true, maxWidth: Self.controlWidth)
              .disabled(!model.editable)
          }
          SettingsRow("Indicator style", child: true) {
            KhulumaDropdown(model.hud.style.title,
                            items: HUDStyle.allCases.map { .choice($0.title, $0.rawValue) },
                            selected: model.hud.style.rawValue,
                            accessibilityLabel: "Indicator style",
                            onSelect: { model.save("hud.style", $0) })
              .disabled(!model.editable)
          }
          SettingsRow("Indicator colour", child: true, stacked: true) {
            KhulumaSegments(label: "Indicator colour",
                            options: HUDPalette.allCases.map {
                              (value: $0, title: $0 == .ember ? model.hud.style.colourTitle : $0.title)
                            },
                            selection: Binding(get: { model.hud.palette },
                                               set: { model.save("hud.palette", $0.rawValue) }),
                            compact: true, maxWidth: Self.controlWidth)
              .disabled(!model.editable)
          }
          SettingsRow("Cancelled indicator", child: true, stacked: true) {
            KhulumaSegments(label: "Cancelled indicator",
                            options: HUDCancelStyle.allCases.map { (value: $0, title: $0.title) },
                            selection: Binding(get: { model.hud.cancelStyle },
                                               set: { model.save("hud.cancel_style", $0.rawValue) }),
                            compact: true, maxWidth: Self.controlWidth)
              .disabled(!model.editable)
          }
          SettingsRow("No speech indicator",
                      note: "Applies when Skip silent takes is on.",
                      child: true, stacked: true) {
            KhulumaSegments(label: "No speech indicator",
                            options: HUDNoSpeechStyle.allCases.map { (value: $0, title: $0.title) },
                            selection: Binding(get: { model.hud.noSpeechStyle },
                                               set: { model.save("hud.no_speech_style", $0.rawValue) }),
                            compact: true, maxWidth: Self.controlWidth)
              .disabled(!model.editable)
          }
          SettingsRow("Transcribing label", child: true, stacked: true) {
            KhulumaSegments(label: "Transcribing label",
                            options: HUDTranscribingCasing.allCases.map { (value: $0, title: $0.title) },
                            selection: Binding(get: { model.hud.transcribingCasing },
                                               set: { model.save("hud.transcribing_casing", $0.rawValue) }),
                            compact: true, maxWidth: Self.controlWidth)
              .disabled(!model.editable)
          }
        }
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
