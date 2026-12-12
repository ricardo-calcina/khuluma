import KhulumaCore
import Testing

@Suite struct AppThemeTests {
  @Test func absentOrUnknownPreferenceFollowsSystem() {
    #expect(AppTheme(storedValue: nil) == .default)
    #expect(AppTheme(storedValue: "unknown") == .default)
  }

  @Test func windowThemeChoicesRoundTrip() {
    #expect(AppTheme.allCases.map(\.title) == ["Default", "Dracula", "Catppuccin Mocha", "Ivory"])
    #expect(AppTheme.allCases.map(\.rawValue) == ["default", "dracula", "catppuccin-mocha", "ivory"])
    for theme in AppTheme.allCases {
      #expect(AppTheme(storedValue: theme.rawValue) == theme)
    }
  }
}
