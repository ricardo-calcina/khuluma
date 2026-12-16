// Debug builds only: release builds strip the snapshot and preview harnesses.
#if DEBUG
import AppKit
import KhulumaCore
import KhulumaAudioLab
import SwiftUI

/// Renders fixed data without starting capture, recovery or a daemon.
@MainActor
enum StatsSnapshot {
  static func write(to directory: String) -> Int32 {
    let url = URL(fileURLWithPath: directory, isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    let updated = CivilDate("2026-10-14")!.noon
    var failures = 0
    func save(_ name: String, view: AnyView, width: CGFloat, height: CGFloat? = nil) {
      for (look, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        let file = url.appendingPathComponent("\(name)-\(look).png")
        if render(view, width: width, height: height, appearance: appearance, to: file) {
          print(file.path)
        } else {
          FileHandle.standardError.write(Data("snapshot failed: \(file.lastPathComponent)\n".utf8))
          failures += 1
        }
      }
    }
    let audio = (0..<48_000).map { i -> Float in
      let frame = i % 16_000
      guard frame < 3_200 || (7680..<10880).contains(frame) else { return 0 }
      return sin(Float(i) * 0.12) * (frame < 3_200 ? 0.45 : 0.78)
    }
    let game = GameSounds(pass: .init(text: "When I jump, land and jump."), audio: audio, marks: [])
    save("lab-game-capture", view: AnyView(ExperimentCapture(kind: .game, elapsed: { 5_600 },
      markers: SoundMarks(), stop: {}, cancel: {}).tint(LabPalette.accent)), width: 458)
    save("lab-game-review", view: AnyView(GameSoundView(audio: ReviewAudio(audio), project: game)
      .tint(LabPalette.accent)), width: 698)
    save("lab-wav-capture", view: AnyView(ExperimentCapture(kind: .whole, elapsed: { 5_600 },
      markers: SoundMarks(), stop: {}, cancel: {}).tint(LabPalette.accent)), width: 458)
    save("lab-wav-review", view: AnyView(WholeWAVView(audio: ReviewAudio(audio), done: {})
      .tint(LabPalette.accent)), width: 570)
    save("stats-history-apps", view: AnyView(
      HistoryInsightsView(updatedAt: updated, fixture: true, chartHeight: 240, previewApps: true).padding(20).background(Surface.canvas)
    ), width: 560)
    let examples = fixtures(updated: updated)
    for (name, model) in examples {
      save("stats-\(name)", view: AnyView(StatsView(model: model)), width: 560)
    }
    do {
      let local = try UISettingsFixture().model()
      let cloud = try UISettingsFixture(provider: "elevenlabs", keyAvailable: true).model()
      let missingKey = try UISettingsFixture(provider: "elevenlabs").model()
      let cohere = try UISettingsFixture(provider: "cohere").model()
      var fastFixture = UISettingsFixture(provider: "cohere")
      try fastFixture.save("transcription.fast_local_models", value: "true")
      let fast = try fastFixture.model()
      var labelsOffFixture = UISettingsFixture(provider: "elevenlabs", keyAvailable: true)
      try labelsOffFixture.save("transcription.scribe_tag_audio_events", value: "false")
      let labelsOff = try labelsOffFixture.model()
      let full = examples[1].1
      for state in ["normal", "loading", "error", "recording"] {
        let menu = MenuModel()
        let stats: StatsModel
        switch state {
        case "loading": stats = StatsModel(stats: nil, updatedAt: nil)
        case "error":
          stats = StatsModel(stats: nil, updatedAt: nil, refreshFailed: true)
          menu.daemon = "Parakeet is unavailable. Open Settings to check the model."
        default: stats = full
        }
        if state == "recording" {
          menu.activity = "Recording…"
          menu.recording = true
        }
        save("menu-\(state)", view: AnyView(MenuPanel(
          model: menu, stats: stats, settings: local, openStats: {}, openSettings: {}, action: { _ in })
          .background(Color(nsColor: .windowBackgroundColor))), width: 400)
      }
      // Menu options from Settings → Appearance. Preview models never write
      // the daily app's preferences; resetting keeps an isolated run tidy.
      let options = try UISettingsFixture().model()
      options.selectMenuFigures(.today)
      save("menu-today", view: AnyView(MenuPanel(
        model: MenuModel(), stats: full, settings: options, openStats: {}, openSettings: {}, action: { _ in })
        .background(Color(nsColor: .windowBackgroundColor))), width: 400)
      options.selectMenuFigures(.allTime)
      options.setMenuShowsWeek(false)
      save("menu-no-week", view: AnyView(MenuPanel(
        model: MenuModel(), stats: full, settings: options, openStats: {}, openSettings: {}, action: { _ in })
        .background(Color(nsColor: .windowBackgroundColor))), width: 400)
      options.setMenuShowsWeek(true)
      // The fixture has Auto-send on; this shows the switch off, while recording.
      var offFixture = UISettingsFixture()
      try offFixture.save("inline.autosend", value: "false")
      let autosendOff = try offFixture.model()
      let recordingOff = MenuModel()
      recordingOff.activity = "Recording…"
      recordingOff.recording = true
      save("menu-recording-autosend-off", view: AnyView(MenuPanel(
        model: recordingOff, stats: full, settings: autosendOff, openStats: {}, openSettings: {}, action: { _ in })
        .background(Color(nsColor: .windowBackgroundColor))), width: 400)
      let vocabularyTab = AppNavigation()
      vocabularyTab.selection = .vocabulary
      save("app-vocabulary", view: AnyView(AppView(stats: full, settings: local, navigation: vocabularyTab,
                                                   vocabulary: VocabularyModel(settings: local))),
           width: 560, height: 634)
      for theme in AppTheme.allCases where theme != .default {
        let themed = try UISettingsFixture().model()
        themed.page = .theme
        themed.selectAppTheme(theme)
        let file = url.appendingPathComponent("theme-\(theme.rawValue).png")
        let view = SettingsView(model: themed).environment(\.appTheme, theme)
        if render(AnyView(view), width: 560, height: 634,
                  appearance: theme == .ivory ? .aqua : .darkAqua, to: file) {
          print(file.path)
        } else { failures += 1 }
      }
      // Each Settings page, plus the Scribe variants of Transcription.
      for page in SettingsPage.allCases {
        let model = try UISettingsFixture().model()
        model.page = page
        save("settings-\(page.rawValue)", view: AnyView(SettingsView(model: model)), width: 560, height: 634)
      }
      var ruleFixture = UISettingsFixture()
      try ruleFixture.save("inline.autosend", value: "false")
      ruleFixture.set("inline", key: "app_rules", value: [
        ["bundle_id": "com.example.draftpad", "name": "Draftpad", "autosend": true]
      ])
      let perApp = try ruleFixture.model()
      perApp.page = .delivery
      precondition(perApp.usesAutoSend)
      save("settings-delivery-rule", view: AnyView(SettingsView(model: perApp)), width: 560, height: 420)
      let statistics = try UISettingsFixture().model()
      statistics.page = .general
      statistics.setSidebarCollapsed(false)
      save("settings-menu-statistics", view: AnyView(SettingsView(model: statistics)), width: 560, height: 634)
      let shortcuts = try UISettingsFixture().model()
      shortcuts.page = .recording
      shortcuts.openDetails.insert("More shortcuts")
      save("settings-shortcuts", view: AnyView(SettingsView(model: shortcuts)), width: 560, height: 634)
      for style in [HUDStyle.hearthBlueCore, .snowGlobe, .oscilloscope] {
        var indicatorFixture = UISettingsFixture()
        try indicatorFixture.save("hud.style", value: style.rawValue)
        if style == .oscilloscope { try indicatorFixture.save("hud.holiday_themes", value: "true") }
        let indicator = try indicatorFixture.model()
        indicator.page = .indicator
        indicator.setShowRecordingHUD(true)
        if style == .snowGlobe { indicator.openDetails.insert("Holiday styles") }
        save("settings-indicator-\(style.rawValue)", view: AnyView(SettingsView(model: indicator)),
             width: 560, height: style == .snowGlobe ? 1840 : 1300)
      }
      let searchSettings = try UISettingsFixture().model()
      searchSettings.search = "paste"
      save("settings-search", view: AnyView(SettingsView(model: searchSettings)), width: 560, height: 420)
      let textSettings = try UISettingsFixture().model()
      textSettings.page = .text
      textSettings.setVoiceEditing(true)
      save("settings-text-wide", view: AnyView(SettingsView(model: textSettings)), width: 600, height: 634)
      var restartFixture = UISettingsFixture()
      try restartFixture.save("clean.level", value: "light")
      try restartFixture.save("clean.parakeet_restarts", value: "true")
      let restarts = try restartFixture.model()
      restarts.page = .text
      save("settings-text-restarts", view: AnyView(SettingsView(model: restarts)), width: 560, height: 920)
      let tools = try UISettingsFixture().model()
      tools.page = .experimental
      tools.setDeveloperMode(true)
      tools.setScratchpadEnabled(true)
      tools.setLearnCorrections(true)
      tools.setScreenContextHints(true)
      tools.setScreenWords(true)
      save("settings-experimental-tools", view: AnyView(SettingsView(model: tools)), width: 560, height: 634)
      textSettings.setSidebarCollapsed(true)
      save("settings-text-compact", view: AnyView(SettingsView(model: textSettings)), width: 560, height: 420)
      for (name, model) in [("transcription-cohere", cohere), ("transcription-fast", fast),
                            ("transcription-cloud", cloud),
                            ("transcription-cloud-labels-off", labelsOff),
                            ("transcription-key-missing", missingKey)] {
        model.page = .transcription
        save("settings-\(name)", view: AnyView(SettingsView(model: model)), width: 560, height: 634)
      }
      // Sounds with a file picked for the start chime and Text delivered off.
      let sounds = try UISettingsFixture().model()
      let soundsDir = SoundLibrary.standard.directory
      try? FileManager.default.createDirectory(at: soundsDir, withIntermediateDirectories: true)
      try? Data([1, 2, 3]).write(to: soundsDir.appendingPathComponent("Chime.wav"))
      try? Data([1]).write(to: soundsDir.appendingPathComponent("Pluck.aiff"))
      var eventSounds = AppSettings.Sounds()
      eventSounds.events["start"] = .init(enabled: true, path: soundsDir.appendingPathComponent("Chime.wav").path)
      eventSounds.events["stop"] = .init(enabled: false, path: "")
      sounds.soundsProvider = { eventSounds }
      sounds.refreshConfiguredSounds()
      sounds.page = .sounds
      save("settings-sounds", view: AnyView(SettingsView(model: sounds)), width: 560, height: 634)
      // A long file name is clipped inside the pop-up, never widening the row.
      let longSound = "Recording start - bright bell with a long tail (final mix).wav"
      try? Data([1]).write(to: soundsDir.appendingPathComponent(longSound))
      var longNameSounds = AppSettings.Sounds()
      longNameSounds.events["start"] = .init(enabled: true,
                                            path: soundsDir.appendingPathComponent(longSound).path)
      sounds.soundsProvider = { longNameSounds }
      sounds.refreshConfiguredSounds()
      save("settings-sounds-long-name", view: AnyView(SettingsView(model: sounds)), width: 560, height: 634)
      // Text with two app rules and the clipboard restore switch on.
      var textFixture = UISettingsFixture()
      textFixture.set("inline", key: "paste_target", value: "locked")
      textFixture.set("inline", key: "restore_clipboard", value: true)
      textFixture.set("inline", key: "app_rules", value: [
        ["bundle_id": "com.example.messages", "name": "Messages", "autosend": true, "spoken_formatting": false],
        ["bundle_id": "com.example.draftpad", "name": "Draftpad", "spoken_formatting": true],
      ])
      let textRules = try textFixture.model()
      textRules.page = .delivery
      save("settings-text-rules", view: AnyView(SettingsView(model: textRules)), width: 560, height: 634)
      // A long app name wraps its title rather than squeezing the sidebar.
      var longRuleFixture = UISettingsFixture()
      longRuleFixture.set("inline", key: "app_rules", value: [
        ["bundle_id": "com.example.long", "name": "A Very Long Application Name That Has To Wrap",
         "autosend": true],
      ])
      let longRule = try longRuleFixture.model()
      longRule.page = .delivery
      save("settings-text-long-rule", view: AnyView(SettingsView(model: longRule)), width: 560, height: 634)

      // History: today/yesterday/older, a long entry, a not-pasted one and
      // mixed models (including a legacy take with no model recorded).
      let hour: TimeInterval = 3600, now = Date()
      func entry(_ name: String, _ ago: TimeInterval, _ text: String,
                 app: String = "Notes", delivered: Bool = true,
                 raw: String = "", model: String? = nil) -> DictationHistory.Item {
        .init(id: name, date: now - ago, app: app, text: text, delivered: delivered, recordMs: 4200,
              raw: raw, model: model)
      }
      let entries = [
        entry("a", 2 * hour, "Book the table for Thursday and remind Tom to bring the slides.",
              raw: "uh book the table for Thursday and remind Tom to bring the slides",
              model: "cohere-transcribe-2.0-nano"),
        entry("b", 5 * hour, "A short note that failed to paste.", delivered: false,
              model: "parakeet-tdt-0.6b-v3-coreml"),
        entry("c", 26 * hour, String(repeating: "A longer dictation goes on for a while. ", count: 12), app: "Messages",
              model: "scribe_v2"),
        entry("d", 75 * hour, "Filed under an older day.", app: "Safari", model: nil),
      ]
      let history = HistoryModel()
      history.fileService = QuickActionService(loadConfig: { nil })
      history.loadItems = { _ in entries }
      history.retentionProvider = { 14 }
      history.adopt(entries)
      save("history", view: AnyView(HistoryView(model: history)), width: 560, height: 634)
      history.comparing = [entries[0].id]
      save("history-compare", view: AnyView(HistoryView(model: history)), width: 560, height: 634)
      let emptyHistory = HistoryModel()
      emptyHistory.fileService = history.fileService
      emptyHistory.adopt([])
      save("history-empty", view: AnyView(HistoryView(model: emptyHistory)), width: 560, height: 634)
      let search = HistoryModel()
      search.loadItems = { _ in entries }
      search.adopt(entries)
      search.query = "table"
      save("history-search", view: AnyView(HistoryView(model: search)), width: 560, height: 634)
      let modelFilter = HistoryModel()
      modelFilter.loadItems = { _ in entries }
      modelFilter.adopt(entries)
      modelFilter.selectedModel = "Cohere 2.0 Nano"
      save("history-model-filter", view: AnyView(HistoryView(model: modelFilter)), width: 560, height: 634)
      // A chosen microphone that isn't connected: still chosen, with a note.
      let missingMicrophone = try UISettingsFixture().model()
      missingMicrophone.page = .recording
      missingMicrophone.selectMicrophone(PreviewInputs.missing)
      save("settings-microphone-missing", view: AnyView(SettingsView(model: missingMicrophone)), width: 560, height: 634)
      // The shortest window, with the save toast floating over the page.
      let short = try UISettingsFixture().model()
      short.page = .recording
      short.showConfirmation("Preview setting saved in memory.")
      save("settings-recording-short", view: AnyView(SettingsView(model: short)), width: 560, height: 420)
      // A failed save: the toast stays, with its Dismiss button.
      let failed = try UISettingsFixture().model()
      failed.page = .general
      failed.showError("Couldn’t save the change. The configuration file is read-only.")
      save("settings-error-toast", view: AnyView(SettingsView(model: failed)), width: 560, height: 420)
      save("vocabulary", view: AnyView(VocabularyView(model: VocabularyModel(settings: local), settings: local)),
           width: 560, height: 634)
      // Examples with the failing one selected, so the inspector offers its fix.
      let checks = VocabularyModel(settings: local)
      checks.adopt(try local.onLoadVocabulary())
      checks.changeSection(.examples)
      checks.select(["Build it in X code with core ml."])
      save("vocabulary-examples", view: AnyView(VocabularyView(model: checks, settings: local)),
           width: 560, height: 634)
      let brands = VocabularyModel(settings: local)
      brands.adopt(try local.onLoadVocabulary())
      brands.changeSection(.brands)
      save("vocabulary-short", view: AnyView(VocabularyView(model: brands, settings: local)),
           width: 560, height: 420)
      // The recording indicator (Settings › Dictation › Show on-screen
      // indicator), in its two live states.
      let hudRecording = RecordingHUD.Model()
      hudRecording.state = .recording(elapsed: "0:07")
      // The bars animate themselves, so a snapshot seeds the pose it draws.
      hudRecording.barsScene.seed([0.15, 0.4, 0.75, 0.5, 0.9, 0.6, 0.3, 0.55, 0.2])
      save("hud-recording", view: AnyView(RecordingHUDView(model: hudRecording).padding(20)), width: 200)
      let hudProcessing = RecordingHUD.Model()
      hudProcessing.state = .processing
      save("hud-processing", view: AnyView(RecordingHUDView(model: hudProcessing).padding(20)), width: 200)
      let profile = RecordingHUD.Model()
      profile.transcribingStyle = .silhouette
      profile.state = .processing
      save("hud-silhouette", view: AnyView(RecordingHUDView(model: profile).padding(20)), width: 200)
      for palette in [HUDPalette.ember, .monochrome] {
        let sent = RecordingHUD.Model()
        sent.palette = palette
        sent.state = .outcome(.sent)
        sent.outcomeScene.start(.sent)
        save("hud-sent-\(palette.rawValue)", view: AnyView(RecordingHUDView(model: sent).padding(20)), width: 200)
      }
      // A long message truncates instead of stretching the capsule.
      let hudError = RecordingHUD.Model()
      hudError.state = .error("Couldn't save 2 recordings for quitting; Quit retries, or use Discard unsaved recordings")
      save("hud-error", view: AnyView(RecordingHUDView(model: hudError).padding(20)), width: 400)
      // The Sine Wave style: a calm travelling strand, and the same strand
      // with the hold-to-talk padlock in its leading cap.
      let hudSine = RecordingHUD.Model()
      hudSine.state = .recording(elapsed: "0:07")
      hudSine.style = .sineWave
      save("hud-sine", view: AnyView(RecordingHUDView(model: hudSine).padding(20)), width: 240)
      // Draw a held syllable with the same painter, pitch and mask as the HUD.
      for style in HUDStyle.flames + HUDStyle.holidays + [.aurora] {
        let pose = HStack(spacing: 20) {
          ForEach([HUDPosition.bottom, .right], id: \.self) { edge in
            let layout = HUDDotMatrix.layout(for: style, position: edge, showTimer: false)
            Canvas { context, size in
              var scene = HUDDotMatrixScene(style: style, position: edge)
              let frame = scene.frame(dt: 0, level: 0, reduceMotion: true)
              DotMatrixPainter.draw(frame, palette: .ember, in: &context, size: size, pitch: layout.pitch)
            }
            .frame(width: layout.fieldWidth, height: layout.fieldHeight)
            .padding(1.5)
            .modifier(DotMatrixPill())
          }
        }
        save("hud-\(style.rawValue)", view: AnyView(pose.padding(20)), width: 220)
      }
      let hudLocked = RecordingHUD.Model()
      hudLocked.state = .recording(elapsed: "0:07")
      hudLocked.style = .sineWave
      hudLocked.locked = true
      save("hud-locked", view: AnyView(RecordingHUDView(model: hudLocked).padding(20)), width: 240)
      // The two short-lived answers, and a saved recording's warning triangle
      // on the Monochrome palette.
      let hudCancelled = RecordingHUD.Model()
      hudCancelled.state = .outcome(.cancelled)
      hudCancelled.outcomeScene.start(.cancelled)
      save("hud-cancelled", view: AnyView(RecordingHUDView(model: hudCancelled).padding(20)), width: 200)
      let hudNoSpeech = RecordingHUD.Model()
      hudNoSpeech.state = .outcome(.noSpeech)
      hudNoSpeech.outcomeScene.start(.noSpeech)
      save("hud-no-speech", view: AnyView(RecordingHUDView(model: hudNoSpeech).padding(20)), width: 200)
      let hudSaved = RecordingHUD.Model()
      hudSaved.palette = .monochrome
      hudSaved.state = .error("Transcription timed out (recording saved)")
      save("hud-error-saved", view: AnyView(RecordingHUDView(model: hudSaved).padding(20)), width: 340)
      let navigation = AppNavigation()
      save("app-stats", view: AnyView(AppView(stats: full, settings: local, navigation: navigation, vocabulary: VocabularyModel(settings: local))),
           width: 560, height: 634)
      save("app-stats-short", view: AnyView(AppView(stats: full, settings: local, navigation: navigation, vocabulary: VocabularyModel(settings: local))),
           width: 560, height: 420)
      save("app-stats-milestone", view: AnyView(AppView(stats: examples[0].1, settings: local, navigation: navigation, vocabulary: VocabularyModel(settings: local))),
           width: 560, height: 634)
      // Hours in the full window: bars fill the chart slot, and stay short with apps shown.
      for (name, apps) in [("hours", false), ("hours-apps", true)] {
        for (size, height) in [("", 634), ("-short", 420)] as [(String, CGFloat)] {
          let hours = StatsModel(stats: full.stats, updatedAt: updated, activityView: .hours, previewApps: apps)
          save("app-stats-\(name)\(size)", view: AnyView(AppView(
            stats: hours, settings: local, navigation: navigation, vocabulary: VocabularyModel(settings: local))),
               width: 560, height: height)
        }
      }
      for (name, model) in [("normal", full), ("stale", examples.last!.1)] {
        save("usage-info-\(name)", view: AnyView(StatsDetailsView(model: model)), width: 292)
      }
      let settingsNavigation = AppNavigation()
      settingsNavigation.selection = .settings
      save("app-settings", view: AnyView(AppView(stats: full, settings: cloud, navigation: settingsNavigation, vocabulary: VocabularyModel(settings: cloud))),
           width: 560, height: 634)
      // The toolbar's tab control on the canvas, Stats selected.
      save("toolbar-tabs", view: AnyView(ToolbarTabs(navigation: AppNavigation())
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Surface.canvas)), width: 320, height: 44)
    } catch {
      FileHandle.standardError.write(Data("UI fixture failed: \(error.localizedDescription)\n".utf8))
      failures += 1
    }
    return failures == 0 ? 0 : 1
  }

