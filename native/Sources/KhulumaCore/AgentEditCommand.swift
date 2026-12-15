import Foundation

/// A narrow CLI surface over the same locked writers as Settings and Vocabulary.
public enum AgentEditCommand {
  private typealias Invalid = SettingsStore.InvalidSetting

  public static func run(_ args: [String]) throws -> String {
    let environment = ProcessInfo.processInfo.environment
    let home = FileManager.default.homeDirectoryForCurrentUser
    if let issue = AppRuntimePaths.isolationIssue(environment: environment, home: home) {
      throw DataFiles.Failure(issue)
    }
    let defaults = AppRuntimePaths.isolated ? AppRuntimePaths.defaults
      : UserDefaults(suiteName: "com.ricardo-nth.khuluma")
    guard let defaults else { throw Invalid("Cannot open Khuluma preferences.") }
    return try run(args, folder: AppRuntimePaths.support, defaults: defaults)
  }

  /// Called after a successful command to decide whether to notify the app.
  public static func mutation(_ args: [String]) -> Bool {
    let command = args.filter { $0 != "--json" }.prefix(2)
    return command == ["settings", "set"] || command == ["vocab", "add"]
  }

  static func run(_ args: [String], folder: URL, defaults: UserDefaults? = nil) throws -> String {
    var fields = args
    let json = fields.contains("--json")
    if let index = fields.firstIndex(of: "--json") { fields.remove(at: index) }
    let brand = fields.last == "--brand"
    if brand { fields.removeLast() }
    guard !fields.contains(where: { $0.hasPrefix("--") }) else {
      throw Invalid("Unknown or misplaced option.")
    }
    switch (fields.first, fields.dropFirst().first, fields.count, brand) {
    case ("settings", "find", _, false):
      return try find(fields.dropFirst(2).joined(separator: " "), folder: folder, defaults: defaults, json: json)
    case ("settings", "preview", 4, false), ("settings", "list", 2, false), ("settings", "get", 3, false), ("settings", "set", 4, false):
      return try settings(fields, folder: folder, defaults: defaults, json: json)
    case ("vocab", "list", 2, false), ("vocab", "add", 4, _):
      return try vocabulary(fields, folder: folder, brand: brand, json: json)
    default:
      throw Invalid("Use settings find [WORDS], list, get KEY, preview KEY VALUE or set KEY VALUE, or vocab list or add HEARD WRITE [--brand].")
    }
  }

  private static func readSettings(_ folder: URL) throws -> AppSettings {
    var store = SettingsStore(folder: folder)
    store.readOnly = true
    let loaded = store.load()
    guard loaded.status.error == nil else {
      throw Invalid("Cannot read settings.json. Check the file before continuing.")
    }
    return loaded.settings
  }

  /// Only explicitly listed scalar values are visible or writable. Never serialize
  /// the full document, which can include personal paths and unknown keys.
  private static func values(_ s: AppSettings, defaults: UserDefaults?) -> [String: Any] {
    let level = CleanupLevel(enabled: s.cleanup.enabled, repeatsLevel: String(s.cleanup.repeatsLevel))
    var result: [String: Any] = [
      "inline.restore_clipboard": s.inline.restoreClipboard,
      "transcription.language": s.transcription.language,
      "audio.sounds.enabled": s.sounds.enabled,
      "history.typing_wpm": s.history.typingWpm,
      "cleanup.level": level?.rawValue ?? "custom",
      "cleanup.enabled": s.cleanup.enabled,
      "cleanup.spoken_formatting": s.cleanup.spokenFormatting,
      "cleanup.repeats_level": s.cleanup.repeatsLevel,
      "cleanup.british_spelling": s.cleanup.britishSpelling,
      "cleanup.vocabulary": s.cleanup.vocabulary,
      "hud.position": s.hud.position.rawValue,
      "hud.style": s.hud.style.rawValue,
      "hud.border": s.hud.border.rawValue,
      "hud.border_colour": s.hud.borderColour,
      "hud.palette": s.hud.palette.rawValue,
      "hud.show_timer": s.hud.showTimer,
      "hud.holiday_themes": s.hud.holidayThemes,
      "hud.cancel_style": s.hud.cancelStyle.rawValue,
      "hud.no_speech_style": s.hud.noSpeechStyle.rawValue,
      "hud.transcribing_style": s.hud.transcribingStyle.rawValue,
      "hud.transcribing_casing": s.hud.transcribingCasing.rawValue,
    ]
    for event in AppSettings.soundEvents {
      result["audio.sounds.\(event).enabled"] = s.sounds.sound(event).enabled
    }
    for topic in SettingTopic.all {
      if let pref = topic.preference, let key = topic.key {
        result[key] = defaults?.bool(forKey: pref) ?? false
      }
    }
    return result
  }

