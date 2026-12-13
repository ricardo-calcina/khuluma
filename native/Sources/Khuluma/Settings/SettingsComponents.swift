import KhulumaCore
import SwiftUI

extension SettingsView {
  /// Keep the label and current choice visible when secondary controls are closed.
  private struct SettingsDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
      VStack(spacing: 0) {
        Rule().padding(.horizontal, 14)
        Button { configuration.isExpanded.toggle() } label: {
          HStack(spacing: 8) {
            configuration.label
            Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(.secondary)
              .frame(width: 12)
              .accessibilityHidden(true)
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 10)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")
        if configuration.isExpanded {
          Rule().padding(.horizontal, 14)
          VStack(spacing: 0) { configuration.content }
            .background(Surface.well.opacity(0.6))
        }
      }
    }
  }

  func details<Content: View>(_ title: String, summary: String = "",
                                      @ViewBuilder content: @escaping () -> Content) -> some View {
    DisclosureGroup(isExpanded: Binding(
      get: { model.openDetails.contains(title) },
      set: { if $0 { model.openDetails.insert(title) } else { model.openDetails.remove(title) } }
    ), content: content) {
      Text(title).font(.system(size: 15)).fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
      if !summary.isEmpty {
        Text(summary).font(.system(size: 13)).foregroundStyle(.secondary)
          .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
      }
    }
    .disclosureGroupStyle(SettingsDisclosureStyle())
    .id(title)
  }

  func setting(_ key: String, _ value: Bool) -> Binding<Bool> {
    Binding(get: { value }, set: { model.save(key, $0 ? "true" : "false") })
  }
}

/// A titled card: a sentence-case heading on the well surface over a grouped
/// body, with a hairline between rows.
struct SettingsCard<Content: View>: View {
  let title: String
  @ViewBuilder let content: Content

  init(_ title: String, @ViewBuilder content: () -> Content) {
    self.title = title
    self.content = content()
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    VStack(spacing: 0) {
      Text(title)
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Surface.well)
        .accessibilityAddTraits(.isHeader)
      VStack(spacing: 0) { content }
    }
    .clipShape(shape)
    .overlay(shape.strokeBorder(Ink.rule, lineWidth: 0.5))
    .padding(.top, 11)
    .id(title)
  }
}

/// One row of a card: title and optional note, the control on the right, or
/// under them when `stacked`, plus an optional footnote under both.
struct SettingsRow<Control: View>: View {
  let title: String
  /// A 16 pt image before the title (app icons in the rules list).
  var icon: Image?
  var note: String?
  /// A note under the whole row, for text too long beside the control.
  var footnote: String?
  /// The first row of its card: no hairline above it.
  var first = false
  /// A disclosed dependent row: indented, on the card's well tint.
  var child = false
  /// Puts the control under the title at full width, so three or four
  /// choices never squeeze a row at the 560-point window width.
  var stacked = false
  /// A row that needs attention: a warning symbol and a semibold title.
  var warning = false
  @ViewBuilder let control: Control

  init(_ title: String, icon: Image? = nil, note: String? = nil, footnote: String? = nil,
       first: Bool = false, child: Bool = false, stacked: Bool = false, warning: Bool = false,
       @ViewBuilder control: () -> Control) {
    self.title = title
    self.icon = icon
    self.note = note
    self.footnote = footnote
    self.first = first
    self.child = child
    self.stacked = stacked
    self.warning = warning
    self.control = control()
  }

  private var hasText: Bool { !title.isEmpty || note != nil }

  var body: some View {
    VStack(spacing: 0) {
      if !first { Rule().padding(.horizontal, 14) }
      VStack(alignment: .leading, spacing: 0) {
        if stacked {
          VStack(alignment: .leading, spacing: 7) {
            if hasText { text }
            control.frame(maxWidth: .infinity, alignment: .leading)
          }
        } else {
          HStack(alignment: .center, spacing: 6) {
            text
            Spacer(minLength: 2)
            control
          }
        }
        if let footnote {
          Text(footnote).font(.system(size: 12)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 5)
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 8)
      .background(child ? Surface.well.opacity(0.6) : ThemeColor.clear)
    }
  }

  @ViewBuilder private var text: some View {
    VStack(alignment: .leading, spacing: 2) {
      if !title.isEmpty {
        HStack(spacing: 7) {
          icon?.resizable().aspectRatio(contentMode: .fit).frame(width: 16, height: 16)
          if warning {
            Image(systemName: "exclamationmark.triangle")
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(Ember.accentText)
          }
          // Long titles wrap: a fixed width would push the row past the page,
          // squashing the sidebar's icons.
          Text(title)
            .font(.system(size: 15, weight: warning ? .semibold : .regular))
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      if let note {
        Text(note).font(.system(size: 12)).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(.leading, child ? 12 : 0)
  }
}
