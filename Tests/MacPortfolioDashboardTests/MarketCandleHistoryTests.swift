import Foundation
import Testing
@testable import MacPortfolioDashboard

struct MarketCandleHistoryTests {
    @Test func requiresExchangeQualifiedUSTickerFromTheSameSymbol() {
        #expect(MarketCandleHistoryService.validUSVendor("TEST.OQ", symbol: "TEST") == "TEST.OQ")
        #expect(MarketCandleHistoryService.validUSVendor("TEST.N", symbol: "TEST") == "TEST.N")
        #expect(MarketCandleHistoryService.validUSVendor("TEST", symbol: "TEST") == nil)
        #expect(MarketCandleHistoryService.validUSVendor("DEMO.OQ", symbol: "TEST") == nil)
    }

    @Test func tencentRequiresMatchingSymbolAndValidCandle() throws {
        let bytes = Data("""
            {"code":0,"data":{"usTEST":{"qfqday":[
              ["2026-06-08","105","108","110","100"],
              ["2026-06-09","105","108","100","110"],
              ["2099-01-01","105","108","110","100"]
            ]}}}
            """.utf8)
        let now = try #require(ISO8601DateFormatter().date(from: "2026-06-10T18:00:00Z"))
        let data = try MarketCandleHistoryService.parseTencent(bytes, code: "usTEST", market: .us, period: .day, now: now)
        #expect(data.adjusted)
        #expect(data.candles.map(\.close) == [108])
        #expect(throws: URLError.self) {
            try MarketCandleHistoryService.parseTencent(bytes, code: "usOTHER", market: .us, period: .day, now: now)
        }
    }

    @Test func yahooChartRejectsAnETFSubstitute() throws {
        let bytes = Data("""
            {"chart":{"result":[{"meta":{"symbol":"TEST","instrumentType":"ETF","dataGranularity":"1d","exchangeTimezoneName":"America/New_York"},
            "timestamp":[1770020000,1770120000],"indicators":{"quote":[{"open":[100,101],"close":[102,103],"high":[103,104],"low":[99,100]}]}}]}}
            """.utf8)
        #expect(throws: URLError.self) {
            try MarketCandleHistoryService.parseYahoo(bytes, symbol: "TEST", interval: "1d", now: .now)
        }
    }

    @Test func weightedPortfolioHistoryReusesLatestPriorBarAndIncludesCash() throws {
        let day = try #require(ISO8601DateFormatter().date(from: "2026-06-08T04:00:00Z"))
        let next = day.addingTimeInterval(86_400)
        let left = PortfolioWeightedHistory.Position(symbol: "TEST", market: .us, vendor: nil, dollarShares: 2)
        let right = PortfolioWeightedHistory.Position(symbol: "DEMO", market: .us, vendor: nil, dollarShares: 3)
        func candle(_ date: Date, price: Double) -> MarketCandleHistoryService.Candle {
            .init(date: date, open: price, high: price + 1, low: price - 1, close: price)
        }
        let input = PortfolioWeightedHistory.Input(positions: [left, right], cash: -15)
        let values = PortfolioWeightedHistory.combine(input, period: .day, series: [
            left: [candle(day, price: 10), candle(next, price: 12)],
            right: [candle(day, price: 10)]
        ])
        #expect(values.map(\.close) == [35, 39])
        #expect(values.map(\.high) == [40, 44])
        #expect(values.map(\.start) == [day, next])
    }

    @Test func fiveDayTrendKeepsIndividualMinutesAndSessionClose() throws {
        let minute = try #require(ISO8601DateFormatter().date(from: "2026-06-08T19:59:00Z"))
        let close = minute.addingTimeInterval(60)
        let position = PortfolioWeightedHistory.Position(symbol: "TEST", market: .us, vendor: nil, dollarShares: 2)
        let input = PortfolioWeightedHistory.Input(positions: [position], cash: 10)
        let series: [PortfolioWeightedHistory.Position: [MarketCandleHistoryService.Candle]] = [position: [
            .init(date: minute, open: 11, high: 11, low: 11, close: 11),
            .init(date: close, open: 12, high: 12, low: 12, close: 12)
        ]]
        let values = PortfolioWeightedHistory.combine(input, period: .fiveDays, series: series)
        #expect(values.map(\.start) == [minute, close])
        #expect(values.map(\.close) == [32, 34])
    }

    @Test func fiveDayIndexHistoryRetainsFiveSessionsAcrossAHolidayWeekend() throws {
        let formatter = ISO8601DateFormatter()
        let now = try #require(formatter.date(from: "2026-12-27T11:00:00Z"))
        let stamps = try ["04", "18", "21", "22", "23", "24", "28"].map { day in
            try #require(formatter.date(from: "2026-12-\(day)T16:00:00Z"))
        }
        let points = stamps.reversed().map { IndexMinuteHistoryService.Point(date: $0, price: 100) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = MarketTradingStatus.timeZone(for: .us)
        let fiveDays = IndexMinuteHistoryService.latestSessions(points, calendar: calendar, now: now, days: 5)
        let today = IndexMinuteHistoryService.latestSessions(points, calendar: calendar, now: now, days: 1)
        #expect(fiveDays.map(\.date) == Array(stamps[1...5]))
        #expect(today.map(\.date) == [stamps[5]])
    }

    @Test func weightedCalendarHistoryKeepsAsianAndUSBarsInTheSameTradingPeriod() throws {
        let us = PortfolioWeightedHistory.Position(symbol: "TEST", market: .us, vendor: nil, dollarShares: 1)
        let hk = PortfolioWeightedHistory.Position(symbol: "0700.HK", market: .hongKong, vendor: nil, dollarShares: 1)
        let input = PortfolioWeightedHistory.Input(positions: [us, hk], cash: 5)
        let formatter = ISO8601DateFormatter()
        let hkMay = try #require(formatter.date(from: "2026-04-30T16:00:00Z"))
        let hkJune = try #require(formatter.date(from: "2026-05-31T16:00:00Z"))
        let usMay = try #require(formatter.date(from: "2026-05-01T04:00:00Z"))
        let usJune = try #require(formatter.date(from: "2026-06-01T04:00:00Z"))
        func candle(_ date: Date, _ price: Double) -> MarketCandleHistoryService.Candle {
            .init(date: date, open: price, high: price, low: price, close: price)
        }
        let series = [us: [candle(usMay, 10), candle(usJune, 50)], hk: [candle(hkMay, 20), candle(hkJune, 100)]]
        #expect(input.primaryMarket == .us)
        #expect(input.calendarMarket == .hongKong)
        for period: AssetTrendInterval in [.day, .week, .month] {
            let rows = PortfolioWeightedHistory.combine(input, period: period, series: series)
            #expect(rows.map(\.close) == [35, 155])
            #expect(rows.last?.start == hkJune)
        }
    }

    @Test func shortTrendRetainsSessionStartForWindowAlignment() throws {
        let open = try #require(ISO8601DateFormatter().date(from: "2026-06-08T13:30:00Z"))
        let times = [open, open.addingTimeInterval(420)]
        let position = PortfolioWeightedHistory.Position(symbol: "TEST", market: .us, vendor: nil, dollarShares: 1)
        let candles = times.map { MarketCandleHistoryService.Candle(date: $0, open: 10, high: 10, low: 10, close: 10) }
        let values = PortfolioWeightedHistory.combine(.init(positions: [position], cash: 0), period: .fiveSeconds,
                                                      series: [position: candles])
        #expect(values.map(\.start) == times)
    }

    @Test func baiduOnlyReplacesFlatMostRecentDayOfFiveDayChart() throws {
        let last = try #require(ISO8601DateFormatter().date(from: "2026-06-09T13:39:00Z"))
        let prior = last.addingTimeInterval(-86_400)
        func point(_ time: Date, _ price: Double) -> TencentMinutePricePoint {
            .init(symbol: "TEST", market: .us, timestamp: time, price: price)
        }
        let previous = [point(prior.addingTimeInterval(-60), 99), point(prior, 100)]
        let flat = (0..<10).map { point(last.addingTimeInterval(Double($0 - 9) * 60), 100) }
        let fallback = [point(last.addingTimeInterval(-60), 101), point(last, 102)]
        let merged = ChartMinuteHistoryService.replacingFlatLastSession(tencent: previous + flat, baidu: fallback, days: 5)
        #expect(merged.points.map(\.price) == [99, 100, 101, 102])
        #expect(merged.source == "腾讯行情 · 百度股市通")
    }

    @Test func intradayPreviousCloseMustMatchExchangeDayAndSpotBasis() throws {
        let day = try #require(ISO8601DateFormatter().date(from: "2026-06-09T19:00:00Z"))
        let previousDay = day.addingTimeInterval(-86_400)
        func quote(_ basis: QuoteChangeBasis, _ phase: QuoteSessionPhase) -> Quote {
            .init(symbol: "TEST", name: "Synthetic", price: 105, change: 2, changePct: 1.94,
                  changeBasis: basis, sector: nil, source: "腾讯行情", sourceTime: day, sessionPhase: phase)
        }
        #expect(ChartMinuteHistoryService.previousClose(quote: quote(.previousClose, .regular), on: day, market: .us) == 103)
        #expect(ChartMinuteHistoryService.previousClose(quote: quote(.previousClose, .regular), on: previousDay, market: .us) == nil)
        #expect(ChartMinuteHistoryService.previousClose(quote: quote(.regularClose, .weekendPerp), on: day, market: .us) == nil)
    }
}
