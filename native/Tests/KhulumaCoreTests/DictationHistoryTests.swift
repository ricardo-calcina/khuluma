import Foundation
import Testing
@testable import KhulumaCore

/// DictationHistory reads the history folder: ordering, fallbacks,
/// skipping, filtering and day grouping.
struct DictationHistoryTests {
  private func scratch() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("khuluma-history-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func write(_ dir: URL, _ name: String, _ json: [String: Any]) throws {
    let data = try JSONSerialization.data(withJSONObject: json)
    try data.write(to: dir.appendingPathComponent(name))
  }

  @Test func newestFirstByDateThenName() throws {
    let dir = try scratch(); defer { try? FileManager.default.removeItem(at: dir) }
    try write(dir, "2026-11-09T10-00-00.json", ["timestamp": "2026-11-09T10:00:00Z", "raw": "first"])
    // Same second, lexically-later suffix wins the tie.
    try write(dir, "2026-11-09T10-00-00_2.json", ["timestamp": "2026-11-09T10:00:00Z", "raw": "second"])
    try write(dir, "2026-11-10T09-00-00.json", ["timestamp": "2026-11-10T09:00:00Z", "raw": "newest"])
    let items = DictationHistory.load(directory: dir)
    #expect(items.map(\.text) == ["newest", "second", "first"])
  }

  @Test func processedWinsOverRawAndBlankProcessedFallsBack() throws {
    let dir = try scratch(); defer { try? FileManager.default.removeItem(at: dir) }
    try write(dir, "2026-11-09T10-00-00.json",
              ["timestamp": "2026-11-09T10:00:00Z", "raw": "spoken", "processed": "cleaned"])
    try write(dir, "2026-11-09T11-00-00.json",
              ["timestamp": "2026-11-09T11:00:00Z", "raw": "spoken only", "processed": " "])
    let items = DictationHistory.load(directory: dir)
    #expect(items.map(\.text) == ["spoken only", "cleaned"])
  }

  @Test func skipsJunkAndBlankEntries() throws {
    let dir = try scratch(); defer { try? FileManager.default.removeItem(at: dir) }
    try Data([1]).write(to: dir.appendingPathComponent(".hidden.json"))
    try Data("not json".utf8).write(to: dir.appendingPathComponent("2026-11-09T10-00-00.json"))
    try write(dir, "2026-11-09T11-00-00.json", ["timestamp": "2026-11-09T11:00:00Z", "raw": " "])
    try write(dir, "2026-11-09T12-00-00.json", ["not" : "an object shape but a dict", "raw": ""])
    try FileManager.default.createDirectory(
      at: dir.appendingPathComponent("inline-debug", isDirectory: true), withIntermediateDirectories: true)
    try write(dir, "2026-11-09T13-00-00.json",
              ["timestamp": "2026-11-09T13:00:00Z", "raw": "kept", "delivered": false,
               "metrics": ["record_ms": 1234]])
    let items = DictationHistory.load(directory: dir)
    #expect(items.count == 1)
    #expect(items[0].delivered == false)
    #expect(items[0].recordMs == 1234)
  }

  @Test func limitReadsOnlyTheNewestNames() throws {
    let dir = try scratch(); defer { try? FileManager.default.removeItem(at: dir) }
    for i in 0..<6 {
      try write(dir, "2026-11-0\(i)T10-00-00.json", ["timestamp": "2026-11-0\(i)T10:00:00Z", "raw": "take \(i)"])
    }
    #expect(DictationHistory.load(directory: dir, limit: 2).map(\.text) == ["take 5", "take 4"])
  }

  @Test func latestSkipsABlankNewest() throws {
    let dir = try scratch(); defer { try? FileManager.default.removeItem(at: dir) }
    try write(dir, "2026-11-10T10-00-00.json", ["timestamp": "2026-11-10T10:00:00Z", "raw": "  "])
    try write(dir, "2026-11-09T10-00-00.json", ["timestamp": "2026-11-09T10:00:00Z", "raw": "the take"])
    #expect(DictationHistory.latest(directory: dir)?.text == "the take")
  }