  private static func render(_ view: AnyView, width: CGFloat, height: CGFloat?,
                             appearance: NSAppearance.Name, to file: URL) -> Bool {
    let hosting = NSHostingView(rootView: view.frame(width: width, height: height))
    let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: width, height: height ?? 800),
                          styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: appearance)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    window.setContentSize(hosting.fittingSize)
    hosting.layoutSubtreeIfNeeded()
    // Let SwiftUI commit its first frame.
    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
    guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return false }
    hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
    guard let png = bitmap.representation(using: .png, properties: [:]) else { return false }
    return (try? png.write(to: file)) != nil
  }

  fileprivate static func fixtures(updated: Date) -> [(String, StatsModel)] {
    let today = CivilDate("2026-10-14")!
    let full = report(today: today, trackedDays: 75, untracked: 0)
    let fullStats = UsageStats(report: full, today: today, firstWeekday: 2)
    return [
      ("90-days", StatsModel(stats: fullStats, updatedAt: updated, rangeDays: 90, celebrating: 50_000)),
      ("30-days", StatsModel(stats: fullStats, updatedAt: updated, rangeDays: 30)),
      ("60-days", StatsModel(stats: fullStats, updatedAt: updated, rangeDays: 60)),
      ("hours", StatsModel(stats: fullStats, updatedAt: updated, activityView: .hours)),
      ("models", StatsModel(stats: fullStats, updatedAt: updated, activityView: .models)),
      ("30-days-bars", StatsModel(stats: fullStats, updatedAt: updated, rangeDays: 30, activityView: .bars)),
      ("60-days-bars", StatsModel(stats: fullStats, updatedAt: updated, rangeDays: 60, activityView: .bars)),
      ("90-days-bars", StatsModel(stats: fullStats, updatedAt: updated, rangeDays: 90, activityView: .bars)),
      ("90-days-weeks", StatsModel(stats: fullStats, updatedAt: updated, rangeDays: 90, activityView: .weeks)),
      ("30-days-pace", StatsModel(stats: fullStats, updatedAt: updated, rangeDays: 30, activityView: .pace)),
      ("90-days-pace", StatsModel(stats: fullStats, updatedAt: updated, rangeDays: 90, activityView: .pace)),
      ("incomplete", StatsModel(
        stats: UsageStats(report: report(today: today, trackedDays: 20, untracked: 12), today: today), updatedAt: updated)),
      ("unreadable", StatsModel(
        stats: UsageStats(report: report(today: today, trackedDays: 75, untracked: 0, status: "unreadable"),
                          today: today), updatedAt: updated)),
      ("lifetime-only", StatsModel(
        stats: UsageStats(report: report(today: today, trackedDays: 75, untracked: 0, status: nil),
                          today: today), updatedAt: updated)),
      ("not-started", StatsModel(
        stats: UsageStats(report: report(today: today, trackedDays: 0, untracked: 0, status: "not_started"), today: today),
        updatedAt: updated)),
      ("empty", StatsModel(
        stats: UsageStats(report: UsageReport(trackingStartedAt: nil, dictations: 0, words: 0, recordingMs: 0,
                                              fullElapsedMs: 0, typingWPM: 40, estimatedTimeDifferenceMs: 0,
                                              daily: daily(status: "not_started", today: today, days: [])),
                          today: today),
        updatedAt: updated)),
      ("refresh-failed", StatsModel(stats: fullStats, updatedAt: updated, refreshFailed: true)),
    ]
  }

  /// A plausible, repeatable history: busier on weekdays, some days off.
  private static func report(today: CivilDate, trackedDays: Int, untracked: Int,
                             status: String? = "active") -> UsageReport {
    var seed: UInt64 = 0x5EED
    func next(_ bound: Int) -> Int {
      seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return Int((seed >> 33) % UInt64(bound))
    }
    var days: [UsageReport.Day] = []
    for offset in stride(from: trackedDays - 1, through: 0, by: -1) {
      let date = today.adding(days: -offset)
      let weekend = date.weekday == 1 || date.weekday == 7
      let roll = next(10)
      // Today has a little; a run of days up to it makes a streak.
      guard offset < 9 || roll >= (weekend ? 6 : 2) else { continue }
      let count = offset == 0 ? 3 : 1 + next(weekend ? 4 : 14)
      let words = count * (40 + next(90))
      let recording = Int(Double(words) / 165 * 60_000)
      days.append(UsageReport.Day(date: date, count: count, words: words, recordingMs: recording,
                                  fullElapsedMs: recording + count * 900,
                                  longestRecordingMs: recording / max(count, 1) * 2, mostWords: words / 2,
                                  pauseMs: offset < 10 ? recording / 5 : 0))
    }
    let dictations = days.reduce(0) { $0 + $1.count } + 80 + untracked
    let words = days.reduce(0) { $0 + $1.words } + 24_000
    let recording = days.reduce(0) { $0 + $1.recordingMs } + 8_000_000
    let elapsed = recording + dictations * 900
    let pauses = days.reduce(0) { $0 + $1.pauseMs }
    let started = UsageReport.parseTimestamp("2026-07-19T06:30:53Z")
    return UsageReport(trackingStartedAt: started, dictations: dictations, words: words, recordingMs: recording,
                       fullElapsedMs: elapsed, typingWPM: 40,
                       estimatedTimeDifferenceMs: words * 60_000 / 40 - (elapsed - pauses),
                       daily: status.map { daily(status: $0, today: today, days: days, untracked: untracked,
                                                 trackedDays: trackedDays) },
                       pauseMs: pauses)
  }

  private static func daily(status: String, today: CivilDate, days: [UsageReport.Day], untracked: Int = 0,
                            trackedDays: Int = 0) -> UsageReport.Daily {
    UsageReport.Daily(status: status, startedAt: status == "active" ? today.adding(days: -(trackedDays - 1)).noon : nil,
                      asOfLocalDate: today, untrackedDeliveries: untracked, days: days)
  }
}

