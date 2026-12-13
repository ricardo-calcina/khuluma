import KhulumaCore
import SwiftUI

struct SnippetsSettingsView: View {
  let preview: Bool
  @StateObject private var model = SnippetsModel()

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Say “insert” and a trigger on their own, like “insert my signature”. Khuluma pastes the saved text exactly, with Auto-send off.")
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
      VStack(spacing: 0) {
        HStack {
          // The same type as a SettingsCard heading and its rows.
          Text("Saved on this Mac").font(.system(size: 15, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
          Spacer()
          Button { model.edit(nil) } label: { Label("Add snippet", systemImage: "plus") }
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
        .background(Surface.well)
        if model.entries.isEmpty && model.error == nil {
          Text("Add a signature, address or reply to get started.")
            .foregroundStyle(.secondary).padding(14)
        }
        ForEach(model.entries, id: \.trigger) { entry in
          if entry != model.entries.first { Rule().padding(.horizontal, 14) }
          HStack {
            VStack(alignment: .leading, spacing: 4) {
              Text("Insert \(entry.trigger)").font(.system(size: 15))
              Text(verbatim: entry.body).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Edit") { model.edit(entry) }
              .accessibilityLabel("Edit \(entry.trigger)")
            Button(role: .destructive) { model.deleting = entry } label: {
              Image(systemName: "trash")
            }
            .accessibilityLabel("Delete \(entry.trigger)")
          }
          .padding(.horizontal, 14).padding(.vertical, 10)
        }
      }
      .clipShape(shape)
      .overlay(shape.strokeBorder(Ink.rule, lineWidth: 0.5))
      if let error = model.error {
        Text(error).foregroundStyle(Ember.red)
        Button("Reload") { model.load(preview: preview) }
      }
    }
    .padding(.top, 12)
    .onAppear { model.load(preview: preview) }
    .sheet(isPresented: $model.editing) { editor }
    .alert("Delete snippet?", isPresented: Binding(
      get: { model.deleting != nil }, set: { if !$0 { model.deleting = nil } }
    ), presenting: model.deleting) { entry in
      Button("Cancel", role: .cancel) {}
      Button("Delete", role: .destructive) { model.save(model.entries.filter { $0 != entry }) }
    } message: { entry in
      Text("This removes the text for “insert \(entry.trigger)” from this Mac.")
    }
  }

  private var editor: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(model.original == nil ? "Add snippet" : "Edit snippet").font(.headline)
      HStack {
        Text("Insert")
        TextField("Trigger, e.g. my signature", text: $model.trigger)
      }
      Text("Text to paste").fontWeight(.medium)
      TextEditor(text: $model.body)
        .accessibilityLabel("Text to paste")
        .scrollContentBackground(.hidden)
        .padding(6).frame(height: 144)
        .background(Surface.well, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Ink.rule))
      if let error = model.error { Text(error).foregroundStyle(Ember.red) }
      HStack {
        Spacer()
        Button("Cancel") { model.editing = false; model.load(preview: preview) }
          .keyboardShortcut(.cancelAction)
        Button("Save") { model.saveDraft() }
          .keyboardShortcut(.defaultAction)
      }
    }
    .padding(20).frame(width: 400)
    .background(Surface.canvas)
    .interactiveDismissDisabled()
  }
}

@MainActor private final class SnippetsModel: ObservableObject {
  @Published var entries: [VoiceSnippet] = []
  @Published var editing = false
  @Published var deleting: VoiceSnippet?
  @Published var trigger = ""
  @Published var body = ""
  @Published var error: String?
  private(set) var original: VoiceSnippet?
  private var store: SnippetStore?

  func load(preview: Bool) {
    store = preview ? nil : SnippetStore()
    error = nil
    do {
      if let store { entries = try store.load() }
    } catch { self.error = error.localizedDescription }
  }

  func edit(_ entry: VoiceSnippet?) {
    original = entry
    trigger = entry?.trigger ?? ""
    body = entry?.body ?? ""
    error = nil
    editing = true
  }

  func saveDraft() {
    let draft = VoiceSnippet(trigger: trigger, body: body)
    var updated = entries
    if let original, let index = entries.firstIndex(of: original) {
      updated[index] = draft
    } else {
      updated.append(draft)
    }
    save(updated)
  }

  func save(_ updated: [VoiceSnippet]) {
    do {
      if let store {
        try store.save(updated, replacing: entries)
      } else {
        try SnippetStore.validate(updated)
      }
      entries = updated
      error = nil
      editing = false
    } catch { self.error = error.localizedDescription }
  }
}
