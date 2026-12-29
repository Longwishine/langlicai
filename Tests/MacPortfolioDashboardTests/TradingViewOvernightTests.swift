import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("TradingView 夜盘与估值", .serialized)
struct TradingViewOvernightTests {
    @Test("夜盘跨午夜归属次日，星期五晚上及假日前夜关闭")
    func calendarBoundaries() throws {
        #expect(USMarketHours.session(at: ny("2026-11-15T19:59:59")) == .closed)
        #expect(USMarketHours.session(at: ny("2026-11-15T20:00:00")) == .overnight)
        #expect(USMarketHours.session(at: ny("2026-11-16T03:59:59")) == .overnight)
        #expect(USMarketHours.session(at: ny("2026-11-16T04:00:00")) == .premarket)
        #expect(USMarketCalendar.overnightTradingDayKey(for: ny("2026-11-15T23:59:00")) == "2026-11-16")
        #expect(USMarketCalendar.overnightTradingDayKey(for: ny("2026-11-16T00:01:00")) == "2026-11-16")
        #expect(USMarketHours.session(at: ny("2026-11-20T21:00:00")) == .closed)
        #expect(USMarketHours.session(at: ny("2026-11-21T02:00:00")) == .closed)
        #expect(USMarketHours.session(at: ny("2026-11-22T02:00:00")) == .closed)
        #expect(USMarketHours.session(at: ny("2026-11-25T21:00:00")) == .closed)
        #expect(USMarketHours.session(at: ny("2026-11-26T02:00:00")) == .closed)
        // Thanksgiving evening can open for Friday's business day.
        #expect(USMarketHours.session(at: ny("2026-11-26T21:00:00")) == .overnight)
        #expect(USMarketHours.session(at: ny("2026-11-27T17:00:00")) == .closed)
        #expect(USMarketHours.session(at: ny("2026-12-31T21:00:00")) == .closed)
        #expect(USMarketCalendar.isTradingDay(ny("2021-12-31T12:00:00")))
        #expect(AssetTrendSessionScope(markets: [.us, .chinaA]).contains(ny("2026-11-15T21:00:00")))
    }

    @Test("夏冬令时以纽约时间定义，周日夜盘不被周末过滤")
    func daylightSavingBoundaries() throws {
        let summer = try #require(USMarketCalendar.overnightInterval(containing: ny("2026-03-08T21:00:00")))
        let winter = try #require(USMarketCalendar.overnightInterval(containing: ny("2026-11-01T21:00:00")))
        #expect(summer.start == utc("2026-03-09T00:00:00Z"))
        #expect(winter.start == utc("2026-11-02T01:00:00Z"))
        #expect(summer.duration == 8 * 3600)
        #expect(winter.duration == 8 * 3600)
    }

    @Test("夜盘重算相对常规收盘涨跌，不使用BOATS自带基准")
    func rebasesOvernightChange() throws {
        let now = ny("2026-11-18T00:02:00")
        let sale = socket("BOATS:NVDA", 159.89, ny("2026-11-17T23:59:59"), change: 2.57, pct: 1.63)
        let quote = try #require(TradingViewQuoteService.overnightQuote(replacing: fallback(), snapshots: [sale], at: now))
        #expect(abs(quote.change - 4.43) < 0.000001)
        #expect(abs(quote.changePct - 4.43 / 155.46 * 100) < 0.000001)
        #expect(quote.changeBasis == .regularClose)
        #expect(quote.sessionPhase == .overnight)
        #expect(quote.sourceTime == sale.time)
        #expect(quote.vendorSymbol == "BOATS:NVDA")
        #expect(PortfolioViewModel.quoteMatchesActiveSession(quote, market: .us, at: now))
        let measurement = QuoteChangeMeasurementResolver.resolve(quote: quote, market: .us)
        #expect(measurement.badgeTitle == "夜盘变动")
        #expect(measurement.startTitle == "最近交易日常规收盘价")
    }

    @Test("主代码socket收盘优先于扫描缓存，时间错误的主代码不覆盖基准")
    func primaryCloseSnapshot() throws {
        let now = ny("2026-11-18T01:00:00")
        let sale = socket("BOATS:NVDA", 160, now)
        let primary = socket("NASDAQ:NVDA", 156, ny("2026-11-17T16:00:00"), change: 2, pct: 1.2987)
        let result = try #require(TradingViewQuoteService.overnightQuote(replacing: fallback(), snapshots: [sale, primary], at: now))
        #expect(result.change == 4)
        #expect(result.regularSessionPrice == 156)
        #expect(result.regularSessionChange == 2)
        let wrongDay = socket("NASDAQ:NVDA", 900, ny("2026-11-16T16:00:00"))
        let guarded = try #require(TradingViewQuoteService.overnightQuote(replacing: fallback(), snapshots: [sale, wrongDay], at: now))
        #expect(guarded.regularSessionPrice == 155.46)
    }

