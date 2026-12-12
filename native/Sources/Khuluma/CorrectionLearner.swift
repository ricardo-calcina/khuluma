import ApplicationServices
import Foundation
import KhulumaCore
import SwiftUI

/// One short-lived observation. Only selection and length are read before
/// delivery. No AXValue, selected text, clipboard or keyboard events.
final class CorrectionLearner {
  private static let lock = NSLock()
  private static var generation = 0
  private let token: Int
  private let app: AXUIElement
  private let field: AXUIElement
  private var window: CorrectionWindow
  private let deadline = ContinuousClock.now + .seconds(15)
  private var verified = false
  private var candidate: VocabularySheet.Correction?
  private var since = ContinuousClock.now

  private init(app: AXUIElement, field: AXUIElement, window: CorrectionWindow, token: Int) {
    self.app = app
    self.field = field
    self.window = window
    self.token = token
  }

  static func cancel(clearSuggestions: Bool = false) {
    lock.withLock { generation &+= 1 }
    if clearSuggestions {
      DispatchQueue.main.async { CorrectionSuggestions.shared.rules = [] }
    }
  }

  static func prepare(text: String, pid: Int32?) -> CorrectionLearner? {
    let token = lock.withLock { generation }
    guard let pid, pid > 0, pid != getpid(), AXIsProcessTrusted(),
          (1...2000).contains(text.utf16.count) else { return nil }
    let app = AXUIElementCreateApplication(pid)
    guard AXUIElementSetMessagingTimeout(app, 0.1) == .success,
          let field = focused(app), let state = position(field),
          let window = CorrectionWindow(text: text, count: state.count, selection: state.selection)
    else { return nil }
    return CorrectionLearner(app: app, field: field, window: window, token: token)
  }

  func start() {
    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(250)) {
      self.sample()
    }
  }

  private var active: Bool {
    ContinuousClock.now < deadline && Self.lock.withLock { token == Self.generation }
  }

  private func sample() {
    guard active, let current = Self.focused(app), CFEqual(current, field),
          let state = Self.position(current),
          var range = window.range(count: state.count, selection: state.selection, verifyingPaste: !verified)
    else { return }
    guard range.length > 0 else { start(); return }
    guard active, let parameter = AXValueCreate(.cfRange, &range) else { return }
    var value: CFTypeRef?
    guard AXUIElementCopyParameterizedAttributeValue(
      current, kAXStringForRangeParameterizedAttribute as CFString, parameter, &value
    ) == .success, let text = value as? String, text.utf16.count == range.length else { return }

    if !verified {
      guard text.utf16.elementsEqual(window.original.utf16) else { return }
      verified = true
    } else {
      let rule = window.suggestion(for: text)
      if rule != candidate {
        candidate = rule
        since = .now
      } else if let rule, ContinuousClock.now - since >= .seconds(1) {
        DispatchQueue.main.async {
          guard self.active else { return }
          CorrectionSuggestions.shared.offer(rule)
        }
        return
      }
    }
    start()
  }

  private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
    return result
  }

  private static func focused(_ app: AXUIElement) -> AXUIElement? {
    guard attribute(app, kAXFrontmostAttribute) as? Bool == true,
          let element = attribute(app, kAXFocusedUIElementAttribute),
          CFGetTypeID(element) == AXUIElementGetTypeID() else { return nil }
    let field = element as! AXUIElement
    guard AXUIElementSetMessagingTimeout(field, 0.03) == .success,
          let role = attribute(field, kAXRoleAttribute) as? String,
          role == kAXTextAreaRole || role == kAXTextFieldRole else { return nil }
    var subrole: CFTypeRef?
    switch AXUIElementCopyAttributeValue(field, kAXSubroleAttribute as CFString, &subrole) {
    case .success:
      guard let name = subrole as? String, name != kAXSecureTextFieldSubrole else { return nil }
    case .attributeUnsupported, .noValue: break
    default: return nil
    }
    return field
  }

  private static func position(_ field: AXUIElement) -> (count: Int, selection: CFRange)? {
    var range = CFRange()
    guard let count = attribute(field, kAXNumberOfCharactersAttribute) as? Int,
          let value = attribute(field, kAXSelectedTextRangeAttribute),
          CFGetTypeID(value) == AXValueGetTypeID(),
          AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
    return (count, range)
  }
}

@MainActor private final class CorrectionSuggestions: ObservableObject {
  static let shared = CorrectionSuggestions()
  @Published var rules: [VocabularySheet.Correction] = []

  func offer(_ rule: VocabularySheet.Correction) {
    rules = [rule] + rules.filter { $0.heard != rule.heard }.prefix(4)
  }
}

struct CorrectionSuggestionsView: View {
  @ObservedObject var model: VocabularyModel
  @ObservedObject private var suggestions = CorrectionSuggestions.shared

  var body: some View {
    if let rule = suggestions.rules.first {
      HStack {
        Text("Recent correction").foregroundStyle(.secondary)
        Text("“\(rule.heard)” → “\(rule.write)”").lineLimit(1).help("\(rule.heard) → \(rule.write)")
        Spacer(minLength: 4)
        Button("Add to draft") {
          model.addRule(rule)
          if !model.failed { dismiss(rule) }
        }
        .disabled(!model.canEdit || model.editing != nil)
        .help("Add to Other words. Save Changes to apply it.")
        Button("Dismiss") { dismiss(rule) }.buttonStyle(.borderless)
      }
      .font(.callout)
      .padding(.vertical, 6)
    }
  }

  private func dismiss(_ rule: VocabularySheet.Correction) {
    suggestions.rules.removeAll { $0 == rule }
  }
}
