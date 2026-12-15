import AppKit
import SwiftUI

struct GameSoundView: View {
  @ObservedObject var lab: LabSession
  private final class Editor: ObservableObject {
    @Published var project: GameSounds
    @Published var current: UUID?
    @Published var span = 0..<100
    @Published var name = ""
    @Published var message = ""
    @Published var busy = false
    @Published var waiting = false
    var delivery: Task<Void, Never>?

    init(_ project: GameSounds) { self.project = project }
  }

  @StateObject private var editor: Editor

  init(lab: LabSession, project: GameSounds) {
    self.lab = lab
    _editor = StateObject(wrappedValue: Editor(project))
  }

  @Environment(\.dismiss) private var dismiss

  private var selected: GameSounds.Clip? { editor.project.clips.first { $0.id == editor.current } }
  private var duration: Int { editor.project.length }
  private func time(_ ms: Int) -> String { String(format: "%.2f s", Double(ms) / 1000) }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Label("Game sounds", systemImage: "gamecontroller").font(.system(size: 20, weight: .semibold, design: .rounded))
        Spacer()
        Button(lab.playing ? "Stop" : "Play take") { lab.playing ? lab.stopPlaying() : lab.play() }
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
      }
      Text("Check each suggested sound for stray speech. Drag across the waveform to adjust a cut.")
        .foregroundStyle(.secondary)
      waveform
      HStack {
        Button { lab.play(from: editor.span.lowerBound, to: editor.span.upperBound) } label: {
          Label("Play cut", systemImage: "play.fill")
        }
        Stepper("In \(time(editor.span.lowerBound))", value: Binding(get: { editor.span.lowerBound },
          set: { setSpan($0..<editor.span.upperBound) }), in: 0...max(0, editor.span.upperBound - 50), step: 10)
        Stepper("Out \(time(editor.span.upperBound))", value: Binding(get: { editor.span.upperBound },
          set: { setSpan(editor.span.lowerBound..<$0) }), in: min(duration,editor.span.lowerBound + 50)...duration, step: 10)
        Spacer()
        if selected != nil {
          Button("New cut") { choose(nil) }
        } else {
          Button("Add sound") { choose(editor.project.add(editor.span)) }.disabled(editor.project.clips.count >= 12)
        }
      }.monospacedDigit()
      Divider()
      HStack(alignment: .top, spacing: 18) {
        VStack(alignment: .leading) {
          Text("Sounds · \(editor.project.clips.count)").font(.headline)
          ScrollView {
            VStack(spacing: 4) {
              if editor.project.clips.isEmpty {
                Text("Select a sound above, then click Add sound. Move its tag to the right place in the prompt.")
                  .foregroundStyle(.secondary).padding(10)
              }
              ForEach(editor.project.clips) { clip in
                HStack {
                  Button { choose(clip); lab.play(from: editor.span.lowerBound, to: editor.span.upperBound) } label: {
                    Image(systemName: "play.circle.fill").font(.title3)
                  }.accessibilityLabel("Play \(clip.name)")
                  Button { choose(clip) } label: {
                    HStack {
                      Text(clip.name + ".wav").lineLimit(1).truncationMode(.middle)
                      Spacer()
                      Text(time(clip.span.count)).monospacedDigit().foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                  }
                  Button { editor.project.remove(clip); choose(editor.project.clips.first) } label: {
                    Image(systemName: "minus.circle")
                  }.accessibilityLabel("Remove \(clip.name)")
                }
                .buttonStyle(.plain).padding(8)
                .background(editor.current == clip.id ? LabPalette.accent.opacity(0.15) : LabPalette.well,
                            in: RoundedRectangle(cornerRadius: 8))
              }
            }
          }
          if let selected {
            HStack {
              TextField("Sound name", text: $editor.name).textFieldStyle(.roundedBorder)
              Button("Rename") {
                editor.message = editor.project.rename(selected.id, to: editor.name) ? "" : "Use a unique name with 1–40 lowercase letters, digits, underscores or hyphens."
              }.disabled(editor.name == selected.name)
            }
          }
        }.frame(width: 238)
        VStack(alignment: .leading) {
          HStack {
            Text("Prompt for the agent").font(.headline)
            Spacer()
            Button("Copy prompt") {
              let board = NSPasteboard.general
              board.clearContents()
              editor.message = board.setString(editor.project.prompt, forType: .string) ? "Copied text only. Attach the WAV files separately." : "Couldn’t copy the prompt."
            }.disabled(editor.project.problem != nil)
          }
          TextEditor(text: $editor.project.prompt).font(.system(size: 15)).padding(8)
            .scrollContentBackground(.hidden).background(LabPalette.well, in: RoundedRectangle(cornerRadius: 8))
          Text("Move the tags as needed. Your original prompt stays unchanged.").font(.callout).foregroundStyle(.secondary)
        }
      }.frame(height: 198)
      Divider()
      Text(editor.project.problem ?? (editor.message.isEmpty
        ? "Paste into an empty T3 Code chat. Only Paste & Send submits the message." : editor.message))
        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      HStack {
        Button("Save files…") { save() }
        Button("Copy WAVs") { deliver(.copy) }
          .help("Copy the selected audio files to paste into another app.")
        Spacer()
        Button("Paste to T3") { deliver(.draft) }
        Button("Paste & Send") { deliver(.send) }
          .help("Click an empty T3 Code composer to paste and submit the prompt and all sound clips.")
          .buttonStyle(.borderedProminent).tint(LabPalette.mainButton)
      }.disabled(editor.project.problem != nil)
    }
    .padding(22).frame(width: 698).background(LabPalette.canvas)
    .disabled(editor.busy).interactiveDismissDisabled(editor.busy)
    .overlay {
      if editor.waiting {
        VStack(spacing: 12) {
          Text(editor.message).font(.headline).multilineTextAlignment(.center)
          Button("Cancel") { editor.delivery?.cancel() }.keyboardShortcut(.cancelAction)
        }
        .padding(22).frame(maxWidth: 410).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.15), radius: 10)
      }
    }
    .onAppear { choose(editor.project.clips.first) }
    .onDisappear { editor.delivery?.cancel(); lab.stopPlaying(); lab.game = editor.project }
    .onChange(of: editor.project.prompt) { editor.message = "" }
  }

  private var waveform: some View {
    GeometryReader { geo in
      let width = geo.size.width
      let scale = width / CGFloat(duration)
      ZStack(alignment: .leading) {
        Rectangle().fill(LabPalette.well)
        ForEach(editor.project.clips.filter { $0.id != editor.current }) { clip in
          Rectangle().fill(Color.secondary.opacity(0.13)).frame(width: CGFloat(clip.span.count) * scale)
            .offset(x: CGFloat(clip.span.lowerBound) * scale)
        }
        Rectangle().fill(LabPalette.accent.opacity(0.21)).border(LabPalette.accent)
          .frame(width: max(1, CGFloat(editor.span.count) * scale)).offset(x: CGFloat(editor.span.lowerBound) * scale)
        Canvas { context, size in
          let step = size.width / CGFloat(max(1, lab.waveform.count))
          for (i, value) in lab.waveform.enumerated() {
            let h = max(2, CGFloat(value) * size.height * 0.86)
            context.fill(Path(CGRect(x: CGFloat(i) * step, y: (size.height - h) / 2, width: step * 0.62, height: h)),
                         with: .color(.primary.opacity(0.65)))
          }
        }
        if lab.playing {
          Rectangle().fill(LabPalette.flame).frame(width: 2).offset(x: lab.position * 1000 * scale)
        }
      }.clipShape(RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 2).onChanged { drag in
          let a = Int(drag.startLocation.x / scale), b = Int(drag.location.x / scale)
          let start = min(duration - 50, max(0, min(a,b)))
          setSpan(start..<min(duration, max(start + 50, max(a,b))))
        })
    }.frame(height: 76)
  }

  private func choose(_ clip: GameSounds.Clip?) {
    lab.stopPlaying()
    editor.current = clip?.id
    editor.name = clip?.name ?? ""
    editor.span = clip?.span ?? (0..<min(500, duration))
    editor.message = clip == nil ? "Drag to select a new sound, then click Add sound." : ""
  }

  private func setSpan(_ value: Range<Int>) {
    if lab.playing { lab.stopPlaying() }
    editor.span = value
    editor.message = ""
    if let i = editor.project.clips.firstIndex(where: { $0.id == editor.current }) { editor.project.clips[i].span = value }
  }

  private enum Mode { case copy, draft, send }

  private func deliver(_ mode: Mode) {
    guard !editor.busy, editor.project.problem == nil else { return }
    lab.stopPlaying()
    let audio = lab.samples, project = editor.project
    editor.busy = true
    editor.delivery = Task { @MainActor in
      defer { editor.busy = false; editor.waiting = false; editor.delivery = nil }
      do {
        var destination: GameComposer?
        defer { destination?.finish() }
        if mode != .copy {
          guard GameComposer.requestAccess() else {
            editor.message = "Allow this Lab in System Settings → Privacy & Security → Accessibility, then try again."
            return
          }
          editor.message = mode == .send
            ? "Click an empty T3 Code message box within 20 seconds to send the prompt and \(project.clips.count) WAVs."
            : "Click an empty T3 Code message box within 20 seconds to paste a draft."
          editor.waiting = true
          destination = try await GameComposer.waitForClick()
          editor.message = "Attaching sounds in T3 Code…"
        }
        let urls = try await Task.detached {
          let folder = try project.export(audio: audio, to: FileManager.default.temporaryDirectory, includePrompt: false)
          return project.clips.map { folder.appendingPathComponent($0.name + ".wav") }
        }.value
        try Task.checkCancellation()
        if let destination {
          try await GameDelivery.deliver(prompt: project.prompt, urls: urls, to: destination,
                                         autoSend: mode == .send, board: .general)
          editor.message = mode == .send ? "Pressed Send in T3 Code. Check the conversation for delivery."
            : "Prompt and \(urls.count) WAVs attached in T3 Code. Review the draft before sending."
        } else {
          _ = try GameDelivery.writeFiles(urls, board: .general)
          editor.message = "Copied \(urls.count) WAVs. Paste them before copying the prompt."
        }
      } catch is CancellationError {
        editor.message = "Cancelled. Check T3 for a partial draft."
      } catch { editor.message = error.localizedDescription }
    }
  }

  private func save() {
    lab.stopPlaying()
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.prompt = "Save here"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    editor.busy = true
    let audio = lab.samples, snapshot = editor.project
    Task {
      defer { editor.busy = false }
      do {
        let folder = try await Task.detached { try snapshot.export(audio: audio, to: url) }.value
        NSWorkspace.shared.activateFileViewerSelecting(snapshot.clips.map { folder.appendingPathComponent($0.name + ".wav") })
        editor.message = "Saved \(folder.lastPathComponent). Drag the selected WAVs into your agent."
      } catch { editor.message = "Couldn’t save files. " + error.localizedDescription }
    }
  }
}
