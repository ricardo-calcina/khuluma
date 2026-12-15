import AppKit
import KhulumaCore
import SwiftUI

extension SettingsView {
  /// App-specific overrides live alongside the global delivery settings.
  @ViewBuilder private func appRulesCard(_ rules: [AppSettings.AppRule]) -> some View {
    details("App rules", summary: rules.isEmpty ? "None" : "\(rules.count)") {
      if rules.isEmpty {
        SettingsRow("No app rules",
                    note: "Add an app to change auto-send or spoken formatting for that app.",
                    first: true, stacked: true) {
          addAppDropdown(rules)
        }
      } else {
        ForEach(Array(rules.enumerated()), id: \.offset) { index, rule in
          ruleRow(rules, index: index, rule: rule, first: index == 0)
        }
        Rule().padding(.horizontal, 14)
        HStack(spacing: 12) {
          Spacer(minLength: 0)
          addAppDropdown(rules)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
      }
    }
  }

  private func ruleRow(_ rules: [AppSettings.AppRule], index: Int, rule: AppSettings.AppRule,
                       first: Bool) -> some View {
    SettingsRow(rule.name, icon: appIcon(rule.bundleID), first: first, stacked: true) {
      HStack(alignment: .bottom, spacing: 12) {
        ruleChoice("Auto-send", app: rule.name, value: rule.autosend,
                   global: model.config?.inline.autosend ?? false) { choice in
          updateRule(rules, at: index) { $0.autosend = choice }
        }
        ruleChoice("Spoken formatting", app: rule.name, value: rule.spokenFormatting,
                   global: model.config?.cleanup.spokenFormattingEnabled ?? false) { choice in
          updateRule(rules, at: index) { $0.spokenFormatting = choice }
        }
        Spacer(minLength: 0)
        Button { model.saveAppRules(rules.filter { $0.bundleID != rule.bundleID }) } label: {
          Image(systemName: "minus.circle")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .disabled(!model.editable)
        .accessibilityLabel("Remove rule for \(rule.name)")
      }
    }
  }

  private func ruleChoice(_ title: String, app: String, value: Bool?, global: Bool,
                          onChange: @escaping (Bool?) -> Void) -> some View {
    let inherited = global ? "Default (On)" : "Default (Off)"
    let selected = value.map { $0 ? "true" : "false" } ?? "default"
    return VStack(alignment: .leading, spacing: 4) {
      Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
      KhulumaDropdown(value.map { $0 ? "On" : "Off" } ?? inherited,
                      items: [.choice(inherited, "default"), .choice("On", "true"), .choice("Off", "false")],
                      selected: selected, expands: true, maxWidth: 135,
                      accessibilityLabel: "\(title) for \(app)",
                      onSelect: { onChange(Bool($0)) })
        .disabled(!model.editable)
    }
    .frame(maxWidth: 135, alignment: .leading)
  }

  private func addAppDropdown(_ rules: [AppSettings.AppRule]) -> some View {
    let apps = addableApps(rules)
    var items = apps.map { DropdownItem.action($0.name, tag: $0.bundleID) }
    if !items.isEmpty { items.append(.separator) }
    items.append(.action("Choose…", tag: "__choose__"))
    return KhulumaDropdown("Add App…", items: items, maxWidth: 170,
                           accessibilityLabel: "Add App",
                           onSelect: { _ in },
                           onAction: { pickApp(rules, tag: $0) })
      .disabled(!model.editable)
  }

  private func appIcon(_ bundleID: String) -> Image {
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
      return Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
    }
    return Image(systemName: "app.dashed")
  }

  /// New apps inherit both settings until a choice is changed.
  private func updateRule(_ rules: [AppSettings.AppRule], at index: Int,
                          _ change: (inout AppSettings.AppRule) -> Void) {
    var rules = rules
    guard index < rules.count else { return }
    change(&rules[index])
    model.saveAppRules(rules)
  }

  private func addableApps(_ rules: [AppSettings.AppRule]) -> [AppSettings.AppRule] {
    let listed = Set(rules.map { $0.bundleID.lowercased() })
    let own = Bundle.main.bundleIdentifier?.lowercased()
    return NSWorkspace.shared.runningApplications
      .filter { $0.activationPolicy == .regular && !$0.isTerminated }
      .compactMap { app -> AppSettings.AppRule? in
        guard let id = app.bundleIdentifier?.lowercased(), id != own, !listed.contains(id) else { return nil }
        return AppSettings.AppRule(bundleID: app.bundleIdentifier ?? "",
                                   name: app.localizedName ?? id)
      }
      .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }

  private func pickApp(_ rules: [AppSettings.AppRule], tag: String) {
    guard !tag.isEmpty else { return }
    if tag == "__choose__" { chooseApp(rules); return }
    guard let app = addableApps(rules).first(where: { $0.bundleID == tag }) else { return }
    model.saveAppRules(rules + [app])
  }

  private func chooseApp(_ rules: [AppSettings.AppRule]) {
    let panel = NSOpenPanel()
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.allowedContentTypes = [.applicationBundle]
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    guard panel.runModal() == .OK, let url = panel.url,
          let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return }
    let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
      ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
      ?? url.deletingPathExtension().lastPathComponent
    model.saveAppRules(rules + [AppSettings.AppRule(bundleID: id, name: name)])
  }

