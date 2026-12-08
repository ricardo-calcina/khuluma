import AppKit
import KhulumaCore
import SwiftUI
import UniformTypeIdentifiers

/// The Settings tab's pages, in sidebar order.
enum SettingsPage: String, CaseIterable, Identifiable {
  case general, recording, sounds, transcription, text, cloud, advanced, labs
  var id: String { rawValue }

  var title: String {
    switch self {
    case .general: "General"
    case .recording: "Recording"
    case .sounds: "Sounds"
    case .transcription: "Transcription"
    case .text: "Text"
    case .cloud: "Cloud"
    case .advanced: "Advanced"
    case .labs: "Labs"
    }
  }

  var symbol: String {
    switch self {
    case .general: "gearshape"
    case .recording: "mic"
    case .sounds: "speaker.wave.2"
    case .transcription: "waveform"
    case .text: "text.alignleft"
    case .cloud: "cloud"
    case .advanced: "wrench.and.screwdriver"
    case .labs: "flask"
    }
  }
}

struct SettingsView: View {
  @ObservedObject var model: SettingsModel
  @FocusState private var focusedPage: SettingsPage?

  var body: some View {
    HStack(spacing: 0) {
      sidebar
      Rectangle().fill(Ink.rule).frame(width: 1)
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          Text(model.page.title)
            .font(.system(size: 20, weight: .semibold, design: .rounded))
            .padding(.bottom, 14)
            .accessibilityAddTraits(.isHeader)
          page
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .safeAreaInset(edge: .bottom, spacing: 0) { footer }
    }
    .animation(.easeInOut(duration: 0.2), value: showsFooter)
    .toggleStyle(.switch)
    .tint(Ember.accent)
    .background(Surface.canvas)
  }

  // MARK: Sidebar

  private var sidebar: some View {
    VStack(alignment: .leading, spacing: 2) {
      ForEach(SettingsPage.allCases) { page in
        SidebarRow(page: page, selected: model.page == page, focused: focusedPage == page) { select(page) }
          .focusable()
          .focusEffectDisabled()
          .focused($focusedPage, equals: page)
          .onKeyPress(.space) { select(page); return .handled }
          .onMoveCommand { move($0) }
      }
      Spacer()
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 18)
    // Wide enough for "Transcription" on one line.
    .frame(width: 165)
  }

  private func select(_ page: SettingsPage) {
    model.page = page
    focusedPage = page
  }

  /// Up/Down move selection and focus together.
  private func move(_ direction: MoveCommandDirection) {
    let pages = SettingsPage.allCases
    guard let index = pages.firstIndex(of: model.page) else { return }
    switch direction {
    case .up where index > 0: select(pages[index - 1])
    case .down where index < pages.count - 1: select(pages[index + 1])
    default: break
    }
  }

  @ViewBuilder private var page: some View {
    switch model.page {
    case .general: general
    case .recording: recording
    case .sounds: sounds
    case .transcription: transcription
    case .text: text
    case .cloud: cloud
    case .advanced: advanced
    case .labs: labs
    }
  }

  // MARK: Pages