/// An in-memory copy of app-config. Only these sample values can be changed
/// by the preview; it never reads credentials or config files.
@MainActor
private struct UISettingsFixture {
  private var values: [String: Any]
  var history = AppSettings.History()

  init(provider: String = "parakeet", keyAvailable: Bool = false) {
    values = [
      "schema_version": 1, "hotkey": "ctrl+option+space", "sounds_enabled": true,
      "sounds": ["start": ["enabled": true, "path": NSNull()],
                 "cancel": ["enabled": true, "path": NSNull()]],
      "inline": ["autosend": true, "send_mode": "enter", "paste_target": "current",
                 "process_sound": true, "activate_delay_ms": 90, "send_delay_ms": 300],
      "cleanup": ["config_dir": "/private/tmp/khuluma-preview", "clean": "0", "repeats_level": "1",
                  "vocab_clean": "1", "british_spelling": "1", "locale_ctype": "", "locale_collate": ""],
      "transcription": ["provider": provider, "key_available": keyAvailable,
                        "socket_path": "/private/tmp/khuluma-preview/daemon.sock",
                        "model_path": "/private/tmp/khuluma-preview/parakeet-v3", "model_version": "v3",
                        "model_label": "Parakeet v3", "language": "en", "tail_pad_ms": "500",
                        "tail_rescue": true, "tail_rescue_ms": "", "tail_rescue_min_ms": "",
                        "keep_logs": false, "timeout_seconds": "600",
                        "processing_dir": "/private/tmp/khuluma-preview/processing"],
      "config": ["error": NSNull(), "source": "file"], "pipeline": ["supervise": false],
      "usage": ["summary_path": "/private/tmp/khuluma-preview/usage.json"],
      // Not part of AppConfig: kept so the preview can edit the indicator's
      // settings in memory (see `hud`).
      "hud": ["position": "bottom", "show_timer": true, "style": "bars", "palette": "ember",
              "transcribing_casing": "title", "cancel_style": "pulse_x",
              "no_speech_style": "flatline"],
    ]
  }

