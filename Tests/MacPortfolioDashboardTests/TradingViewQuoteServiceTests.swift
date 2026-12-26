import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("TradingView extended quote freshness", .serialized)
struct TradingViewQuoteServiceTests {
    @Test("The observed MSFT rollover fixture cannot be mislabeled as current premarket")
    func staleMSFTPremarketFixtureFallsBackToLatestPostmarket() async throws {
        let service = makeService(json: """
        {
          "totalCount": 1,
          "data": [{
            "s": "NASDAQ:MSFT",
            "d": [
              "MSFT",
              "Microsoft Corporation",
              390.54,
              -0.7143765094699382,
              -2.8100000000000023,
              1785331800,
              393.54,
              0.04830303800686353,
              0.18999999999999773,
              1785312000,
              425.21,
              8.877451733497198,
              34.66999999999996,
              1785355200,
              "delayed_streaming_900",
              true,
              "stock",
              "common"
            ]
          }]
        }
        """)

        let quotes = try await service.fetch(
            symbols: ["MSFT"],
            preferredSession: .premarket,
            at: nyDate(year: 2026, month: 7, day: 30, hour: 4, minute: 10)
        )
        let quote = try #require(quotes.first)

        #expect(quote.symbol == "MSFT")
        #expect(quote.price == 425.21)
        #expect(quote.changePct == 8.877451733497198)
        #expect(quote.sessionPhase == .postmarketClose)
        #expect(quote.changeBasis == .regularClose)
        #expect(quote.source == "TradingView盘后收盘延迟数据")
        #expect(USMarketCalendar.tradingDayKey(for: quote.sourceTime) == "2026-07-29")
    }

    @Test("A current-day MSFT premarket fixture is accepted after the delayed feed rolls")
    func currentMSFTPremarketFixtureIsAccepted() async throws {
        let service = makeService(json: """
        {
          "totalCount": 1,
          "data": [{
            "s": "NASDAQ:MSFT",
            "d": [
              "MSFT",
              "Microsoft Corporation",
              390.54,
              -0.7143765094699382,
              -2.8100000000000023,
              1785331800,
              418.79,
              7.233574025707994,
              28.249999999999943,
              1785398400,
              null,
              null,
              null,
              null,
              "delayed_streaming_900",
              true,
              "stock",
              "common"
            ]
          }]
        }
        """)

        let quotes = try await service.fetch(
            symbols: ["MSFT"],
            preferredSession: .premarket,
            at: nyDate(year: 2026, month: 7, day: 30, hour: 4, minute: 20)
        )
        let quote = try #require(quotes.first)

        #expect(quote.price == 418.79)
        #expect(quote.changePct == 7.233574025707994)
        #expect(quote.sessionPhase == .premarket)
        #expect(quote.changeBasis == .previousClose)
        #expect(quote.source == "TradingView盘前延迟数据")
        #expect(USMarketCalendar.tradingDayKey(for: quote.sourceTime) == "2026-07-30")
    }

    @Test("扫描主代码与BOATS socket组合返回可估值夜盘报价")
    func nightFetchUsesSocketAndRebases() async throws {
        let now = nyDate(year: 2026, month: 11, day: 18, hour: 1, minute: 0)
        let service = makeService(json: nightScannerFixture, overnightFetcher: { tickers in
            #expect(Set(tickers) == Set(["NASDAQ:NVDA", "BOATS:NVDA"]))
            return [TradingViewSocketQuote(ticker: "BOATS:NVDA", price: 159.89, time: now, change: 2.57, changePct: 1.63)]
        })
        let quotes = try await service.fetch(symbols: ["NVDA"], preferredSession: .overnight, at: now)
        let quote = try #require(quotes.first)
        #expect(quote.sessionPhase == .overnight)
        #expect(abs(quote.change - 4.43) < 0.000001)
        #expect(quote.source == "TradingView夜盘（BOATS）")
    }

