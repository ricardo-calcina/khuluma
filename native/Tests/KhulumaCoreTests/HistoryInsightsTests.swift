import Foundation
import Testing
@testable import KhulumaCore

struct HistoryInsightsTests {
  private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 4 * 3600)!
    return calendar
  }

  @Test func countsLocalHoursAndRanksAppsWithAnUnknownBucket() throws {
    let date = try #require(ISO8601DateFormatter().date(from: "2026-10-01T20:30:00Z"))
    let later = date.addingTimeInterval(3600)
    let entries: [(Date, String?)] = [
      (later, "Notes"), (date, " Mail "), (date, "Notes"), (date, "Mail"), (date, "Safari"),
      (date, nil), (date, " "), (date, "-"), (date, "current"),
    ]
    let result = HistoryInsights(entries: entries, includeApps: true, calendar: calendar)
    #expect(result.hours.count == 24)
    #expect(result.hours[0] == 8)
    #expect(result.hours[1] == 1)
    #expect(result.count == 9)
    #expect(result.first == date)
    #expect(result.last == later)
    #expect(result.apps.map(\.name) == [nil, "Mail", "Notes", "Safari"])
    #expect(result.apps.map(\.count) == [4, 2, 2, 1])
    let hidden = HistoryInsights(entries: entries, includeApps: false, calendar: calendar)
    #expect(hidden.hours == result.hours)
    #expect(hidden.apps.isEmpty)
  }

  @Test func readsOnlyDatedHistoryMetadataAndExcludesFailedPastes() throws {
    let fm = FileManager.default
    let directory = fm.temporaryDirectory.appendingPathComponent("khuluma-insights-\(UUID())")
    let empty = try HistoryInsights.load(directory: directory, includeApps: true)
    #expect(empty.count == 0)
    #expect(empty.first == nil && empty.last == nil)
    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: directory) }

    func write(_ name: String, _ json: String) throws {
      try Data(json.utf8).write(to: directory.appendingPathComponent(name))
    }
    let valid = #"{"timestamp":"2026-10-01T20:15:00Z","app":"Notes","processed":"sample"}"#
    try write("1.json", valid)
    try write("2.json", #"{"timestamp":"2026-10-01T21:15:00Z","delivered":true,"raw":"sample"}"#)
    try write("3.json", #"{"timestamp":"2026-10-01T21:15:00Z","delivered":false,"raw":"failed"}"#)
    try write("4.json", #"{"timestamp":"invalid","processed":"undated"}"#)
    try write("5.json", #"{"timestamp":"2026-10-01T21:15:00Z","app":"Not history"}"#)
    try write("6.json", "bad data")
    try write(".hidden.json", valid)
    try write("extra.txt", valid)
    try fm.createSymbolicLink(at: directory.appendingPathComponent("link.json"),
                              withDestinationURL: directory.appendingPathComponent("1.json"))

    let result = try HistoryInsights.load(directory: directory, includeApps: true, calendar: calendar)
    #expect(result.count == 2)
    #expect(result.hours[0] == 1 && result.hours[1] == 1)
    #expect(result.apps.map(\.name) == [nil, "Notes"])
    let hidden = try HistoryInsights.load(directory: directory, includeApps: false, calendar: calendar)
    #expect(hidden.apps.isEmpty)
    #expect(hidden.hours == result.hours)
  }
}
