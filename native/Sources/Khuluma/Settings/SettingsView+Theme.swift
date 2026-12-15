import KhulumaCore
import SwiftUI

extension SettingsView {
  @ViewBuilder var theme: some View {
    SettingsCard("Window") {
      SettingsRow("Window theme",
                  first: true, stacked: true) {
        KhulumaSegments(label: "Window theme",
                        options: AppTheme.allCases.map { (value: $0, title: $0.title) },
                        selection: Binding(get: { model.appTheme }, set: model.selectAppTheme),
                        compact: true, maxWidth: Self.controlWidth)
          .help("Default follows your Mac’s light or dark appearance.")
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
      SettingsRow("Menu figures") {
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
    }
  }
}