    @Test("拒绝错误时段与无效数值，陈旧成交及基准缺失保留真实价格")
    func rejectsUnusableSales() {
        let now = ny("2026-11-18T01:00:00")
        for sale in [
            socket("BOATS:NVDA", 160, ny("2026-11-17T03:59:00")),
            socket("BOATS:NVDA", 160, now.addingTimeInterval(1)),
            socket("BOATS:NVDA", 0, now),
            socket("BOATS:NVDA", .nan, now),
            socket("BOATS:OTHER", 160, now)
        ] {
            #expect(TradingViewQuoteService.overnightQuote(replacing: fallback(), snapshots: [sale], at: now) == nil)
        }
        let oldSale = TradingViewQuoteService.overnightQuote(replacing: fallback(), snapshots: [socket("BOATS:NVDA", 160, now.addingTimeInterval(-901))], at: now)
        #expect(oldSale?.price == 160)
        #expect(oldSale?.availability == .cached)
        let noBasis = TradingViewQuoteService.overnightQuote(replacing: fallback(baseline: nil), snapshots: [socket("BOATS:NVDA", 160, now)], at: now)
        #expect(noBasis?.price == 160)
        #expect(noBasis?.changeBasis == .unknown)
        #expect(TradingViewQuoteService.overnightQuote(replacing: fallback(), snapshots: [], at: now) == nil)
        #expect(TradingViewQuoteService.overnightQuote(replacing: fallback(), snapshots: [socket("BOATS:NVDA", 160, now)], at: ny("2026-11-18T12:00:00")) == nil)
    }

    @Test("04:00延迟盘前报价尚未滚动时保留本次夜盘收盘，不降回更早盘后价")
    func premarketRollover() throws {
        let now = ny("2026-11-18T04:05:00")
        let night = socket("BOATS:NVDA", 159.89, ny("2026-11-18T03:59:57"))
        let result = try #require(TradingViewQuoteService.overnightQuote(replacing: fallback(), snapshots: [night], at: now))
        #expect(result.sessionPhase == .overnightClose)
        #expect(result.source.contains("夜盘收盘"))
        #expect(TradingViewQuoteService.valuationLabel(for: [result], preferredSession: .premarket).contains("夜盘收盘"))
        #expect(!PortfolioViewModel.quoteMatchesActiveSession(result, market: .us, at: now))
        let currentPre = Quote(symbol: "NVDA", name: "NVDA", price: 161, change: 5.54, changePct: 3.56, changeBasis: .previousClose, sector: nil, source: "TradingView盘前延迟数据", sourceTime: now, sessionPhase: .premarket)
        #expect(TradingViewQuoteService.overnightQuote(replacing: currentPre, snapshots: [night], at: now) == nil)
    }

    @Test("socket帧支持粘包、分包、多字节UTF8和心跳，错误长度被拒绝")
    func frameDecoder() throws {
        let content = "{\"name\":\"英伟达\"}"
        let framed = Data((TradingViewSocketFrameDecoder.frame(content) + TradingViewSocketFrameDecoder.frame("~h~1")).utf8)
        var decoder = TradingViewSocketFrameDecoder()
        #expect(try decoder.append(Data(framed.prefix(12))).isEmpty)
        #expect(try decoder.append(Data(framed.dropFirst(12))) == [content, "~h~1"])
        var invalid = TradingViewSocketFrameDecoder()
        #expect(throws: (any Error).self) { try invalid.append(Data("~m~-1~m~x".utf8)) }
    }