  private func pasteTargetNote(_ target: String) -> String? {
    switch target {
    case "t3":
      return "Experimental. Pin the T3 Code chat. Background send requires an empty, idle local chat and Auto-send. "
        + "Other apps return to the front and paste at the active cursor."
    case "locked":
      return "Background send needs Auto-send, the T3 CLI and an empty composer in an idle or completed local T3 Code thread. "
        + "Native fields only receive text. Busy or unavailable targets go to History."
    case "restore": return "Bring the starting app forward to paste."
    default: return nil
    }
  }

  var deliveryCard: some View {
    let rules = model.appRules
    let autosend = model.config?.inline.autosend ?? false
    let options = [("enter", "Return"), ("ctrl_j", "Control–J"), ("cmd_enter", "Command–Return")]
    let selected = model.config?.inline.sendMode ?? "enter"
    let keyTitle = options.first { $0.0 == selected }?.1 ?? "Return"
    return SettingsCard("Delivery") {
      SettingsRow("Auto-send", note: rules.contains { $0.autosend != nil }
                  ? "App rules can override Auto-send." : "Send after pasting.", first: true) {
        Toggle("Auto-send", isOn: setting("inline.autosend", autosend))
          .labelsHidden()
          .disabled(!model.editable)
      }
      if model.usesAutoSend {
        let ms = model.sendDelayDraft ?? max(DeliveryPlan.minimumSendGapMs, model.config?.inline.sendDelayMs ?? 300)
        SettingsRow("Send delay", note: "Wait after pasting.", child: true, stacked: true) {
          HStack(spacing: 8) {
            Slider(value: Binding(get: { Double(min(ms, 1000)) }, set: { value in
              model.sendDelayDraft = Int((value / 25).rounded()) * 25
              if !model.draggingSendDelay { model.commitSendDelay() }
            }), in: 150...1000, onEditingChanged: { dragging in
              model.draggingSendDelay = dragging
              if !dragging { model.commitSendDelay() }
            })
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Send delay")
            .accessibilityValue("\(ms) milliseconds")
            .accessibilityAdjustableAction { direction in
              let increment = direction == .increment ? 25 : -25
              let next = min(1000, max(150, ((ms + 12) / 25) * 25 + increment))
              if next != ms { model.save("inline.send_delay_ms", String(next)) }
            }
            Text("\(ms) ms").monospacedDigit().frame(minWidth: 62, alignment: .trailing)
            Button("Reset") { model.save("inline.send_delay_ms", "300") }
              .disabled(ms == 300)
              .help("Reset to 300 ms")
          }
          .disabled(!model.editable)
        }
      }
      let target = model.config?.inline.pasteTarget ?? "current"
      SettingsRow("Paste target", footnote: pasteTargetNote(target)) {
        let options = [("current", "Frontmost app"), ("restore", "Starting app"), ("locked", "Where I started"),
                       ("t3", "T3 or starting app")]
        KhulumaDropdown(options.first { $0.0 == target }?.1 ?? "Frontmost app",
                        items: options.map { .choice($0.1, $0.0) },
                        selected: target,
                        maxWidth: 165,
                        accessibilityLabel: "Paste target",
                        onSelect: { model.save("inline.paste_target", $0) })
          .disabled(!model.editable)
      }
      details("Send key and clipboard", summary: keyTitle) {
        SettingsRow("Send key", first: true) {
          KhulumaDropdown(keyTitle,
                          items: options.map { .choice($0.1, $0.0) },
                          selected: selected,
                          maxWidth: 150,
                          accessibilityLabel: "Send key",
                          onSelect: { model.save("inline.send_mode", $0) })
            .disabled(!model.editable)
        }
        // Disclosed: paste-only only changes what auto-send does.
        if model.usesAutoSend {
          SettingsRow("Paste without sending",
                      note: model.pasteOnlyModifier != .off ? pasteOnlyNote : nil,
                      child: true) {
            KhulumaDropdown(model.pasteOnlyModifier.title,
                            items: PasteOnlyModifier.allCases.map { .choice($0.title, $0.rawValue) },
                            selected: model.pasteOnlyModifier.rawValue,
                            maxWidth: 140,
                            accessibilityLabel: "Paste without sending",
                            onSelect: { tag in
                              guard let modifier = PasteOnlyModifier(rawValue: tag) else { return }
                              model.selectPasteOnlyModifier(modifier)
                            })
              .disabled(!model.editable)
              .help("Hold this key with your shortcut when you finish a take to paste it without sending.")
          }
        }
        SettingsRow("Restore clipboard after pasting",
                    note: "Keep your previous clipboard contents.") {
          Toggle("Restore clipboard after pasting",
                 isOn: setting("inline.restore_clipboard", model.config?.inline.restoreClipboard ?? false))
            .labelsHidden()
            .disabled(!model.editable)
        }
      }
      appRulesCard(rules)
    }
  }

  private var pasteOnlyNote: String {
    guard let shortcut = model.pasteOnlyShortcut else {
      return "Your shortcut already uses this key, or the combination is reserved. Choose another key."
    }
    return "Finish with \(shortcut.display) to paste without sending."
  }
}
