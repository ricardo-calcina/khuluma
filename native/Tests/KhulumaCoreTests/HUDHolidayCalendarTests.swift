import Foundation
import Testing
@testable import KhulumaCore

@Suite struct HUDHolidayCalendarTests {
  private let utc = TimeZone(secondsFromGMT: 0)!

  private func instant(_ date: String) throws -> Date {
    try #require(ISO8601DateFormatter().date(from: date))
  }

  @Test func calendarForEveryDayOf2026() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    let start = try instant("2026-01-01T12:00:00Z")
    var seen = Set<HUDStyle>()
    for offset in 0..<365 {
      let date = try #require(calendar.date(byAdding: .day, value: offset, to: start))
      let day = calendar.component(.month, from: date) * 100 + calendar.component(.day, from: date)
      let expected: HUDStyle? = switch day {
      case 101...104: .newYear
      case 213...215: .valentine
      case 217, 219: .lunarNewYear
      case 218: .lunarDragon
      case 316...318: .stPatrick
      case 403...406: .easter
      case 924...926: .midAutumn
      case 1018...1031: .halloween
      case 1101...1102: .dayOfTheDead
      case 1201...1226: .snowGlobe
      default: nil
      }
      let actual = HUDHolidayCalendar.scene(on: date, timeZone: utc)
      #expect(actual == expected, "Day \(day)")
      if let actual { seen.insert(actual) }
    }
    #expect(seen == Set(HUDStyle.holidays))
  }

  @Test func movingDatesAndOverlap() throws {
    func scene(_ day: String) throws -> HUDStyle? {
      HUDHolidayCalendar.scene(on: try instant(day + "T00:00:00Z"), timeZone: utc)
    }
    #expect(try scene("2027-02-06") == .lunarNewYear)
    #expect(try scene("2027-02-07") == .lunarDragon)
    #expect(try scene("2027-02-08") == .lunarNewYear)
    #expect(try scene("2027-02-09") == nil)
    #expect(try scene("2027-03-28") == .easter)
    #expect(try scene("2028-04-16") == .easter)
    #expect(try scene("2024-04-01") == .easter) // Easter Sunday fell in March
    #expect(try scene("2024-04-02") == nil)
    #expect(try scene("2024-09-17") == .midAutumn)
    #expect(try scene("2020-10-01") == .midAutumn)
    #expect(try scene("2010-02-13") == .valentine)
    #expect(try scene("2010-02-14") == .lunarNewYear)
    #expect(try scene("2010-02-15") == .valentine)
  }

  @Test func settingsShowsTheLastInclusiveDate() throws {
    let start = try instant("2026-12-01T12:00:00Z")
    let last = try instant("2026-12-26T12:00:00Z")
    #expect(HUDHolidayCalendar.lastDay(of: .snowGlobe, from: start, timeZone: utc) == last)
    let friday = try instant("2027-03-26T12:00:00Z")
    let monday = try instant("2027-03-29T11:00:00Z")
    let london = try #require(TimeZone(identifier: "Europe/London"))
    #expect(HUDHolidayCalendar.lastDay(of: .easter, from: friday, timeZone: london) == monday)
  }

  @Test func localMidnightAndFallback() throws {
    let dubai = try #require(TimeZone(identifier: "Asia/Dubai"))
    let usa = try #require(TimeZone(identifier: "America/Los_Angeles"))
    let midnight = try instant("2026-12-26T20:00:00Z")
    let lanterns = try instant("2027-02-05T20:00:00Z")
    for base in HUDStyle.allCases {
      var hud = AppSettings.HUD(style: base)
      #expect(hud.recordingStyle(on: midnight, timeZone: usa) == base)
      hud.holidayThemes = true
      #expect(hud.recordingStyle(on: midnight.addingTimeInterval(-1), timeZone: dubai) == .snowGlobe)
      #expect(hud.recordingStyle(on: midnight, timeZone: dubai) == base)
      #expect(hud.recordingStyle(on: midnight, timeZone: usa) == .snowGlobe)
      #expect(hud.recordingStyle(on: lanterns, timeZone: dubai) == .lunarNewYear)
      #expect(hud.recordingStyle(on: lanterns, timeZone: usa) == base)
      #expect(hud.style == base)
    }
  }
}
