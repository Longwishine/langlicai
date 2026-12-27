import Foundation

enum MarketTradingPhase: Equatable, Sendable {
    case overnight
    case premarket
    case regular
    case middayBreak
    case postmarket
    case closed

    var title: String {
        switch self {
        case .overnight: return "夜盘"
        case .premarket: return "盘前"
        case .regular: return "盘中"
        case .middayBreak: return "午休"
        case .postmarket: return "盘后"
        case .closed: return "休市"
        }
    }
}

struct MarketTradingTransition: Equatable, Sendable {
    let date: Date
    let nextPhase: MarketTradingPhase
    let eventTitle: String
    let sentencePrefix: String
    let sentenceSuffix: String
    let systemImage: String
}

enum MarketTradingStatus {
    private static let shanghaiTimeZone = TimeZone(identifier: "Asia/Shanghai")!
    private static let hongKongTimeZone = TimeZone(identifier: "Asia/Hong_Kong")!

    // SSE 2026 annual closure notice. Weekends are handled separately.
    private static let chinaAHolidays2026: Set<String> = [
        "2026-01-01", "2026-01-02",
        "2026-02-16", "2026-02-17", "2026-02-18", "2026-02-19", "2026-02-20", "2026-02-23",
        "2026-04-06",
        "2026-05-01", "2026-05-04", "2026-05-05",
        "2026-06-19",
        "2026-09-25",
        "2026-10-01", "2026-10-02", "2026-10-05", "2026-10-06", "2026-10-07"
    ]
    // Lite's 2027 mainland schedule is provisional and should yield to later exchange notices.
    private static let chinaAHolidays2027: Set<String> = [
        "2027-01-01",
        "2027-02-05", "2027-02-08", "2027-02-09", "2027-02-10", "2027-02-11", "2027-02-12",
        "2027-04-05",
        "2027-05-03", "2027-05-04", "2027-05-05",
        "2027-06-09",
        "2027-09-15",
        "2027-10-01", "2027-10-04", "2027-10-05", "2027-10-06", "2027-10-07"
    ]

    // SEHK 2026 securities-market holiday and half-day schedules.
    private static let hongKongHolidays2026: Set<String> = [
        "2026-01-01",
        "2026-02-17", "2026-02-18", "2026-02-19",
        "2026-04-03", "2026-04-06", "2026-04-07",
        "2026-05-01", "2026-05-25",
        "2026-06-19",
        "2026-07-01",
        "2026-10-01", "2026-10-19",
        "2026-12-25"
    ]
    private static let hongKongHalfDays2026: Set<String> = [
        "2026-02-16", "2026-12-24", "2026-12-31"
    ]
    // HKEX circular CT/077/26, securities-market holidays and half-days.
    private static let hongKongHolidays2027: Set<String> = [
        "2027-01-01",
        "2027-02-08", "2027-02-09",
        "2027-03-26", "2027-03-29",
        "2027-04-05",
        "2027-05-13",
        "2027-06-09",
        "2027-07-01",
        "2027-09-16",
        "2027-10-01", "2027-10-08",
        "2027-12-27"
    ]
    private static let hongKongHalfDays2027: Set<String> = [
        "2027-02-05", "2027-12-24", "2027-12-31"
    ]

    static func phase(for market: TradingMarket, at date: Date = Date()) -> MarketTradingPhase {
        switch market {
        case .us:
            switch USMarketHours.session(at: date) {
            case .overnight: return .overnight
            case .premarket: return .premarket
            case .regular: return .regular
            case .postmarket: return .postmarket
            case .closed: return .closed
            }
        case .chinaA:
            return chinaAPhase(at: date)
        case .hongKong:
            return hongKongPhase(at: date)
        }
    }