  @Test func modelDecodingIsBackwardCompatibleAndTrimmed() throws {
    let dir = try scratch(); defer { try? FileManager.default.removeItem(at: dir) }
    try write(dir, "2026-11-09T10-00-00.json", ["timestamp": "2026-11-09T10:00:00Z", "raw": "no key"])
    try write(dir, "2026-11-09T11-00-00.json",
              ["timestamp": "2026-11-09T11:00:00Z", "raw": "null model", "model": NSNull()])
    try write(dir, "2026-11-09T12-00-00.json",
              ["timestamp": "2026-11-09T12:00:00Z", "raw": "blank model", "model": "  \n"])
    try write(dir, "2026-11-09T13-00-00.json",
              ["timestamp": "2026-11-09T13:00:00Z", "raw": "not a string", "model": 7])
    try write(dir, "2026-11-09T14-00-00.json",
              ["timestamp": "2026-11-09T14:00:00Z", "raw": "modeled", "model": "  parakeet-v3  "])
    let items = DictationHistory.load(directory: dir)
    #expect(items.count == 5)
    #expect(items.filter { $0.model == nil }.count == 4)
    #expect(items.first?.model == "parakeet-v3")
    #expect(items.first?.modelDisplayName == "Parakeet v3")
    #expect(items.first?.text == "modeled")
  }

  @Test(arguments: [
    ("parakeet-tdt-0.6b-v3-coreml", "Parakeet v3"),
    ("parakeet-v3", "Parakeet v3"),
    ("PARAKEET-V3-COREML", "Parakeet v3"),
    ("parakeet-tdt-0.6b-v2-coreml", "Parakeet v2"),
    ("parakeet-v2", "Parakeet v2"),
    ("parakeet-tdt-0.6b-coreml", "Parakeet"),
    ("cohere-transcribe-2.0-nano", "Cohere 2.0 Nano"),
    ("cohere-2-nano", "Cohere 2.0 Nano"),
    ("COHERE", "Cohere 2.0 Nano"),
    ("scribe_v2", "Scribe v2"),
    ("scribe-v2", "Scribe v2"),
    ("scribe", "Scribe"),
    ("my-custom-model", "my-custom-model"),
    ("  whisper-local  ", "whisper-local"),
  ])
  func modelDisplayNames(model: String, expected: String) {
    #expect(DictationHistory.modelDisplayName(model) == expected)
  }

  @Test func blankModelsHaveNoDisplayName() {
    #expect(DictationHistory.modelDisplayName(nil) == nil)
    #expect(DictationHistory.modelDisplayName("") == nil)
    #expect(DictationHistory.modelDisplayName("   ") == nil)
    #expect(DictationHistory.modelDisplayName("\n\t") == nil)
  }

