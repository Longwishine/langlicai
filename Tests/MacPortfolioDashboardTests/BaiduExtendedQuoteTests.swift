import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("延长时段按标的优先百度")
struct BaiduExtendedQuoteTests {
    private func sample(_ stamp: String, _ type: String = "1", symbol: String = "QQQ") throws -> Data {
        let result: [String: Any] = ["basicinfos": ["exchange":"US","code":symbol],
            "outMarketInfo":["type":type,"price":"679.610","increase":"+2.891","ratio":"+0.43%","time":stamp]]
        return try JSONSerialization.data(withJSONObject: ["ResultCode":"0", "Result":result])
    }
    @Test func priority() async throws {
        let now = try #require(TencentQuoteService.usTimestamp("2026-12-21 09:26:57"))
        let payload = try sample("12-21 09:26:45")
        var hosts = [String]()
        let result = await ExtendedEquityQuoteService.route(symbol: "QQQ", regular: nil, started: now, now: { now }) { url, _ in
            hosts.append(url.host ?? "")
            return payload
        }
        let quote = try #require(result)
        #expect(hosts == ["finance.pae.baidu.com"])
        #expect(quote.sessionPhase == .premarket && quote.source.hasPrefix("百度股市通"))
        #expect(abs(quote.change - 2.891) < 0.0001 && quote.price == 679.61)
        #expect(quote.pricedThrough == TencentQuoteService.usTimestamp("2026-12-21 09:26:45"))
        let regular = Quote(symbol: "QQQ", name: "纳指", price: 677.9, change: 10.51, changePct: 1.57,
            changeBasis: .previousClose, sector: nil, source: "腾讯行情",
            sourceTime: USMarketCalendar.latestRegularClose(at: now), sessionPhase: .regular)
        let rebased = BaiduExtendedQuote.parse(payload, symbol: "QQQ", now: now, regular: regular)
        #expect(rebased?.regularSessionPrice == 677.9)
    }
    @Test func fallback() async throws {
        let now = try #require(TencentQuoteService.usTimestamp("2026-12-21 09:26:57"))
        var fields = Array(repeating: "", count: 57)
        fields[2] = "QQQ.OQ"; fields[3] = "677.90"; fields[4] = "667.39"
        fields[30] = "2026-12-18 16:00:02"; fields[35] = "USD"
        let row: [String:Any] = ["qt":["usQQQ":fields],"pandata":["tag":"before","time":"2026-12-21 09:12:17","last":"678.5","volume":"19"]]
        let fallback = try JSONSerialization.data(withJSONObject: ["code":0,"data":["usQQQ":row]])
        let bad: [Data?] = [nil, Data("{}".utf8), try sample("12-21 09:28:00"), try sample("12-18 09:22:12"),
            try sample("12-21 09:22:12", "2"), try sample("12-21 09:22:12", symbol:"SPY")]
        for first in bad {
            var hosts = [String]()
            let quote = await ExtendedEquityQuoteService.route(symbol:"QQQ", regular:nil, started:now, now:{now}) { url, _ in
                hosts.append(url.host ?? "")
                return hosts.count == 1 ? first : fallback
            }
            #expect(hosts == ["finance.pae.baidu.com", "web.ifzq.gtimg.cn"])
            #expect(quote?.price == 678.5 && quote?.source == "腾讯自选股盘前")
        }
    }
    @Test func windows() throws {
        let after = try #require(TencentQuoteService.usTimestamp("2026-12-18 18:01:00"))
        let overnight = try #require(TencentQuoteService.usTimestamp("2026-12-21 00:02:00"))
        let post = try sample("12-18 18:00:58","2")
        let night = try sample("12-20 23:59:50","3")
        #expect(BaiduExtendedQuote.parse(post, symbol:"QQQ", now:after)?.sessionPhase == .postmarket)
        #expect(BaiduExtendedQuote.parse(night, symbol:"QQQ", now:overnight)?.sessionPhase == .overnight)
        #expect(BaiduExtendedQuote.parse(post, symbol:"QQQ", now:overnight) == nil)
    }
}