    @Test("夜盘socket失败或无标的数据时回退常规收盘并明确标注", arguments: [false, true])
    func nightFetchFallback(throwsError: Bool) async throws {
        let service = makeService(json: nightScannerFixture, overnightFetcher: { _ in
            if throwsError { throw URLError(.timedOut) }
            return []
        })
        let quotes = try await service.fetch(symbols: ["NVDA"], preferredSession: .overnight,
            at: nyDate(year: 2026, month: 11, day: 18, hour: 1, minute: 0))
        let quote = try #require(quotes.first)
        #expect(quote.sessionPhase == .regularClose)
        #expect(quote.price == 155.46)
        #expect(quote.source.contains("夜盘不可用，回退"))
        #expect(TradingViewQuoteService.valuationLabel(for: quotes, preferredSession: .overnight).contains("沿用最近报价"))
    }

    @Test("扫描缺行或扫描解析失败都不能阻止独立BOATS抓取", arguments: [false, true])
    func scannerAbsenceDoesNotGateNight(invalidScanner: Bool) async throws {
        let now = nyDate(year: 2026, month: 11, day: 19, hour: 1, minute: 0)
        let service = makeService(json: invalidScanner ? "invalid JSON" : "{\"data\":[]}", overnightFetcher: { tickers in
            #expect(tickers.contains("BOATS:NVDA"))
            #expect(tickers.contains("NASDAQ:NVDA"))
            return [TradingViewSocketQuote(ticker: "BOATS:NVDA", price: 160, time: now, change: nil, changePct: nil)]
        })
        let result = try #require(try await service.fetch(symbols: ["NVDA"], preferredSession: .overnight, at: now).first)
        #expect(result.price == 160)
        #expect(result.sessionPhase == .overnight)
        #expect(result.changeBasis == .unknown)
    }

    @Test("ANT发行占位扫描行被拒绝，真实成交行仍有完整交易所映射")
    func anthropicScannerVolume() async throws {
        let now = nyDate(year: 2026, month: 11, day: 19, hour: 10, minute: 0)
        let time = nyDate(year: 2026, month: 11, day: 19, hour: 9, minute: 30).timeIntervalSince1970
        for volume in [0, 100] {
            let data = "{\"data\":[{\"s\":\"NASDAQ:ANT\",\"d\":[\"ANT\",\"Anthropic\",85,2.4,2,\(time),null,null,null,null,null,null,null,null,\"delayed_streaming_900\",true,\"stock\",\"common\",\(volume)]}]}"
            let result = try await makeService(json: data).fetch(symbols: ["ANT"], preferredSession: .regular, at: now)
            if volume == 0 { #expect(result.isEmpty) }
            else {
                #expect(result.first?.price == 85)
                #expect(result.first?.vendorSymbol == "NASDAQ:ANT")
                #expect(result.first?.changeBasis == .unknown)
            }
        }
    }

    @Test("网络等待期间的新成交按响应完成时刻校验，不被误判为未来报价")
    func liveSnapshotUsesCompletionTime() async throws {
        let started = nyDate(year: 2026, month: 11, day: 18, hour: 1, minute: 0)
        TradingViewStubURLProtocol.responseData = Data(nightScannerFixture.utf8)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TradingViewStubURLProtocol.self]
        var clockReads = 0
        let service = TradingViewQuoteService(session: URLSession(configuration: configuration), overnightFetcher: { _ in
            [TradingViewSocketQuote(ticker: "BOATS:NVDA", price: 160, time: started.addingTimeInterval(2), change: nil, changePct: nil)]
        }, clock: {
            clockReads += 1
            return started.addingTimeInterval(clockReads == 1 ? 0 : 3)
        })
        let quote = try #require(try await service.fetch(symbols: ["NVDA"], preferredSession: .overnight).first)
        #expect(quote.sessionPhase == .overnight)
        #expect(quote.price == 160)
        #expect(quote.sourceTime == started.addingTimeInterval(2))
    }

    @Test("实测 ANT 首日常规涨跌为空，不能丢弃独立有效盘后及其常规收盘基准")
    func anthropicIPOPostmarketNullRegularChange() async throws {
        let now = nyDate(year: 2026, month: 11, day: 19, hour: 19, minute: 58)
        let quote = try #require(try await makeService(json: antIPOScannerFixture).fetch(symbols: ["ANT"], preferredSession: .postmarket, at: now).first)
        #expect(quote.price == 92.01)
        #expect(abs(quote.change + 5.16) < 0.000001)
        #expect(abs(quote.changePct + 5.310280950910771) < 0.000001)
        #expect(quote.changeBasis == .regularClose && quote.sessionPhase == .postmarket)
        #expect(quote.regularSessionPrice == 97.17)
        #expect(quote.regularSessionChange == nil && quote.regularSessionChangePct == nil)
        #expect(quote.vendorSymbol == "NASDAQ:ANT")
        #expect(quote.sourceTime == nyDate(year: 2026, month: 11, day: 19, hour: 16, minute: 0))
        #expect(QuoteChangeMeasurementResolver.resolve(quote: quote, market: .us).detail.contains("行情时段"))
    }