    @Test("socket合并增量、隔离未知代码和会话，空值不覆盖成功成交")
    func socketState() throws {
        var state = TradingViewSocketState(sessionID: "qs_test", tickers: ["BOATS:NVDA", "BOATS:MISSING"])
        try state.consume("{\"m\":\"qsd\",\"p\":[\"qs_test\",{\"n\":\"BOATS:NVDA\",\"s\":\"ok\",\"v\":{\"lp\":159.89}}]}")
        #expect(state.quotes.isEmpty)
        try state.consume("{\"m\":\"qsd\",\"p\":[\"qs_test\",{\"n\":\"BOATS:NVDA\",\"s\":\"ok\",\"v\":{\"lp_time\":1794992397}}]}")
        #expect(state.quotes.first?.price == 159.89)
        try state.consume("{\"m\":\"quote_completed\",\"p\":[\"qs_other\",\"BOATS:NVDA\"]}")
        #expect(!state.isComplete)
        try state.consume("{\"m\":\"quote_completed\",\"p\":[\"qs_test\",\"BOATS:NVDA\"]}")
        try state.consume("{\"m\":\"qsd\",\"p\":[\"qs_test\",{\"n\":\"BOATS:MISSING\",\"s\":\"error\"}]}")
        #expect(state.isComplete)
        try state.consume("{\"m\":\"qsd\",\"p\":[\"qs_test\",{\"n\":\"BOATS:NVDA\",\"s\":\"ok\",\"v\":{\"lp\":null}}]}")
        #expect(state.quotes.first?.price == 159.89)
    }

    @Test("美股日K将周日晚间和周一凌晨归为同一交易日")
    func dailyCandles() throws {
        let samples = [
            AssetTrendSample(timestamp: ny("2026-11-15T21:00:00"), totalAssets: 1000),
            AssetTrendSample(timestamp: ny("2026-11-16T01:00:00"), totalAssets: 1010),
            AssetTrendSample(timestamp: ny("2026-11-16T10:00:00"), totalAssets: 1020)
        ]
        let candles = PortfolioViewModel.assetTrendCandles(from: samples, interval: .day)
        #expect(candles.count == 1)
        #expect(candles.first?.start == ny("2026-11-16T00:00:00"))
        #expect(candles.first?.open == 1000)
        #expect(candles.first?.close == 1020)
        let bulk = PortfolioViewModel.assetTrendCandlesByInterval(from: samples, intervals: [.day])
        #expect(bulk[.day] == candles)
    }