  @Test func availableModelsAreDedupedKnownFirstThenAlphabetical() {
    func item(_ name: String, _ model: String?) -> DictationHistory.Item {
      .init(id: name, date: Date(), app: "", text: name, delivered: true, recordMs: nil, model: model)
    }
    let items = [item("a", "scribe_v2"), item("b", "parakeet-v3"), item("c", nil), item("d", "  "),
                 item("e", "parakeet-tdt-0.6b-v3-coreml"), item("f", "custom-b"), item("g", "custom-A"),
                 item("h", "cohere-2-nano"), item("i", "parakeet-v2")]
    #expect(DictationHistory.availableModels(in: items)
      == ["Parakeet v3", "Parakeet v2", "Cohere 2.0 Nano", "Scribe v2", "custom-A", "custom-b"])
    #expect(DictationHistory.availableModels(in: []).isEmpty)
    #expect(DictationHistory.availableModels(in: [item("z", nil), item("y", " ")]).isEmpty)
    // Known but absent models are left out; an unknown model alone still lists.
    #expect(DictationHistory.availableModels(in: [item("s", "scribe")]) == ["Scribe"])
  }

  @Test func filterNeedsEveryTermCaseAndDiacriticFree() throws {
    let items = [
      DictationHistory.Item(id: "a", date: Date(), app: "Messages", text: "Café morning", delivered: true, recordMs: nil),
      DictationHistory.Item(id: "b", date: Date(), app: "Notes", text: "cafe lunch", delivered: true, recordMs: nil),
      DictationHistory.Item(id: "c", date: Date(), app: "Safari", text: "morning walk", delivered: true, recordMs: nil),
    ]
    #expect(DictationHistory.filter(items, query: "").count == 3)
    #expect(DictationHistory.filter(items, query: "CAFE").map(\.id) == ["a", "b"])
    #expect(DictationHistory.filter(items, query: "café").map(\.id) == ["a", "b"])
    #expect(DictationHistory.filter(items, query: "morning messages").map(\.id) == ["a"])
    #expect(DictationHistory.filter(items, query: "safari walk").map(\.id) == ["c"])
    #expect(DictationHistory.filter(items, query: "cafe notes").map(\.id) == ["b"])
  }

  @Test func filterMatchesTheModelAndItsDisplayName() {
    func item(_ name: String, _ text: String, _ model: String?) -> DictationHistory.Item {
      .init(id: name, date: Date(), app: "Notes", text: text, delivered: true, recordMs: nil, model: model)
    }
    func ids(_ items: [DictationHistory.Item], _ query: String, _ model: String? = nil) -> [String] {
      DictationHistory.filter(items, query: query, model: model).map(\.id)
    }
    let items = [item("a", "morning walk", "parakeet-tdt-0.6b-v3-coreml"),
                 item("b", "morning swim", "scribe_v2"),
                 item("c", "morning coffee", nil),
                 item("d", "evening walk", "cohere-2-nano")]
    // The raw id and the display name both match, alone or with a text term.
    #expect(ids(items, "parakeet") == ["a"])
    #expect(ids(items, "parakeet v3") == ["a"])
    #expect(ids(items, "Parakeet v3") == ["a"])
    #expect(ids(items, "SCRIBE") == ["b"])
    #expect(ids(items, "cohere nano") == ["d"])
    #expect(ids(items, "walk parakeet") == ["a"])
    #expect(ids(items, "morning v3") == ["a"])
    #expect(ids(items, "morning") == ["a", "b", "c"])
    // The model filter takes the display name or the raw id, trimmed and with
    // any case; nil-model items never match it.
    #expect(ids(items, "", "Parakeet v3") == ["a"])
    #expect(ids(items, "", "parakeet v3") == ["a"])
    #expect(ids(items, "", "scribe_v2") == ["b"])
    #expect(ids(items, "", "  scribe v2  ") == ["b"])
    #expect(ids(items, "morning", "Scribe v2") == ["b"])
    #expect(ids(items, "", "nope").isEmpty)
    #expect(ids(items, "", " ").count == 4)
    #expect(ids(items, "", nil).count == 4)
    #expect(ids(items, "coffee") == ["c"])
  }

  @Test func daysGroupAcrossMidnightInTheGivenCalendar() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 10, hour: 12))!
    func item(_ name: String, _ day: Int, _ hour: Int) -> DictationHistory.Item {
      let date = calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))!
      return .init(id: name, date: date, app: "", text: name, delivered: true, recordMs: nil)
    }
    let items = [item("late today", 10, 23), item("early today", 10, 1),
                 item("yesterday", 9, 12), item("older", 7, 9)]
    let days = DictationHistory.days(items, now: now, calendar: calendar,
                                     locale: Locale(identifier: "en_GB"))
    #expect(days.map(\.title) == ["Today", "Yesterday", "Sat 7 Nov"])
    #expect(days[0].items.map(\.id) == ["late today", "early today"])
  }
}
