import Foundation

enum USMarketCalendar {
    static let timeZone = TimeZone(identifier: "America/New_York")!

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }()

    private static let cachedHolidaysByYear: [Int: Set<Date>] = Dictionary(
        uniqueKeysWithValues: (1990...2100).map { ($0, computeMarketHolidays(for: $0)) }
    )
    private static let cachedEarlyCloseDaysByYear: [Int: Set<Date>] = Dictionary(
        uniqueKeysWithValues: (1990...2100).map { ($0, computeEarlyCloseDays(for: $0)) }
    )

    static func isTradingDay(_ date: Date) -> Bool {
        let calendar = calendar
        let weekday = calendar.component(.weekday, from: date)
        guard weekday >= 2 && weekday <= 6 else { return false }
        return !marketHolidays(for: calendar.component(.year, from: date)).contains(calendar.startOfDay(for: date))
    }

    static func regularCloseMinutes(on date: Date) -> Int {
        isEarlyCloseDay(date) ? 13 * 60 : 16 * 60
    }

    static func postmarketCloseMinutes(on date: Date) -> Int {
        isEarlyCloseDay(date) ? 17 * 60 : 20 * 60
    }

    static func latestRegularClose(at date: Date) -> Date {
        latestClose(at: date) { regularCloseMinutes(on: $0) }
    }

    static func latestPostmarketClose(at date: Date) -> Date {
        latestClose(at: date) { postmarketCloseMinutes(on: $0) }
    }

    // BOATS assigns the evening session to the following business day. In
    // particular, Sunday evening is Monday's session and a holiday evening can
    // open if the following morning is a trading day. Calendar arithmetic keeps
    // these boundaries in New York time across DST changes.
    static func overnightInterval(containing date: Date) -> DateInterval? {
        let minutes = minutesSinceStartOfDay(date)
        guard minutes >= 20 * 60 || minutes < 4 * 60 else { return nil }
        let today = calendar.startOfDay(for: date)
        guard let tradingDay = minutes >= 20 * 60
            ? calendar.date(byAdding: .day, value: 1, to: today) : today,
              isTradingDay(tradingDay),
              let evening = calendar.date(byAdding: .day, value: -1, to: tradingDay),
              let start = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: evening),
              let end = calendar.date(bySettingHour: 4, minute: 0, second: 0, of: tradingDay) else {
            return nil
        }
        return DateInterval(start: start, end: end)
    }

    static func overnightTradingDayKey(for date: Date) -> String? {
        overnightInterval(containing: date).map { tradingDayKey(for: $0.end) }
    }

    static func weekendPerpInterval(containing date: Date) -> DateInterval? {
        let weekday = calendar.component(.weekday, from: date)
        let daysSinceFriday = (weekday - Weekday.friday.rawValue + 7) % 7
        let day = calendar.startOfDay(for: date)
        guard let friday = calendar.date(byAdding: .day, value: -daysSinceFriday, to: day),
              var evening = calendar.date(byAdding: .day, value: 2, to: friday) else { return nil }
        // A Friday holiday still starts the weekend at the usual Friday cutoff.
        let close = isTradingDay(friday) ? postmarketCloseMinutes(on: friday) : 20 * 60
        let start = time(onSameDayAs: friday, hour: close / 60, minute: close % 60)
        guard date >= start else { return nil }

        while true {
            let candidate = time(onSameDayAs: evening, hour: 20, minute: 0)
            if let overnight = overnightInterval(containing: candidate) {
                return date < overnight.start ? DateInterval(start: start, end: overnight.start) : nil
            }
            guard let nextEvening = calendar.date(byAdding: .day, value: 1, to: evening) else { return nil }
            evening = nextEvening
        }
    }

    static func recentTradingDays(endingAt date: Date, count: Int) -> [String] {
        var days: [String] = []
        var cursor = date
        let calendar = calendar

        while days.count < count {
            if isTradingDay(cursor) {
                days.append(tradingDayKey(for: cursor))
            }
            cursor = calendar.date(byAdding: .day, value: -1, to: cursor) ?? cursor.addingTimeInterval(-86_400)
        }

        return days.reversed()
    }

    static func tradingDayKey(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func minutesSinceStartOfDay(_ date: Date) -> Int {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }

    private static func isEarlyCloseDay(_ date: Date) -> Bool {
        let calendar = calendar
        let year = calendar.component(.year, from: date)
        return earlyCloseDays(for: year).contains(calendar.startOfDay(for: date))
    }

    private static func marketHolidays(for year: Int) -> Set<Date> {
        cachedHolidaysByYear[year] ?? computeMarketHolidays(for: year)
    }

    private static func computeMarketHolidays(for year: Int) -> Set<Date> {
        let calendar = calendar
        var holidays: Set<Date> = []

        func add(_ month: Int, _ day: Int) {
            holidays.insert(observed(date(year, month, day), calendar: calendar))
        }

        add(1, 1)
        holidays.insert(nthWeekday(.monday, month: 1, occurrence: 3, year: year))
        holidays.insert(nthWeekday(.monday, month: 2, occurrence: 3, year: year))
        holidays.insert(goodFriday(year: year))
        holidays.insert(lastWeekday(.monday, month: 5, year: year))
        add(6, 19)
        add(7, 4)
        holidays.insert(nthWeekday(.monday, month: 9, occurrence: 1, year: year))
        holidays.insert(nthWeekday(.thursday, month: 11, occurrence: 4, year: year))
        add(12, 25)

        return holidays
    }

    private static func earlyCloseDays(for year: Int) -> Set<Date> {
        cachedEarlyCloseDaysByYear[year] ?? computeEarlyCloseDays(for: year)
    }

    private static func computeEarlyCloseDays(for year: Int) -> Set<Date> {
        let calendar = calendar
        var days: Set<Date> = []
        if let independenceEve = dayBeforeIndependenceDay(year: year) {
            days.insert(independenceEve)
        }
        if let thanksgivingFriday = dayAfterThanksgiving(year: year) {
            days.insert(calendar.startOfDay(for: thanksgivingFriday))
        }
        let christmasEve = date(year, 12, 24)
        if isTradingDay(christmasEve) {
            days.insert(calendar.startOfDay(for: christmasEve))
        }
        return days
    }

    private static func dayBeforeIndependenceDay(year: Int) -> Date? {
        let calendar = calendar
        var candidate = date(year, 7, 3)
        while !isTradingDay(candidate) {
            guard let previous = calendar.date(byAdding: .day, value: -1, to: candidate) else { return nil }
            candidate = previous
        }
        return calendar.startOfDay(for: candidate)
    }

    private static func dayAfterThanksgiving(year: Int) -> Date? {
        let calendar = calendar
        return calendar.date(byAdding: .day, value: 1, to: nthWeekday(.thursday, month: 11, occurrence: 4, year: year))
    }

    static func time(onSameDayAs date: Date, hour: Int, minute: Int) -> Date {
        let calendar = calendar
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return calendar.date(from: DateComponents(timeZone: timeZone, year: components.year, month: components.month, day: components.day, hour: hour, minute: minute)) ?? date
    }

    private static func latestClose(at date: Date, closeMinutes: (Date) -> Int) -> Date {
        let calendar = calendar
        let originalTradingDay = tradingDayKey(for: date)
        var candidate = date

        while true {
            if isTradingDay(candidate) {
                let close = closeMinutes(candidate)
                if tradingDayKey(for: candidate) != originalTradingDay || minutesSinceStartOfDay(candidate) >= close {
                    return time(onSameDayAs: candidate, hour: close / 60, minute: close % 60)
                }
            }
            candidate = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: candidate)) ?? candidate.addingTimeInterval(-86_400)
        }
    }

    private static func observed(_ date: Date, calendar: Calendar) -> Date {
        switch calendar.component(.weekday, from: date) {
        case 1:
            return calendar.date(byAdding: .day, value: 1, to: date) ?? date
        case 7:
            return calendar.date(byAdding: .day, value: -1, to: date) ?? date
        default:
            return date
        }
    }

    private static func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(timeZone: timeZone, year: year, month: month, day: day)) ?? Date()
    }

    private enum Weekday: Int {
        case sunday = 1
        case monday = 2
        case thursday = 5
        case friday = 6
    }

    private static func nthWeekday(_ weekday: Weekday, month: Int, occurrence: Int, year: Int) -> Date {
        let calendar = calendar
        var matches: [Date] = []
        var day = 1
        while day <= 31 {
            let candidate = date(year, month, day)
            guard calendar.component(.month, from: candidate) == month else { break }
            if calendar.component(.weekday, from: candidate) == weekday.rawValue {
                matches.append(candidate)
            }
            day += 1
        }
        return matches[max(0, min(occurrence - 1, matches.count - 1))]
    }

    private static func lastWeekday(_ weekday: Weekday, month: Int, year: Int) -> Date {
        let calendar = calendar
        var matches: [Date] = []
        var day = 1
        while day <= 31 {
            let candidate = date(year, month, day)
            guard calendar.component(.month, from: candidate) == month else { break }
            if calendar.component(.weekday, from: candidate) == weekday.rawValue {
                matches.append(candidate)
            }
            day += 1
        }
        return matches.last ?? date(year, month, 1)
    }

    private static func goodFriday(year: Int) -> Date {
        calendar.date(byAdding: .day, value: -2, to: easterSunday(year: year)) ?? date(year, 3, 1)
    }

    private static func easterSunday(year: Int) -> Date {
        let a = year % 19
        let b = year / 100
        let c = year % 100
        let d = b / 4
        let e = b % 4
        let f = (b + 8) / 25
        let g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4
        let k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * m + 114) / 31
        let day = ((h + l - 7 * m + 114) % 31) + 1
        return date(year, month, day)
    }
}