    static func isTradingDay(for market: TradingMarket, at date: Date = Date()) -> Bool {
        switch market {
        case .us:
            return USMarketCalendar.isTradingDay(date)
        case .chinaA:
            let calendar = marketCalendar(timeZone: shanghaiTimeZone)
            let key = dayKey(for: date, calendar: calendar)
            let holidays = calendar.component(.year, from: date) == 2027 ? chinaAHolidays2027 : chinaAHolidays2026
            return isWeekday(date, calendar: calendar)
                && !holidays.contains(key)
        case .hongKong:
            let calendar = marketCalendar(timeZone: hongKongTimeZone)
            let key = dayKey(for: date, calendar: calendar)
            let year = calendar.component(.year, from: date)
            let holidays = year == 2027 ? hongKongHolidays2027 : hongKongHolidays2026
            return isWeekday(date, calendar: calendar)
                && !holidays.contains(key)
        }
    }

    static func regularCloseMinutes(for market: TradingMarket, on date: Date) -> Int {
        switch market {
        case .us:
            return USMarketCalendar.regularCloseMinutes(on: date)
        case .chinaA:
            return 15 * 60
        case .hongKong:
            let key = dayKey(for: date, calendar: marketCalendar(timeZone: hongKongTimeZone))
            return (hongKongHalfDays2026.union(hongKongHalfDays2027).contains(key)) ? 12 * 60 + 10 : 16 * 60 + 10
        }
    }

    static func detail(for market: TradingMarket, phase: MarketTradingPhase, at date: Date = Date()) -> String {
        switch (market, phase) {
        case (.us, .overnight):
            return "美东时间周日至周四 20:00–次日 04:00 夜盘；以次日交易日及可用报价为准"
        case (.us, .premarket):
            return "美东时间 04:00–09:30 盘前交易"
        case (.us, .regular):
            return "美东时间 09:30–16:00 常规交易；半日市提前收盘"
        case (.us, .postmarket):
            return "美东时间常规收盘后至 20:00；半日市至 17:00"
        case (.us, .closed) where USMarketCalendar.weekendPerpInterval(containing: date) != nil:
            return "美股周末休市。默认模式下，有 PERP 报价的持仓参考合约标记价，其余沿用最近盘后价，涨跌均相对最近交易日的常规收盘价。"
        case (.chinaA, .regular):
            return "北京时间集合竞价或 09:30–11:30、13:00–15:00 交易时段"
        case (.hongKong, .regular):
            return "香港时间开市前时段、连续交易或收市竞价时段"
        case (.chinaA, .middayBreak), (.hongKong, .middayBreak):
            return "当前为该市场午间休市时段"
        default:
            return "当前不在\(market.title)交易时段，或当日为休市日"
        }
    }

    static func nextTransition(for market: TradingMarket, after date: Date = Date()) -> MarketTradingTransition? {
        let currentPhase = phase(for: market, at: date)
        let secondsIntoMinute = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60)
        let minuteStart = date.addingTimeInterval(-secondsIntoMinute)
        var lastMatchingDate = minuteStart
        var candidate = minuteStart.addingTimeInterval(60)
        let searchLimit = date.addingTimeInterval(21 * 24 * 60 * 60)

        while candidate <= searchLimit {
            let candidatePhase = phase(for: market, at: candidate)
            if candidatePhase != currentPhase {
                var preciseCandidate = lastMatchingDate.addingTimeInterval(60)
                while preciseCandidate <= candidate {
                    let precisePhase = phase(for: market, at: preciseCandidate)
                    if precisePhase != currentPhase {
                        return transition(
                            market: market,
                            currentPhase: currentPhase,
                            nextPhase: precisePhase,
                            at: preciseCandidate
                        )
                    }
                    preciseCandidate = preciseCandidate.addingTimeInterval(60)
                }
            }

            lastMatchingDate = candidate
            candidate = candidate.addingTimeInterval(5 * 60)
        }

