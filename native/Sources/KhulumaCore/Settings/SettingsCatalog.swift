import Foundation

/// Shared by the Settings finder and the local helper. Entries without a key
/// are directions to a control in the app, never a way to read its contents.
public struct SettingTopic: Sendable, Identifiable {
  public let page: String
  public let card: String
  public let title: String
  public let disclosure: String?
  public let key: String?
  public let choices: [String]
  public let hint: String
  let helperOnly: Bool
  let preference: String?
  public var id: String { page + "/" + card + "/" + title }

  private init(_ page: String, _ card: String, _ title: String, _ key: String? = nil,
               _ choices: [String] = ["true", "false"], in disclosure: String? = nil,
               preference: String? = nil, helperOnly: Bool = false, hint: String = "") {
    self.page = page
    self.card = card
    self.title = title
    self.key = key
    self.choices = key == nil ? [] : choices
    self.disclosure = disclosure
    self.preference = preference
    self.helperOnly = helperOnly
    self.hint = hint
  }

  public static let all: [Self] = [
    .init("General", "Appearance", "Window theme", hint: "Default follows light or dark mode. Also available are Dracula, Catppuccin Mocha and Ivory"),
    .init("General", "Startup", "Start at login", hint: "Launch on startup"),
    .init("General", "Startup", "Show app icon in Dock"),
    .init("General", "Menu bar and Stats", "Icon style", hint: "Menu bar icons"),
    .init("General", "Menu bar and Stats", "Menu figures", in: "Menu statistics", hint: "Today or all time"),
    .init("General", "Menu bar and Stats", "Show last 7 days in menu", in: "Menu statistics"),
    .init("General", "History", "Keep history for", hint: "Retention for transcripts"),
    .init("General", "History", "Keep audio for", hint: "Retention for recordings"),
    .init("General", "Menu bar and Stats", "Typing speed", "history.typing_wpm", [], in: "Menu statistics", hint: "Positive whole number in words per minute"),
    .init("Recording", "Shortcuts", "Dictation shortcut", hint: "Hotkey to start and stop recording"),
    .init("Recording", "Shortcuts", "Hold to talk", in: "More shortcuts", hint: "Double-tap to lock"),
    .init("Recording", "Shortcuts", "Double-tap to lock", in: "More shortcuts", hint: "Hands-free hold to talk"),
    .init("Recording", "Shortcuts", "Cancel recording", in: "More shortcuts"),
    .init("Recording", "Shortcuts", "Paste last dictation", in: "More shortcuts"),
    .init("Recording", "Microphone", "Microphone", hint: "Choose a mic or audio input device"),
    .init("Recording", "While recording", "Other audio", hint: "Mute or duck music"),
    .init("Recording", "While recording", "Skip silent takes"),
    .init("Recording", "While recording", "Keep Mac awake", "recording.keep_awake", preference: "keepAwakeWhileRecording"),
    .init("Recording", "On-screen indicator", "Show on-screen indicator", "hud.enabled", preference: "showRecordingHUD"),
    .init("Recording", "On-screen indicator", "Indicator position", "hud.position", HUDPosition.allCases.map(\.rawValue), in: "Appearance and position"),
    .init("Recording", "On-screen indicator", "Holiday themes", "hud.holiday_themes", in: "Appearance and position", hint: "Automatic seasonal calendar switch " + HUDStyle.holidays.map(\.variantTitle).joined(separator: " ")),
    .init("Recording", "On-screen indicator", "Indicator style", "hud.style", HUDStyle.allCases.map(\.rawValue), in: "Appearance and position", hint: "Waveform and animation holidays Christmas fireworks bunny pumpkins hearts shamrock Day of the Dead " + HUDStyle.allCases.map(\.title).joined(separator: " ")),
    .init("Recording", "On-screen indicator", "Border", "hud.border", HUDBorder.allCases.map(\.rawValue), in: "Appearance and position", hint: "Solid edge Outer glow Inner glow Recessed"),
    .init("Recording", "On-screen indicator", "Border colour", "hud.border_colour", [], in: "Appearance and position", hint: "Color Hex Terracotta Ember Rose Iris Lagoon"),
    .init("Recording", "On-screen indicator", "Indicator colour", "hud.palette", HUDPalette.allCases.map(\.rawValue), in: "Appearance and position", hint: "Color"),
    .init("Recording", "On-screen indicator", "Cancelled indicator", "hud.cancel_style", HUDCancelStyle.allCases.map(\.rawValue), in: "Appearance and position"),
    .init("Recording", "On-screen indicator", "No speech indicator", "hud.no_speech_style", HUDNoSpeechStyle.allCases.map(\.rawValue), in: "Appearance and position"),
    .init("Recording", "On-screen indicator", "Transcribing indicator", "hud.transcribing_style", HUDTranscribingStyle.allCases.map(\.rawValue), in: "Appearance and position"),
    .init("Recording", "On-screen indicator", "Transcribing label", "hud.transcribing_casing", HUDTranscribingCasing.allCases.map(\.rawValue), in: "Appearance and position"),
    .init("Recording", "On-screen indicator", "Show elapsed time", "hud.show_timer", in: "Appearance and position"),
    .init("Transcription", "Dictation model", "Dictation model", hint: "Cohere, Parakeet or ElevenLabs Scribe"),
    .init("Transcription", "Dictation model", "Faster local models", hint: "Cohere Nano Fast and Parakeet Ultra when installed"),
    .init("Transcription", "Dictation", "Transcribe while recording", "transcription.live", preference: "liveTranscription", hint: "Faster transcription for long takes. Local models save audio to disk as you speak."),
    .init("Transcription", "Dictation", "Language", "transcription.language", [], hint: "auto or a two or three letter lowercase language code for Cohere or Scribe"),
    .init("Transcription", "Dictation", "Label sounds", hint: "Scribe audio events"),
    .init("Delivery", "Paste and send", "Auto-send", hint: "Send after pasting"),
    .init("Delivery", "Paste and send", "Send delay", hint: "Auto-send delay after pasting in milliseconds"),
    .init("Delivery", "Paste and send", "Paste target", hint: "Frontmost app, Starting app, Where I started, T3 or starting app"),
    .init("Delivery", "Paste and send", "Send key", in: "Send key and clipboard", hint: "Return, Control–J or Command–Return"),
    .init("Delivery", "Paste and send", "Paste without sending", in: "Send key and clipboard"),
    .init("Delivery", "Paste and send", "Restore clipboard after pasting", "inline.restore_clipboard", in: "Send key and clipboard"),
    .init("Delivery", "Paste and send", "App rules", in: "App rules", hint: "Per-app Auto-send and spoken formatting"),
    .init("Text", "Voice editing", "Sentence undo", "text.sentence_undo", preference: "voiceEditing", hint: "Pause around Dictation undo to remove the previous sentence"),
    .init("Text", "Voice editing", "Smart cleanup", hint: "Local model for restarts and natural corrections"),
    .init("Text", "Voice editing", "Spoken formatting", "cleanup.spoken_formatting", hint: "New line or new paragraph"),
    .init("Text", "Voice editing", "Scratchpad", in: "Dictation tools", hint: "Collect a draft"),
    .init("Text", "Voice editing", "Developer mode", in: "Dictation tools"),
    .init("Text", "Voice editing", "Learn from corrections", in: "Dictation tools"),
    .init("Text", "Cleanup", "Cleanup level", "cleanup.level", ["off", "light", "balanced", "strong"], hint: "Remove fillers and repeats, or choose Off to keep both"),
    .init("Text", "Cleanup", "Remove fillers and repeats", "cleanup.enabled", helperOnly: true, hint: "Toggle cleanup without changing the repetition settings"),
    .init("Text", "Cleanup", "Parakeet restarts", hint: "English dictation, stutters and sentence capitals"),
    .init("Text", "Cleanup", "Repeated sentences", in: "Repetition settings", hint: "Requires cleanup"),
    .init("Text", "Cleanup", "Repeated words", "cleanup.repeats_level", (0...5).map(String.init), in: "Repetition settings", hint: "Requires cleanup. Levels 3–5 also remove repeated sentences."),
    .init("Text", "Cleanup", "British spelling", "cleanup.british_spelling", in: "Spelling and vocabulary"),
    .init("Text", "Cleanup", "Vocabulary corrections", "cleanup.vocabulary", in: "Spelling and vocabulary"),
    .init("Text", "Cleanup", "Use on-screen names as spelling hints", in: "Spelling and vocabulary"),
    .init("Snippets", "Saved on this Mac", "Add snippet", hint: "Expand saved phrases"),
    .init("Sounds", "Sounds", "Play sounds", "audio.sounds.enabled", hint: "Master switch for chimes"),
    .init("Sounds", "Events", "Recording starts", "audio.sounds.start.enabled"),
    .init("Sounds", "Events", "Recording stops", "audio.sounds.process.enabled"),
    .init("Sounds", "Events", "Text delivered", "audio.sounds.stop.enabled"),
    .init("Sounds", "Events", "Cancelled", "audio.sounds.cancel.enabled"),
    .init("Sounds", "Events", "Problem", "audio.sounds.error.enabled"),
    .init("Sounds", "Files", "Sounds folder"),
    .init("Cloud", "ElevenLabs", "ElevenLabs key", hint: "Scribe audio uploads"),
    .init("Advanced", "Diagnostics", "Diagnostic logging"),
    .init("Advanced", "Files", "Log", hint: "Diagnostic log and usage stats"),
    .init("Advanced", "Files", "Configuration", hint: "Configuration file for advanced settings"),
    .init("Advanced", "Files", "Reload", hint: "Reload settings"),
    .init("Advanced", "Labs", "Game mode", hint: "Experimental sound effects and WAV attachments for T3 Code"),
    .init("Advanced", "Labs", "Whole WAV", hint: "Experimental audio only, no transcript, paste a recording into T3 Code"),
    .init("Advanced", "Experiments", "Keep microphone ready", hint: "Labs, instant recording")
  ]

  public static func find(_ query: String, includeHelperOnly: Bool = false) -> [Self] {
    let topics = includeHelperOnly ? all : all.filter { !$0.helperOnly }
    let words = query.lowercased().split { !$0.isLetter && !$0.isNumber }
    guard !words.isEmpty else { return query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? topics : [] }
    // Return opens the first match. Rank the control above its section.
    var direct: [Self] = []
    var related: [Self] = []
    for item in topics {
      let terms = [item.title, item.page, item.card, item.disclosure ?? "", item.key ?? "", item.hint] + item.choices
      let text = terms.joined(separator: " ").lowercased()
      guard words.allSatisfy({ text.contains($0) }) else { continue }
      let title = item.title.lowercased()
      if words.allSatisfy({ title.contains($0) }) || item.key == query.lowercased() {
        direct.append(item)
      } else {
        related.append(item)
      }
    }
    return direct + related
  }
}
