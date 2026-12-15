import KhulumaCore
import SwiftUI

extension SettingsView {
  @ViewBuilder var indicator: some View {
    SettingsCard("Layout") {
      SettingsRow("Show on-screen indicator", note: model.showRecordingHUD ? nil : "Choose a position, animation and border.", first: true) {
        Toggle("Show on-screen indicator", isOn: Binding(get: { model.showRecordingHUD },
                                                         set: model.setShowRecordingHUD))
          .labelsHidden()
      }
      if model.showRecordingHUD {
        SettingsRow("Indicator position") {
          EdgeChooser(position: model.hud.position) { model.save("hud.position", $0.rawValue) }
            .disabled(!model.editable)
        }
        SettingsRow("Show elapsed time") {
          Toggle("Show elapsed time", isOn: setting("hud.show_timer", model.hud.showTimer))
            .labelsHidden()
            .disabled(!model.editable)
        }
      }
    }
    .onAppear { model.indicatorDay = Date() }
    .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in model.indicatorDay = Date() }
    .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in model.indicatorDay = Date() }
    if model.showRecordingHUD {
      recordingStyles
      indicatorStyle
      indicatorFeedback
    }
  }

  private var indicatorStyle: some View {
    SettingsCard("Colour & border") {
      SettingsRow("Indicator colour", first: true) {
        KhulumaSegments(label: "Indicator colour",
                        options: HUDPalette.allCases.map {
                          (value: $0, title: $0 == .ember ? "Colour" : $0.title)
                        },
                        selection: Binding(get: { model.hud.palette },
                                           set: { model.save("hud.palette", $0.rawValue) }),
                        compact: true, maxWidth: Self.controlWidth)
          .disabled(!model.editable)
      }
      SettingsRow("Border") {
        KhulumaDropdown(model.hud.border.title,
                        items: HUDBorder.allCases.map { .choice($0.title, $0.rawValue) },
                        selected: model.hud.border.rawValue, accessibilityLabel: "Border",
                        onSelect: { model.save("hud.border", $0) })
          .disabled(!model.editable)
      }
      SettingsRow("Border colour", stacked: true) {
        if model.hud.palette == .monochrome {
          Text("Silver · follows Monochrome").foregroundStyle(.secondary)
        } else {
          BorderColourPicker(value: model.hud.borderColour) { model.save("hud.border_colour", $0) }
            .disabled(!model.editable)
        }
      }
    }
  }

  private var recordingStyles: some View {
    SettingsCard("Recording style") {
      SettingsRow("", first: true, stacked: true) {
        indicatorPicker.accessibilityLabel("Indicator style")
      }
      let style = model.hud.style
      details("Holiday styles", summary: style.family == .snowGlobe ? "✓ " + style.title : "") {
        styleGrid(HUDStyle.holidays)
          .padding(.horizontal, 14).padding(.vertical, 10)
          .environment(\.pillFinish, PillFinish(model.hud))
          .disabled(!model.editable)
      }
      HolidayThemeRow(hud: model.hud, today: model.indicatorDay,
                      enabled: setting("hud.holiday_themes", model.hud.holidayThemes))
        .disabled(!model.editable)
    }
  }

  private var indicatorFeedback: some View {
    SettingsCard("Transcribing & feedback") {
      FeedbackChoice(title: "Transcribing indicator", note: "Side positions use a diamond.", first: true,
                     choices: HUDTranscribingStyle.allCases, selection: model.hud.transcribingStyle,
                     label: { $0.title }, save: { model.save("hud.transcribing_style", $0.rawValue) }) { style in
        FeedbackSample(hud: model.hud, transcribing: style)
      }
      if model.hud.transcribingStyle == .word {
        SettingsRow("Transcribing label", stacked: true) {
          KhulumaSegments(label: "Transcribing label",
                          options: HUDTranscribingCasing.allCases.map { (value: $0, title: $0.title) },
                          selection: Binding(get: { model.hud.transcribingCasing },
                                             set: { model.save("hud.transcribing_casing", $0.rawValue) }),
                          compact: true, maxWidth: Self.controlWidth)
            .disabled(!model.editable)
        }
      }
      SettingsRow("Sent indicator", note: "A tick confirms Paste & send.") {
        FeedbackSample(hud: model.hud, kind: .sent)
      }
      FeedbackChoice(title: "Cancelled indicator", choices: HUDCancelStyle.allCases,
                     selection: model.hud.cancelStyle, label: { $0.title },
                     save: { model.save("hud.cancel_style", $0.rawValue) }) { style in
        FeedbackSample(hud: model.hud, kind: .cancelled, cancel: style)
      }
      FeedbackChoice(title: "No speech indicator",
                     note: model.silenceGate ? nil : "Enable Skip silent takes in Recording.",
                     choices: HUDNoSpeechStyle.allCases, selection: model.hud.noSpeechStyle,
                     label: { $0.title }, save: { model.save("hud.no_speech_style", $0.rawValue) }) { style in
        FeedbackSample(hud: model.hud, kind: .noSpeech, silence: style)
      }
    }
    .environment(\.pillFinish, PillFinish(model.hud))
    .disabled(!model.editable)
  }

  private func styleGrid(_ styles: [HUDStyle]) -> some View {
    let current = model.hud.style
    return LazyVGrid(columns: [GridItem(.adaptive(minimum: 144), spacing: 8)], spacing: 8) {
      ForEach(styles, id: \.self) { choice in
        let selected = choice == (current.family == .snowGlobe ? current : current.family)
        let preview = choice == .hearth && selected ? flamePreview.value : nil
        StyleTile(style: preview ?? (selected ? current : choice), palette: model.hud.palette, selected: selected) {
          if !selected { model.save("hud.style", choice.rawValue) }
        }
      }
    }
  }

  private var indicatorPicker: some View {
    let style = model.hud.style
    return VStack(alignment: .leading, spacing: 10) {
      styleGrid(HUDStyle.families.filter { $0 != .snowGlobe })
      if style.family == .hearth {
        Text("Flame").font(.system(size: 13, weight: .medium))
        KhulumaSegments(label: "Flame",
                        options: HUDStyle.flames.map { (value: $0, title: $0.variantTitle) },
                        selection: Binding(get: { model.hud.style },
                                           set: { model.save("hud.style", $0.rawValue) }),
                        compact: true, maxWidth: Self.controlWidth, preview: { flamePreview.value = $0 })
          .onDisappear { flamePreview.value = nil }
          .disabled(!model.editable)
      }
    }
    .environment(\.pillFinish, PillFinish(model.hud))
    .disabled(!model.editable)
  }
}

