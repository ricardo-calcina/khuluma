import AppKit
import KhulumaCore
import SwiftUI

/// The History tab: a search field over the dictations on disk, grouped by
/// day. Rows expand on click; Copy puts the text back on the clipboard.
struct HistoryView: View {
  @ObservedObject var model: HistoryModel

  private var timeFormatter: DateFormatter {
    let fmt = DateFormatter()
    fmt.dateFormat = "HH:mm"
    return fmt
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        KhulumaSearchField(prompt: "Search dictations", text: $model.query,
                           accessibilityLabel: "Search dictations")
        if !model.availableModels.isEmpty {
          KhulumaDropdown(model.selectedModel ?? "All models",
                          items: [.choice("All models", "")] + model.availableModels.map { .choice($0, $0) },
                          selected: model.selectedModel ?? "",
                          maxWidth: 160,
                          accessibilityLabel: "Filter by model",
                          onSelect: { model.selectedModel = $0.isEmpty ? nil : $0 })
        }
      }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 10)
      if model.fileService != nil {
        HistoryFileImport(model: model)
          .padding(.horizontal, 20)
          .padding(.bottom, 10)
      }
      if model.filtered.isEmpty {
        Spacer()
        Text(emptyMessage)
          .font(.callout).foregroundStyle(.secondary)
        Spacer()
      } else {
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(model.days, id: \.title) { day in
              Ink.label(day.title)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, day.title == model.days.first?.title ? 2 : 14)
                .padding(.bottom, 6)
              ForEach(day.items) { item in
                row(item)
                Rule()
              }
            }
          }
          .padding(.horizontal, 20)
        }
      }
      Text(model.retentionDays <= 0 ? "Dictations are kept forever."
           : model.retentionDays == 1 ? "Dictations are kept for 1 day."
           : "Dictations are kept for \(model.retentionDays) days.")
        .font(.caption).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }
    .onAppear { model.reload() }
  }

  /// Why the filtered list is empty: no history, or which filters excluded it.
  /// The query is trimmed like `DictationHistory.filter`, so a whitespace-only
  /// query counts as no search.
  private var emptyMessage: String {
    if model.items.isEmpty { return "No dictations yet." }
    let trimmed = model.query.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmed.isEmpty, let selected = model.selectedModel {
      return "No \(selected) dictations match “\(trimmed)”."
    }
    if !trimmed.isEmpty { return "No dictations match “\(trimmed)”." }
    if let selected = model.selectedModel { return "No dictations from \(selected)." }
    return "No dictations yet."
  }

  private func row(_ item: DictationHistory.Item) -> some View {
    let comparing = item.rawDiffers && model.comparing.contains(item.id)
    return VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .center, spacing: 4) {
        Text("\(timeFormatter.string(from: item.date)) · \(item.app.isEmpty ? "-" : item.app) · \(WordCount.count(item.text)) words")
          .font(.caption).foregroundStyle(.secondary)
          .lineLimit(1).truncationMode(.tail)
        if let label = item.modelDisplayName {
          Text(label)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(width: pillWidth(label), alignment: .leading)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(Ink.track))
            .overlay(Capsule().strokeBorder(Ink.rule, lineWidth: 0.5))
        }
        if !item.delivered {
          Text(item.scratchpad ? "Scratchpad" : "Not pasted")
            .font(.caption).foregroundStyle(Ember.accent)
            .fixedSize()
        }
        Spacer(minLength: 8)
        if item.rawDiffers {
          if !comparing {
            Button(model.showingRaw.contains(item.id) ? "Cleaned" : "Raw") { toggle(&model.showingRaw, item.id) }
              .buttonStyle(.plain)
              .font(.caption)
              .foregroundStyle(Ember.accent)
              .help(model.showingRaw.contains(item.id) ? "Show the cleaned text" : "Show the raw transcript")
          }
          Button(comparing ? "Done" : "Compare") { toggle(&model.comparing, item.id) }
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(Ember.accent)
            .padding(.leading, 4)
            .accessibilityLabel(comparing ? "Close comparison" : "Compare raw and cleaned text")
        }
        if item.keptWAV != nil, model.transcribeAgain != nil {
          if model.transcribing.contains(item.id) {
            ProgressView().controlSize(.small)
              .frame(width: 22, height: 20)
              .accessibilityLabel("Transcribing again")
          } else {
            Button { model.transcribe(item) } label: { Image(systemName: "arrow.clockwise") }
              .buttonStyle(KhulumaIconButtonStyle())
              .help("Transcribe again from the kept recording")
              .accessibilityLabel("Transcribe again")
          }
        }
        Button { model.copy(item) } label: {
          Image(systemName: model.copiedID == item.id ? "checkmark" : "doc.on.doc")
        }
        .buttonStyle(KhulumaIconButtonStyle())
        .help("Copy cleaned text")
        .accessibilityLabel("Copy dictation")
      }
      if comparing {
        HistoryComparison(raw: item.raw, cleaned: item.text)
      } else {
        Text(model.showingRaw.contains(item.id) ? item.raw : item.text)
          .font(.callout)
          .foregroundStyle(model.showingRaw.contains(item.id) ? .secondary : .primary)
          .lineLimit(model.expanded.contains(item.id) ? nil : 3)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      if let message = model.rowMessages[item.id] {
        Text(message).font(.caption).foregroundStyle(Ember.accent)
      }
    }
    .padding(.vertical, 7)
    .contentShape(Rectangle())
    .onTapGesture { if !comparing { toggle(&model.expanded, item.id) } }
  }

  /// Exact label width capped at 148 pt (160 pt with capsule padding), matching
  /// `KhulumaDropdown.titleWidth`: short badges hug tightly without creating an
  /// empty gap before "Not pasted", while long custom folder names truncate.
  private func pillWidth(_ label: String) -> CGFloat {
    let font = NSFont.systemFont(ofSize: 10, weight: .medium)
    let measured = (label as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + 1
    return min(measured, 148)
  }

  private func toggle(_ set: inout Set<String>, _ id: String) {
    if set.contains(id) { set.remove(id) } else { set.insert(id) }
  }
}

private struct HistoryComparison: View {
  let raw: String
  let cleaned: String

  var body: some View {
    let diff = HistoryDiff(raw: raw, cleaned: cleaned)
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .top, spacing: 12) {
        column(raw, changes: diff?.removed, original: true)
        column(cleaned, changes: diff?.added, original: false)
      }
      if let diff {
        if diff.removed.isEmpty && diff.added.isEmpty {
          Text("Only spacing or line breaks changed.")
        }
      } else {
        Text("This dictation is too long for word highlighting.")
      }
    }
    .font(.caption)
    .foregroundStyle(.secondary)
  }

  private func column(_ text: String, changes: [Substring]?, original: Bool) -> some View {
    var value = AttributedString(text)
    for word in changes ?? [] {
      guard let range = Range(word.startIndex..<word.endIndex, in: value) else { continue }
      value[range].backgroundColor = Color.primary.opacity(0.10)
      if original {
        value[range].strikethroughStyle = .single
      } else {
        value[range].underlineStyle = .single
      }
    }
    return VStack(alignment: .leading, spacing: 5) {
      HStack {
        Text(original ? "Raw" : "Cleaned").fontWeight(.medium)
        if let count = changes?.count, count > 0 {
          Text(original ? "\(count) removed" : "\(count) added")
        }
      }
      Text(value)
        .font(.callout)
        .foregroundStyle(.primary)
        .textSelection(.enabled)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(10)
    .background(Ink.track, in: RoundedRectangle(cornerRadius: 8))
  }
}
