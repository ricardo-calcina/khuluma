import KhulumaCore
import SwiftUI

extension SettingsView {
  @ViewBuilder var text: some View {
    dictationCard
    cleanupCard
  }

  private func toolSummary(_ names: [String]) -> String {
    switch names.count {
    case 0: return "All off"
    case 3: return "All three on"
    default: return names.joined(separator: ", ")
    }
  }

  private var dictationCard: some View {
    let enabled = [
      model.scratchpadEnabled ? "Scratchpad" : nil,
      model.developerMode ? "Developer mode" : nil,
      model.learnCorrections ? "Learning" : nil
    ].compactMap { $0 }
    return SettingsCard("Voice editing") {
      SettingsRow("Sentence undo", note: "Pause around “Dictation undo” to remove the previous sentence. The original stays in History.", first: true) {
        Toggle("Sentence undo", isOn: Binding(get: { model.voiceEditing }, set: model.setVoiceEditing))
          .labelsHidden().disabled(!model.editable)
      }
      SettingsRow("Smart cleanup",
                  note: "A local model removes restarts and natural corrections. "
                    + smartCleanupNote) {
        Toggle("Smart cleanup", isOn: Binding(get: { model.smartCleanup }, set: model.setSmartCleanup))
          .labelsHidden()
          .disabled(!model.editable)
      }
      // Disclosed: the model's state only matters once Smart cleanup is on.
      if model.smartCleanup {
        smartCleanupModelRow
      }
      SettingsRow("Spoken formatting", note: "Say “new line” or “new paragraph”.") {
        Toggle("Spoken formatting",
               isOn: setting("clean.spoken_formatting", model.config?.cleanup.spokenFormattingEnabled ?? false))
          .labelsHidden()
          .disabled(!model.editable)
      }
      details("Dictation tools", summary: toolSummary(enabled)) {
        SettingsRow("Scratchpad", note: "Draft before pasting. Originals stay in History. Edits expire on close. No Auto-send.", first: true) {
          Button("Open") { ScratchpadController.shared.show() }.disabled(model.preview)
          Toggle("Scratchpad", isOn: Binding(get: { model.scratchpadEnabled }, set: model.setScratchpadEnabled))
            .labelsHidden().disabled(!model.editable)
        }
        SettingsRow("Developer mode", note: "Say “camel case user profile” on its own. Skips screen hints and Auto-send.") {
          Toggle("Developer mode", isOn: Binding(get: { model.developerMode }, set: model.setDeveloperMode))
            .labelsHidden().disabled(!model.editable)
        }
        SettingsRow("Learn from corrections", note: "With Auto-send off, Accessibility checks edits to pasted text at the end of supported fields for up to 15 seconds. Review in Vocabulary before saving.") {
          Toggle("Learn from corrections", isOn: Binding(get: { model.learnCorrections }, set: model.setLearnCorrections))
            .labelsHidden().disabled(!model.editable)
        }
      }
    }
  }

  private func cleanupNote(_ level: CleanupLevel?) -> String? {
    switch level {
    case .off: return nil
    case .light: return "Remove fillers from your vocabulary."
    case .balanced: return "Remove fillers and repeated words, including intentional repeats."
    case .strong: return "Remove fillers, repeated words, phrases and sentences, including intentional repeats."
    case nil: return "Custom repetition settings may remove intentional repeats."
    }
  }

  private var restartNote: String {
    if model.smartCleanup { return "Paused while Smart cleanup is on." }
    if model.developerMode { return "Paused in Developer mode." }
    if model.config?.transcription.provider != "parakeet" { return "Applies only to English dictation with Parakeet." }
    if model.config?.transcription.language != "en" { return "Paused because the saved language is not English." }
    return "Turns “Can you, can you check?” into “Can you check?” and capitalises common English sentence openings."
  }

  private var smartCleanupNote: String {
    if case .ready = model.cleanupState { return "Model ready." }
    return "Requires a 29 MB download."
  }

  private func repetitionSummary(_ choice: RepetitionChoice) -> String {
    switch choice.words {
    case .keep: return choice.sentences ? "Sentences only" : "Keep all"
    case .words: return choice.sentences ? "Words and sentences" : "Words only"
    case .phrases: return choice.sentences ? "Words, phrases, sentences" : "Words and phrases"
    }
  }