    @Test("首日真实常规成交可显示价格但不把发行价当昨收")
    func anthropicIPORegularNullChange() async throws {
        let quote = try #require(try await makeService(json: antIPOScannerFixture).fetch(symbols: ["ANT"], preferredSession: .regular,
            at: nyDate(year: 2026, month: 11, day: 19, hour: 15, minute: 0)).first)
        #expect(quote.price == 97.17)
        #expect(quote.changeBasis == .unknown)
        #expect(quote.regularSessionChange == nil)
        let detail = QuoteChangeMeasurementResolver.resolve(quote: quote, market: .us).detail
        #expect(detail.contains("行情时段") && detail.contains("不是逐笔成交时间"))
    }

    @Test("普通成交量为零或缺失不应否决独立有效的盘后报价", arguments: [0, 1])
    func extendedSessionDoesNotDependOnRegularVolume(missing: Int) async throws {
        let json = try antFixture(changes: [18: missing == 0 ? 0 : NSNull()])
        let quote = try #require(try await makeService(json: json).fetch(symbols: ["ANT"], preferredSession: .postmarket,
            at: nyDate(year: 2026, month: 11, day: 19, hour: 19, minute: 58)).first)
        #expect(quote.price == 92.01 && quote.changeBasis == .regularClose)
        #expect(quote.regularSessionPrice == nil)
    }

    @Test("有效盘后不依赖常规行完整性；无效、未来和错误交易日的盘后不可作为新报价")
    func independentPostmarketWithStrictTimeAndPrice() async throws {
        let now = nyDate(year: 2026, month: 11, day: 19, hour: 19, minute: 58)
        let noRegular = try antFixture(changes: [2: NSNull(), 5: NSNull(), 18: NSNull()])
        #expect(try await makeService(json: noRegular).fetch(symbols: ["ANT"], preferredSession: .postmarket, at: now).first?.price == 92.01)
        for changes: [Int: Any] in [[10: 0], [11: NSNull()], [12: NSNull()], [13: now.addingTimeInterval(60).timeIntervalSince1970], [13: now.addingTimeInterval(-86400).timeIntervalSince1970]] {
            let data = try antFixture(changes: changes.merging([18: 0]) { first, _ in first })
            #expect(try await makeService(json: data).fetch(symbols: ["ANT"], preferredSession: .postmarket, at: now).isEmpty)
        }
    }

    @Test("首个夜盘用当日真实常规收盘重算，NASDAQ盘后时刻的lp不冒充BOATS成交")
    func firstNightUsesIPORegularCloseWithoutPreviousClose() async throws {
        let now = nyDate(year: 2026, month: 11, day: 19, hour: 21, minute: 0)
        let service = makeService(json: antIPOScannerFixture, overnightFetcher: { tickers in
            #expect(Set(tickers) == Set(["BOATS:ANT", "NASDAQ:ANT"]))
            return [
                TradingViewSocketQuote(ticker: "BOATS:ANT", price: 94, time: now, change: nil, changePct: nil, volume: 100),
                TradingViewSocketQuote(ticker: "NASDAQ:ANT", price: 999, time: now.addingTimeInterval(-3600), change: nil, changePct: nil, volume: 1000)
            ]
        })
        let quote = try #require(try await service.fetch(symbols: ["ANT"], preferredSession: .overnight, at: now).first)
        #expect(quote.sessionPhase == .overnight && quote.vendorSymbol == "BOATS:ANT")
        #expect(quote.regularSessionPrice == 97.17)
        #expect(quote.changeBasis == .regularClose)
        #expect(abs(quote.change + 3.17) < 0.000001)
        #expect(quote.regularSessionChange == nil && quote.regularSessionChangePct == nil)
    }

    @Test("不放宽其他股票的常规日涨跌校验")
    func nullRegularChangesAreNotGloballyMadeUp() async throws {
        let json = antIPOScannerFixture.replacingOccurrences(of: "ANT", with: "MSFT")
        #expect(try await makeService(json: json).fetch(symbols: ["MSFT"], preferredSession: .regular,
            at: nyDate(year: 2026, month: 11, day: 19, hour: 15, minute: 0)).isEmpty)
    }

    @Test("IPO次日盘前空涨跌用首日真实常规收盘计算，不再永久基准暂缺")
    func nextDayPremarketMissingChanges() async throws {
        let now = nyDate(year: 2026, month: 11, day: 20, hour: 8, minute: 30)
        let observed = nyDate(year: 2026, month: 11, day: 20, hour: 8, minute: 0)
        let json = try antFixture(changes: [6: 98.5, 7: NSNull(), 8: NSNull(), 9: observed.timeIntervalSince1970])
        let quote = try #require(try await makeService(json: json).fetch(symbols: ["ANT"], preferredSession: .premarket, at: now).first)
        #expect(quote.price == 98.5 && quote.sessionPhase == .premarket)
        #expect(quote.changeBasis == .previousClose)
        #expect(abs(quote.change - 1.33) < 0.000001)
        #expect(abs(quote.changePct - 1.33 / 97.17 * 100) < 0.000001)
        #expect(quote.sourceTime == observed)
        #expect(quote.regularSessionChange == nil)
    }

    @Test("盘前不得用错日、未来或首日发行价推导涨跌")
    func invalidPremarketBaseline() {
        let now = nyDate(year: 2026, month: 11, day: 20, hour: 8, minute: 30)
        for close in [nyDate(year: 2026, month: 11, day: 18, hour: 16, minute: 0), now.addingTimeInterval(60)] {
            let regular = TradingViewSessionQuote(values: QuoteValues(price: 97.17, change: 0, changePct: 0), sessionTime: close)
            #expect(TradingViewQuoteService.extendedQuoteFromClose(price: 98, timestamp: now.timeIntervalSince1970, regular: regular, at: now, premarket: true) == nil)
        }
        #expect(TradingViewQuoteService.extendedQuoteFromClose(price: 98, timestamp: now.timeIntervalSince1970, regular: nil, at: now, premarket: true) == nil)
    }

    // Captured 2026-11-20 00:58:52 UTC. Scanner timestamps are session/bar
    // anchors, not per-trade times; the public source advertises 900s delay.
    private var antIPOScannerFixture: String {
        """
        {"data":[{"s":"NASDAQ:ANT","d":["ANT","Anthropic, PBC Class A",97.17,null,null,1795098600,null,null,null,null,92.01,-5.310280950910771,-5.159999999999997,1795122000,"delayed_streaming_900",true,"stock","common",856680030]}]}
        """
    }

    private func antFixture(changes: [Int: Any]) throws -> String {
        var object = try JSONSerialization.jsonObject(with: Data(antIPOScannerFixture.utf8)) as! [String: Any]
        var rows = object["data"] as! [[String: Any]]
        var values = rows[0]["d"] as! [Any]
        for (index, value) in changes { values[index] = value }
        rows[0]["d"] = values; object["data"] = rows
        return String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    private var nightScannerFixture: String {
        """
        {"data":[{"s":"NASDAQ:NVDA","d":["NVDA","NVIDIA",155.46,-0.44,-0.68,1794925800,null,null,null,null,null,null,null,null,"delayed_streaming_900",true,"stock","common"]}]}
        """
    }

    private func makeService(
        json: String,
        overnightFetcher: @escaping ([String]) async throws -> [TradingViewSocketQuote] = { _ in [] }
    ) -> TradingViewQuoteService {
        TradingViewStubURLProtocol.responseData = Data(json.utf8)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TradingViewStubURLProtocol.self]
        return TradingViewQuoteService(session: URLSession(configuration: configuration), overnightFetcher: overnightFetcher)
    }

    private func nyDate(year: Int, month: Int, day: Int, hour: Int, minute: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar.date(from: DateComponents(
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        ))!
    }
}

private final class TradingViewStubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var responseData = Data()

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.responseData)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