  /// settings.json `hud`, from this fixture's own values.
  var hud: AppSettings.HUD {
    let object = values["hud"] as? [String: Any] ?? [:]
    let position = (object["position"] as? String).flatMap(HUDPosition.init(rawValue:)) ?? .bottom
    let style = (object["style"] as? String).flatMap(HUDStyle.init(rawValue:)) ?? .bars
    let palette = (object["palette"] as? String).flatMap(HUDPalette.init(rawValue:)) ?? .ember
    let casing = (object["transcribing_casing"] as? String)
      .flatMap(HUDTranscribingCasing.init(rawValue:)) ?? .title
    let cancel = (object["cancel_style"] as? String)
      .flatMap(HUDCancelStyle.init(rawValue:)) ?? .pulseX
    let noSpeech = (object["no_speech_style"] as? String)
      .flatMap(HUDNoSpeechStyle.init(rawValue:)) ?? .flatline
    return AppSettings.HUD(position: position, showTimer: object["show_timer"] as? Bool ?? true,
                           holidayThemes: object["holiday_themes"] as? Bool ?? false,
                           style: style, palette: palette,
                           transcribingStyle: (object["transcribing_style"] as? String)
                             .flatMap(HUDTranscribingStyle.init(rawValue:)) ?? .roundFace,
                           transcribingCasing: casing,
                           cancelStyle: cancel, noSpeechStyle: noSpeech)
  }

