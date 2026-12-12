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
    return try run(args, folder: AppRuntimePaths.support)
  }

  /// Called after a successful command to decide whether to notify the app.
  public static func mutation(_ args: [String]) -> Bool {
    let command = args.filter { $0 != "--json" }.prefix(2)
    return command == ["settings", "set"] || command == ["vocab", "add"]
  }

  static func run(_ args: [String], folder: URL) throws -> String {
    var fields = args
    let json = fields.contains("--json")
    if let index = fields.firstIndex(of: "--json") { fields.remove(at: index) }
    let brand = fields.last == "--brand"
    if brand { fields.removeLast() }
    guard !fields.contains(where: { $0.hasPrefix("--") }) else {
      throw Invalid("Unknown or misplaced option.")
    }
    switch (fields.first, fields.dropFirst().first, fields.count, brand) {
    case ("settings", "list", 2, false), ("settings", "get", 3, false), ("settings", "set", 4, false):
      return try settings(fields, folder: folder, json: json)
    case ("vocab", "list", 2, false), ("vocab", "add", 4, _):
      return try vocabulary(fields, folder: folder, brand: brand, json: json)
    default:
      throw Invalid("Use settings list, get KEY or set KEY VALUE, or vocab list or add HEARD WRITE [--brand].")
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
  private static func values(_ s: AppSettings) -> [String: Any] {
    let level = CleanupLevel(enabled: s.cleanup.enabled, repeatsLevel: String(s.cleanup.repeatsLevel))
    return [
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
      "hud.palette": s.hud.palette.rawValue,
      "hud.show_timer": s.hud.showTimer,
      "hud.cancel_style": s.hud.cancelStyle.rawValue,
      "hud.no_speech_style": s.hud.noSpeechStyle.rawValue,
      "hud.transcribing_casing": s.hud.transcribingCasing.rawValue,
    ]
  }

  private static func settings(_ fields: [String], folder: URL, json: Bool) throws -> String {
    var result = values(try readSettings(folder))
    if fields.count >= 3 {
      let key = fields[2]
      guard result[key] != nil else { throw Invalid("Unsupported setting. See settings list.") }
      if fields.count == 4 {
        // Some cleanup controls use a shorter key inside the app.
        let storeKey: String
        switch key {
        case "cleanup.level", "cleanup.enabled", "cleanup.spoken_formatting", "cleanup.repeats_level":
          storeKey = "clean." + key.dropFirst("cleanup.".count)
        default: storeKey = key
        }
        let saved = try SettingsStore(folder: folder).set(storeKey, value: fields[3])
        result = values(saved)
      }
      result = result.filter { $0.key == key }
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
