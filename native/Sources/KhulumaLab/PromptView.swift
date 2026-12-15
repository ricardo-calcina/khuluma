import AppKit
import KhulumaCore
import KhulumaDaemonKit
import SwiftUI

enum LabPalette {
  static let accent = Color(nsColor: NSColor(name: nil) { look in
    look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      ? NSColor(srgbRed: 0.96, green: 0.59, blue: 0.34, alpha: 1)
      : NSColor(srgbRed: 0.72, green: 0.25, blue: 0.10, alpha: 1)
  })
  static let flame = Color(red: 0.89, green: 0.34, blue: 0.12)
  static let canvas = Color(nsColor: NSColor(name: nil) { look in
    look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .windowBackgroundColor : .white
  })
  static let well = Color.primary.opacity(0.045)
  static let rule = Color.primary.opacity(0.11)
  static let mainButton = Color(red: 0.73, green: 0.25, blue: 0.09)
}

private func stamp(_ seconds: Double) -> String {
  let n = max(0, Int(seconds))
  return String(format: "%d:%02d", n / 60, n % 60)
}

struct ExampleItems: View {
  @ObservedObject var lab: LabSession
  var body: some View {
    if LabExample.game.url != nil { Button("Game sounds") { lab.example(.game) } }
    Button("Pause and emphasis") { lab.example() }
    if LabExample.hasPair {
      Section("Same words · includes swearing") {
        Button("With a laugh") { lab.example(.laugh) }
        Button("With a sigh") { lab.example(.sigh) }
      }
    }
  }
}

struct PromptView: View {
  @ObservedObject var lab: LabSession

  var body: some View {
    VStack(spacing: 0) {
      controls
      Divider()
      if lab.recording || lab.hasTake || lab.phase == .finishing {
        transport
        if lab.recording || lab.phase == .finishing {
          listening
        } else {
          prompt
        }
      } else {
        welcome
      }
      if let error = lab.error { errorLine(error) }
      Divider()
      footer
    }
    .frame(minWidth: 655, minHeight: 470)
    .background(LabPalette.canvas)
    .tint(LabPalette.accent)
    .sheet(isPresented: $lab.showGame) {
      if let game = lab.game { GameSoundView(lab: lab, project: game) }
    }
    .sheet(isPresented: $lab.showComparison) { ComparisonView(lab: lab) }
    .sheet(isPresented: $lab.showSpellings) { spellings }
    .confirmationDialog("Discard this recording and prompt?", isPresented: $lab.showDiscard) {
      Button("Discard recording", role: .destructive) { lab.clear() }
      Button("Cancel", role: .cancel) {}
    } message: { Text("Clearing the take leaves any exported or shared clips in place.") }
    .alert("Replace the edits to this prompt?", isPresented: $lab.showReplacement) {
      Button("Cancel", role: .cancel) { lab.confirmReplacement(false) }
      Button("Replace edits", role: .destructive) { lab.confirmReplacement(true) }
    } message: { Text("The next reading will replace your prompt and any unsaved game sounds.") }
  }