  func config() throws -> AppConfig {
    try JSONDecoder().decode(AppConfig.self, from: JSONSerialization.data(withJSONObject: values))
  }

  func model() throws -> SettingsModel {
    let model = SettingsModel()
    model.preview = true
    model.setSidebarCollapsed(false)
    model.setVoiceEditing(false)
    model.loginStatus = .notRegistered
    let hud = self.hud
    model.hudProvider = { hud }
    model.adopt(try config())
    model.selectMicrophone(nil)
    model.adoptAudioInputs(PreviewInputs.connected)
    model.onOpenLog = { [weak model] in model?.showConfirmation("Preview: diagnostic logs are disabled.") }
    model.onOpenConfig = { [weak model] in model?.showConfirmation("Preview settings are kept in memory.") }
    installPreviewVocabulary(model)
    return model
  }

  mutating func save(_ key: String, value: String) throws {
    switch key {
    case "app.hotkey":
      _ = try HotkeySpec.parse(value)
      values["hotkey"] = value
    case "transcription.provider":
      guard AppSettings.providers.contains(value) else { return }
      set("transcription", key: "provider", value: value)
    case "transcription.fast_local_models":
      set("transcription", key: "local_speed", value: ["enabled": value == "true", "nano": true, "ultra": true])
    case "transcription.scribe_tag_audio_events":
      set("transcription", key: "scribe_tag_audio_events", value: value == "true")
    case "history.typing_wpm":
      if let speed = Int(value), speed > 0 { history.typingWpm = speed }
    case "inline.send_mode": set("inline", key: "send_mode", value: value)
    case "inline.paste_target": set("inline", key: "paste_target", value: value)
    case "cleanup.british_spelling": set("cleanup", key: "british_spelling", value: value == "true" ? "1" : "0")
    case "cleanup.vocabulary": set("cleanup", key: "vocab_clean", value: value == "true" ? "1" : "0")
    case "inline.send_delay_ms": set("inline", key: "send_delay_ms", value: Int(value) ?? 300)
    case "inline.autosend": set("inline", key: "autosend", value: value == "true")
    case "hud.position":
      guard HUDPosition(rawValue: value) != nil else { return }
      set("hud", key: "position", value: value)
    case "hud.holiday_themes": set("hud", key: "holiday_themes", value: value == "true")
    case "hud.show_timer": set("hud", key: "show_timer", value: value == "true")
    case "hud.style":
      guard HUDStyle(rawValue: value) != nil else { return }
      set("hud", key: "style", value: value)
    case "hud.border": set("hud", key: "border", value: value)
    case "hud.border_colour": set("hud", key: "border_colour", value: value)
    case "hud.palette":
      guard HUDPalette(rawValue: value) != nil else { return }
      set("hud", key: "palette", value: value)
    case "hud.transcribing_style": set("hud", key: "transcribing_style", value: value)
    case "hud.transcribing_casing":
      guard HUDTranscribingCasing(rawValue: value) != nil else { return }
      set("hud", key: "transcribing_casing", value: value)
    case "hud.cancel_style":
      guard HUDCancelStyle(rawValue: value) != nil else { return }
      set("hud", key: "cancel_style", value: value)
    case "hud.no_speech_style":
      guard HUDNoSpeechStyle(rawValue: value) != nil else { return }
      set("hud", key: "no_speech_style", value: value)
    case "debug.keep_logs": set("transcription", key: "keep_logs", value: value == "true")
    case "clean.level":
      guard let level = CleanupLevel(rawValue: value) else { return }
      set("cleanup", key: "clean", value: level == .off ? "0" : "1")
      if let repeats = level.repeatsLevel {
        set("cleanup", key: "repeats_level", value: String(repeats))
      }
    case "clean.parakeet_restarts": set("cleanup", key: "parakeet_restarts", value: value == "true" ? "1" : "0")
    case "clean.repeats_level": set("cleanup", key: "repeats_level", value: value)
    case "clean.spoken_formatting": set("cleanup", key: "spoken_formatting", value: value == "true" ? "1" : "0")
    case "audio.sounds.enabled":
      values["sounds_enabled"] = value == "true"
      var sounds = values["sounds"] as! [String: [String: Any]]
      for name in Array(sounds.keys) { sounds[name]?["enabled"] = value == "true" }
      values["sounds"] = sounds
    default: break
    }
  }

