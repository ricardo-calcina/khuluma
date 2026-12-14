import AppKit
import SwiftUI

/// Plain text keeps code punctuation intact. The session owns one take,
/// including its selection and undo history. No previous recording's text
/// is reachable by pressing Command-Z in a new editor.
struct PromptEditor: NSViewRepresentable {
  @ObservedObject var lab: LabSession

  func makeCoordinator() -> Coordinator { Coordinator(lab) }

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSTextView.scrollableTextView()
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    scroll.hasHorizontalScroller = false
    scroll.autohidesScrollers = true
    guard let editor = scroll.documentView as? NSTextView else { return scroll }
    editor.isRichText = false
    editor.drawsBackground = false
    editor.allowsUndo = true
    editor.importsGraphics = false
    editor.isAutomaticSpellingCorrectionEnabled = false
    editor.isAutomaticTextReplacementEnabled = false
    editor.isAutomaticLinkDetectionEnabled = false
    editor.isAutomaticDataDetectionEnabled = false
    editor.isContinuousSpellCheckingEnabled = false
    editor.isGrammarCheckingEnabled = false
    editor.isAutomaticQuoteSubstitutionEnabled = false
    editor.isAutomaticDashSubstitutionEnabled = false
    editor.smartInsertDeleteEnabled = false
    if #available(macOS 15.0, *) { editor.writingToolsBehavior = .none }
    editor.font = .systemFont(ofSize: 17)
    editor.textColor = .textColor
    editor.textContainerInset = NSSize(width: 0, height: 3)
    editor.textContainer?.lineFragmentPadding = 0
    editor.textContainer?.widthTracksTextView = true
    editor.isHorizontallyResizable = false
    editor.isVerticallyResizable = true
    editor.autoresizingMask = .width
    let style = NSMutableParagraphStyle()
    style.lineSpacing = 5
    editor.defaultParagraphStyle = style
    editor.typingAttributes = [.font: NSFont.systemFont(ofSize: 17), .paragraphStyle: style,
                               .foregroundColor: NSColor.textColor]
    editor.setAccessibilityLabel("Editable prompt. Copy includes everything in this field.")
    editor.delegate = context.coordinator
    return scroll
  }

  func updateNSView(_ view: NSScrollView, context: Context) {
    guard let editor = view.documentView as? NSTextView else { return }
    editor.isEditable = lab.idle
    let coordinator = context.coordinator
    coordinator.writing = true
    defer { coordinator.writing = false }
    let current = editor.string.utf16.elementsEqual(lab.text.utf16)
    if let request = lab.focus, coordinator.lastFocus != request.id, current {
      coordinator.lastFocus = request.id
      editor.window?.makeFirstResponder(editor)
      editor.setSelectedRange(request.range)
      editor.scrollRangeToVisible(request.range)
    }
    guard !current else { return }
    let prior = editor.string
    let appending = !prior.isEmpty && lab.text.hasPrefix(prior)
    let selection = editor.selectedRange()
    editor.breakUndoCoalescing()
    coordinator.undo.removeAllActions()
    editor.string = lab.text
    let length = editor.string.utf16.count
    let index = appending ? length : min(length, selection.location)
    editor.setSelectedRange(NSRange(location: index, length: 0))
    if appending { editor.scrollToEndOfDocument(nil) }
  }

  @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
    weak var lab: LabSession?
    let undo = UndoManager()
    var writing = false
    var lastFocus: UUID?
    init(_ lab: LabSession) { self.lab = lab }

    func undoManager(for view: NSTextView) -> UndoManager? { undo }

    func textDidChange(_ notification: Notification) {
      guard !writing, let editor = notification.object as? NSTextView else { return }
      lab?.text = editor.string
    }

    func textViewDidChangeSelection(_ notification: Notification) {
      guard !writing, let editor = notification.object as? NSTextView else { return }
      lab?.selectWords(editor.selectedRange())
    }
  }

  static func dismantleNSView(_ view: NSScrollView, coordinator: Coordinator) {
    (view.documentView as? NSTextView)?.delegate = nil
    coordinator.undo.removeAllActions()
  }
}
