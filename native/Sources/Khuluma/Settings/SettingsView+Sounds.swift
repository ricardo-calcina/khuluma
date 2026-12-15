import AppKit
import KhulumaCore
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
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

  @ViewBuilder var sounds: some View {
    let library = SoundLibrary(directory: model.soundsDirectory)
    let files = library.files()
    SettingsCard("Audio cues") {
      SettingsRow("Play sounds", first: true) {
        Toggle("Play sounds", isOn: setting("audio.sounds.enabled", model.config?.soundsEnabled ?? true))
          .labelsHidden()
          .disabled(!model.editable)
          .help("Play sounds during dictation.")
      }
    }
    if model.config?.soundsEnabled ?? true {
      SettingsCard("Events") {
        ForEach(Array(soundEvents.enumerated()), id: \.offset) { index, item in
          soundRow(item, first: index == 0, files: files)
        }
      }
    }
    SettingsCard("Files") {
      SettingsRow("Sounds folder",
                  note: "Add your own sound files here.", first: true) {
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

  private func showSoundsFolder(_ library: SoundLibrary) {
    try? FileManager.default.createDirectory(
      at: library.directory, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    NSWorkspace.shared.open(library.directory)
  }
}
