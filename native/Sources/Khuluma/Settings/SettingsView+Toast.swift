import AppKit
import KhulumaCore
import SwiftUI

extension SettingsView {
  var showsToast: Bool { model.recording || model.message != nil || model.saving }

  /// A save that failed is the only toast that takes clicks: it stays until
  /// it is dismissed or the setting it complained about reads right.
  private var showingError: Bool {
    !model.recording && !model.saving && model.message != nil && model.failed
  }

  /// Recording, saving and save feedback, floating at the foot of the page.
  /// Only an error takes clicks; a confirmation never blocks the page behind
  /// it, and its own text clears after a moment.
  @ViewBuilder var toast: some View {
    if showsToast {
      HStack(spacing: 7) {
        if model.recording {
          Image(systemName: "mic.fill").font(.system(size: 11, weight: .semibold))
          toastLine("Dictation controls are available when dictation finishes.")
        } else if model.saving {
          ProgressView()
          Text("Saving…")
        } else if let message = model.message {
          Image(systemName: showingError ? "exclamationmark.triangle" : "checkmark.circle")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(showingError ? Ember.accentText : ThemeColor.secondary)
          // An error keeps room for its Dismiss button, which never shrinks,
          // and stays inside the card margins at 560 pt.
          toastLine(message, cap: showingError ? 255 : 330)
          if showingError {
            Button("Dismiss") { model.clearStatusMessage() }
              .buttonStyle(.plain)
              .foregroundStyle(Ember.accentText)
              .fontWeight(.semibold)
              .fixedSize()
              .accessibilityLabel("Dismiss the error")
          }
        }
      }
      .font(.system(size: 12))
      .foregroundStyle(showingError ? Color.primary : Color.secondary)
      .padding(.leading, 12)
      .padding(.trailing, showingError ? 10 : 12)
      .padding(.vertical, 6)
      .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Surface.toast))
      .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
        .strokeBorder(Surface.controlBorder, lineWidth: 0.5))
      .shadow(color: .black.opacity(0.16), radius: 6, y: 3)
      .padding(.bottom, 14)
      .allowsHitTesting(showingError)
      .transition(.opacity.combined(with: .move(edge: .bottom)))
    }
  }

  /// The toast hugs its line, and a long error wraps to two lines at most.
  private func toastLine(_ text: String, cap: CGFloat = 330) -> some View {
    Text(text)
      .lineLimit(2)
      .multilineTextAlignment(.leading)
      .fixedSize(horizontal: false, vertical: true)
      .frame(width: Self.toastWidth(text, cap: cap), alignment: .leading)
  }

  /// The line's own width, capped so a toast never spans the page.
  private static func toastWidth(_ text: String, cap: CGFloat) -> CGFloat {
    let measured = (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width
    return min(measured.rounded(.up) + 2, cap)
  }
}