  private static func find(_ query: String, folder: URL, defaults: UserDefaults?, json: Bool) throws -> String {
    let current = values(try readSettings(folder), defaults: defaults)
    let topics = SettingTopic.find(query, includeHelperOnly: true)
    let rows: [[String: Any]] = topics.map { topic in
      var item: [String: Any] = ["title": topic.title, "page": topic.page, "section": topic.card,
                                 "hint": topic.hint, "writable": topic.key != nil]
      item["disclosure"] = topic.disclosure
      if let key = topic.key {
        item["key"] = key
        item["value"] = current[key]
        item["choices"] = topic.choices
      }
      return item
    }
    if json {
      return String(decoding: try JSONSerialization.data(withJSONObject: rows, options: .sortedKeys), as: UTF8.self)
    }
    if topics.isEmpty { return "No settings found. Try fewer words." }
    return topics.map { topic in
      let path = [topic.page, topic.card, topic.disclosure, topic.title].compactMap { $0 }
        .reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }.joined(separator: " → ")
      var line = path + "  (in app)"
      if let key = topic.key, let value = current[key] {
        line = path + "  " + key + " = " + String(describing: value)
        if !topic.choices.isEmpty { line += "  [" + topic.choices.joined(separator: ", ") + "]" }
      }
      return topic.hint.isEmpty ? line : line + "\n  " + topic.hint
    }.joined(separator: "\n")
  }

  private static func settings(_ fields: [String], folder: URL, defaults: UserDefaults?, json: Bool) throws -> String {
    var saved = try readSettings(folder)
    var result = values(saved, defaults: defaults)
    if fields.count >= 3 {
      let key = fields[2]
      guard result[key] != nil, let topic = SettingTopic.all.first(where: { $0.key == key }) else {
        throw Invalid("Unsupported setting. Use settings find to locate the control.")
      }
      if fields.count == 4 {
        // Some cleanup controls use a shorter key inside the app.
        let storeKey: String
        switch key {
        case "cleanup.level", "cleanup.enabled", "cleanup.spoken_formatting", "cleanup.repeats_level":
          storeKey = "clean." + key.dropFirst("cleanup.".count)
        default: storeKey = key
        }
        let preview = fields[1] == "preview"
        if let pref = topic.preference {
          guard let defaults, let value = Bool(fields[3]) else { throw Invalid("Use true or false.") }
          if !preview {
            defaults.set(value, forKey: pref)
            guard defaults.synchronize(), defaults.bool(forKey: pref) == value else {
              throw Invalid("Could not verify the preference. Check Settings.")
            }
          }
          result[key] = value
        } else {
          if preview {
            let apply = try SettingsStore.validate(storeKey, fields[3], directoryExists: { _ in false }, home: "")
            apply(&saved)
          } else {
            saved = try SettingsStore(folder: folder).set(storeKey, value: fields[3])
          }
          result = values(saved, defaults: defaults)
        }
      }
      // Presets also change enabled and repeat level. Show both effects in previews.
      let related = ["cleanup.level", "cleanup.enabled", "cleanup.repeats_level"]
      result = result.filter { $0.key == key || (fields[1] == "preview" && related.contains(key) && related.contains($0.key)) }
    }
    if json {
      let data = try JSONSerialization.data(withJSONObject: result, options: .sortedKeys)
      return String(decoding: data, as: UTF8.self)
    }
    return result.sorted { $0.key < $1.key }.map { "\($0.key) = \($0.value)" }.joined(separator: "\n")
  }

  private struct Rules: Encodable {
    let fillers: [String]
    let brands: [VocabularySheet.Correction]
    let words: [VocabularySheet.Correction]
  }

  private static func vocabulary(_ fields: [String], folder: URL, brand: Bool, json: Bool) throws -> String {
    let store = VocabularyStore(root: folder)
    guard var snapshot = try? store.show() else {
      throw Invalid("Cannot read vocabulary. Review the document in Khuluma.")
    }
    let sheet = snapshot.document
    if fields[1] == "list" {
      if json {
        let rules = Rules(fillers: sheet.fillers, brands: sheet.brands, words: sheet.words)
        return String(decoding: try JSONEncoder().encode(rules), as: UTF8.self)
      }
      let rows = sheet.fillers.map { "filler\t\($0)" }
        + sheet.brands.map { "brand\t\($0.heard) → \($0.write)" }
        + sheet.words.map { "word\t\($0.heard) → \($0.write)" }
      return rows.isEmpty ? "No vocabulary rules." : rows.joined(separator: "\n")
    }

    let row = VocabularySheet.Row(heard: fields[2], write: fields[3])
    let section: VocabularySheet.Section = brand ? .brands : .words
    let draft = try sheet.upserting(row, in: section, replacing: nil).validated()
    if draft.examples != nil {
      let cleanup = CleanupSettings(app: try readSettings(folder), configDir: folder.path)
      guard TextPipeline(settings: cleanup).failingExamples(draft).isEmpty else {
        throw Invalid("Vocabulary examples failed. Review this change in Khuluma before saving.")
      }
    }
    guard let added = (brand ? draft.brands : draft.words).last else {
      throw Invalid("Missing vocabulary correction.")
    }
    snapshot.document = draft
    _ = try store.save(snapshot)
    if json {
      let result = ["section": brand ? "brands" : "words", "heard": added.heard, "write": added.write]
      return String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
    }
    return "Added to \(section.rawValue)\t\(added.heard) → \(added.write)"
  }
}
