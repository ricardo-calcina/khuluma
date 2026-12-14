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
          if let i = CommandLine.arguments.firstIndex(of: "--example") {
            let value = CommandLine.arguments.dropFirst(i + 1).first
            lab.example(value.flatMap(LabExample.init(rawValue:)) ?? .pause)
          }
        }
        .onDisappear { lab.shutdown() }
    }
    .defaultSize(width: 760, height: 510)
    .windowResizability(.contentMinSize)
    .commands {
      CommandGroup(replacing: .newItem) {
        Menu("Examples") { ExampleItems(lab: lab) }.disabled(!lab.idle || lab.choices.isEmpty)
      }
      CommandGroup(replacing: .saveItem) {}
    }
  }
}
