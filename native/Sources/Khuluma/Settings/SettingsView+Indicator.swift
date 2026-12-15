import KhulumaCore
import SwiftUI

extension SettingsView {
  @ViewBuilder var indicator: some View {
    SettingsCard("Layout") {
      SettingsRow("Show on-screen indicator", first: true) {
        Toggle("Show on-screen indicator", isOn: Binding(get: { model.showRecordingHUD },
                                                         set: model.setShowRecordingHUD))
          .labelsHidden()
      }
      if model.showRecordingHUD {
        SettingsRow("Indicator position", stacked: true) {
          KhulumaSegments(label: "Indicator position",
                          options: HUDPosition.allCases.map { (value: $0, title: $0.title) },
                          selection: Binding(get: { model.hud.position },
                                             set: { model.save("hud.position", $0.rawValue) }),
                          compact: true, maxWidth: Self.controlWidth)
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
      indicatorStyle
      indicatorAnimations
    }
  }

  private var indicatorStyle: some View {
    SettingsCard("Style") {
      SettingsRow("Border", first: true) {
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
      SettingsRow("Indicator colour", stacked: true) {
        KhulumaSegments(label: "Indicator colour",
                        options: HUDPalette.allCases.map {
                          (value: $0, title: $0 == .ember ? model.hud.style.colourTitle : $0.title)
                        },
                        selection: Binding(get: { model.hud.palette },
                                           set: { model.save("hud.palette", $0.rawValue) }),
                        compact: true, maxWidth: Self.controlWidth)
          .disabled(!model.editable)
      }
    }
  }

  @ViewBuilder private var indicatorAnimations: some View {
    SettingsCard("Recording") {
      SettingsRow("Indicator style", first: true, stacked: true) {
        indicatorPicker
      }
      HolidayThemeRow(hud: model.hud, today: model.indicatorDay,
                      enabled: setting("hud.holiday_themes", model.hud.holidayThemes))
        .disabled(!model.editable)
    }
    SettingsCard("Transcribing") {
      SettingsRow("Transcribing indicator", note: "Side positions use a diamond.", first: true, stacked: true) {
        KhulumaSegments(label: "Transcribing indicator",
                        options: HUDTranscribingStyle.allCases.map { (value: $0, title: $0.title) },
                        selection: Binding(get: { model.hud.transcribingStyle },
                                           set: { model.save("hud.transcribing_style", $0.rawValue) }),
                        compact: true, maxWidth: Self.controlWidth)
          .disabled(!model.editable)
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
    }
    SettingsCard("Feedback") {
      SettingsRow("Cancelled indicator", first: true, stacked: true) {
        KhulumaSegments(label: "Cancelled indicator",
                        options: HUDCancelStyle.allCases.map { (value: $0, title: $0.title) },
                        selection: Binding(get: { model.hud.cancelStyle },
                                           set: { model.save("hud.cancel_style", $0.rawValue) }),
                        compact: true, maxWidth: Self.controlWidth)
          .disabled(!model.editable)
      }
      SettingsRow("No speech indicator",
                  note: "Applies when Skip silent takes is on.",
                  stacked: true) {
        KhulumaSegments(label: "No speech indicator",
                        options: HUDNoSpeechStyle.allCases.map { (value: $0, title: $0.title) },
                        selection: Binding(get: { model.hud.noSpeechStyle },
                                           set: { model.save("hud.no_speech_style", $0.rawValue) }),
                        compact: true, maxWidth: Self.controlWidth)
          .disabled(!model.editable)
      }
    }
  }

  private var indicatorPicker: some View {
    let style = model.hud.style
    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 12) {
        KhulumaDropdown(style.familyTitle,
                        items: HUDStyle.families.map { .choice($0.familyTitle, $0.rawValue) },
                        selected: style.family.rawValue,
                        accessibilityLabel: "Indicator style",
                        onSelect: { if $0 != style.family.rawValue { model.save("hud.style", $0) } })
          .disabled(!model.editable)
        Spacer(minLength: 0)
        if style.isDotMatrix {
          IndicatorSample(style: style, palette: model.hud.palette)
            .environment(\.pillFinish, PillFinish(model.hud))
            .id(style)
        }
      }
      if style.family == .hearth {
        KhulumaSegments(label: "Flame",
                        options: HUDStyle.flames.map { (value: $0, title: $0.variantTitle) },
                        selection: Binding(get: { model.hud.style },
                                           set: { model.save("hud.style", $0.rawValue) }),
                        compact: true, maxWidth: Self.controlWidth)
          .disabled(!model.editable)
      } else if style.family == .snowGlobe {
        KhulumaDropdown(style.variantTitle,
                        items: HUDStyle.holidays.map { .choice($0.variantTitle, $0.rawValue) },
                        selected: style.rawValue, expands: true,
                        accessibilityLabel: "Holiday",
                        onSelect: { model.save("hud.style", $0) })
          .disabled(!model.editable)
      }
    }
    .frame(maxWidth: Self.controlWidth)
  }
}

/// The picker above always previews the user's usual style. Show the
/// temporary scene separately so switching it off has a predictable result.
private struct HolidayThemeRow: View {
  let hud: AppSettings.HUD
  let today: Date
  @Binding var enabled: Bool

  var body: some View {
    let active = enabled ? HUDHolidayCalendar.scene(on: today) : nil
    let note = active.map { scene in
      let end = HUDHolidayCalendar.lastDay(of: scene, from: today)
      let date = end.formatted(.dateTime.day().month(.wide))
      return scene.title + " through " + date + ". " + hud.style.title + " plays between holidays."
    } ?? "Show seasonal scenes automatically, then return to your chosen style."
    SettingsRow("Holiday themes", footnote: note, child: true) {
      if let active {
        IndicatorSample(style: active, palette: hud.palette).id(active)
          .environment(\.pillFinish, PillFinish(hud))
      }
      Toggle("Holiday themes", isOn: $enabled).labelsHidden()
    }
  }
}

/// Play a short, silent example at actual size on selection or click. The live
/// microphone, timer and floating recording panel never participate.
private struct IndicatorSample: View {
  let style: HUDStyle
  let palette: HUDPalette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @StateObject private var sample = Sample()

  private final class Sample: ObservableObject {
    @Published var frame: HUDDotFrame?
    @Published var replay = 0
  }

  var body: some View {
    let layout = HUDDotMatrix.layout(for: style, position: .bottom, showTimer: false)
    Button { sample.replay += 1 } label: {
      let pose = reduceMotion ? nil : sample.frame
      Canvas { context, size in
        var scene = HUDDotMatrixScene(style: style)
        let frame = pose ?? scene.frame(dt: 0, level: 0, reduceMotion: true)
        DotMatrixPainter.draw(frame, palette: style.artworkPalette(palette), in: &context, size: size, pitch: layout.pitch)
      }
      .frame(width: layout.fieldWidth, height: layout.fieldHeight)
      .padding(1.5)
      .modifier(DotMatrixPill())
    }
    .buttonStyle(.plain)
    .disabled(reduceMotion)
    .accessibilityLabel("Preview " + style.title)
    .help("Replay with simulated speech")
    .task(id: reduceMotion ? -1 : sample.replay) {
      guard !reduceMotion else { return }
      var scene = HUDDotMatrixScene(style: style)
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
        sample.frame = scene.frame(dt: 1.0 / 30, level: level, reduceMotion: false)
        try? await Task.sleep(for: .milliseconds(33))
      }
      sample.frame = nil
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
