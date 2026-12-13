import Foundation

/// Resolve a take's local civil day without changing the user's saved style.
/// All ranges include their last day. The device's preferred calendar may
/// differ from both calendars used for the festivals.
public enum HUDHolidayCalendar {
  public static func scene(on date: Date, timeZone: TimeZone = .current) -> HUDStyle? {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let local = calendar.dateComponents([.year, .month, .day], from: date)
    guard let year = local.year, let month = local.month, let day = local.day else { return nil }
    switch (month, day) {
    case (1, 1...4): return .newYear
    case (3, 16...18): return .stPatrick
    case (10, 18...31): return .halloween
    case (11, 1...2): return .dayOfTheDead
    case (12, 1...26): return .snowGlobe
    case (3, _), (4, _):
      // Count from 1 March so the weekend can span March and April.
      let delta = (month == 3 ? day : 31 + day) - easterSunday(year)
      return (-2...1).contains(delta) ? .easter : nil
    case (1, _), (2, _), (9, _), (10, _):
      let lunar = lunarDay(local)
      // When the two overlap, keep the opening day of Lunar New Year
      // and give Valentine's Day the remaining days of its window.
      if lunar.month == 1, lunar.day == 1, lunar.isLeapMonth != true { return .lunarNewYear }
      if month == 2, (13...15).contains(day) { return .valentine }
      guard lunar.isLeapMonth != true, let lunarDay = lunar.day else { return nil }
      if lunar.month == 1, lunarDay == 2 { return .lunarDragon }
      if lunar.month == 1, lunarDay == 3 { return .lunarNewYear }
      if lunar.month == 8, (14...16).contains(lunarDay) { return .midAutumn }
      return nil
    default: return nil
    }
  }

  /// Only Settings needs an end date. Follow the same rules as the live
  /// indicator, including overlaps, and step by civil days across DST.
  public static func lastDay(of scene: HUDStyle, from start: Date, timeZone: TimeZone = .current) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    var day = start
    while let next = calendar.date(byAdding: .day, value: 1, to: day),
          Self.scene(on: next, timeZone: timeZone) == scene {
      day = next
    }
    return day
  }

  /// Translate the local date, not the instant. The lanterns should appear
  /// at local midnight even on the opposite side of the date line.
  private static func lunarDay(_ local: DateComponents) -> DateComponents {
    var civil = Calendar(identifier: .gregorian)
    var lunar = Calendar(identifier: .chinese)
    let zone = TimeZone(secondsFromGMT: 8 * 3600)!
    civil.timeZone = zone
    lunar.timeZone = zone
    var noon = local
    noon.hour = 12
    guard let date = civil.date(from: noon) else { return DateComponents() }
    return lunar.dateComponents([.month, .day, .isLeapMonth], from: date)
  }

  /// Gregorian computus (Meeus/Jones/Butcher), expressed as a day in March.
  private static func easterSunday(_ year: Int) -> Int {
    let cycle = year % 19
    let century = year / 100
    let remainder = year % 100
    let correction = (century - (century + 8) / 25 + 1) / 3
    let epact = (19 * cycle + century - century / 4 - correction + 15) % 30
    let weekday = (32 + 2 * (century % 4) + 2 * (remainder / 4) - epact - remainder % 4) % 7
    let exception = (cycle + 11 * epact + 22 * weekday) / 451
    return 22 + epact + weekday - 7 * exception
  }
}

extension AppSettings.HUD {
  public func recordingStyle(on date: Date, timeZone: TimeZone = .current) -> HUDStyle {
    guard holidayThemes else { return style }
    return HUDHolidayCalendar.scene(on: date, timeZone: timeZone) ?? style
  }
}
