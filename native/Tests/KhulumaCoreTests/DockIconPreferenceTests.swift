import Foundation
import Testing
import KhulumaCore

struct DockIconPreferenceTests {
  @Test func visibilityFollowsWindowStateAndThePersistedPreference() throws {
    let suite = "khuluma-dock-icon-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let initial = DockIconPreference(defaults: defaults)
    #expect(initial == .whileWindowOpen)
    #expect(!initial.showsIcon(windowIsOpen: false))
    #expect(initial.showsIcon(windowIsOpen: true))

    DockIconPreference.always.save(to: defaults)
    let enabled = DockIconPreference(defaults: try #require(UserDefaults(suiteName: suite)))
    #expect(enabled == .always)
    #expect(enabled.showsIcon(windowIsOpen: false))
    #expect(enabled.showsIcon(windowIsOpen: true))

    DockIconPreference.whileWindowOpen.save(to: defaults)
    let disabled = DockIconPreference(defaults: try #require(UserDefaults(suiteName: suite)))
    #expect(disabled == .whileWindowOpen)
    #expect(!disabled.showsIcon(windowIsOpen: false))
    #expect(disabled.showsIcon(windowIsOpen: true))
  }
}