  mutating func set(_ section: String, key: String, value: Any) {
    var object = values[section] as! [String: Any]
    object[key] = value
    values[section] = object
  }
}

/// `-KhulumaUIPreview YES` provides the real controls with fixture data and
/// in-memory settings. No AppController, recorder, hotkey or runtime is made.
@MainActor
final class UIPreviewController: NSObject, NSApplicationDelegate {
  private let stats = StatsSnapshot.fixtures(updated: CivilDate("2026-10-14")!.noon)[1].1
  private var fixture = UISettingsFixture()
  private let settings = SettingsModel()
  private lazy var menu = StatusMenu(stats: stats, settings: settings, sampleData: true)
  private var appWindow: StatsWindowController?

  func applicationDidFinishLaunching(_ notification: Notification) {
    settings.preview = true
    settings.loginStatus = .notRegistered
    // The preview edits the indicator's settings in memory, so its own copy
    // of the fixture stays the source (never settings.json).
    settings.historyProvider = { [weak self] in self?.fixture.history ?? AppSettings.History() }
    settings.hudProvider = { [weak self] in self?.fixture.hud ?? AppSettings.HUD() }
    fixture.set("inline", key: "app_rules", value: [
      ["bundle_id": "com.example.draftpad", "name": "Draftpad", "spoken_formatting": true],
    ])
    do { settings.adopt(try fixture.config()) }
    catch { NSApp.terminate(nil); return }
    // Sample inputs only: the preview never reads CoreAudio or records.
    settings.adoptAudioInputs(PreviewInputs.connected)
    settings.onSave = { [weak self] key, value in self?.save(key, value: value) }
    settings.onSaveAppRules = { [weak self] rules in
      guard let self else { return }
      do {
        let value = try JSONSerialization.jsonObject(with: JSONEncoder().encode(rules))
        self.fixture.set("inline", key: "app_rules", value: value)
        self.settings.adopt(try self.fixture.config())
        self.settings.finished(confirmation: "Preview rules saved in memory.")
      } catch { self.settings.finished(error: error.localizedDescription) }
    }
    settings.onReload = { [weak self] in self?.settings.showConfirmation("Preview settings reloaded from memory.") }
    settings.onOpenLog = { [weak self] in self?.settings.showConfirmation("Preview: diagnostic logs are disabled.") }
    settings.onOpenConfig = { [weak self] in self?.settings.showConfirmation("Preview settings are kept in memory.") }
    settings.onToggleLogin = { [weak self] in self?.settings.showConfirmation("Preview: Start at Login stays off.") }
    installPreviewVocabulary(settings)
    menu.onShowStats = { [weak self] in self?.showWindow(settings: false) }
    menu.onShowSettings = { [weak self] in self?.showWindow(settings: true) }
    menu.install()
    if let directory = UserDefaults.standard.string(forKey: "KhulumaPreviewAnimationSnapshots") {
      let timer = Timer(timeInterval: 0.25, repeats: false) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.menu.writePreviewAnimationSnapshots(to: directory) { NSApp.terminate(nil) }
        }
      }
      RunLoop.main.add(timer, forMode: .common)
      return
    }
    if let directory = UserDefaults.standard.string(forKey: "KhulumaPreviewMenuSnapshots") {
      guard AppRuntimePaths.isolated else { NSApp.terminate(nil); return }
      MenuSnapshots(menu: menu, settings: settings, directory: directory).run { NSApp.terminate(nil) }
      return
    }
    if let directory = UserDefaults.standard.string(forKey: "KhulumaPreviewIconSnapshots") {
      let timer = Timer(timeInterval: 0.25, repeats: false) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.menu.writePreviewIconSnapshots(to: directory)
          NSApp.terminate(nil)
        }
      }
      RunLoop.main.add(timer, forMode: .common)
      return
    }
    showWindow(settings: false)
    if UserDefaults.standard.bool(forKey: "KhulumaPreviewMenu") {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.menu.showPreviewMenu() }
    }
  }

  private func showWindow(settings selected: Bool) {
    let controller = appWindow ?? StatsWindowController(model: stats, settings: settings)
    if AppRuntimePaths.isolated {
      // A preview has no engine. It can exercise the picker and error UI only.
      controller.historyModel.fileService = QuickActionService(loadConfig: { nil })
    }
    appWindow = controller
    controller.window?.title = "Khuluma Preview · Sample Data"
    controller.show(settings: selected)
  }

  private func save(_ key: String, value: String) {
    do {
      try fixture.save(key, value: value)
      settings.adopt(try fixture.config())
      settings.finished(confirmation: "Preview setting saved in memory.")
    } catch { settings.finished(error: error.localizedDescription) }
  }
}