final class PreviewChoice<Value>: ObservableObject {
  @Published var value: Value?
}

private struct FeedbackChoice<Value: Hashable>: View {
  let title: String
  var note: String? = nil
  var first = false
  let choices: [Value]
  let selection: Value
  let label: (Value) -> String
  let save: (Value) -> Void
  let sample: (Value) -> FeedbackSample
  @StateObject private var hover = PreviewChoice<Value>()

  var body: some View {
    SettingsRow(title, note: note, first: first) {
      sample(hover.value ?? selection).id(hover.value ?? selection)
    }
    KhulumaSegments(label: title, options: choices.map { (value: $0, title: label($0)) },
                    selection: Binding(get: { selection }, set: save),
                    compact: true, maxWidth: SettingsView.controlWidth, preview: { hover.value = $0 })
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 14).padding(.bottom, 10)
  }
}

private struct FeedbackSample: View {
  let hud: AppSettings.HUD
  var kind: HUDTransientKind? = nil
  var transcribing: HUDTranscribingStyle? = nil
  var cancel: HUDCancelStyle? = nil
  var silence: HUDNoSpeechStyle? = nil

  var body: some View {
    Group {
      if let kind {
        let glyph = HUDOutcomeGlyph(kind: kind, position: .bottom, cancelStyle: cancel ?? hud.cancelStyle,
                                    noSpeechStyle: silence ?? hud.noSpeechStyle)
        Canvas { context, size in
          DotMatrixPainter.draw(glyph.frame(at: 0, reduceMotion: true), palette: hud.palette,
                                in: &context, size: size, pitch: CGFloat(glyph.pitch),
                                dotScale: glyph.pitch < HUDOutcomeGlyph.glyphPitch
                                  ? DotMatrixPainter.microDotScale : DotMatrixPainter.standardDotScale)
        }
        .frame(width: CGFloat(glyph.fieldWidth), height: CGFloat(glyph.fieldHeight))
        .padding(EdgeInsets(top: glyph.top, leading: glyph.leading, bottom: glyph.bottom, trailing: glyph.trailing))
      } else if let transcribing {
        let layout = HUDTranscribing.layout(position: .bottom)
        Canvas { context, size in
          let frame = transcribing.frame(at: 0, position: .bottom, casing: hud.transcribingCasing, reduceMotion: true)
          DotMatrixPainter.draw(frame, palette: hud.palette, in: &context, size: size,
                                pitch: CGFloat(layout.pitch), dotScale: DotMatrixPainter.microDotScale)
        }
        .frame(width: CGFloat(layout.fieldWidth), height: CGFloat(layout.fieldHeight))
        .padding(EdgeInsets(top: layout.top, leading: layout.leading, bottom: layout.bottom, trailing: layout.trailing))
      }
    }
    .modifier(DotMatrixPill(sent: kind == .sent))
    .accessibilityHidden(true)
  }
}

