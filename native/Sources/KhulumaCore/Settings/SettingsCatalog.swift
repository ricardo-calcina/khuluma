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
    .init("Theme", "Window", "Window theme", hint: "Window colour color Default follows light or dark mode. Also available are Dracula, Catppuccin Mocha and Ivory"),
    .init("General", "Startup", "Start at login", hint: "Launch on startup"),
    .init("General", "Startup", "Show app icon in Dock"),
    .init("Theme", "Menu bar", "Icon style", hint: "Menu bar icons"),
    .init("General", "Stats", "Menu figures", hint: "Menu bar today or all time"),
    .init("General", "Stats", "Show last 7 days in menu", hint: "Menu bar week"),
    .init("General", "History", "Keep history for", hint: "Privacy retention for transcripts"),
    .init("Diagnostics", "Logging", "Keep audio for", hint: "Privacy retention saved recordings"),
    .init("General", "Stats", "Typing speed", "history.typing_wpm", [], hint: "Positive whole number in words per minute"),
    .init("Recording", "Shortcuts", "Dictation shortcut", hint: "Keyboard shortcut hotkey to start and stop recording"),
    .init("Recording", "Shortcuts", "Hold to talk", in: "More shortcuts", hint: "Keyboard shortcut hotkey double-tap to lock"),
    .init("Recording", "Shortcuts", "Double-tap to lock", in: "More shortcuts", hint: "Hands-free hold to talk"),
    .init("Recording", "Shortcuts", "Cancel recording", in: "More shortcuts", hint: "Keyboard shortcut hotkey"),
    .init("Recording", "Shortcuts", "Paste last dictation", in: "More shortcuts", hint: "Keyboard shortcut hotkey"),
    .init("Recording", "Microphone", "Microphone", hint: "Choose a mic or audio input device"),
    .init("Recording", "While recording", "Other audio", hint: "Mute or duck music"),
    .init("Recording", "While recording", "Skip silent takes"),
    .init("Recording", "While recording", "Keep Mac awake", "recording.keep_awake", preference: "keepAwakeWhileRecording"),
    .init("Indicator", "Layout", "Show on-screen indicator", "hud.enabled", preference: "showRecordingHUD"),
    .init("Indicator", "Layout", "Indicator position", "hud.position", HUDPosition.allCases.map(\.rawValue)),
    .init("Indicator", "Recording style", "Automatic holiday scenes", "hud.holiday_themes", hint: "Holiday themes automatic seasonal calendar switch " + HUDStyle.holidays.map(\.variantTitle).joined(separator: " ")),
    .init("Indicator", "Recording style", "Indicator style", "hud.style", HUDStyle.allCases.map(\.rawValue), hint: "Waveform and animation holidays Christmas fireworks bunny pumpkins hearts shamrock Day of the Dead " + HUDStyle.allCases.map(\.title).joined(separator: " ")),
    .init("Indicator", "Colour & border", "Border", "hud.border", HUDBorder.allCases.map(\.rawValue), hint: "Solid edge Outer glow Inner glow Recessed"),
    .init("Indicator", "Colour & border", "Border colour", "hud.border_colour", [], hint: "Color Hex Terracotta Ember Rose Iris Lagoon"),
    .init("Indicator", "Colour & border", "Indicator colour", "hud.palette", HUDPalette.allCases.map(\.rawValue), hint: "Color"),
    .init("Indicator", "Transcribing & feedback", "Sent indicator", hint: "Tick checkmark confirmation"),
    .init("Indicator", "Transcribing & feedback", "Cancelled indicator", "hud.cancel_style", HUDCancelStyle.allCases.map(\.rawValue)),
    .init("Indicator", "Transcribing & feedback", "No speech indicator", "hud.no_speech_style", HUDNoSpeechStyle.allCases.map(\.rawValue)),
    .init("Indicator", "Transcribing & feedback", "Transcribing indicator", "hud.transcribing_style", HUDTranscribingStyle.allCases.map(\.rawValue)),
    .init("Indicator", "Transcribing & feedback", "Transcribing label", "hud.transcribing_casing", HUDTranscribingCasing.allCases.map(\.rawValue)),
    .init("Indicator", "Layout", "Show elapsed time", "hud.show_timer"),
    .init("Transcription", "Dictation model", "Dictation model", hint: "Cohere, Parakeet or ElevenLabs Scribe"),
    .init("Transcription", "Dictation model", "Faster local models", hint: "Cohere Nano Fast and Parakeet Ultra when installed"),
    .init("Transcription", "Options", "Transcribe while recording", "transcription.live", preference: "liveTranscription", hint: "Faster transcription for long takes. Local models save audio to disk as you speak."),
    .init("Transcription", "Options", "Language", "transcription.language", [], hint: "auto or a two or three letter lowercase language code for Cohere or Scribe"),
    .init("Transcription", "Options", "Label sounds", hint: "Scribe audio events"),
    .init("Paste & send", "Delivery", "Auto-send", hint: "Send after pasting"),
    .init("Paste & send", "Delivery", "Send delay", hint: "Auto-send delay after pasting in milliseconds"),
    .init("Paste & send", "Delivery", "Paste target", hint: "Frontmost app, Starting app, Where I started, T3 or starting app"),
    .init("Paste & send", "Delivery", "Send key", in: "Send key and clipboard", hint: "Return, Control–J or Command–Return"),
    .init("Paste & send", "Delivery", "Paste without sending", in: "Send key and clipboard", hint: "Paste only"),
    .init("Paste & send", "Delivery", "Restore clipboard after pasting", "inline.restore_clipboard", in: "Send key and clipboard"),
    .init("Paste & send", "Delivery", "App rules", in: "App rules", hint: "Per-app Auto-send and spoken formatting"),
    .init("Text", "Voice editing", "Sentence undo", "text.sentence_undo", preference: "voiceEditing", hint: "Pause around Dictation undo to remove the previous sentence"),
    .init("Text", "Cleanup", "Tagger model", hint: "Smart cleanup download"),
    .init("Indicator", "Recording style", "Holiday styles", in: "Holiday styles", hint: HUDStyle.holidays.map(\.variantTitle).joined(separator: " ")),
    .init("Indicator", "Recording style", "Flame", hint: "Hearth blue core"),
    .init("Text", "Spelling and vocabulary", "Manage Vocabulary", hint: "Dictionary brands other words fillers"),
    .init("Text", "Cleanup", "Smart cleanup", hint: "Local model for restarts and natural corrections"),
    .init("Text", "Voice editing", "Spoken formatting", "cleanup.spoken_formatting", hint: "New line or new paragraph"),
    .init("Experimental", "Spelling", "Words on screen", hint: "Labs screen names context spelling hints brands Accessibility"),
    .init("Experimental", "Dictation tools", "Scratchpad", hint: "Labs, collect a draft"),
    .init("Experimental", "Dictation tools", "Developer mode", hint: "Labs"),
    .init("Text", "Spelling and vocabulary", "Learn from corrections"),
    .init("Text", "Cleanup", "Cleanup level", "cleanup.level", ["off", "light", "balanced", "strong"], hint: "Remove fillers and repeats, or choose Off to keep both"),
    .init("Text", "Cleanup", "Remove fillers and repeats", "cleanup.enabled", helperOnly: true, hint: "Toggle cleanup without changing the repetition settings"),
    .init("Text", "Cleanup", "Parakeet restarts", in: "Advanced cleanup", hint: "English dictation, stutters and sentence capitals"),
    .init("Text", "Cleanup", "Repeated sentences", in: "Advanced cleanup", hint: "Requires cleanup"),
    .init("Text", "Cleanup", "Repeated words", "cleanup.repeats_level", (0...5).map(String.init), in: "Advanced cleanup", hint: "Requires cleanup. Levels 3–5 also remove repeated sentences."),
    .init("Text", "Spelling and vocabulary", "British spelling", "cleanup.british_spelling"),
    .init("Text", "Spelling and vocabulary", "Vocabulary corrections", "cleanup.vocabulary"),
    .init("Text", "Spelling and vocabulary", "Use on-screen names as spelling hints"),
    .init("Snippets", "Saved on this Mac", "Add snippet", hint: "Expand saved phrases"),
    .init("Sounds", "Audio cues", "Play sounds", "audio.sounds.enabled", hint: "Master switch for chimes"),
    .init("Sounds", "Events", "Recording starts", "audio.sounds.start.enabled"),
    .init("Sounds", "Events", "Recording stops", "audio.sounds.process.enabled"),
    .init("Sounds", "Events", "Text delivered", "audio.sounds.stop.enabled"),
    .init("Sounds", "Events", "Cancelled", "audio.sounds.cancel.enabled"),
    .init("Sounds", "Events", "Problem", "audio.sounds.error.enabled"),
    .init("Sounds", "Files", "Sounds folder"),
    .init("Transcription", "Cloud transcription", "ElevenLabs key", hint: "API key Scribe audio uploads privacy"),
    .init("Diagnostics", "Logging", "Diagnostic logging"),
    .init("Diagnostics", "Files", "Log", hint: "Diagnostic logs and usage stats"),
    .init("Diagnostics", "Files", "Configuration", hint: "Configuration file for advanced settings"),
    .init("Diagnostics", "Files", "Reload", hint: "Reload settings"),
    .init("Experimental", "One-off recordings", "Game mode", hint: "Labs sound effects and WAV attachments for T3 Code"),
    .init("Experimental", "One-off recordings", "Whole WAV", hint: "Labs audio only, no transcript, paste a recording into T3 Code"),
    .init("Experimental", "Microphone", "Keep microphone ready", hint: "Labs, instant recording first word latency")
  ]

  public static func find(_ query: String, includeHelperOnly: Bool = false) -> [Self] {
    let topics = includeHelperOnly ? all : all.filter { !$0.helperOnly }
    let normalized = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    let words = normalized.replacingOccurrences(of: "autosend", with: "auto send").split { !$0.isLetter && !$0.isNumber }
    guard !words.isEmpty else { return query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? topics : [] }
    // Return opens the first match. Rank the control above its section.
    let preferred = ["paste only": "Paste without sending", "sound": "Play sounds", "sounds": "Play sounds",
                     "paste": "Paste target", "advanced": "Diagnostic logging", "privacy": "Keep audio for"]
    var exact: [Self] = []
    var direct: [Self] = []
    var related: [Self] = []
    for item in topics {
      let aliases = ["Paste & send": "Delivery Paste and send", "Diagnostics": "Advanced",
                     "Theme": "Appearance Personalisation", "Indicator": "Appearance HUD",
                     "Sounds": "Appearance Sound"][item.page] ?? ""
      let terms = [aliases, item.title, item.page, item.card, item.disclosure ?? "", item.key ?? "", item.hint] + item.choices
      let text = terms.joined(separator: " ").lowercased()
      guard words.allSatisfy({ text.contains($0) }) else { continue }
      let title = item.title.lowercased()
      if title == normalized || item.key == normalized || preferred[normalized] == item.title {
        exact.append(item)
      } else if words.allSatisfy({ title.contains($0) }) {
        direct.append(item)
      } else {
        related.append(item)
      }
    }
    return exact + direct + related
  }
}