  private var controls: some View {
    HStack(spacing: 12) {
      Picker("Speech model", selection: Binding(get: { lab.selected }, set: { lab.select($0) })) {
        ForEach(lab.choices, id: \.self) { model in Text(model.name).tag(model) }
      }
      .labelsHidden().frame(width: 172).controlSize(.large)
      .disabled(!lab.canSelectModel)
      .help(lab.draft?.voiceEdited == true ? "Clear this voice-edited take to switch models."
            : "Choose a model. With a recording open, this runs it again.")
      Button {
        lab.pendingSpellings = lab.spellings
        lab.showSpellings = true
      } label: { Label("Spellings", systemImage: "character.book.closed") }
        .help("Names and identifiers for this session")
        .disabled(!lab.idle)
      if lab.canListen && lab.samples.count >= 1600 {
        Button { lab.openGame() } label: { Label("Game sounds", systemImage: "gamecontroller") }
          .help("Trim and attach sounds from this take. Leave a pause around each sound.")
      }
      Spacer()
      if lab.recording {
        Button("Cancel take", role: .cancel) { lab.cancelRecording() }
          .keyboardShortcut(.cancelAction)
      } else {
        Button("Open audio…") { lab.openAudio() }
          .keyboardShortcut("o").disabled(!lab.idle || lab.choices.isEmpty)
      }
      Button { lab.toggleMic() } label: {
        Label(lab.recording ? "Stop" : "Record", systemImage: lab.recording ? "stop.fill" : "mic.fill")
          .frame(minWidth: 68)
      }
      .buttonStyle(.borderedProminent)
      .tint(lab.recording ? Color.red : (lab.hasTake ? .secondary.opacity(0.8) : LabPalette.mainButton))
      .keyboardShortcut("r")
      .disabled(lab.choices.isEmpty || !(lab.idle || lab.recording))
    }
    .controlSize(.large)
    .padding(.horizontal, 22).padding(.vertical, 14)
    .background(LabPalette.well)
  }

  private var welcome: some View {
    VStack(spacing: 14) {
      Spacer()
      Image(systemName: "waveform").font(.system(size: 43, weight: .medium))
        .foregroundStyle(LabPalette.accent).accessibilityHidden(true)
      Text("Try a spoken prompt").font(.system(size: 24, weight: .semibold, design: .rounded))
      Text("Record once, check what the agent will read, and replay\nthe words that matter.")
        .font(.system(size: 15)).multilineTextAlignment(.center).lineSpacing(3)
        .foregroundStyle(.secondary)
      Group {
        if LabExample.hasPair {
          Menu("Try an example") { ExampleItems(lab: lab) }.fixedSize()
        } else {
          Button("Try an example") { lab.example() }
        }
      }
      .controlSize(.large).disabled(!lab.idle || lab.choices.isEmpty)
      .padding(.top, 4)
      if LabExample.game.url != nil {
        Button { lab.example(.game) } label: { Label("Try game sounds", systemImage: "gamecontroller") }
          .buttonStyle(.link).disabled(!lab.idle || lab.choices.isEmpty)
        Text("Or say “when I jump”, pause, make a sound, then pause again.")
          .foregroundStyle(.secondary).font(.callout)
      }
      Spacer()
    }.frame(maxWidth: .infinity)
  }

  private var transport: some View {
    HStack(spacing: 12) {
      if lab.recording {
        Circle().fill(LabPalette.flame).frame(width: 10, height: 10).accessibilityLabel("Recording")
      } else {
        Button { lab.playing ? lab.stopPlaying() : lab.play() } label: {
          Image(systemName: lab.playing ? "stop.fill" : "play.fill").frame(width: 18, height: 18)
        }
        .controlSize(.large).disabled(!lab.canListen)
        .accessibilityLabel(lab.playing ? "Stop playback" : "Play recording")
        .help(lab.playing ? "Stop playback" : "Play recording")
        Text(stamp(lab.position)).foregroundStyle(.secondary).monospacedDigit()
      }
      GeometryReader { geometry in
        Canvas { context, size in
          let levels = lab.waveform
          let total = max(1, lab.recording ? 180 : levels.count)
          let step = size.width / CGFloat(total)
          let fraction = lab.duration == 0 ? 0 : lab.position / lab.duration
          for (i, level) in levels.enumerated() {
            let height = max(3, size.height * CGFloat(level))
            let rect = CGRect(x: step * CGFloat(i), y: (size.height - height) / 2,
                              width: max(1.3, step * 0.64), height: height)
            let past = lab.playing && Double(i) / Double(total) < fraction
            context.fill(Path(roundedRect: rect, cornerRadius: 2),
                         with: .color(past ? LabPalette.accent : LabPalette.flame.opacity(lab.playing ? 0.55 : 1)))
          }
        }
        .contentShape(Rectangle())
        .onTapGesture { location in
          lab.play(from: Int(Double(location.x / max(1, geometry.size.width)) * lab.duration * 1000))
        }
      }
      .frame(height: 42)
      .accessibilityLabel("Recording waveform")
      .help("Play from a point in the recording")
      Text(stamp(lab.duration)).monospacedDigit()
      if let draft = lab.draft, !draft.text.isEmpty, lab.phase == .ready || lab.phase == .measuring {
        Button { lab.measure() } label: {
          Label("Test speed", systemImage: "stopwatch")
        }
        .help("Replay this recording in memory and estimate the wait after Stop")
        .popover(isPresented: $lab.showTiming) { TimeView(lab: lab) }
      }
    }
    .padding(.horizontal, 24).padding(.top, 17).padding(.bottom, 14)
  }

