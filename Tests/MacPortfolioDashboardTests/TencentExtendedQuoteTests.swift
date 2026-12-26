import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("腾讯自选股延长时段")
struct TencentExtendedQuoteTests {
    private func sample(_ tag: String, _ time: String, _ now: String,
                        close: String = "2026-12-18 16:00:02", ticker: String = "QQQ.OQ",
                        last: String = "679.29", volume: String = "2272300") throws -> Quote? {
        var fields = Array(repeating: "", count: 57)
        fields[1] = "ETF"; fields[2] = ticker; fields[3] = "677.90"; fields[4] = "667.39"
        fields[30] = close; fields[35] = "USD"; fields[56] = "GP-ETF"
        let record: [String: Any] = [
            "qt": ["usQQQ": fields], "pandata": ["tag": tag, "time": time, "last": last, "volume": volume, "pct": "0.38"]
        ]
        let data = try JSONSerialization.data(withJSONObject: ["code": 0, "data": ["usQQQ": record]])
        return ExtendedEquityQuoteService.parse(data, symbol: "QQQ", now: try #require(TencentQuoteService.usTimestamp(now)))
    }

    @Test func premarket() throws {
        let time = "2026-12-21 09:17:48", now = "2026-12-21 09:18:00"
        let q = try #require(try sample("before", time, now))
        #expect(q.sessionPhase == .premarket && q.price == 679.29 && q.regularSessionPrice == 677.9)
        #expect(abs(q.changePct - 1.39 / 677.9 * 100) < 0.00001)
        #expect(q.sourceTime == TencentQuoteService.usTimestamp(time) && q.pricedThrough == q.sourceTime)
        #expect(try sample("before", time, now, ticker: "QQQM.OQ") == nil)
        #expect(try sample("before", time, now, volume: "0")?.sessionPhase == .regularClose)
        #expect(try sample("before", time, now, last: "-1")?.sessionPhase == .regularClose)
        #expect(try sample("before", time, "2026-12-21 09:17:00")?.sessionPhase == .regularClose)
        #expect(try sample("after", time, now)?.sessionPhase == .regularClose)
        #expect(try sample("before", "2026-12-18 09:17:48", now)?.sessionPhase == .regularClose)
    }

    @Test func missingRetainsOnlyCurrentSession() async throws {
        let history = ExtendedSessionHistory()
        let now = try #require(TencentQuoteService.usTimestamp("2026-12-21 09:26:57"))
        let quote = try #require(try sample("before", "2026-12-21 09:24:28", "2026-12-21 09:26:57"))
        _ = await history.select([quote], symbols: ["QQQ"], at: now)
        let retained = await history.select([], symbols: ["QQQ"], at: now).first
        #expect(retained?.price == quote.price && retained?.sourceTime == quote.sourceTime)
        #expect(retained?.availability == .cached && retained?.pricedThrough == quote.sourceTime)
        let tomorrow = await history.select([], symbols: ["QQQ"], at: now.addingTimeInterval(86400))
        #expect(tomorrow.isEmpty)
    }

    @Test func otherSessions() throws {
        let post = "2026-12-18 18:30:00"
        #expect(try sample("after", post, post)?.sessionPhase == .postmarket)
        #expect(try sample("after", post, "2026-12-19 12:00:00")?.sessionPhase == .postmarketClose)
        let night = "2026-12-20 23:59:00"
        #expect(try sample("night", night, "2026-12-21 00:02:00")?.sessionPhase == .overnight)
        #expect(try sample("after", night, "2026-12-21 00:02:00")?.sessionPhase == .regularClose)
        #expect(try sample("night", night, "2026-12-21 04:02:00")?.sessionPhase == .overnightClose)
        #expect(try sample("night", "2026-12-19 23:59:00", night)?.sessionPhase == .regularClose)
        #expect(try sample("after", "2026-11-27 17:30:00", "2026-11-27 18:10:00",
                           close: "2026-11-27 13:00:02")?.sessionPhase == .regularClose)
    }
}
