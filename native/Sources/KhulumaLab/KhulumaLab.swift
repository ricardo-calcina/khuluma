import AppKit
import SwiftUI

private final class LabDelegate: NSObject, NSApplicationDelegate {
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApplication.shared.windows.forEach { $0.isRestorable = false }
  }

  func application(_ app: NSApplication, shouldSaveSecureApplicationState coder: NSCoder) -> Bool { false }
  func application(_ app: NSApplication, shouldRestoreSecureApplicationState coder: NSCoder) -> Bool { false }
}

@main
struct KhulumaLabApp: App {
  @NSApplicationDelegateAdaptor(LabDelegate.self) private var delegate
  @StateObject private var lab = LabSession()

  var body: some Scene {
    Window("Khuluma Lab", id: "prompt") {
      PromptView(lab: lab)
        .onAppear {
          lab.prepare()
          if CommandLine.arguments.dropFirst().contains("--example") { lab.example() }
        }
        .onDisappear { lab.shutdown() }
    }
    .defaultSize(width: 760, height: 510)
    .windowResizability(.contentMinSize)
    .commands {
      CommandGroup(replacing: .newItem) {}
      CommandGroup(replacing: .saveItem) {}
    }
  }
}