  @ViewBuilder private var general: some View {
    SettingsGroup("Startup") {
      SettingsRow("Start at login") {
        Toggle("Start at login", isOn: Binding(
          get: { model.loginStatus == .enabled || model.loginStatus == .requiresApproval },
          set: { _ in model.onToggleLogin(); model.loginStatus = LoginItem.status }))
          .labelsHidden()
          .disabled(AppRuntimePaths.isolated || model.preview)
      }
      if model.loginStatus == .requiresApproval {
        SettingsRow("Needs approval", note: "macOS asks you to allow Khuluma as a login item.") {
          Button("Approve in System Settings") { model.onToggleLogin() }
        }
      }
    }
    SettingsGroup("Menu bar") {
      SettingsRow("Menu bar icons",
                  note: "Both use the same Ready emblem. Full emblem keeps the symbol visible while recording and processing.") {
        Picker("Menu bar icons", selection: Binding(get: { model.iconTheme }, set: model.selectIconTheme)) {
          ForEach(StatusIconTheme.allCases, id: \.self) { theme in Text(theme.title).tag(theme) }
        }
        .labelsHidden().fixedSize()
        .help("Changes immediately, including during dictation.")
      }
      SettingsRow("Menu figures", note: "Words, time saved and words per minute cover all time or today.") {
        Picker("Menu figures", selection: Binding(get: { model.menuFigures }, set: model.selectMenuFigures)) {
          ForEach(MenuFigures.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .labelsHidden().fixedSize()
        .help("Words, time saved and words per minute in the menu cover all time or today.")
      }
      SettingsRow("Show last 7 days in menu", last: true) {
        Toggle("Show last 7 days in menu", isOn: Binding(get: { model.menuShowsWeek }, set: model.setMenuShowsWeek))
          .labelsHidden()
      }
    }
    SettingsGroup("History") {
      SettingsRow("Keep history for") {
        Picker("Keep history for", selection: Binding(get: { model.history.retentionDays },
                                                      set: { model.save("history.retention_days", String($0)) })) {
          ForEach(Self.options([1, 7, 30, 90, 0], current: model.history.retentionDays), id: \.self) {
            Text($0 <= 0 ? "Forever" : $0 == 1 ? "1 day" : "\($0) days").tag($0)
          }
        }
        .labelsHidden().fixedSize()
        .disabled(!model.editable)
      }
      SettingsRow("Keep audio for", note: "Recordings for Transcribe again, kept while Diagnostic logging is on. Never longer than history.",
                  last: true) {
        Picker("Keep audio for", selection: Binding(get: { model.history.audioRetentionDays },
                                                    set: { model.save("history.audio_retention_days", String($0)) })) {
          ForEach(Self.options([0, 1, 2, 7], current: model.history.audioRetentionDays), id: \.self) { days in
            Text(days <= 0 ? "Off" : days == 1 ? "1 day" : "\(days) days").tag(days)
              .disabled(HistoryRetention.clampedAudio(days, history: model.history.retentionDays) != days)
          }
        }
        .labelsHidden().fixedSize()
        .disabled(!model.editable)
      }
    }
  }

  @ViewBuilder private var recording: some View {
    SettingsGroup("Shortcuts") {
      SettingsRow("Shortcut", note: "Press once to start, again to finish. Control–Escape cancels.") {
        ShortcutRecorder(value: model.config?.hotkey ?? "", isEnabled: model.editable,
                         onCapture: { model.save("app.hotkey", $0) },
                         onRecordingChange: model.onShortcutRecordingChange)
          .fixedSize()
      }
      .help("Click to record a shortcut. Press it once to start dictation, then again to finish. Control–Escape cancels dictation.")
      SettingsRow("Hold to talk", note: "Hold to record, release to finish. Off until you set a shortcut.") {
        HStack(spacing: 8) {
          ShortcutRecorder(value: model.holdHotkey, isEnabled: model.editable,
                           onCapture: { model.setHoldHotkey($0) },
                           onRecordingChange: model.onShortcutRecordingChange)
            .fixedSize()
          if !model.holdHotkey.isEmpty {
            Button("Clear") { model.setHoldHotkey("") }
              .fixedSize()
          }
        }
      }
      .help("A second shortcut: hold it to record, release to finish. A quick tap discards the take.")
      SettingsRow("Double-tap to lock", note: "Tap twice quickly to keep recording hands-free; press again to finish.") {
        Toggle("Double-tap to lock", isOn: Binding(get: { model.holdDoubleTapLock }, set: model.setHoldDoubleTapLock))
          .labelsHidden()
          .disabled(model.holdHotkey.isEmpty)
      }
      SettingsRow("Paste last dictation", note: "Pastes your most recent dictation again, without sending.") {
        HStack(spacing: 8) {
          ShortcutRecorder(value: model.pasteLastHotkey, isEnabled: model.editable,
                           onCapture: { model.setPasteLastHotkey($0) },
                           onRecordingChange: model.onShortcutRecordingChange)
            .fixedSize()
          if !model.pasteLastHotkey.isEmpty {
            Button("Clear") { model.setPasteLastHotkey("") }
              .fixedSize()
          }
        }
      }
      SettingsRow("Cancel recording", note: "Discards the recording in progress, like Control–Escape. Off until you set a shortcut.",
                  last: true) {
        HStack(spacing: 8) {
          ShortcutRecorder(value: model.cancelHotkey, isEnabled: model.editable,
                           onCapture: { model.setCancelHotkey($0) },
                           onRecordingChange: model.onShortcutRecordingChange)
            .fixedSize()
          if !model.cancelHotkey.isEmpty {
            Button("Clear") { model.setCancelHotkey("") }
              .fixedSize()
          }
        }
      }
    }
    SettingsGroup("Microphone") {
      microphoneRow
    }
    SettingsGroup("While recording") {
      SettingsRow("Other audio while recording",
                  note: "Turns this Mac's sound output down or off while you dictate, after the start sound.") {
        Picker("Other audio while recording", selection: Binding(get: { model.audioDucking },
                                                                 set: model.selectAudioDucking)) {
          ForEach(AudioDucking.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .labelsHidden().fixedSize()
      }
      SettingsRow("Skip silent takes", note: "Discards takes with no speech before transcription.") {
        Toggle("Skip silent takes", isOn: Binding(get: { model.silenceGate }, set: model.setSilenceGate))
          .labelsHidden()
      }
      SettingsRow("Keep Mac awake", note: "Stops the Mac sleeping during long dictation.") {
        Toggle("Keep Mac awake", isOn: Binding(get: { model.keepAwakeWhileRecording },
                                               set: model.setKeepAwakeWhileRecording))
          .labelsHidden()
      }
      SettingsRow("Show on-screen indicator",
                  note: "A small recording and transcribing marker on the screen.") {
        Toggle("Show on-screen indicator", isOn: Binding(get: { model.showRecordingHUD },
                                                         set: model.setShowRecordingHUD))
          .labelsHidden()
      }
      SettingsRow("Indicator position", note: "Which edge of the screen it sits on.") {
        Picker("Indicator position", selection: Binding(get: { model.hud.position },
                                                        set: { model.save("hud.position", $0.rawValue) })) {
          ForEach(HUDPosition.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .labelsHidden().fixedSize()
        .disabled(!model.editable || !model.showRecordingHUD)
      }
      SettingsRow("Indicator style", note: "Bars, or a dot-matrix scene that follows your voice.") {
        Picker("Indicator style", selection: Binding(get: { model.hud.style },
                                                     set: { model.save("hud.style", $0.rawValue) })) {
          ForEach(HUDStyle.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .labelsHidden().fixedSize()
        .disabled(!model.editable || !model.showRecordingHUD)
      }
      SettingsRow("Show elapsed time", note: "Show the recording timer alongside the waveform.", last: true) {
        Toggle("Show elapsed time", isOn: setting("hud.show_timer", model.hud.showTimer))
          .labelsHidden()
          .disabled(!model.editable || !model.showRecordingHUD)
      }
    }
  }

  /// Event, pop-up title and row note, in page order.
  private var soundEvents: [(event: String, title: String, note: String)] {
    [
      ("start", "Recording starts", "The cue to start speaking."),
      ("process", "Recording stops", "Plays when you finish, while the text is prepared."),
      ("stop", "Text delivered", "Plays when the text has been pasted."),
      ("cancel", "Cancelled", "Plays when a recording is discarded."),
      ("error", "Problem", "Plays when something goes wrong."),
    ]
  }

  /// The row's tag in the event pop-up: the configured choice, the files in
  /// the sounds folder, a missing file and "Choose File…".
  private func soundTag(_ choice: SoundChoice) -> String {
    switch choice {
    case .standard: "default"
    case .none: "none"
    case .file(let path): "file:" + path
    case .missing(let path): "missing:" + path
    }
  }

  private func soundChoice(_ event: String) -> SoundChoice {
    SoundChoice.current(sound: model.configuredSound(event),
                        fileExists: { SettingsEnvironment.isRegularFile($0) },
                        expand: model.expandSoundPath)
  }

  @ViewBuilder private var sounds: some View {
    let library = SoundLibrary(directory: model.soundsDirectory)
    let files = library.files()
    SettingsGroup("Sounds") {
      SettingsRow("Play sounds", last: true) {
        Toggle("Play sounds", isOn: setting("audio.sounds.enabled", model.config?.soundsEnabled ?? true))
          .labelsHidden()
          .disabled(!model.editable)
          .help("Play sounds during dictation.")
      }
    }
    SettingsGroup("Events") {
      ForEach(Array(soundEvents.enumerated()), id: \.offset) { index, item in
        soundRow(item, last: index == soundEvents.count - 1, files: files)
      }
    }
    SettingsGroup("Files") {
      SettingsRow("Sounds folder",
                  note: "Add your own sound files here, then choose them above.", last: true) {
        Button("Show in Finder") { showSoundsFolder(library) }
      }
    }
  }

  private func soundRow(_ item: (event: String, title: String, note: String),
                        last: Bool, files: [URL]) -> some View {
    let choice = soundChoice(item.event)
    // The pop-up's file section: every folder file, then the configured file
    // when it lives elsewhere, then a missing configured file.
    var items = files.map { (tag: "file:" + $0.path, label: $0.lastPathComponent) }
    let folderPaths = Set(files.map(\.path))
    if case .file(let path) = choice, !folderPaths.contains(path) {
      items.append((tag: "file:" + path, label: URL(fileURLWithPath: path).lastPathComponent))
    }
    if case .missing(let path) = choice {
      items.append((tag: "missing:" + path,
                    label: "\(URL(fileURLWithPath: path).lastPathComponent) (missing)"))
    }
    var note = item.note
    switch model.audioDucking {
    case .mute where item.event == "start": note += " Other audio is muted once it has played."
    case .duck where item.event == "start": note += " Other audio is turned down once it has played."
    default: break
    }
    if case .missing = choice {
      note = "This file is missing, so no sound plays."
    }
    return SettingsRow(item.title, note: note, last: last) {
      HStack(spacing: 8) {
        Picker(item.title, selection: Binding(
          get: { soundTag(choice) },
          set: { pick(item.event, tag: $0, configured: model.configuredSound(item.event)) })) {
          Text("Default").tag("default")
          Text("None").tag("none")
          Divider()
          ForEach(items, id: \.tag) { i in
            Text(i.label).tag(i.tag)
          }
          Divider()
          Text("Choose File…").tag("choose")
        }
        .labelsHidden()
        .frame(maxWidth: 200, alignment: .trailing)
        .disabled(!model.editable || !(model.config?.soundsEnabled ?? true))
        Button { preview(item.event, choice: choice) } label: {
          Image(systemName: "play.fill")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Ember.accent)
        .disabled({ if case .none = choice { return true }; if case .missing = choice { return true }; return false }())
        .accessibilityLabel("Play \(item.title) sound")
        .help("Play this sound")
      }
    }
  }

  /// A pop-up pick: save path and enabled in one write; "Choose File…"
  /// copies into the sounds folder first and never saves a choice.
  private func pick(_ event: String, tag: String, configured: AppSettings.Sound) {
    switch tag {
    case "default":
      model.saveSound(event: event, path: "", enabled: true)
    case "none":
      model.saveSound(event: event, path: configured.path, enabled: false)
    case "choose":
      chooseSoundFile(event)
    default:
      if tag.hasPrefix("file:") {
        model.saveSound(event: event, path: String(tag.dropFirst(5)), enabled: true)
      }
    }
  }

  private func chooseSoundFile(_ event: String) {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.allowedContentTypes = SoundLibrary.extensions
      .compactMap { UTType(filenameExtension: $0) }
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      let imported = try SoundLibrary(directory: model.soundsDirectory).importFile(url)
      model.saveSound(event: event, path: imported.path, enabled: true)
    } catch {
      model.showError(error.localizedDescription)
    }
  }

  /// The row's selected sound once: the resolved default, a file, or nothing
  /// for None/missing.
  private func preview(_ event: String, choice: SoundChoice) {
    switch choice {
    case .standard:
      if let path = model.config?.sounds[event]?.path { model.soundPreview.play(path) }
    case .file(let path):
      model.soundPreview.play(path)
    case .none, .missing:
      break
    }
  }

  /// The rules list and the "Add App…" picker, inside the Delivery group.
  @ViewBuilder private func appRulesSection(_ rules: [AppSettings.AppRule]) -> some View {
    Ink.label("App rules")
      .padding(.top, 14)
      .padding(.bottom, 6)
    if rules.isEmpty {
      Text("No app rules. Add an app to make it paste without sending, or always send.")
        .font(.callout).foregroundStyle(.secondary)
        .padding(.bottom, 10)
    }
    ForEach(Array(rules.enumerated()), id: \.offset) { index, rule in
      SettingsRow(rule.name, icon: appIcon(rule.bundleID), last: false) {
        HStack(spacing: 8) {
          Picker(rule.name, selection: Binding(
            get: { rule.autosend },
            set: { send in updateRule(rules, at: index) { $0.autosend = send } })) {
            Text("Send").tag(true)
            Text("Don't send").tag(false)
          }
          .labelsHidden().fixedSize()
          Button { model.saveAppRules(rules.filter { $0.bundleID != rule.bundleID }) } label: {
            Image(systemName: "minus.circle")
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Remove rule for \(rule.name)")
        }
      }
    }
    Picker("Add App…", selection: Binding(get: { "" }, set: { pickApp(rules, tag: $0) })) {
      Text("Add App…").tag("")
      ForEach(addableApps(rules), id: \.bundleID) { app in
        Text(app.name).tag(app.bundleID)
      }
      Divider()
      Text("Choose…").tag("__choose__")
    }
    .labelsHidden().fixedSize()
    .padding(.top, 10)
    .disabled(!model.editable)
  }

  private func appIcon(_ bundleID: String) -> Image {
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
      return Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
    }
    return Image(systemName: "app.dashed")
  }

  /// Rules come from the config (one write per change); new apps start
  /// as "Don't send".
  private func updateRule(_ rules: [AppSettings.AppRule], at index: Int,
                          _ change: (inout AppSettings.AppRule) -> Void) {
    var rules = rules
    guard index < rules.count else { return }
    change(&rules[index])
    model.saveAppRules(rules)
  }

  private func addableApps(_ rules: [AppSettings.AppRule]) -> [AppSettings.AppRule] {
    let listed = Set(rules.map { $0.bundleID.lowercased() })
    let own = Bundle.main.bundleIdentifier?.lowercased()
    return NSWorkspace.shared.runningApplications
      .filter { $0.activationPolicy == .regular && !$0.isTerminated }
      .compactMap { app -> AppSettings.AppRule? in
        guard let id = app.bundleIdentifier?.lowercased(), id != own, !listed.contains(id) else { return nil }
        return AppSettings.AppRule(bundleID: app.bundleIdentifier ?? "",
                                   name: app.localizedName ?? id, autosend: false)
      }
      .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }

  private func pickApp(_ rules: [AppSettings.AppRule], tag: String) {
    guard !tag.isEmpty else { return }
    if tag == "__choose__" { chooseApp(rules); return }
    guard let app = addableApps(rules).first(where: { $0.bundleID == tag }) else { return }
    model.saveAppRules(rules + [app])
  }

  private func chooseApp(_ rules: [AppSettings.AppRule]) {
    let panel = NSOpenPanel()
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.allowedContentTypes = [.applicationBundle]
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    guard panel.runModal() == .OK, let url = panel.url,
          let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return }
    let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
      ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
      ?? url.deletingPathExtension().lastPathComponent
    model.saveAppRules(rules + [AppSettings.AppRule(bundleID: id, name: name, autosend: false)])
  }

  private func showSoundsFolder(_ library: SoundLibrary) {
    try? FileManager.default.createDirectory(
      at: library.directory, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    NSWorkspace.shared.open(library.directory)
  }

  @ViewBuilder private var transcription: some View {
    SettingsGroup("Model") {
      // Shown before Scribe is chosen too: choosing it saves at once. The note
      // sits under the row, so the pop-up's label never squeezes it.
      SettingsRow("Dictation model",
                  footnote: "Scribe uploads new and recovered dictation to ElevenLabs and uses your credits.") {
        Picker("Dictation model", selection: Binding(get: { model.provider }, set: { model.save("transcription.provider", $0) })) {
          Text(localModelTitle).tag("parakeet")
          Text("Cohere 2.0 Nano · Local").tag("cohere")
          Text("ElevenLabs Scribe v2 · Cloud").tag("elevenlabs")
        }
        .labelsHidden()
        .frame(maxWidth: 210, alignment: .trailing)
        .disabled(!model.editable)
      }
      if model.provider == "elevenlabs", model.config?.transcription.keyAvailable != true {
        SettingsRow("Scribe needs an ElevenLabs key.") {
          Button("Open Cloud") { model.page = .cloud }
            .fixedSize()
        }
      }
      SettingsRow("Transcribe while recording",
                  note: "Finishes long dictation faster and saves the recording to disk as you speak. Parakeet only.",
                  last: !showsLanguage) {
        Toggle("Transcribe while recording", isOn: Binding(get: { model.liveTranscription },
                                                           set: model.setLiveTranscription))
          .labelsHidden()
          .disabled(model.provider != "parakeet")
      }
      if showsLanguage {
        SettingsRow("Language", last: model.provider != "elevenlabs") {
          Picker("Language", selection: Binding(get: { model.config?.transcription.language ?? "en" },
                                                set: { model.save("transcription.language", $0) })) {
            ForEach(showsCohereLanguage ? cohereLanguageCodes : languageCodes, id: \.self) { Text(languageTitle($0)).tag($0) }
          }
          .labelsHidden()
          .frame(maxWidth: 200, alignment: .trailing)
          .disabled(!model.editable)
          .help(showsCohereLanguage
                ? "Auto-detect, or one of the 14 languages Cohere Transcribe 2.0 Nano recognises."
                : "Auto-detect lets Scribe recognise the language of each recording.")
        }
      }
      if model.provider == "elevenlabs" {
        SettingsRow("Label sounds", note: "Include labels like (laughter) in Scribe dictation.", last: true) {
          Toggle("Label sounds", isOn: setting("transcription.scribe_tag_audio_events",
                                               model.config?.transcription.scribeTagAudioEvents ?? true))
            .labelsHidden()
            .disabled(!model.editable)
            .help("Include labels for sounds such as laughter in Scribe dictation.")
        }
      }
    }
  }

  /// Scribe and Cohere take a language; Parakeet is multilingual on its own.
  private var showsLanguage: Bool { model.provider == "elevenlabs" || showsCohereLanguage }
  private var showsCohereLanguage: Bool { model.provider == "cohere" }

  /// The languages Cohere Transcribe 2.0 Nano recognises (its own prompt set).
  static let cohereLanguages = TranscriptionSettings.cohereLanguages

  /// Auto-detect, Cohere's 14 languages, and any other code set in config.
  private var cohereLanguageCodes: [String] {
    let common = ["auto"] + Self.cohereLanguages
    let current = model.config?.transcription.language ?? "en"
    return common.contains(current) ? common : common + [current]
  }

  @ViewBuilder private var cloud: some View {
    SettingsGroup("ElevenLabs") {
      Text("Audio only leaves this Mac when you choose Scribe or Transcribe with Cloud.")
        .font(.callout).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 6)
      let available = model.config?.transcription.keyAvailable == true
      SettingsRow("ElevenLabs key", note: Self.keyStatus(model.keySource, available: available),
                  footnote: "Used for Scribe dictation and Finder's Transcribe with Cloud. Saved keys go in Keychain.",
                  last: true) {
        HStack(spacing: 8) {
          // Flexible, so Save and Remove always fit beside it.
          SecureField("API key", text: $model.keyDraft)
            .labelsHidden().frame(minWidth: 80, maxWidth: 110)
            .accessibilityLabel("ElevenLabs API key")
            .onSubmit { model.saveKey() }
          Button("Save") { model.saveKey() }
            .fixedSize()
            .disabled(model.keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          if model.keySource == .keychain {
            Button("Remove") { model.removeKey() }
              .fixedSize()
          }
        }
      }
    }
  }

  private static func keyStatus(_ source: ScribeCredential.Source?, available: Bool) -> String {
    switch source {
    case .keychain?: return "In Keychain"
    case .environment?, .shellSettings?: return "From shell settings"
    case nil: return available ? "Available" : "Missing"
    }
  }

  @ViewBuilder private var text: some View {
    SettingsGroup("Delivery") {
      let rules = model.config?.inline.appRules ?? []
      SettingsRow("Auto-send",
                  note: "Paste the transcript, then send it with your send key."
                    + (rules.isEmpty ? "" : " Apps listed below follow their own rule.")) {
        Toggle("Auto-send", isOn: setting("inline.autosend", model.config?.inline.autosend ?? false))
          .labelsHidden()
          .disabled(!model.editable)
          .help("Paste the transcript, then send it with your configured send key.")
      }
      SettingsRow("Paste without sending",
                  note: model.config?.inline.autosend == true && model.pasteOnlyModifier != .off ? pasteOnlyNote : nil) {
        Picker("Paste without sending", selection: Binding(get: { model.pasteOnlyModifier },
                                                           set: model.selectPasteOnlyModifier)) {
          ForEach(PasteOnlyModifier.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .labelsHidden().fixedSize()
        .disabled(model.config?.inline.autosend != true)
        .help("Hold this key with your shortcut when you finish a take to paste it without sending.")
      }
      SettingsRow("Restore clipboard after pasting",
                  note: "Puts back what you had copied before the dictation. The dictation stays in History.",
                  last: rules.isEmpty) {
        Toggle("Restore clipboard after pasting",
               isOn: setting("inline.restore_clipboard", model.config?.inline.restoreClipboard ?? false))
          .labelsHidden()
          .disabled(!model.editable)
      }
      appRulesSection(rules)
    }
    SettingsGroup("Cleanup") {
      SettingsRow("Clean up dictation",
                  note: "Removes the fillers in your vocabulary. The two options below need this on.") {
        Toggle("Clean up dictation", isOn: setting("clean.enabled", model.config?.cleanup.clean == "1"))
          .labelsHidden()
          .disabled(!model.editable)
      }
      SettingsRow("Repeated sentences",
                  note: "A sentence of five or more words said twice in a row is kept once.") {
        Toggle("Repeated sentences", isOn: Binding(
          get: { RepetitionChoice(level: model.config?.cleanup.repeatsLevel ?? "0").sentences },
          set: { on in
            var choice = RepetitionChoice(level: model.config?.cleanup.repeatsLevel ?? "0")
            choice.sentences = on
            model.save("clean.repeats_level", choice.level)
          }))
          .labelsHidden()
          .disabled(!model.editable || model.config?.cleanup.clean != "1")
      }
      SettingsRow("Repeated words",
                  note: repeatedWordsNote) {
        Picker("Repeated words", selection: Binding(
          get: { RepetitionChoice(level: model.config?.cleanup.repeatsLevel ?? "0").words },
          set: { words in
            var choice = RepetitionChoice(level: model.config?.cleanup.repeatsLevel ?? "0")
            choice.words = words
            model.save("clean.repeats_level", choice.level)
          })) {
          Text("Keep").tag(RepetitionChoice.Words.keep)
          Text("Single words").tag(RepetitionChoice.Words.words)
          Text("Words and short phrases").tag(RepetitionChoice.Words.phrases)
        }
        .labelsHidden()
        .frame(maxWidth: 200, alignment: .trailing)
        .disabled(!model.editable || model.config?.cleanup.clean != "1")
      }
      SettingsRow("Spoken formatting",
                  note: "Say “new line” or “new paragraph” to break lines.",
                  last: true) {
        Toggle("Spoken formatting",
               isOn: setting("clean.spoken_formatting", model.config?.cleanup.spokenFormattingEnabled ?? false))
          .labelsHidden()
          .disabled(!model.editable)
      }
    }
    SettingsGroup("Vocabulary") {
      Button { model.onManageVocabulary() } label: {
        HStack(spacing: 12) {
          RingMark(symbol: "character.book.closed", size: 22)
          VStack(alignment: .leading, spacing: 2) {
            Text("Manage Vocabulary")
            Text("One vocabulary for fillers, brands, other words and examples, in the Vocabulary tab.")
              .font(.caption).foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
          Spacer(minLength: 12)
          Image(systemName: "arrow.right").foregroundStyle(Ember.accent).fontWeight(.semibold)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Manage Vocabulary")
      Divider()
      SettingsRow("Use on-screen names as spelling hints",
                  note: "Reads the focused window's visible text on this Mac when Accessibility is allowed. Nothing is stored or sent.",
                  last: true) {
        Toggle("Use on-screen names as spelling hints",
               isOn: Binding(get: { model.screenContextHints }, set: model.setScreenContextHints))
          .labelsHidden()
      }
    }
  }

  @ViewBuilder private var labs: some View {
    Text("Experiments. They may change or go away.")
      .font(.callout)
      .foregroundStyle(.secondary)
      .padding(.bottom, 14)
    SettingsGroup("Microphone") {
      SettingsRow("Keep microphone ready",
                  note: "Starts recording instantly and keeps the first word. The microphone indicator stays on while Khuluma runs.",
                  last: true) {
        Toggle("Keep microphone ready", isOn: Binding(get: { model.keepMicReady }, set: model.setKeepMicReady))
          .labelsHidden()
      }
    }
  }

  @ViewBuilder private var advanced: some View {
    SettingsGroup("Diagnostics") {
      SettingsRow("Diagnostic logging",
                  note: "Keeps recording audio and debug files. Audio follows your history retention settings.",
                  last: true) {
        Toggle("Diagnostic logging", isOn: setting("debug.keep_logs", model.config?.transcription.keepLogs ?? false))
          .labelsHidden()
          .disabled(!model.editable)
      }
    }
    SettingsGroup("Files") {
      SettingsRow("Log", note: "Usage stats contain counts and durations, never dictated text.") {
        Button("Open Log") { model.onOpenLog() }
          .help("Open Khuluma’s diagnostic log. Usage stats contain counts and durations, never dictated text.")
      }
      SettingsRow("Configuration", note: "The configuration file, for advanced settings.") {
        Button("Open Config") { model.onOpenConfig() }.disabled(model.config == nil)
          .help("Open the configuration file for advanced settings.")
      }
      SettingsRow("Reload", note: "Read changes to your configuration and shell environment.", last: true) {
        Button("Reload Settings") { model.onReload() }.disabled(model.saving)
          .help("Read changes to your configuration and shell environment.")
      }
    }
  }

  /// Recording, save and error feedback: a footer outside the scroll, so it
  /// stays visible in short windows, shown only when there is something to
  /// say. A confirmation clears itself, so the footer fades in and out rather
  /// than snapping the page's height.
  @ViewBuilder private var footer: some View {
    if showsFooter {
      VStack(alignment: .leading, spacing: 0) {
        Rule()
        status.padding(.horizontal, 20).padding(.vertical, 10)
      }
      .background(Surface.canvas)
      .transition(.opacity)
    }
  }

  private var showsFooter: Bool { model.recording || model.message != nil || model.saving }

  private var status: some View {
    VStack(alignment: .leading, spacing: 6) {
      if model.recording {
        Label("Dictation controls are available when dictation finishes.", systemImage: "mic.fill")
          .font(.callout)
      }
      if let message = model.message {
        Label(message, systemImage: model.failed ? "exclamationmark.triangle" : "checkmark.circle")
          .font(.callout).foregroundStyle(model.failed ? Color.primary : Color.secondary)
          .accessibilityLabel(message)
      }
      if model.saving { ProgressView("Saving settings…").controlSize(.small) }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// The same choice as the menu's Microphone row, for when that is hidden.
  private var microphoneRow: some View {
    let choice = model.microphoneChoice
    return SettingsRow("Microphone", footnote: choice.note, last: true) {
      Picker("Microphone", selection: Binding(get: { choice.stored?.uid ?? "" },
                                              set: { model.selectMicrophone(uid: $0.isEmpty ? nil : $0) })) {
        ForEach(Array(choice.options.enumerated()), id: \.offset) { index, option in
          Text(option.detail.map { "\(option.title) (\($0))" } ?? option.title)
            .tag(option.uid ?? "")
            .disabled(!option.connected)
          if index == 0, choice.options.count > 1 { Divider() }
        }
      }
      .labelsHidden()
      .frame(maxWidth: 250)
      .help("Takes record from this input. A change applies from the next take.")
    }
  }

  /// Parakeet's title, always naming a Parakeet version: the settings'
  /// model_version reads `cohere-2-nano` while Cohere is selected, which has
  /// no place in this picker entry.
  private var localModelTitle: String {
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

  /// The note under "Repeated words" follows the current selection.
  private var repeatedWordsNote: String {
    switch RepetitionChoice(level: model.config?.cleanup.repeatsLevel ?? "0").words {
    case .keep:
      "Repeated words are left as you said them."
    case .words:
      "\u{201C}I I think\u{201D} becomes \u{201C}I think\u{201D}. Doubles such as \u{201C}had had\u{201D} are joined too."
    case .phrases:
      "\u{201C}a branded a branded entry\u{201D} becomes \u{201C}a branded entry\u{201D}. Doubles such as \u{201C}had had\u{201D} are joined too."
    }
  }

  private var pasteOnlyNote: String {
    guard let shortcut = model.pasteOnlyShortcut else {
      return "Your shortcut already uses this key, or the combination is reserved. Choose another key."
    }
    return "Finish with \(shortcut.display) to paste without sending."
  }

  /// The picker's choices plus a hand-set value from settings.json.
  private static func options(_ base: [Int], current: Int) -> [Int] {
    base.contains(current) ? base : base + [current]
  }

  private func setting(_ key: String, _ value: Bool) -> Binding<Bool> {
    Binding(get: { value }, set: { model.save(key, $0 ? "true" : "false") })
  }

}

// MARK: Building blocks

/// A sidebar page: ring mark and title, tinted ember when selected.
private struct SidebarRow: View {
  let page: SettingsPage
  let selected: Bool
  var focused = false
  let action: () -> Void
  // Not @State: the Command Line Tools have no SwiftUI macro plugin.
  @StateObject private var hover = Hover()

  var body: some View {
    Button(action: action) {
      HStack(spacing: 9) {
        RingMark(symbol: page.symbol, size: 20, tint: selected ? Ember.accent : Ink.color.opacity(0.7))
        Text(page.title)
          .fontWeight(selected ? .semibold : .regular)
          .foregroundStyle(selected ? Ember.accentText : Color.primary)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 6)
      .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
        .fill(selected ? Ember.accent.opacity(0.14) : hover.active ? Ink.track : .clear))
      .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
        .strokeBorder(Ember.accent, lineWidth: focused ? 2 : 0))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hover.active = $0 }
    .accessibilityLabel(page.title)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private final class Hover: ObservableObject {
    @Published var active = false
  }
}

/// A group of rows under a small caps label.
private struct SettingsGroup<Content: View>: View {
  let title: String
  @ViewBuilder let content: Content

  init(_ title: String, @ViewBuilder content: () -> Content) {
    self.title = title
    self.content = content()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Ink.label(title).padding(.bottom, 4)
      content
    }
    .padding(.bottom, 18)
  }
}

/// Title and optional note on the left, the control on the right.
private struct SettingsRow<Control: View>: View {
  let title: String
  /// A 16 pt image before the title (app icons in the rules list).
  var icon: Image?
  var note: String?
  /// A note under the whole row, for text too long beside the control.
  var footnote: String?
  var last = false
  @ViewBuilder let control: Control

  init(_ title: String, icon: Image? = nil, note: String? = nil, footnote: String? = nil,
       last: Bool = false, @ViewBuilder control: () -> Control) {
    self.title = title
    self.icon = icon
    self.note = note
    self.footnote = footnote
    self.last = last
    self.control = control()
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(alignment: .center, spacing: 16) {
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 8) {
            icon?.resizable().aspectRatio(contentMode: .fit).frame(width: 16, height: 16)
            // Long titles wrap: a fixed width would push the row past the
            // page, squashing the sidebar's icons.
            Text(title).fixedSize(horizontal: false, vertical: true)
          }
          if let note {
            Text(note).font(.caption).foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        Spacer(minLength: 8)
        control
      }
      .padding(.vertical, 7)
      if let footnote {
        Text(footnote).font(.caption).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.bottom, 7)
      }
      if !last { Rule() }
    }
  }
}
