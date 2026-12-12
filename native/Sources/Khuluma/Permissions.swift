import AppKit
import ApplicationServices
import AVFoundation
import KhulumaCore

/// Launch-time permission checks and the Settings panes that fix them.
enum Permissions {
  static var microphoneStatus: PermissionPolicy.MicrophoneStatus {
    // Check each press so revocations take effect. The audio-only query
    // costs less on the start path and never requests access.
    switch AVAudioApplication.shared.recordPermission {
    case .granted: .authorized
    case .undetermined: .notDetermined
    default: .denied
    }
  }

  /// Both checks use the Accessibility pane. Avoid a second prompt
  /// while macOS is still waiting for the first grant.
  static func requestPasteAccess() {
    guard Deliverer.isTrusted(prompt: true) else { return }
    if !CGPreflightPostEventAccess() { _ = CGRequestPostEventAccess() }
  }

  static func setupNotice(microphone: PermissionPolicy.MicrophoneStatus) -> PermissionPolicy.Notice? {
    PermissionPolicy.setupNotice(microphone: microphone,
                                 accessibilityTrusted: Deliverer.isTrusted(prompt: false),
                                 postEventAllowed: CGPreflightPostEventAccess())
  }

  static func open(_ pane: PermissionPolicy.Pane) {
    if let url = URL(string: pane.url) { NSWorkspace.shared.open(url) }
  }
}
