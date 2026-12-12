import AppKit
import KhulumaCore

/// One in-memory draft. The first take owns its destination even if the
/// user switches apps between takes or dictates with this panel in front.
@MainActor
final class ScratchpadController: NSObject, NSWindowDelegate, NSTextViewDelegate {
  static let shared = ScratchpadController()

  private let editor = NSTextView()
  private let notice = NSTextField(wrappingLabelWithString: "")
  private let clear = NSButton(title: "Clear…", target: nil, action: #selector(clearDraft))
  private let copy = NSButton(title: "Copy", target: nil, action: #selector(copyDraft))
  private let paste = NSButton(title: "Paste", target: nil, action: #selector(pasteDraft))
  private lazy var panel = makePanel()
  private var target: NSRunningApplication?
  private var delivery: Delivery?
  private var revision = 0
  private var pasting = false

  func append(_ text: String, target app: NSRunningApplication?, delivery: Delivery) {
    guard !text.isEmpty else { return }
    _ = panel // Configure the plain-text editor before inserting the first take.
    if self.delivery == nil {
      self.delivery = delivery.withoutSending().restoringOriginalApp()
      if let app, app.processIdentifier != getpid(), !app.isTerminated { target = app }
    }
    let draft = editor.string
    let separator = draft.isEmpty || draft.hasSuffix("\n") ? "" : "\n"
    editor.breakUndoCoalescing()
    editor.insertText(separator + text, replacementRange: NSRange(location: draft.utf16.count, length: 0))
    show()
    editor.scrollRangeToVisible(editor.selectedRange())
  }

  func show() {
    NSApp.activate()
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(editor)
    refresh()
  }

  private func makePanel() -> NSPanel {
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
                        styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    panel.title = "Scratchpad"
    panel.isFloatingPanel = true
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.isRestorable = false
    panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    panel.delegate = self
    panel.contentMinSize = NSSize(width: 400, height: 210)

    editor.isRichText = false
    editor.allowsUndo = true
    editor.isAutomaticTextReplacementEnabled = false
    editor.isAutomaticSpellingCorrectionEnabled = false
    editor.font = .systemFont(ofSize: 15)
    editor.textContainerInset = NSSize(width: 10, height: 12)
    editor.isVerticallyResizable = true
    editor.autoresizingMask = [.width]
    editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    editor.textContainer?.widthTracksTextView = true
    editor.delegate = self
    editor.setAccessibilityLabel("Draft")
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.documentView = editor
    notice.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    notice.textColor = .secondaryLabelColor
    for button in [clear, copy, paste] { button.target = self }
    paste.bezelColor = .controlAccentColor
    let buttons = NSStackView(views: [clear, NSView(), copy, paste])
    let content = NSView()
    panel.contentView = content
    for view in [scroll, notice, buttons] {
      view.translatesAutoresizingMaskIntoConstraints = false
      content.addSubview(view)
    }
    NSLayoutConstraint.activate([
      scroll.topAnchor.constraint(equalTo: content.topAnchor),
      scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      notice.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 10),
      notice.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
      notice.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
      buttons.topAnchor.constraint(equalTo: notice.bottomAnchor, constant: 10),
      buttons.leadingAnchor.constraint(equalTo: notice.leadingAnchor),
      buttons.trailingAnchor.constraint(equalTo: notice.trailingAnchor),
      buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
    ])
    panel.center()
    return panel
  }

  func textDidChange(_ notification: Notification) {
    revision += 1
    refresh()
  }

  private func refresh(_ message: String? = nil) {
    let empty = editor.string.isEmpty
    clear.isEnabled = !pasting && (!empty || delivery != nil)
    copy.isEnabled = !empty && !pasting
    paste.isEnabled = copy.isEnabled && target?.isTerminated == false
    panel.subtitle = target?.localizedName ?? ""
    if let message {
      notice.stringValue = message
    } else if let target, !target.isTerminated {
      notice.stringValue = "Paste into \(target.localizedName ?? "the original app") without sending. Dictate again to append."
    } else {
      notice.stringValue = delivery == nil
        ? "Dictate to start a draft. Edits stay here until you quit."
        : "The original app is unavailable. Copy the draft to paste it yourself."
    }
  }

  @objc private func copyDraft() {
    let copied = revision
    Deliverer.copyToClipboard(editor.string) { [weak self] in
      guard let self, revision == copied else { return }
      refresh("Copied to the clipboard.")
    }
  }

  @objc private func pasteDraft() {
    guard !pasting, !editor.string.isEmpty, let delivery, let target, !target.isTerminated else {
      refresh()
      return
    }
    let steps = DeliveryPlan.steps(text: editor.string, delivery: delivery, hasOriginalApp: true)
    let submitted = revision
    pasting = true
    refresh("Pasting…")
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        try Deliverer.perform(steps, originalApp: target, currentPID: target.processIdentifier)
        DispatchQueue.main.async { self.finishPaste(submitted, failure: nil) }
      } catch {
        DispatchQueue.main.async { self.finishPaste(submitted, failure: error.localizedDescription) }
      }
    }
  }

  private func finishPaste(_ submitted: Int, failure: String?) {
    pasting = false
    if let failure {
      refresh("Couldn’t paste. \(failure)")
    } else if submitted != revision {
      refresh("Pasted the earlier draft. Your changes are still here.")
    } else {
      reset()
      panel.orderOut(nil)
    }
  }

  private func reset() {
    revision += 1
    target = nil
    delivery = nil
    editor.string = ""
    editor.undoManager?.removeAllActions()
    refresh()
  }

  @objc private func clearDraft() {
    guard confirmDiscard(action: "Clear") else { return }
    reset()
    panel.makeFirstResponder(editor)
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    guard confirmDiscard(action: "Discard") else { return false }
    reset()
    return true
  }

  func confirmQuit() -> Bool {
    confirmDiscard(action: "Discard and Quit")
  }

  private func confirmDiscard(action: String) -> Bool {
    guard !pasting else {
      refresh("Wait for the paste to finish.")
      return false
    }
    guard !editor.string.isEmpty else { return true }
    let pending = revision
    let alert = NSAlert()
    alert.messageText = "Discard the scratchpad draft?"
    alert.informativeText = "Your edits will be lost."
    alert.addButton(withTitle: "Keep Editing")
    alert.addButton(withTitle: action).hasDestructiveAction = true
    return alert.runModal() == .alertSecondButtonReturn && pending == revision
  }
}
