import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("MyPicks 自选")
struct WatchlistTests {
    @Test("筛选中重新排序仅改变可见标的的槽位")
    func reorderPreservesHiddenRows() {
        let all = ["AAPL", "HK00700", "NVDA", "600519", "TSLA"]
        let visible = ["AAPL", "NVDA", "TSLA"]
        #expect(WatchlistOrdering.move("TSLA", to: "AAPL", visible: visible, in: all)
            == ["TSLA", "HK00700", "AAPL", "600519", "NVDA"])
        #expect(WatchlistOrdering.move("MSFT", to: "AAPL", visible: visible, in: all) == all)
    }

    @Test("历史自选条目无需收益基准也能读取")
    func existingTrackedSecurityDecodes() throws {
        let data = Data(#"{"symbol":"AAPL","name":"苹果","market":"us","instrumentKind":"stock","isFavorite":true,"addedAt":1000}"#.utf8)
        let entry = try JSONDecoder().decode(TrackedSecurity.self, from: data)
        #expect(entry.isFavorite)
        #expect(entry.addedBasis == nil)
    }

    @Test("加入时价优先使用当天日 K 低点，非交易日回退前一日")
    func choosesDailyLow() throws {
        let calendar = USMarketCalendar.calendar
        let parser = ISO8601DateFormatter()
        let friday = try #require(parser.date(from: "2026-12-04T05:00:00Z"))
        let monday = try #require(parser.date(from: "2026-12-07T05:00:00Z"))
        let bars = [
            MarketHeatmapService.DailyBar(key: "2026-12-04", date: friday, close: 105, low: 100),
            MarketHeatmapService.DailyBar(key: "2026-12-07", date: monday, close: 113, low: 109)
        ]
        let exact = MarketHeatmapService.watchlistDailyLow(in: bars, addedAt: monday.addingTimeInterval(10 * 3600),
                                                          now: monday.addingTimeInterval(12 * 3600), calendar: calendar)
        let weekend = MarketHeatmapService.watchlistDailyLow(in: bars, addedAt: friday.addingTimeInterval(86_400),
                                                            now: monday, calendar: calendar)
        #expect(exact?.price == 109)
        #expect(weekend?.price == 100)
        #expect(weekend?.date == friday)
        #expect(abs((weekend?.returnPercent(currentPrice: 110) ?? 0) - 10) < 0.000_001)
    }

    @Test("搜索按市场规范化证券代码，排除指数和重复项")
    func parsesTencentSuggestions() {
        let response = #"v_hint="us~aapl.oq~\u82f9\u679c~pg~GP^hk~00700~腾讯控股~pg~GP^sh~510300~沪深300ETF~pg~ETF^sh~000001~上证指数~zs~ZS^us~aapl.oq~苹果~pg~GP""#
        let matches = TencentWatchlistSearch.parse(response)
        #expect(matches.map(\.symbol) == ["AAPL", "HK00700", "510300"])
        #expect(matches.map(\.name) == ["苹果", "腾讯控股", "沪深300ETF"])
        #expect(matches.last?.kind == .etf)
    }
}