    @Test("自动模式夜盘刷新同时更新持仓估值、菜单栏、收益口径和走势")
    @MainActor func refreshAndValuation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "OvernightTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
        defer { try? FileManager.default.removeItem(at: directory); UserDefaults.standard.removePersistentDomain(forName: suite) }
        let now = ny("2026-11-18T01:00:00")
        try #require(PortfolioLedgerStore(directoryURL: directory).save([
            PortfolioTransaction(sequence: 1, kind: .deposit, date: now.addingTimeInterval(-86400), amount: 1000, currency: .usd),
            PortfolioTransaction(sequence: 2, kind: .buy, date: now.addingTimeInterval(-80000), symbol: "NVDA", name: "NVDA", shares: 2, price: 100, amount: 200, currency: .usd)
        ]))
        SecurityProfileStore(directoryURL: directory).save([
            "NVDA": SecurityProfile(symbol: "NVDA", name: "NVDA", sector: "科技", source: "腾讯行情", updatedAt: now, market: .us, instrumentKind: .stock, metadataUpdatedAt: Date())
        ])
        let model = PortfolioViewModel(storageDirectory: directory, preferences: defaults)
        model.quoteDataSourceMode = .automatic
        model.quoteRefreshNow = { now }
        model.quoteRefreshTencentFetcher = { _ in Issue.record("US night should use TradingView"); return [] }
        model.quoteRefreshExchangeRateFetcher = { _ in [] }
        model.quoteRefreshExtendedFetcher = { _, preferred in
            #expect(preferred == .overnight)
            return [Quote(symbol: "NVDA", name: "NVDA", price: 110, change: 10, changePct: 10, changeBasis: .regularClose, sector: nil, source: "TradingView夜盘（BOATS）", sourceTime: now, sessionPhase: .overnight)]
        }
        await model.fetchLatestQuotes()
        #expect(model.holdings.first?.price == 110)
        #expect(model.totalAssets == 1020)
        #expect(model.todayPnl == 20)
        #expect(model.todayPnlPct == 2)
        #expect(model.statusBarPerformance().amountInBaseCurrency == model.todayPnl)
        #expect(model.statusBarPerformance().percent == model.todayPnlPct)
        #expect(model.todayPnlTitle == "夜盘变动")
        #expect(model.todayPnlBasisLabel == "相对常规收盘")
        #expect(model.quoteValuationLabel?.contains("夜盘") == true)
        #expect(model.quoteValuationLabel?.contains("部分未更新") == true)
        #expect(model.assetTrend.last?.totalAssets == 1020)
        // A later outage must not keep claiming a cached night sale is live.
        model.quoteRefreshExtendedFetcher = { _, _ in throw URLError(.timedOut) }
        await model.fetchLatestQuotes()
        #expect(model.quotes["NVDA"]?.sessionPhase == .overnight)
        #expect(model.quotes["NVDA"]?.availability == .cached)
        #expect(model.quotes["NVDA"]?.source.contains("夜盘缓存") == true)
        #expect(model.quotes["NVDA"]?.price == 110)
        #expect(model.todayPnl == 20)
        #expect(model.quoteValuationLabel?.contains("沿用上次报价") == true)
    }

    @Test("混合市场组合不能将美股收盘回退价采样成有效夜盘走势")
    @MainActor func mixedMarketTrendRequiresNightSale() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "OvernightMixedTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
        defer { try? FileManager.default.removeItem(at: directory); UserDefaults.standard.removePersistentDomain(forName: suite) }
        let model = PortfolioViewModel(storageDirectory: directory, preferences: defaults)
        model.holdings = [
            Holding(code: "NVDA", name: "NVDA", shares: 1, cost: 100, price: 155.46, priceChange: 0, priceChangePct: 0, sector: "科技"),
            Holding(code: "600000", name: "银行", shares: 1, cost: 10, price: 10, priceChange: 0, priceChangePct: 0, sector: "银行")
        ]
        let now = ny("2026-11-18T01:00:00")
        model.quotes = [
            "NVDA": fallback(),
            "600000": Quote(symbol: "600000", name: "银行", price: 10, change: 0, changePct: 0, changeBasis: .previousClose, sector: nil, source: "腾讯行情", sourceTime: now, sessionPhase: .regular)
        ]
        model.applyExchangeRates([
            Quote(symbol: "USDCNY", name: "USD/CNY", price: 7, change: 0, changePct: 0,
                  changeBasis: .unknown, sector: nil, source: "腾讯外汇", sourceTime: now),
            Quote(symbol: "USDHKD", name: "USD/HKD", price: 7.8, change: 0, changePct: 0,
                  changeBasis: .unknown, sector: nil, source: "腾讯外汇", sourceTime: now)
        ])
        model.assetTrend = []
        model.recordCurrentAssetTrendSnapshot(sampledAt: now)
        #expect(model.assetTrend.isEmpty)
        let nightQuote = try #require(TradingViewQuoteService.overnightQuote(replacing: fallback(), snapshots: [socket("BOATS:NVDA", 160, now)], at: now))
        model.quotes["NVDA"] = nightQuote
        model.recordCurrentAssetTrendSnapshot(sampledAt: now)
        #expect(model.assetTrend.count == 1)
    }

    private func fallback(baseline: Double? = 155.46) -> Quote {
        Quote(symbol: "NVDA", name: "NVIDIA", price: baseline ?? 155.46, change: -0.68, changePct: -0.44, changeBasis: .previousClose, sector: nil, source: "TradingView常规收盘延迟数据（夜盘不可用，回退）", sourceTime: ny("2026-11-17T09:30:00"), sessionPhase: .regularClose, regularSessionPrice: baseline, regularSessionChange: -0.68, regularSessionChangePct: -0.44, vendorSymbol: "NASDAQ:NVDA", instrumentKind: .stock)
    }
    private func socket(_ ticker: String, _ price: Double, _ time: Date, change: Double? = nil, pct: Double? = nil) -> TradingViewSocketQuote {
        TradingViewSocketQuote(ticker: ticker, price: price, time: time, change: change, changePct: pct)
    }
    private func ny(_ value: String) -> Date {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = USMarketCalendar.timeZone; formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter.date(from: value)!
    }
    private func utc(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
}

@Test("夜盘提示覆盖全部缺失、本次缓存和跨日缓存，文案保持紧凑")
func conciseOvernightStatusStates() {
    let date = Date(timeIntervalSince1970: 1795165200)
    func quote(_ availability: QuoteAvailability, phase: QuoteSessionPhase = .overnight) -> Quote {
        Quote(symbol: "ANT", name: "Anthropic", price: 94, change: -3.17, changePct: -3.26, changeBasis: .regularClose, sector: nil, source: "BOATS原始来源", sourceTime: date, sessionPhase: phase, availability: availability)
    }
    let cases: [([Quote], String)] = [
        ([quote(.live, phase: .regularClose)], "（夜盘未更新，沿用最近报价）"),
        ([quote(.cached)], "（夜盘部分未更新，沿用上次报价）"),
        ([quote(.stale), quote(.cached)], "（沿用历史夜盘价，待更新）")
    ]
    for (quotes, expected) in cases {
        let actual = TradingViewQuoteService.valuationLabel(for: quotes, preferredSession: .overnight)
        #expect(actual == expected)
        #expect(actual.count <= 26)
    }
}
