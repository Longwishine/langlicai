import Foundation
import Testing
@testable import MacPortfolioDashboard

struct MarketCandleHistoryTests {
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
}
