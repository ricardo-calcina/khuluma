import AppKit
import KhulumaCore
import SwiftUI
import UniformTypeIdentifiers

/// The Settings tab's pages, in sidebar order.
enum SettingsPage: String, CaseIterable, Identifiable {
  case recording, transcription, text, delivery, snippets, sounds, general, cloud, advanced
  var id: String { rawValue }

  var title: String {
    switch self {
    case .general: "General"
    case .recording: "Recording"
    case .sounds: "Sounds"
    case .transcription: "Transcription"
    case .text: "Text"
    case .snippets: "Snippets"
    case .cloud: "Cloud"
    case .advanced: "Advanced"
    case .delivery: "Delivery"
    }
  }

  var symbol: String {
    switch self {
    case .general: "gearshape"
    case .recording: "mic"
    case .sounds: "speaker.wave.2"
    case .transcription: "waveform"
    case .text: "text.alignleft"
    case .snippets: "text.quote"
    case .cloud: "cloud"
    case .advanced: "wrench.and.screwdriver"
    case .delivery: "paperplane"
    }
  }
}

/// Settings, "visible choices": titled cards, short choices laid out as
/// segments, the dictation model as radio cards, dependent rows disclosed and
/// a save toast. See `design/settings/r1-visible-choices.html`.
struct SettingsView: View {
  @ObservedObject var model: SettingsModel
  @FocusState private var sidebarFocused: Bool
  @FocusState private var searching: Bool
  private var hasQuery: Bool { !model.search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

  /// The control column of a card row at the 560-point minimum window:
  /// 560 − 165 sidebar − 1 rule − 40 page insets − 2 card border − 28 row
  /// padding. Every segment and dropdown fits inside it.
  private static let controlWidth: CGFloat = 324

  var body: some View {
    HStack(spacing: 0) {
      sidebar
      Rectangle().fill(Ink.rule).frame(width: 1)
      ScrollViewReader { proxy in
        VStack(spacing: 0) {
          HStack {
            Text(hasQuery ? "Results" : model.page.title)
              .font(.system(size: 20, weight: .semibold, design: .rounded))
              .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)
            searchField(proxy)
          }
          .padding(.horizontal, 20)
          .padding(.top, 16)
          .padding(.bottom, 4)
          ScrollView {
            VStack(alignment: .leading, spacing: 0) {
              if hasQuery { results(proxy) } else { page }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
          }
          .id(hasQuery ? model.search : "page-" + model.page.rawValue)
        }
      }
      // A toast, not a footer: saves and errors float over the page and never
      // change its height.
      .overlay(alignment: .bottom) { toast }
    }
    .animation(.easeOut(duration: 0.2), value: showsToast)
    .toggleStyle(.switch)
    .controlSize(.small)
    .tint(Ember.accent)
    .background(Surface.canvas)
  }

  private func searchField(_ proxy: ScrollViewProxy) -> some View {
    HStack(spacing: 5) {
      Button {
        searching = true
      } label: {
        Image(systemName: "magnifyingglass")
      }
      .keyboardShortcut("f", modifiers: .command)
      .accessibilityLabel("Find a setting")
      .buttonStyle(.plain)
      TextField("Find a setting", text: $model.search)
        .textFieldStyle(.plain)
        .focused($searching)
        .onSubmit {
          if hasQuery, let item = SettingTopic.find(model.search).first { open(item, proxy) }
        }
        .onExitCommand { model.search = ""; searching = false }
      if !model.search.isEmpty {
        Button { model.search = ""; searching = true } label: {
          Image(systemName: "xmark.circle.fill")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Clear search")
      }
    }
    .font(.system(size: 13))
    .padding(.horizontal, 8)
    .frame(width: 160, height: 27)
    .background(Surface.well, in: RoundedRectangle(cornerRadius: 7))
    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(searching ? Ember.accent : Ink.rule,
                                                            lineWidth: searching ? 2 : 0.5))
  }

  private func open(_ item: SettingTopic, _ proxy: ScrollViewProxy) {
    guard let destination = SettingsPage.allCases.first(where: { $0.title == item.page }) else { return }
    select(destination)
    if let disclosure = item.disclosure { model.openDetails.insert(disclosure) }
    DispatchQueue.main.async {
      proxy.scrollTo(item.card, anchor: .top)
      if let disclosure = item.disclosure { proxy.scrollTo(disclosure, anchor: .top) }
    }
  }

  private func resultLocation(_ item: SettingTopic) -> String {
    let path = [item.page, item.disclosure ?? item.card].joined(separator: " › ")
    if item.disclosure == "Appearance and position" && !model.showRecordingHUD {
      return path + " · Turn on the indicator first"
    }
    if item.disclosure == "Repetition settings" && model.config?.cleanup.clean != "1" {
      return path + " · Choose a cleanup level first"
    }
    if item.title == "Language" && !showsLanguage { return path + " · Cohere or Scribe only" }
    if item.title == "Label sounds" && model.provider != "elevenlabs" { return path + " · Scribe only" }
    if item.title == "Paste without sending", model.config?.inline.autosend != true,
       !model.appRules.contains(where: { $0.autosend == true }) { return path + " · Requires Auto-send" }
    return path
  }

  @ViewBuilder private func results(_ proxy: ScrollViewProxy) -> some View {
    let matches = SettingTopic.find(model.search)
    if matches.isEmpty {
      Text("No settings found. Try a shorter search.")
        .foregroundStyle(.secondary).padding(.top, 18)
    } else {
      ForEach(matches) { item in
        Button { open(item, proxy) } label: {
          HStack {
            VStack(alignment: .leading, spacing: 3) {
              Text(item.title).font(.system(size: 14, weight: .medium))
              Text(resultLocation(item)).fixedSize(horizontal: false, vertical: true)
                .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.secondary)
          }
          .padding(.vertical, 10)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        Rule()
      }
    }
  }

  // MARK: Sidebar

  private var sidebar: some View {
    let collapsed = model.sidebarCollapsed
    let label = collapsed ? "Expand sidebar" : "Collapse sidebar"
    return VStack(spacing: 0) {
      VStack(spacing: 3) {
        ForEach(SettingsPage.allCases) { page in
          SidebarRow(page: page, collapsed: collapsed, selected: !hasQuery && model.page == page,
                     focused: sidebarFocused && model.page == page) {
            select(page)
          }
          .focusable(false)
        }
      }
      // One Tab stop for the pages. The disclosure is independently reachable.
      .focusable()
      .focusEffectDisabled()
      .focused($sidebarFocused)
      .onMoveCommand { move($0) }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Settings pages")
      Spacer(minLength: 6)
      Rule()
      Button {
        model.setSidebarCollapsed(!collapsed)
      } label: {
        HStack(spacing: 9) {
          Image(systemName: "sidebar.left")
            .font(.system(size: 15, weight: .medium))
            .frame(width: 22)
          if !collapsed {
            Text(label).font(.system(size: 12))
          }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 34, alignment: collapsed ? .center : .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .foregroundStyle(.secondary)
      .accessibilityLabel(label)
      .help(label)
      .padding(.top, 4)
    }
    .padding(.horizontal, 10)
    .padding(.top, 14)
    .padding(.bottom, 8)
    .frame(width: collapsed ? 60 : 165)
    .background(Surface.well)
  }

  private func select(_ page: SettingsPage) {
    searching = false
    model.search = ""
    model.page = page
    sidebarFocused = true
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
    case .snippets: SnippetsSettingsView(preview: model.preview)
    case .cloud: cloud
    case .advanced: advanced
    case .delivery: deliveryCard
    }
  }

  // MARK: Pages

  @ViewBuilder private var general: some View {
    SettingsCard("Appearance") {
      SettingsRow("Window theme",
                  first: true, stacked: true) {
        KhulumaSegments(label: "Window theme",
                        options: AppTheme.allCases.map { (value: $0, title: $0.title) },
                        selection: Binding(get: { model.appTheme }, set: model.selectAppTheme),
                        compact: true, maxWidth: Self.controlWidth)
          .help("Default follows your Mac’s light or dark appearance.")
      }
    }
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
    SettingsCard("Menu bar and Stats") {
      SettingsRow("Icon style", first: true) {
        KhulumaSegments(label: "Menu bar icons",
                        options: StatusIconTheme.allCases.map { (value: $0, title: $0.title) },
                        selection: Binding(get: { model.iconTheme }, set: model.selectIconTheme),
                        compact: true, maxWidth: Self.controlWidth)
          .help("Full emblem keeps the symbol visible while recording and processing.")
      }
      details("Menu statistics", summary: "\(model.menuFigures.title) · \(model.history.typingWpm) WPM") {
        SettingsRow("Menu figures", first: true) {
          KhulumaSegments(label: "Menu figures",
                          options: MenuFigures.allCases.map { (value: $0, title: $0.title) },
                          selection: Binding(get: { model.menuFigures }, set: model.selectMenuFigures),
                          compact: true, maxWidth: Self.controlWidth)
            .help("Words, time saved and words per minute in the menu cover all time or today.")
        }
        SettingsRow("Show last 7 days in menu") {
          Toggle("Show last 7 days in menu", isOn: Binding(get: { model.menuShowsWeek }, set: model.setMenuShowsWeek))
            .labelsHidden()
        }
        SettingsRow("Typing speed", note: "For time saved in Stats.") {
          TypingSpeedField(model: model)
        }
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
  }

  private var indicatorSummary: String {
    let hud = model.hud
    return hud.style.title + " · " + hud.position.title + (hud.showTimer ? " · Timer" : "")
  }

  @ViewBuilder private var recording: some View {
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
          SettingsRow("Indicator style", child: true, stacked: true) {
            KhulumaSegments(label: "Indicator style",
                            options: HUDStyle.allCases.map { (value: $0, title: $0.title) },
                            selection: Binding(get: { model.hud.style },
                                               set: { model.save("hud.style", $0.rawValue) }),
                            compact: true, maxWidth: Self.controlWidth)
              .disabled(!model.editable)
          }
          SettingsRow("Indicator colour", child: true, stacked: true) {
            KhulumaSegments(label: "Indicator colour",
                            options: HUDPalette.allCases.map { (value: $0, title: $0.title) },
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

  /// Event, row note, in page order.
  private var soundEvents: [(event: String, title: String, note: String)] {
    [
      ("start", "Recording starts", "The cue to start speaking."),
      ("process", "Recording stops", "Plays when you finish, while the text is prepared."),
      ("stop", "Text delivered", "Plays when the text has been pasted."),
      ("cancel", "Cancelled", "Plays when a recording is discarded."),
      ("error", "Problem", "Plays when something goes wrong."),
    ]
  }

  /// The row's tag in the event menu: the configured choice, the files in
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
    SettingsCard("Sounds") {
      SettingsRow("Play sounds", first: true) {
        Toggle("Play sounds", isOn: setting("audio.sounds.enabled", model.config?.soundsEnabled ?? true))
          .labelsHidden()
          .disabled(!model.editable)
          .help("Play sounds during dictation.")
      }
    }
    SettingsCard("Events") {
      ForEach(Array(soundEvents.enumerated()), id: \.offset) { index, item in
        soundRow(item, first: index == 0, files: files)
      }
    }
    SettingsCard("Files") {
      SettingsRow("Sounds folder",
                  note: "Add your own sound files here, then choose them above.", first: true) {
        Button("Show in Finder") { showSoundsFolder(library) }
      }
    }
  }

  private func soundRow(_ item: (event: String, title: String, note: String),
                        first: Bool, files: [URL]) -> some View {
    let choice = soundChoice(item.event)
    // The menu's file section: every folder file, then the configured file
    // when it lives elsewhere, then a missing configured file.
    var items: [DropdownItem] = [.choice("Default", "default"), .choice("None", "none"), .separator]
    let folderPaths = Set(files.map(\.path))
    for file in files {
      items.append(.choice(file.lastPathComponent, "file:" + file.path))
    }
    if case .file(let path) = choice, !folderPaths.contains(path) {
      items.append(.choice(URL(fileURLWithPath: path).lastPathComponent, "file:" + path))
    }
    if case .missing(let path) = choice {
      items.append(.choice("\(URL(fileURLWithPath: path).lastPathComponent) (missing)", "missing:" + path))
    }
    if items.last?.kind != .separator { items.append(.separator) }
    items.append(.action("Choose File…", tag: "choose"))

    let tag = soundTag(choice)
    let label = items.first { $0.kind == .choice && $0.tag == tag }?.title ?? "Default"
    var note = item.note
    switch model.audioDucking {
    case .mute where item.event == "start": note += " Other audio is muted once it has played."
    case .duck where item.event == "start": note += " Other audio is turned down once it has played."
    default: break
    }
    if case .missing = choice {
      note = "This file is missing, so no sound plays."
    }
    return SettingsRow(item.title, note: note, first: first) {
      HStack(spacing: 8) {
        KhulumaDropdown(label, items: items, selected: tag, maxWidth: 150,
                        accessibilityLabel: item.title,
                        onSelect: { pick(item.event, tag: $0, configured: model.configuredSound(item.event)) },
                        onAction: { _ in chooseSoundFile(item.event) })
          .disabled(!model.editable || !(model.config?.soundsEnabled ?? true))
        Button { preview(item.event, choice: choice) } label: {
          Image(systemName: "play.fill")
        }
        .buttonStyle(KhulumaIconButtonStyle())
        .disabled({ if case .none = choice { return true }; if case .missing = choice { return true }; return false }())
        .accessibilityLabel("Play \(item.title) sound")
        .help("Play this sound")
      }
    }
  }

  /// A menu pick: save path and enabled in one write; "Choose File…"
  /// copies into the sounds folder first and never saves a choice.
  private func pick(_ event: String, tag: String, configured: AppSettings.Sound) {
    switch tag {
    case "default":
      model.saveSound(event: event, path: "", enabled: true)
    case "none":
      model.saveSound(event: event, path: configured.path, enabled: false)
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

  /// App-specific overrides live alongside the global delivery settings.
  @ViewBuilder private func appRulesCard(_ rules: [AppSettings.AppRule]) -> some View {
    details("App rules", summary: rules.isEmpty ? "None" : "\(rules.count)") {
      if rules.isEmpty {
        SettingsRow("No app rules",
                    note: "Add an app to change auto-send or spoken formatting for that app.",
                    first: true, stacked: true) {
          addAppDropdown(rules)
        }
      } else {
        ForEach(Array(rules.enumerated()), id: \.offset) { index, rule in
          ruleRow(rules, index: index, rule: rule, first: index == 0)
        }
        Rule().padding(.horizontal, 14)
        HStack(spacing: 12) {
          Spacer(minLength: 0)
          addAppDropdown(rules)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
      }
    }
  }

  private func ruleRow(_ rules: [AppSettings.AppRule], index: Int, rule: AppSettings.AppRule,
                       first: Bool) -> some View {
    SettingsRow(rule.name, icon: appIcon(rule.bundleID), first: first, stacked: true) {
      HStack(alignment: .bottom, spacing: 12) {
        ruleChoice("Auto-send", app: rule.name, value: rule.autosend,
                   global: model.config?.inline.autosend ?? false) { choice in
          updateRule(rules, at: index) { $0.autosend = choice }
        }
        ruleChoice("Spoken formatting", app: rule.name, value: rule.spokenFormatting,
                   global: model.config?.cleanup.spokenFormattingEnabled ?? false) { choice in
          updateRule(rules, at: index) { $0.spokenFormatting = choice }
        }
        Spacer(minLength: 0)
        Button { model.saveAppRules(rules.filter { $0.bundleID != rule.bundleID }) } label: {
          Image(systemName: "minus.circle")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .disabled(!model.editable)
        .accessibilityLabel("Remove rule for \(rule.name)")
      }
    }
  }

  private func ruleChoice(_ title: String, app: String, value: Bool?, global: Bool,
                          onChange: @escaping (Bool?) -> Void) -> some View {
    let inherited = global ? "Default (On)" : "Default (Off)"
    let selected = value.map { $0 ? "true" : "false" } ?? "default"
    return VStack(alignment: .leading, spacing: 4) {
      Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
      KhulumaDropdown(value.map { $0 ? "On" : "Off" } ?? inherited,
                      items: [.choice(inherited, "default"), .choice("On", "true"), .choice("Off", "false")],
                      selected: selected, expands: true, maxWidth: 135,
                      accessibilityLabel: "\(title) for \(app)",
                      onSelect: { onChange(Bool($0)) })
        .disabled(!model.editable)
    }
    .frame(maxWidth: 135, alignment: .leading)
  }

  private func addAppDropdown(_ rules: [AppSettings.AppRule]) -> some View {
    let apps = addableApps(rules)
    var items = apps.map { DropdownItem.action($0.name, tag: $0.bundleID) }
    if !items.isEmpty { items.append(.separator) }
    items.append(.action("Choose…", tag: "__choose__"))
    return KhulumaDropdown("Add App…", items: items, maxWidth: 170,
                           accessibilityLabel: "Add App",
                           onSelect: { _ in },
                           onAction: { pickApp(rules, tag: $0) })
      .disabled(!model.editable)
  }

  private func appIcon(_ bundleID: String) -> Image {
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
      return Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
    }
    return Image(systemName: "app.dashed")
  }

  /// New apps inherit both settings until a choice is changed.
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
                                   name: app.localizedName ?? id)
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
    model.saveAppRules(rules + [AppSettings.AppRule(bundleID: id, name: name)])
  }

  private func showSoundsFolder(_ library: SoundLibrary) {
    try? FileManager.default.createDirectory(
      at: library.directory, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    NSWorkspace.shared.open(library.directory)
  }

  // MARK: Transcription

  private struct Provider: Identifiable {
    let id: String
    let title: String
    let detail: String
  }

  /// The three models, each saying what choosing it does. Scribe names the
  /// upload before it is chosen.
  private var providers: [Provider] {
    [
      Provider(id: "parakeet", title: localModelTitle,
               detail: "Fast local dictation on this Mac. 25 European languages, works offline."),
      Provider(id: "cohere", title: "Cohere 2.0 Nano · Local",
               detail: "Local clean dictation on this Mac. 14 languages, strong proper-noun accuracy."),
      Provider(id: "elevenlabs", title: "ElevenLabs Scribe v2 · Cloud",
               detail: "Uploads new and recovered dictation to ElevenLabs and uses your credits."),
    ]
  }

  @ViewBuilder private var transcription: some View {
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
      if model.provider == "elevenlabs", model.config?.transcription.keyAvailable != true {
        SettingsRow("Scribe needs an ElevenLabs key.", warning: true) {
          Button("Open Cloud") { model.page = .cloud }
            .fixedSize()
        }
      }
    }
    SettingsCard("Dictation") {
      SettingsRow("Transcribe while recording",
                  note: "Finishes long dictation faster and saves the recording to disk as you speak. Local models only.",
                  first: true) {
        Toggle("Transcribe while recording", isOn: Binding(get: { model.liveTranscription },
                                                           set: model.setLiveTranscription))
          .labelsHidden()
          .disabled(!model.isLocalProvider)
      }
      if showsLanguage {
        SettingsRow("Language", note: languageNote) {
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
  }

  /// Scribe and Cohere take a language; Parakeet is multilingual on its own.
  private var showsLanguage: Bool { model.provider == "elevenlabs" || showsCohereLanguage }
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

  // MARK: Cloud

  @ViewBuilder private var cloud: some View {
    Text("Audio only leaves this Mac when you choose Scribe or Transcribe with Cloud.")
      .font(.system(size: 12)).foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.top, 8)
    SettingsCard("OpenAI") {
      SettingsRow("Cloud cleanup", note: "Uses your paid OpenAI API key.",
                  footnote: "Sends only the locally processed text of new dictations to OpenAI (gpt-4.1-mini). "
                    + "No audio goes to OpenAI. If cleanup fails, Khuluma uses the local text.",
                  first: true) {
        Toggle("Cloud cleanup", isOn: Binding(get: { model.cloudCleanupEnabled }, set: model.setCloudCleanup))
          .labelsHidden()
          .disabled(!model.cloudKeyAvailable && !model.cloudCleanupEnabled)
      }
      SettingsRow("OpenAI key", note: model.cloudKeyAvailable ? "In Keychain" : "Save a key to enable cleanup.",
                  stacked: true) {
        HStack(spacing: 8) {
          SecureField("API key", text: $model.cloudKeyDraft)
            .labelsHidden().frame(minWidth: 72, maxWidth: 110)
            .accessibilityLabel("OpenAI API key")
            .onSubmit { model.saveCloudKey() }
          Button("Save") { model.saveCloudKey() }
            .fixedSize()
            .disabled(model.cloudKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          if model.cloudKeyAvailable {
            Button("Remove") { model.removeCloudKey() }
              .fixedSize()
          }
          Spacer(minLength: 0)
        }
      }
    }
    .disabled(!model.cloudCleanupAvailable)
    .onAppear { model.refreshCloudKey() }
    SettingsCard("ElevenLabs") {
      let available = model.config?.transcription.keyAvailable == true
      SettingsRow("ElevenLabs key", note: Self.keyStatus(model.keySource, available: available),
                  footnote: "Used for Scribe dictation and Finder's Transcribe with Cloud. Saved keys go in Keychain.",
                  first: true, stacked: true) {
        HStack(spacing: 8) {
          // Flexible, so Save and Remove always fit beside it.
          SecureField("API key", text: $model.keyDraft)
            .labelsHidden().frame(minWidth: 72, maxWidth: 110)
            .accessibilityLabel("ElevenLabs API key")
            .onSubmit { model.saveKey() }
          Button("Save") { model.saveKey() }
            .fixedSize()
            .disabled(model.keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          if model.keySource == .keychain {
            Button("Remove") { model.removeKey() }
              .fixedSize()
          }
          Spacer(minLength: 0)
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

  // MARK: Text

  /// Keep the label and current choice visible when secondary controls are closed.
  private struct SettingsDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
      VStack(spacing: 0) {
        Rule().padding(.horizontal, 14)
        Button { configuration.isExpanded.toggle() } label: {
          HStack(spacing: 8) {
            configuration.label
            Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(.secondary)
              .frame(width: 12)
              .accessibilityHidden(true)
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 10)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")
        if configuration.isExpanded {
          Rule().padding(.horizontal, 14)
          VStack(spacing: 0) { configuration.content }
            .background(Surface.well.opacity(0.6))
        }
      }
    }
  }

  private func details<Content: View>(_ title: String, summary: String = "",
                                      @ViewBuilder content: @escaping () -> Content) -> some View {
    DisclosureGroup(isExpanded: Binding(
      get: { model.openDetails.contains(title) },
      set: { if $0 { model.openDetails.insert(title) } else { model.openDetails.remove(title) } }
    ), content: content) {
      Text(title).font(.system(size: 15)).fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
      if !summary.isEmpty {
        Text(summary).font(.system(size: 13)).foregroundStyle(.secondary)
          .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
      }
    }
    .disclosureGroupStyle(SettingsDisclosureStyle())
    .id(title)
  }

  private func pasteTargetNote(_ target: String) -> String? {
    switch target {
    case "t3":
      return "Experimental. Pin the T3 Code chat. Background send requires an empty, idle local chat and Auto-send. "
        + "Other apps return to the front and paste at the active cursor."
    case "locked":
      return "Background send needs Auto-send, the T3 CLI and an empty composer in an idle or completed local T3 Code thread. "
        + "Native fields only receive text. Busy or unavailable targets go to History."
    case "restore": return "Bring the starting app forward to paste."
    default: return nil
    }
  }

  @ViewBuilder private var text: some View {
    dictationCard
    cleanupCard
  }

  private var deliveryCard: some View {
    let rules = model.appRules
    let autosend = model.config?.inline.autosend ?? false
    let options = [("enter", "Return"), ("ctrl_j", "Control–J"), ("cmd_enter", "Command–Return")]
    let selected = model.config?.inline.sendMode ?? "enter"
    let keyTitle = options.first { $0.0 == selected }?.1 ?? "Return"
    return SettingsCard("Paste and send") {
      SettingsRow("Auto-send", note: rules.contains { $0.autosend != nil }
                  ? "App rules can override Auto-send." : "Send after pasting.", first: true) {
        Toggle("Auto-send", isOn: setting("inline.autosend", autosend))
          .labelsHidden()
          .disabled(!model.editable)
      }
      let target = model.config?.inline.pasteTarget ?? "current"
      SettingsRow("Paste target", footnote: pasteTargetNote(target)) {
        let options = [("current", "Frontmost app"), ("restore", "Starting app"), ("locked", "Where I started"),
                       ("t3", "T3 or starting app")]
        KhulumaDropdown(options.first { $0.0 == target }?.1 ?? "Frontmost app",
                        items: options.map { .choice($0.1, $0.0) },
                        selected: target,
                        maxWidth: 165,
                        accessibilityLabel: "Paste target",
                        onSelect: { model.save("inline.paste_target", $0) })
          .disabled(!model.editable)
      }
      details("Send key and clipboard", summary: keyTitle) {
        SettingsRow("Send key", first: true) {
          KhulumaDropdown(keyTitle,
                          items: options.map { .choice($0.1, $0.0) },
                          selected: selected,
                          maxWidth: 150,
                          accessibilityLabel: "Send key",
                          onSelect: { model.save("inline.send_mode", $0) })
            .disabled(!model.editable)
        }
        // Disclosed: paste-only only changes what auto-send does.
        if autosend || rules.contains(where: { $0.autosend == true }) {
          SettingsRow("Paste without sending",
                      note: model.pasteOnlyModifier != .off ? pasteOnlyNote : nil,
                      child: true) {
            KhulumaDropdown(model.pasteOnlyModifier.title,
                            items: PasteOnlyModifier.allCases.map { .choice($0.title, $0.rawValue) },
                            selected: model.pasteOnlyModifier.rawValue,
                            maxWidth: 140,
                            accessibilityLabel: "Paste without sending",
                            onSelect: { tag in
                              guard let modifier = PasteOnlyModifier(rawValue: tag) else { return }
                              model.selectPasteOnlyModifier(modifier)
                            })
              .disabled(!model.editable)
              .help("Hold this key with your shortcut when you finish a take to paste it without sending.")
          }
        }
        SettingsRow("Restore clipboard after pasting",
                    note: "Keep your previous clipboard contents.") {
          Toggle("Restore clipboard after pasting",
                 isOn: setting("inline.restore_clipboard", model.config?.inline.restoreClipboard ?? false))
            .labelsHidden()
            .disabled(!model.editable)
        }
      }
      appRulesCard(rules)
    }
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
        SettingsRow("Developer mode", note: "Say “camel case user profile” on its own. Skips cloud cleanup, screen hints and Auto-send.") {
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
      SettingsRow("Cloud cleanup", note: model.cloudCleanupEnabled ? "On · OpenAI" : "Off · OpenAI") {
        Button("Open Cloud") { model.page = .cloud }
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

  // MARK: Advanced

  @ViewBuilder private var advanced: some View {
    SettingsCard("Diagnostics") {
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
    SettingsCard("Experiments") {
      SettingsRow("Keep microphone ready",
                  note: "Starts recording instantly and keeps the first word. The microphone indicator stays on while Khuluma runs.",
                  first: true) {
        Toggle("Keep microphone ready", isOn: Binding(get: { model.keepMicReady }, set: model.setKeepMicReady))
          .labelsHidden()
      }
    }
  }

  // MARK: Toast

  private var showsToast: Bool { model.recording || model.message != nil || model.saving }

  /// A save that failed is the only toast that takes clicks: it stays until
  /// it is dismissed or the setting it complained about reads right.
  private var showingError: Bool {
    !model.recording && !model.saving && model.message != nil && model.failed
  }

  /// Recording, saving and save feedback, floating at the foot of the page.
  /// Only an error takes clicks; a confirmation never blocks the page behind
  /// it, and its own text clears after a moment.
  @ViewBuilder private var toast: some View {
    if showsToast {
      HStack(spacing: 7) {
        if model.recording {
          Image(systemName: "mic.fill").font(.system(size: 11, weight: .semibold))
          toastLine("Dictation controls are available when dictation finishes.")
        } else if model.saving {
          ProgressView()
          Text("Saving…")
        } else if let message = model.message {
          Image(systemName: showingError ? "exclamationmark.triangle" : "checkmark.circle")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(showingError ? Ember.accentText : ThemeColor.secondary)
          // An error keeps room for its Dismiss button, which never shrinks,
          // and stays inside the card margins at 560 pt.
          toastLine(message, cap: showingError ? 255 : 330)
          if showingError {
            Button("Dismiss") { model.clearStatusMessage() }
              .buttonStyle(.plain)
              .foregroundStyle(Ember.accentText)
              .fontWeight(.semibold)
              .fixedSize()
              .accessibilityLabel("Dismiss the error")
          }
        }
      }
      .font(.system(size: 12))
      .foregroundStyle(showingError ? Color.primary : Color.secondary)
      .padding(.leading, 12)
      .padding(.trailing, showingError ? 10 : 12)
      .padding(.vertical, 6)
      .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Surface.toast))
      .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
        .strokeBorder(Surface.controlBorder, lineWidth: 0.5))
      .shadow(color: .black.opacity(0.16), radius: 6, y: 3)
      .padding(.bottom, 14)
      .allowsHitTesting(showingError)
      .transition(.opacity.combined(with: .move(edge: .bottom)))
    }
  }

  /// The toast hugs its line, and a long error wraps to two lines at most.
  private func toastLine(_ text: String, cap: CGFloat = 330) -> some View {
    Text(text)
      .lineLimit(2)
      .multilineTextAlignment(.leading)
      .fixedSize(horizontal: false, vertical: true)
      .frame(width: Self.toastWidth(text, cap: cap), alignment: .leading)
  }

  /// The line's own width, capped so a toast never spans the page.
  private static func toastWidth(_ text: String, cap: CGFloat) -> CGFloat {
    let measured = (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width
    return min(measured.rounded(.up) + 2, cap)
  }

  // MARK: Rows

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

  /// Parakeet's title, always naming a Parakeet version: the settings'
  /// model_version reads `cohere-2-nano` while Cohere is selected, which has
  /// no place in this card.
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
      "Skips cleanup of repeated words and short phrases."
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

  /// The menu's choices plus a hand-set value from settings.json.
  private static func options(_ base: [Int], current: Int) -> [Int] {
    base.contains(current) ? base : base + [current]
  }

  private static func daysTitle(_ days: Int) -> String {
    days <= 0 ? "Forever" : days == 1 ? "1 day" : "\(days) days"
  }

  private static func wordsTitle(_ words: RepetitionChoice.Words) -> String {
    switch words {
    case .keep: "Keep"
    case .words: "Single words"
    case .phrases: "Words and short phrases"
    }
  }

  private static func audioDaysTitle(_ days: Int) -> String {
    days <= 0 ? "Off" : days == 1 ? "1 day" : "\(days) days"
  }

  private func setting(_ key: String, _ value: Bool) -> Binding<Bool> {
    Binding(get: { value }, set: { model.save(key, $0 ? "true" : "false") })
  }

}

// MARK: Building blocks

/// A sidebar page: ring mark and title, tinted ember when selected.
private struct SidebarRow: View {
  let page: SettingsPage
  let collapsed: Bool
  let selected: Bool
  var focused = false
  let action: () -> Void
  // Not @State: the Command Line Tools have no SwiftUI macro plugin.
  @StateObject private var hover = Hover()

  var body: some View {
    Button(action: action) {
      HStack(spacing: 9) {
        RingMark(symbol: page.symbol, size: 22, tint: selected ? Ember.accent : Ink.color.opacity(0.7))
        if !collapsed {
          Text(page.title)
            .font(.system(size: 15, weight: selected ? .semibold : .medium))
            .foregroundStyle(selected ? Ember.selectedText : ThemeColor.primary)
            .lineLimit(1)
        }
      }
      .padding(.horizontal, 8)
      // Keep all nine pages and the collapse control visible at 420 pt.
      .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 40, alignment: collapsed ? .center : .leading)
      .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
        .fill(selected ? Ember.selection : hover.active ? Ink.track : .clear))
      .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
        .strokeBorder(Ember.accent, lineWidth: focused ? 2 : 0))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hover.active = $0 }
    .help(page.title)
    .accessibilityLabel(page.title)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private final class Hover: ObservableObject {
    @Published var active = false
  }
}

/// A titled card: a sentence-case heading on the well surface over a grouped
/// body, with a hairline between rows.
private struct SettingsCard<Content: View>: View {
  let title: String
  @ViewBuilder let content: Content

  init(_ title: String, @ViewBuilder content: () -> Content) {
    self.title = title
    self.content = content()
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    VStack(spacing: 0) {
      Text(title)
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Surface.well)
        .accessibilityAddTraits(.isHeader)
      VStack(spacing: 0) { content }
    }
    .clipShape(shape)
    .overlay(shape.strokeBorder(Ink.rule, lineWidth: 0.5))
    .padding(.top, 11)
    .id(title)
  }
}

/// One row of a card: title and optional note, the control on the right, or
/// under them when `stacked`, plus an optional footnote under both.
private struct SettingsRow<Control: View>: View {
  let title: String
  /// A 16 pt image before the title (app icons in the rules list).
  var icon: Image?
  var note: String?
  /// A note under the whole row, for text too long beside the control.
  var footnote: String?
  /// The first row of its card: no hairline above it.
  var first = false
  /// A disclosed dependent row: indented, on the card's well tint.
  var child = false
  /// Puts the control under the title at full width, so three or four
  /// choices never squeeze a row at the 560-point window width.
  var stacked = false
  /// A row that needs attention: a warning symbol and a semibold title.
  var warning = false
  @ViewBuilder let control: Control

  init(_ title: String, icon: Image? = nil, note: String? = nil, footnote: String? = nil,
       first: Bool = false, child: Bool = false, stacked: Bool = false, warning: Bool = false,
       @ViewBuilder control: () -> Control) {
    self.title = title
    self.icon = icon
    self.note = note
    self.footnote = footnote
    self.first = first
    self.child = child
    self.stacked = stacked
    self.warning = warning
    self.control = control()
  }

  private var hasText: Bool { !title.isEmpty || note != nil }

  var body: some View {
    VStack(spacing: 0) {
      if !first { Rule().padding(.horizontal, 14) }
      VStack(alignment: .leading, spacing: 0) {
        if stacked {
          VStack(alignment: .leading, spacing: 7) {
            if hasText { text }
            control.frame(maxWidth: .infinity, alignment: .leading)
          }
        } else {
          HStack(alignment: .center, spacing: 6) {
            text
            Spacer(minLength: 2)
            control
          }
        }
        if let footnote {
          Text(footnote).font(.system(size: 12)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 5)
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 8)
      .background(child ? Surface.well.opacity(0.6) : ThemeColor.clear)
    }
  }

  @ViewBuilder private var text: some View {
    VStack(alignment: .leading, spacing: 2) {
      if !title.isEmpty {
        HStack(spacing: 7) {
          icon?.resizable().aspectRatio(contentMode: .fit).frame(width: 16, height: 16)
          if warning {
            Image(systemName: "exclamationmark.triangle")
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(Ember.accentText)
          }
          // Long titles wrap: a fixed width would push the row past the page,
          // squashing the sidebar's icons.
          Text(title)
            .font(.system(size: 15, weight: warning ? .semibold : .regular))
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      if let note {
        Text(note).font(.system(size: 12)).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(.leading, child ? 12 : 0)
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