private struct EdgeChooser: View {
  let position: HUDPosition
  let select: (HUDPosition) -> Void
  @StateObject private var hover = PreviewChoice<HUDPosition>()

  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 9).fill(Surface.well)
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Ink.rule))
      ForEach(HUDPosition.allCases, id: \.self) { edge in
        let active = edge == position
        Button { select(edge) } label: {
          Capsule().fill(active ? Ember.accent : ThemeColor.secondary.opacity(hover.value == edge ? 1 : 0.5))
            .frame(width: edge.isVertical ? 5 : 34, height: edge.isVertical ? 26 : 5)
            .frame(width: edge.isVertical ? 24 : 58, height: edge.isVertical ? 44 : 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(edge.title)
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(edge.title)
        .onHover { hover.value = $0 ? edge : nil }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment(edge))
      }
      Text((hover.value ?? position).title).font(.system(size: 12, weight: .medium))
        .foregroundStyle(.secondary).allowsHitTesting(false)
    }
    .frame(width: 122, height: 66)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Indicator position")
  }

  private func alignment(_ edge: HUDPosition) -> Alignment {
    switch edge {
    case .top: .top
    case .left: .leading
    case .right: .trailing
    case .bottom: .bottom
    }
  }
}

private struct StyleTile: View {
  let style: HUDStyle
  let palette: HUDPalette
  let selected: Bool
  let choose: () -> Void
  private final class Hover: ObservableObject { @Published var active = false }
  @StateObject private var hover = Hover()
  @FocusState private var focused: Bool

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    Button(action: choose) {
      VStack(spacing: 7) {
        IndicatorSample(style: style, palette: palette, playing: hover.active || focused)
          .id(style).frame(width: 110, height: 32)
        Text(style.family == .snowGlobe ? style.title.replacingOccurrences(of: " · ", with: "\n") : style.familyTitle)
          .font(.system(size: 12, weight: .medium))
          .lineLimit(2)
          .multilineTextAlignment(.center)
          .overlay(alignment: .trailing) {
            if selected {
              Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                .foregroundStyle(Ember.accentText).offset(x: 14)
            }
          }
          .frame(height: style.family == .snowGlobe ? 30 : 15)
      }
      .padding(.horizontal, 15)
      .padding(.vertical, 9)
      .frame(maxWidth: .infinity)
      .background(selected ? Ember.accent.opacity(0.10) : Surface.well, in: shape)
      .overlay(shape.strokeBorder(selected ? Ember.accent : hover.active ? ThemeColor.secondary : Ink.rule,
                                  lineWidth: selected ? 1.5 : 0.5))
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .focused($focused)
    .onHover { hover.active = $0 }
    .accessibilityLabel(style.title)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

private struct HolidayThemeRow: View {
  let hud: AppSettings.HUD
  let today: Date
  @Binding var enabled: Bool

  var body: some View {
    let active = enabled ? HUDHolidayCalendar.scene(on: today) : nil
    let usual = hud.style.title.replacingOccurrences(of: " · ", with: " · ")
    let note = active.map { scene in
      if scene == hud.style { return usual + " is also your usual style." }
      let end = HUDHolidayCalendar.lastDay(of: scene, from: today)
      let date = end.formatted(.dateTime.day().month(.wide))
      return "Playing " + scene.title + " through " + date + ". " + usual + " plays between holidays."
    } ?? "Show a seasonal scene on holidays. Your usual style stays selected."
    SettingsRow("Automatic holiday scenes", footnote: note) {
      Toggle("Automatic holiday scenes", isOn: $enabled).labelsHidden()
    }
  }
}

/// Hover and keyboard focus run a bounded silent sample. Neither writes settings.
private struct IndicatorSample: View {
  let style: HUDStyle
  let palette: HUDPalette
  let playing: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @StateObject private var sample = Sample()
  private final class Sample: ObservableObject {
    @Published var frame: HUDDotFrame?
    @Published var fills = [0.2, 0.45, 0.7, 0.35, 0.9, 0.65, 0.3, 0.5, 0.25]
  }

  var body: some View {
    Group {
      if style == .bars {
        Canvas { context, size in
          BarsPainter.draw(sample.fills, palette: palette, orientation: .horizontal, in: &context, size: size)
        }
        .frame(width: HUDBarLayout.columnLength, height: HUDBarLayout.capsuleThickness)
        .padding(.horizontal, HUDBarLayout.axisInset)
      } else {
        let layout = HUDDotMatrix.layout(for: style, position: .bottom, showTimer: false)
        Canvas { context, size in
          var scene = HUDDotMatrixScene(style: style)
          let pose = sample.frame ?? scene.frame(dt: 0, level: 0, reduceMotion: true)
          DotMatrixPainter.draw(pose, palette: style.artworkPalette(palette), in: &context, size: size, pitch: layout.pitch)
        }
        .frame(width: layout.fieldWidth, height: layout.fieldHeight)
        .padding(1.5)
      }
    }
    .modifier(DotMatrixPill())
    .accessibilityHidden(true)
    .task(id: playing && !reduceMotion) {
      guard playing && !reduceMotion else { return }
      var scene = HUDDotMatrixScene(style: style)
      var bars = HUDBars()
      let original = sample.fills
      defer { sample.frame = nil; sample.fills = original }
      for tick in 0..<69 {
        guard !Task.isCancelled else { return }
        let level: Float
        switch tick {
        case 0..<5: level = 0.38
        case 9..<17: level = 0.68
        case 24..<29: level = 0.42
        case 33..<48: level = 0.56
        default: level = 0
        }
        if style == .bars { sample.fills = bars.frame(dt: 1.0 / 30, level: level) }
        else { sample.frame = scene.frame(dt: 1.0 / 30, level: level, reduceMotion: false) }
        try? await Task.sleep(for: .milliseconds(33))
      }
    }
  }
}

private struct BorderColourPicker: View {
  let value: String
  let save: (String) -> Void
  private static let presets = [("Ember", "#FF8F4D"), ("Terracotta", HUDBorder.terracotta),
                                ("Rose", "#D97791"), ("Iris", "#A699FA"), ("Lagoon", "#54C8BC")]
  private final class Draft: ObservableObject {
    @Published var text: String?
  }
  @StateObject private var draft = Draft()

  var body: some View {
    HStack(spacing: 9) {
      ForEach(Self.presets, id: \.0) { name, hex in
        Button {
          draft.text = nil
          save(hex)
        } label: {
          RoundedRectangle(cornerRadius: 5).fill(PillFinish.tint(hex))
            .frame(width: 19, height: 19)
            .overlay(RoundedRectangle(cornerRadius: 7).inset(by: -2.5)
              .stroke(Color.primary.opacity(value == hex ? 0.85 : 0), lineWidth: 1.5))
        }
        .buttonStyle(.plain).help(name).accessibilityLabel(name)
        .accessibilityAddTraits(value == hex ? .isSelected : [])
      }
      TextField("Hex colour", text: Binding(get: { draft.text ?? value }, set: { draft.text = $0 }))
        .font(.system(.body, design: .monospaced)).frame(width: 86)
        .onSubmit { commit() }
        .help("Enter six hex digits, then press Return")
      if let text = draft.text {
        Button("Apply") { commit() }.disabled(HUDBorder.hex(text) == nil)
      }
    }
    .padding(.vertical, 3)
    .onChange(of: value) { _, _ in draft.text = nil }
  }

  private func commit() {
    guard let text = draft.text, let hex = HUDBorder.hex(text) else { return }
    draft.text = nil
    save(hex)
  }
}