/// Sample vocabulary remains in memory, including saves, reloads and imports.
private func installPreviewVocabulary(_ settings: SettingsModel) {
  final class Store {
    var snapshot: VocabularySnapshot = {
      var sheet = VocabularySheet(
        fillers: VocabularySheet.defaults.fillers,
        brands: [.init(heard: "Kaluma", write: "Khuluma"), .init(heard: "PN PM", write: "pnpm"),
                 .init(heard: "X code", write: "Xcode")],
        words: [.init(heard: "core ml", write: "CoreML")])
      // One passing and one failing example, so Examples shows both.
      sheet.examples = [.init(said: "Open Kaluma with PN PM.", expect: "Open Khuluma with pnpm."),
                        .init(said: "Build it in X code with core ml.", expect: "Build it in Xcode with Core ML.")]
      return VocabularySnapshot(document: sheet, revision: "preview")
    }()
  }
  let store = Store()
  settings.onLoadVocabulary = { store.snapshot }
  settings.onLoadRecentDictations = {
    ["So the Kaluma menu shows today's words.", "Ship it with PN PM and X code."]
  }
  settings.onSaveVocabulary = { snapshot in
    store.snapshot = snapshot
    return snapshot
  }
}

/// Sample inputs for previews and renders; no CoreAudio.
enum PreviewInputs {
  static let builtIn = AudioInput(uid: "preview-built-in", name: "MacBook Pro Microphone")
  static let display = AudioInput(uid: "preview-display", name: "Studio Display Microphone")
  static let airPods = AudioInput(uid: "preview-airpods", name: "AirPods Pro")
  static let missing = AudioInput(uid: "preview-yeti", name: "Yeti Stereo Microphone")
  static let connected = AudioInputs(devices: [builtIn, display], defaultUID: builtIn.uid)
  /// AirPods connect and become the default.
  static let withAirPods = AudioInputs(devices: [builtIn, display, airPods], defaultUID: airPods.uid)
}
#endif