  private var listening: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(lab.recording ? "Listening" : "Finishing your prompt")
        .font(.system(size: 19, weight: .semibold, design: .rounded))
      if lab.recording {
        HStack {
          Button(lab.markStart == nil ? "Mark sound" : "End sound") { lab.markSound() }
            .keyboardShortcut("g").disabled(lab.marks.count >= 12)
          Text(lab.markStart == nil ? "⌘G before and after a sound · \(lab.marks.count) marked" : "Capturing sound… Press ⌘G to finish.")
            .foregroundStyle(lab.markStart == nil ? Color.secondary : LabPalette.accent)
        }
      }
      if lab.preparing != nil && !lab.recording {
        Text("Your recording is ready. The first setup can take a few minutes.")
          .foregroundStyle(.secondary)
      } else if lab.preview.isEmpty {
        Text(lab.recording ? "Press ⌘R when you’re done." : "Checking the end of your recording…")
          .foregroundStyle(.secondary)
      } else {
        Text("Latest passage").foregroundStyle(.secondary).font(.callout)
        Text(lab.preview).font(.system(size: 16)).foregroundStyle(.secondary)
          .lineSpacing(5).truncationMode(.head).lineLimit(9)
      }
      Spacer()
    }
    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24)
  }

  private var prompt: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 12) {
        Text("Your prompt").font(.system(size: 19, weight: .semibold, design: .rounded))
        if let title = lab.undoTitle {
          Button(title) { lab.undoEdit() }
            .buttonStyle(.link).disabled(!lab.idle)
        }
        Spacer()
        if !lab.passages.isEmpty {
          Menu {
            ForEach(lab.passages) { passage in
              Button("“\(passage.label)” · \(stamp(Double(passage.time.lowerBound) / 1000))") {
                lab.hear(passage)
              }
            }
          } label: {
            Label("Check words", systemImage: "ear")
          }
          .fixedSize().disabled(!lab.idle)
          .help("Replay words the recogniser was less sure about. Nothing changes automatically.")
        }
        if lab.canCompare || lab.phase == .comparing {
          Menu {
            ForEach(lab.choices.filter { $0 != lab.draft?.model }, id: \.self) { model in
              Button(model.name) { lab.compare(model) }
            }
          } label: {
            Text(lab.phase == .comparing ? "Comparing…" : "Compare")
          }.fixedSize().disabled(!lab.idle)
        }
        if lab.hasTake && lab.draft == nil {
          Button("Retry") { lab.retry() }.disabled(!lab.idle)
        }
      }
      PromptEditor(lab: lab)
        .frame(minHeight: 85, maxHeight: .infinity)
      if lab.draft?.voiceEdited == false && !lab.text.isEmpty { intention }
    }
    .padding(.horizontal, 24).padding(.top, 4).padding(.bottom, 16)
  }

  private var intention: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        Text("How I meant it").font(.system(size: 14, weight: .semibold))
        Spacer()
        if lab.selection != nil {
          Button("Emphasise") { lab.stressSelection() }
            .help("Include these words as a delivery note")
        }
        if lab.hasCues {
          Button {
            lab.showCues.toggle()
          } label: {
            Label(lab.showCues ? "Hide cues" : "Review cues", systemImage: "waveform")
          }
        }
        Menu(lab.selection == nil ? "Add feeling" : "Feeling for selection") {
          ForEach(PromptFeeling.allCases, id: \.self) { feeling in
            Button(feeling.rawValue) { lab.addFeeling(feeling) }
          }
        }.fixedSize().disabled(lab.invalidSelection)
      }
      if let note = lab.noteToCheck {
        HStack(spacing: 8) {
          Image(systemName: "quote.bubble").foregroundStyle(LabPalette.accent)
          Text("This note quotes words you changed.").font(.callout)
          Spacer()
          Button("Remove note") { lab.removeNote(note) }.help(note)
        }
      }
      if let phrase = lab.selection {
        HStack(spacing: 10) {
          if let range = lab.playbackSelection {
            Button { lab.replay(range.lowerBound, range.upperBound) } label: {
              Image(systemName: "play.fill").frame(width: 18)
            }.help("Replay selection").accessibilityLabel("Replay selected words")
          }
          Text("“\(phrase)”").lineLimit(1).foregroundStyle(LabPalette.accent)
          if let choice = lab.spellingSelection {
            Spacer()
            Menu("Use spelling") {
              ForEach(choice.names, id: \.self) { name in
                Button { lab.useSpelling(name, for: choice) } label: { Text(verbatim: name) }
              }
            }
            .fixedSize().disabled(!lab.idle)
            .help("Replace the selected words with a name from Spellings")
          }
        }
      } else if lab.invalidSelection {
        Text("Select a short phrase on one line, outside any delivery note.")
          .foregroundStyle(.secondary).font(.callout)
      } else if !lab.hasCues {
        Text(lab.checkingDelivery ? "Checking your voice for emphasis and pauses…"
             : "Select a phrase to say how you meant it.")
          .foregroundStyle(.secondary).font(.callout)
      }
      if lab.showCues && lab.hasCues {
        ForEach(lab.phrases, id: \.range.location) { phrase in
          HStack(spacing: 10) {
            Button { lab.hear(phrase) } label: {
              Label(stamp(Double(phrase.time.lowerBound) / 1000), systemImage: "play.fill").monospacedDigit()
            }.help("Replay and select these words")
            Text("“\(phrase.words)”").lineLimit(1).help(phrase.words)
            Spacer()
            Menu("I meant this as…") {
              ForEach(PromptFeeling.allCases, id: \.self) { feeling in
                Button(feeling.rawValue) { lab.addFeeling(feeling, for: phrase) }
              }
            }.fixedSize().help("Describe how you meant this phrase")
          }
        }
        ForEach(lab.moments) { moment in
          HStack(spacing: 10) {
            Button { lab.hear(moment) } label: {
              Label(stamp(Double(moment.startMs) / 1000), systemImage: "play.fill").monospacedDigit()
            }.help(moment.range == nil ? "Replay this moment" : "Replay and select the words here")
            Text(moment.name).lineLimit(1)
            Spacer()
            Button("Add to prompt") { lab.appendNote(moment.note) }.help(moment.note)
              .disabled(lab.text.contains("[Delivery — \(moment.note)]"))
          }
        }
      }
    }
    .disabled(!lab.idle)
    .controlSize(.regular)
    .padding(.horizontal, 14).padding(.vertical, 11)
    .background(LabPalette.well, in: RoundedRectangle(cornerRadius: 11))
  }

  private func errorLine(_ message: String) -> some View {
    HStack(spacing: 10) {
      Image(systemName: "exclamationmark.triangle").foregroundStyle(LabPalette.accent)
      Text(message).fixedSize(horizontal: false, vertical: true)
      Spacer()
      Button("Dismiss") { lab.error = nil }
    }
    .padding(.horizontal, 22).padding(.bottom, 13)
  }

  private var footer: some View {
    HStack(spacing: 10) {
      if lab.preparing != nil || (!lab.idle && !lab.recording) {
        ProgressView().controlSize(.small)
      } else {
        Image(systemName: "lock").foregroundStyle(.secondary).accessibilityHidden(true)
      }
      Group {
        if let model = lab.preparing {
          SetupStatus(model: model, canRecord: lab.idle, started: lab.setupStarted)
            .id(model)
        } else {
          Text(lab.status)
        }
      }
      .foregroundStyle(.secondary).lineLimit(2).monospacedDigit()
      .help("Recognition runs on this Mac. Game sounds can share selected clips.")
      Spacer()
      if lab.hasTake && !lab.recording {
        Button("Clear…") { lab.showDiscard = true }.disabled(!lab.idle)
        Button {
          lab.copyPrompt()
        } label: {
          Label(lab.copied ? "Copied" : "Copy prompt", systemImage: lab.copied ? "checkmark" : "doc.on.doc")
            .frame(minWidth: 111)
        }
        .buttonStyle(.borderedProminent).tint(LabPalette.mainButton)
        .keyboardShortcut(.return, modifiers: .command)
        .disabled(!lab.copyable)
        .help("Copy exactly what is in the editor to this Mac’s clipboard")
      } else if lab.idle {
        Text("Review before sharing").foregroundStyle(.secondary)
      }
    }
    .controlSize(.large).padding(.horizontal, 22).frame(minHeight: 62)
  }

  private var spellings: some View {
    let list = PromptIdentifiers.parse(lab.pendingSpellings)
    return VStack(alignment: .leading, spacing: 14) {
      Text("Spellings").font(.title2.bold())
      Text("Add one name per line. “Prompt view dot swift” can become “PromptView.swift”. If a filename is slightly off, select it in the prompt to see close spellings. This list lasts until you quit the lab.")
        .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
      HStack {
        Button("Add filenames…") { lab.chooseFilenames() }
        Spacer()
        Text("\(list.names.count) of \(PromptIdentifiers.limit) names").foregroundStyle(.secondary)
      }
      TextEditor(text: $lab.pendingSpellings).autocorrectionDisabled().font(.body)
        .accessibilityLabel("Spellings, one per line").frame(height: 160)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(LabPalette.rule))
      if lab.pendingSpellings.utf8.count > 65_536 {
        Text("The list is too long. Choose up to 40 names.").foregroundStyle(LabPalette.accent)
      } else if list.skipped > 0 {
        Text("Skipping \(list.skipped). Use distinct names without spaces, up to 40 entries. Dots, slashes, hyphens and underscores are supported.")
          .font(.callout).foregroundStyle(LabPalette.accent).fixedSize(horizontal: false, vertical: true)
      }
      HStack {
        Button("Clear") { lab.pendingSpellings = "" }
        Spacer()
        Button("Cancel") { lab.pendingSpellings = ""; lab.showSpellings = false }.keyboardShortcut(.cancelAction)
        Button("Apply spellings") {
          lab.applySpellings()
        }.keyboardShortcut(.defaultAction).disabled(lab.pendingSpellings.utf8.count > 65_536)
      }
    }.padding(24).frame(width: 430)
  }
}

/// Core ML specialises a new model before the first prediction. Capture
/// stays available during setup. Show elapsed time without guessing an ETA.
struct SetupStatus: View {
  let model: SpeechChoice
  let canRecord: Bool
  let started: Date

  var body: some View {
    TimelineView(.periodic(from: started, by: 1)) { time in
      let elapsed = stamp(time.date.timeIntervalSince(started))
      Text("Preparing \(model.name) · \(elapsed)" + (canRecord ? " · You can record now" : ""))
    }
  }
}