        return nil
    }

    static func timeZone(for market: TradingMarket) -> TimeZone {
        switch market {
        case .us: return USMarketCalendar.timeZone
        case .chinaA: return shanghaiTimeZone
        case .hongKong: return hongKongTimeZone
        }
    }

    static func timeZoneTitle(for market: TradingMarket) -> String {
        switch market {
        case .us: return "美东时间"
        case .chinaA: return "北京时间"
        case .hongKong: return "香港时间"
        }
    }

    private static func chinaAPhase(at date: Date) -> MarketTradingPhase {
        let calendar = marketCalendar(timeZone: shanghaiTimeZone)
        guard isTradingDay(for: .chinaA, at: date) else {
            return .closed
        }

        let minutes = minutesSinceStartOfDay(date, calendar: calendar)
        if (9 * 60 + 15)..<(9 * 60 + 25) ~= minutes ||
            (9 * 60 + 30)..<(11 * 60 + 30) ~= minutes ||
            (13 * 60)..<(15 * 60) ~= minutes {
            return .regular
        }
        if (11 * 60 + 30)..<(13 * 60) ~= minutes {
            return .middayBreak
        }
        return .closed
    }

    private static func hongKongPhase(at date: Date) -> MarketTradingPhase {
        let calendar = marketCalendar(timeZone: hongKongTimeZone)
        guard isTradingDay(for: .hongKong, at: date) else {
            return .closed
        }

        let minutes = minutesSinceStartOfDay(date, calendar: calendar)
        let close = regularCloseMinutes(for: .hongKong, on: date)
        if close < 13 * 60 {
            return (9 * 60)..<close ~= minutes ? .regular : .closed
        }
        if (9 * 60)..<(12 * 60) ~= minutes || (13 * 60)..<close ~= minutes {
            return .regular
        }
        if (12 * 60)..<(13 * 60) ~= minutes {
            return .middayBreak
        }
        return .closed
    }

    private static func transition(
        market: TradingMarket,
        currentPhase: MarketTradingPhase,
        nextPhase: MarketTradingPhase,
        at date: Date
    ) -> MarketTradingTransition {
        let descriptor: (String, String, String, String)
        switch currentPhase {
        case .closed where market == .us && nextPhase == .overnight:
            descriptor = ("下一次夜盘开盘", "美股夜盘将在", "后开盘", "moon.stars.fill")
        case .closed:
            descriptor = ("下一次开市", "交易将在", "后开启", "sunrise.fill")
        case .overnight:
            descriptor = ("夜盘结束", "夜盘交易将在", "后结束，进入盘前", "sunrise.fill")
        case .premarket:
            descriptor = ("常规开市", "常规交易将在", "后开启", "sun.max.fill")
        case .middayBreak:
            descriptor = ("午后开市", "午后交易将在", "后开启", "play.circle.fill")
        case .postmarket:
            descriptor = ("盘后结束", "盘后交易将在", "后结束", "moon.stars.fill")
        case .regular:
            let marketMinutes = minutesSinceStartOfDay(date, calendar: marketCalendar(timeZone: timeZone(for: market)))
            if market == .chinaA, nextPhase == .closed, marketMinutes < 10 * 60 {
                descriptor = ("集合竞价结束", "集合竞价将在", "后结束", "pause.circle.fill")
            } else if nextPhase == .middayBreak {
                descriptor = ("午间休市", "交易将在", "后进入午间休市", "pause.circle.fill")
            } else if market == .us, nextPhase == .postmarket {
                descriptor = ("常规收盘", "常规交易将在", "后收盘", "clock.fill")
            } else {
                descriptor = ("当日收市", "交易将在", "后休市", "moon.fill")
            }
        }

        return MarketTradingTransition(
            date: date,
            nextPhase: nextPhase,
            eventTitle: descriptor.0,
            sentencePrefix: descriptor.1,
            sentenceSuffix: descriptor.2,
            systemImage: descriptor.3
        )
    }

    private static func marketCalendar(timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    private static func isWeekday(_ date: Date, calendar: Calendar) -> Bool {
        let weekday = calendar.component(.weekday, from: date)
        return weekday >= 2 && weekday <= 6
    }

    private static func minutesSinceStartOfDay(_ date: Date, calendar: Calendar) -> Int {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }

    private static func dayKey(for date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }
}