  private var cleanupCard: some View {
    SettingsCard("Cleanup") {
      let clean = model.config?.cleanup.clean == "1"
      let level = CleanupLevel(enabled: clean, repeatsLevel: model.config?.cleanup.repeatsLevel ?? "0")
      SettingsRow("Cleanup level",
                  footnote: cleanupNote(level),
                  first: true) {
        KhulumaDropdown(level?.rawValue.capitalized ?? "Custom",
                        items: CleanupLevel.allCases.map { .choice($0.rawValue.capitalized, $0.rawValue) },
                        selected: level?.rawValue,
                        accessibilityLabel: "Cleanup level",
                        onSelect: { model.save("clean.level", $0) })
          .disabled(!model.editable)
      }
      if clean {
        let restarts = model.config?.cleanup.parakeetRestarts == "1"
        SettingsRow("Parakeet restarts", note: restartNote) {
          Toggle("Parakeet restarts", isOn: setting("clean.parakeet_restarts", restarts))
            .labelsHidden()
            .disabled(!model.editable)
        }
        let repeats = RepetitionChoice(level: model.config?.cleanup.repeatsLevel ?? "0")
        details("Repetition settings", summary: repetitionSummary(repeats)) {
          SettingsRow("Repeated sentences",
                      note: "A sentence of five or more words said twice in a row is kept once.",
                      first: true) {
            Toggle("Repeated sentences", isOn: Binding(
              get: { RepetitionChoice(level: model.config?.cleanup.repeatsLevel ?? "0").sentences },
              set: { on in
                var choice = RepetitionChoice(level: model.config?.cleanup.repeatsLevel ?? "0")
                choice.sentences = on
                model.save("clean.repeats_level", choice.level)
              }))
              .labelsHidden()
              .disabled(!model.editable)
          }
          SettingsRow("Repeated words", note: repeatedWordsNote, stacked: true) {
            KhulumaSegments(label: "Repeated words",
                            options: RepetitionChoice.Words.allCases.map { (value: $0, title: Self.wordsTitle($0)) },
                            selection: Binding(
                              get: { RepetitionChoice(level: model.config?.cleanup.repeatsLevel ?? "0").words },
                              set: { words in
                                var choice = RepetitionChoice(level: model.config?.cleanup.repeatsLevel ?? "0")
                                choice.words = words
                                model.save("clean.repeats_level", choice.level)
                              }),
                            compact: true, maxWidth: Self.controlWidth)
              .disabled(!model.editable)
          }
        }
      }
      let british = (model.config?.cleanup.britishSpelling ?? "1") == "1"
      let vocabulary = (model.config?.cleanup.vocabClean ?? "1") == "1"
      let active = [british ? "British" : nil, vocabulary ? "Vocabulary" : nil,
                    model.screenContextHints ? "Screen hints" : nil].compactMap { $0 }
      details("Spelling and vocabulary", summary: toolSummary(active)) {
        SettingsRow("British spelling", first: true) {
          Toggle("British spelling",
                 isOn: setting("cleanup.british_spelling", british))
            .labelsHidden()
            .disabled(!model.editable)
        }
        SettingsRow("Vocabulary corrections",
                    note: "Apply Brands and Other words replacements.") {
          Toggle("Vocabulary corrections",
                 isOn: setting("cleanup.vocabulary", vocabulary))
            .labelsHidden()
            .disabled(!model.editable)
        }
        SettingsRow("Use on-screen names as spelling hints",
                    note: "Reads the focused window's visible text on this Mac when Accessibility is allowed. Nothing is stored or sent.") {
          Toggle("Use on-screen names as spelling hints",
                 isOn: Binding(get: { model.screenContextHints }, set: model.setScreenContextHints))
            .labelsHidden()
        }
        Rule().padding(.horizontal, 14)
        manageVocabularyRow
      }
    }
  }

  // MARK: Smart cleanup's model row

  /// The local tagger's download: progress while it runs, the reason and a
  /// Retry when it fails, and one line once it is ready. A take never waits
  /// for it: until the model is installed, dictations pass through untagged.
  @ViewBuilder private var smartCleanupModelRow: some View {
    switch model.cleanupState {
    case .ready: EmptyView()
    case .downloading(let fraction):
      SettingsRow("Tagger model",
                  note: "Downloading the 29 MB model. Dictations keep the current cleanup until it is ready.",
                  child: true, stacked: true) {
        HStack(spacing: 8) {
          ProgressView(value: fraction ?? 0)
            .progressViewStyle(.linear)
          Text(fraction.map { "\(Int(($0 * 100).rounded()))%" } ?? "Starting…")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .frame(width: 62, alignment: .trailing)
            .monospacedDigit()
        }
      }
    case .verifying:
      SettingsRow("Tagger model", note: "Checking the download, then installing it.", child: true) {
        ProgressView().controlSize(.small)
      }
    case .failed(let reason):
      SettingsRow("Tagger model",
                  note: "\(reason) Dictations pass through untagged until it is installed.",
                  child: true, warning: true) {
        Button("Retry") { model.downloadCleanupModel() }
      }
    case .notInstalled:
      SettingsRow("Tagger model",
                  note: "Not installed yet. Dictations pass through untagged until it is.",
                  child: true, warning: true) {
        Button("Download") { model.downloadCleanupModel() }
      }
    case .off:
      EmptyView()
    }
  }

  private var manageVocabularyRow: some View {
    Button { model.onManageVocabulary() } label: {
      HStack(spacing: 12) {
        RingMark(symbol: "character.book.closed", size: 22)
        VStack(alignment: .leading, spacing: 2) {
          Text("Manage Vocabulary")
          Text("Edit fillers, brands, other words and examples.")
            .font(.system(size: 12)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 10)
        Image(systemName: "arrow.right")
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(Ember.accent)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 9)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Manage Vocabulary")
  }

  /// The note under "Repeated words" follows the current selection.
  private var repeatedWordsNote: String {
    switch RepetitionChoice(level: model.config?.cleanup.repeatsLevel ?? "0").words {
    case .keep:
      "Skips cleanup of repeated words and short phrases."
    case .words:
      "\u{201C}I I think\u{201D} becomes \u{201C}I think\u{201D}. Doubles such as \u{201C}had had\u{201D} are joined too."
    case .phrases:
      "\u{201C}a branded a branded entry\u{201D} becomes \u{201C}a branded entry\u{201D}. Doubles such as \u{201C}had had\u{201D} are joined too."
    }
  }

  private static func wordsTitle(_ words: RepetitionChoice.Words) -> String {
    switch words {
    case .keep: "Keep"
    case .words: "Single words"
    case .phrases: "Words and short phrases"
    }
  }
}
