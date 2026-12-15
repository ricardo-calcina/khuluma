import KhulumaCore
import SwiftUI

extension SettingsView {
  @ViewBuilder var theme: some View {
    SettingsCard("Window") {
      SettingsRow("Window theme", footnote: "Default follows your Mac’s light or dark appearance.",
                  first: true, stacked: true) {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 144), spacing: 8)], spacing: 8) {
          ForEach(AppTheme.allCases, id: \.self) { theme in
            let selected = theme == model.appTheme
            let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
            Button { model.selectAppTheme(theme) } label: {
              VStack(spacing: 7) {
                ThemeSample().environment(\.appTheme, theme)
                Text(theme.title).font(.system(size: 12, weight: .medium))
              }
              .padding(9)
              .background(selected ? Ember.selection : Surface.well, in: shape)
              .overlay(shape.strokeBorder(selected ? Ember.accent : Ink.rule, lineWidth: selected ? 1.5 : 0.5))
              .contentShape(shape)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(theme.title)
            .accessibilityAddTraits(selected ? .isSelected : [])
          }
        }
      }
    }
    SettingsCard("Menu bar") {
      SettingsRow("Icon style", first: true) {
        KhulumaSegments(label: "Menu bar icons",
                        options: StatusIconTheme.allCases.map { (value: $0, title: $0.title) },
                        selection: Binding(get: { model.iconTheme }, set: model.selectIconTheme),
                        compact: true, maxWidth: Self.controlWidth)
          .help("Full emblem keeps the symbol visible while recording and processing.")
      }
    }
  }
}

/// A miniature Settings window drawn with the same palette as the full window.
private struct ThemeSample: View {
  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 3) {
          ForEach(0..<3, id: \.self) { _ in Circle().fill(Ember.accent).frame(width: 4, height: 4) }
        }
        Capsule().fill(Ember.accent).frame(width: 24, height: 4)
        Capsule().fill(Ink.track).frame(width: 19, height: 4)
      }
      .padding(7)
      .frame(maxHeight: .infinity)
      .background(Surface.well)
      VStack(alignment: .leading, spacing: 5) {
        Capsule().fill(Ember.accentText).frame(width: 35, height: 4)
        Capsule().fill(Ink.track).frame(height: 4)
        Capsule().fill(Ink.track).frame(height: 4)
      }
      .padding(9)
    }
    .frame(height: 48)
    .background(Surface.canvas)
    .clipShape(RoundedRectangle(cornerRadius: 5))
    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Surface.controlBorder, lineWidth: 0.5))
    .accessibilityHidden(true)
  }
}
