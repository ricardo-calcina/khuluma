import AppKit
import KhulumaCore

extension DockIconPreference {
  @MainActor
  func apply(windowIsOpen: Bool) {
    let policy: NSApplication.ActivationPolicy = showsIcon(windowIsOpen: windowIsOpen) ? .regular : .accessory
    if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
  }
}
