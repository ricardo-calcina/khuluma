import KhulumaCore
import SwiftUI

extension SettingsView {
  private struct Provider: Identifiable {
    let id: String
    let title: String
    let detail: String
  }

  private var localSpeed: TranscriptionSettings.LocalSpeed? { model.config?.transcription.localSpeed }
  private var useUltra: Bool { localSpeed?.enabled == true && localSpeed?.ultra == true }
  private var useNanoFast: Bool {
    localSpeed?.enabled == true && localSpeed?.nano == true && model.config?.transcription.language == "en"
  }

  /// The three models, each saying what choosing it does. Scribe names the
  /// upload before it is chosen.
  private var providers: [Provider] {
    [
      Provider(id: "parakeet", title: localModelTitle,
               detail: useUltra ? "Fast offline dictation with a shorter pass for brief phrases."
                 : "Fast local dictation on this Mac. 25 European languages, works offline."),
      Provider(id: "cohere", title: useNanoFast ? "Cohere Nano Fast · Local" : "Cohere 2.0 Nano · Local",
               detail: useNanoFast ? "Nano checks each word of a local draft. Uses standard Nano outside English."
                 : "Local clean dictation on this Mac. 14 languages, strong proper-noun accuracy."),
      Provider(id: "elevenlabs", title: "ElevenLabs Scribe v2 · Cloud",
               detail: "Uploads new and recovered dictation to ElevenLabs and uses your credits."),
    ]
  }

  @ViewBuilder var transcription: some View {
    SettingsCard("Dictation model") {
      VStack(spacing: 6) {
        ForEach(providers) { provider in
          ModelTile(title: provider.title, detail: provider.detail,
                    selected: model.provider == provider.id, enabled: model.editable) {
            guard provider.id != model.provider else { return }
            model.save("transcription.provider", provider.id)
          }
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      if let localSpeed, model.isLocalProvider {
        SettingsRow("Faster local models",
                    note: "Use Nano Fast for English and Parakeet Ultra when installed. Turn off for the standard models.") {
          Toggle("Faster local models", isOn: setting("transcription.fast_local_models", localSpeed.enabled))
            .labelsHidden()
            .disabled(!model.editable)
        }
      }
      if model.provider == "elevenlabs", model.config?.transcription.keyAvailable != true {
        SettingsRow("Scribe needs an ElevenLabs key.", warning: true) {
          Text("Add it under Cloud transcription below.").foregroundStyle(.secondary)
        }
      }
    }
    SettingsCard("Options") {
      if model.isLocalProvider {
        SettingsRow("Transcribe while recording",
                    note: "Finishes long dictation faster and saves the recording to disk as you speak. Local models only.",
                    first: true) {
          Toggle("Transcribe while recording", isOn: Binding(get: { model.liveTranscription },
                                                             set: model.setLiveTranscription))
            .labelsHidden()
        }
      }
      if showsLanguage {
        SettingsRow("Language", note: languageNote, first: !model.isLocalProvider) {
          KhulumaDropdown(languageTitle(model.config?.transcription.language ?? "en"),
                          items: (showsCohereLanguage ? cohereLanguageCodes : languageCodes)
                            .map { .choice(languageTitle($0), $0) },
                          selected: model.config?.transcription.language ?? "en",
                          maxWidth: 150,
                          accessibilityLabel: "Language",
                          onSelect: { model.save("transcription.language", $0) })
            .disabled(!model.editable)
        }
      }
      if model.provider == "elevenlabs" {
        SettingsRow("Label sounds", note: "Include labels like (laughter) in Scribe dictation.") {
          Toggle("Label sounds", isOn: setting("transcription.scribe_tag_audio_events",
                                               model.config?.transcription.scribeTagAudioEvents ?? true))
            .labelsHidden()
            .disabled(!model.editable)
            .help("Include labels for sounds such as laughter in Scribe dictation.")
        }
      }
    }
    cloud
  }

  /// Scribe and Cohere take a language; Parakeet is multilingual on its own.
  var showsLanguage: Bool { model.provider == "elevenlabs" || showsCohereLanguage }
  private var showsCohereLanguage: Bool { model.provider == "cohere" }

  private var languageNote: String {
    showsCohereLanguage
      ? "Auto-detect, or one of the 14 languages Cohere 2.0 Nano recognises."
      : "Auto-detect lets Scribe recognise the language of each recording."
  }

  /// The languages Cohere Transcribe 2.0 Nano recognises (its own prompt set).
  static let cohereLanguages = TranscriptionSettings.cohereLanguages

  /// Auto-detect, Cohere's 14 languages, and any other code set in config.
  private var cohereLanguageCodes: [String] {
    let common = ["auto"] + Self.cohereLanguages
    let current = model.config?.transcription.language ?? "en"
    return common.contains(current) ? common : common + [current]
  }

  /// Parakeet's title, always naming a Parakeet version: the settings'
  /// model_version reads `cohere-2-nano` while Cohere is selected, which has
  /// no place in this card.
  private var localModelTitle: String {
    if useUltra { return "Parakeet Ultra · Local" }
    let stored = model.config?.transcription.modelVersion
    let version = (stored == "v2" || stored == "v3") ? stored! : "v3"
    return "Parakeet \(version) · Local"
  }

  /// Auto-detect, common Scribe languages, and any other code set in config.
  private var languageCodes: [String] {
    let common = ["auto", "en", "es", "fr", "de", "it", "pt", "nl", "zu", "af", "ar", "hi", "ja", "zh"]
    let current = model.config?.transcription.language ?? "en"
    return common.contains(current) ? common : common + [current]
  }

  private func languageTitle(_ code: String) -> String {
    code == "auto" ? "Auto-detect" : Locale.current.localizedString(forLanguageCode: code) ?? code
  }
}

/// One dictation model as a radio card: an ember ring, a name and what
/// choosing it does.
private struct ModelTile: View {
  let title: String
  let detail: String
  let selected: Bool
  var enabled = true
  let action: () -> Void
  // Not @State: the Command Line Tools have no SwiftUI macro plugin.
  @StateObject private var hover = HoverState()

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    Button(action: action) {
      HStack(alignment: .top, spacing: 10) {
        Circle()
          .fill(selected ? Ember.accent : Surface.control)
          .overlay(Circle().fill(.white).padding(4).opacity(selected ? 1 : 0))
          .overlay(Circle().strokeBorder(Surface.controlBorder, lineWidth: selected ? 0 : 0.5))
          .frame(width: 14, height: 14)
          .padding(.top, 1)
        VStack(alignment: .leading, spacing: 1) {
          Text(title)
            .font(.system(size: 14, weight: .semibold))
            .fixedSize(horizontal: false, vertical: true)
          Text(detail)
            .font(.system(size: 12)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 9)
      .background(shape.fill(selected ? Ember.accent.opacity(0.06)
                                     : hover.active && enabled ? Ink.track : Surface.canvas))
      .overlay(shape.strokeBorder(selected ? Ember.accent : Ink.rule, lineWidth: selected ? 1.5 : 1))
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .disabled(!enabled)
    .onHover { hover.active = $0 }
    .opacity(enabled ? 1 : 0.45)
    .accessibilityLabel("\(title), \(detail)")
    .accessibilityAddTraits(.isButton)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}
