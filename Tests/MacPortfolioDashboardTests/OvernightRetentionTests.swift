import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("夜盘最后成功价保留", .serialized)
@MainActor struct OvernightRetentionTests {
    @Test("部分成功、收盘回填、反复全失败、恢复、跨日和重启统一估值")
    func refreshLifecycle() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.model
        let first = ny("2026-11-19T01:00:00")
        model.quoteRefreshNow = { first }
        model.quoteRefreshExtendedFetcher = { _, _ in [sale("NVDA", 110, time: first), sale("MSFT", 220, time: first)] }
        await model.fetchLatestQuotes()
        #expect(model.totalAssets == 1040)
        #expect(model.todayPnl == 40)
        let firstTrendCount = model.assetTrend.count
        let second = first.addingTimeInterval(60)
        model.quoteRefreshNow = { second }
        model.quoteRefreshExtendedFetcher = { _, _ in [sale("NVDA", 112, time: second), close("MSFT", 201, at: second)] }
        await model.fetchLatestQuotes()
        #expect(model.quotes["MSFT"]?.price == 220)
        #expect(model.quotes["MSFT"]?.sourceTime == first)
        #expect(model.quotes["MSFT"]?.availability == .cached)
        #expect(model.totalAssets == 1044)
        #expect(model.todayPnl == 44)
        #expect(model.statusBarPerformance().amountInBaseCurrency == 44)
        #expect(model.statusBarPerformance().percent == model.todayPnlPct)
        #expect(model.assetTrend.count == firstTrendCount)
        for _ in 0..<3 {
            model.quoteRefreshExtendedFetcher = { _, _ in throw URLError(.timedOut) }
            await model.fetchLatestQuotes()
            #expect(model.quotes["MSFT"]?.price == 220)
            #expect(model.quotes["NVDA"]?.price == 112)
            #expect(model.totalAssets == 1044)
            #expect(model.todayPnl == 44)
            #expect(model.assetTrend.count == firstTrendCount)
        }
        // Empty/null upstream results use the same merge path as an exception.
        model.quoteRefreshExtendedFetcher = { _, _ in [] }
        await model.fetchLatestQuotes()
        #expect(model.totalAssets == 1044)
        let quiet = first.addingTimeInterval(7200)
        model.quoteRefreshNow = { quiet }
        await model.fetchLatestQuotes()
        #expect(model.quotes["NVDA"]?.sourceTime == second)
        #expect(model.quotes["NVDA"]?.availability == .cached)
        #expect(model.totalAssets == 1044)
        #expect(model.todayPnl == 44)
        let nextNight = ny("2026-11-20T01:00:00")
        model.quoteRefreshNow = { nextNight }
        await model.fetchLatestQuotes()
        #expect(model.quotes["NVDA"]?.price == 112)
        #expect(model.quotes["NVDA"]?.sourceTime == second)
        #expect(model.quotes["NVDA"]?.availability == .stale)
        #expect(model.totalAssets == 1044)
        #expect(model.todayPnl == 0)
        #expect(QuoteChangeMeasurementResolver.resolve(quote: model.quotes["NVDA"], market: .us).badgeTitle == "历史夜盘缓存")
        let restarted = fixture.restart(at: nextNight)
        #expect(restarted.quotes["NVDA"]?.price == 112)
        #expect(restarted.quotes["NVDA"]?.sourceTime == second)
        #expect(restarted.quotes["NVDA"]?.availability == .stale)
        #expect(restarted.totalAssets == 1044)
        #expect(restarted.todayPnl == 0)
        restarted.quoteRefreshNow = { nextNight }
        restarted.quoteRefreshExtendedFetcher = { _, _ in [sale("NVDA", 118, time: nextNight), sale("MSFT", 225, time: nextNight)] }
        await restarted.fetchLatestQuotes()
        #expect(restarted.quotes["NVDA"]?.availability == .live)
        #expect(restarted.totalAssets == 1061)
        #expect(restarted.todayPnl == 61)
        #expect(OvernightQuoteStore(directoryURL: fixture.directory).load()["NVDA"]?.price == 118)
    }

    @Test("滚动股票池查询与自动刷新通过同一持仓估值和夜盘缓存提交路径")
    func poolQueryCommitsValuation() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let now = ny("2026-11-19T01:00:00")
        let model = fixture.model
        model.quoteRefreshNow = { now }
        model.quoteRefreshExtendedFetcher = { _, _ in [sale("NVDA", 110, time: now), sale("MSFT", 220, time: now)] }
        await model.fetchLatestQuotes()
        let next = now.addingTimeInterval(1)
        model.quoteRefreshNow = { next }
        model.quoteRefreshExtendedFetcher = { symbols, _ in
            #expect(symbols == ["MSFT"])
            return [sale("MSFT", 225, time: next)]
        }
        await model.fetchTokenQuote(for: "MSFT")
        #expect(model.tokenQuote(for: "MSFT")?.price == 225)
        #expect(model.holdings.first { $0.code == "MSFT" }?.price == 225)
        #expect(model.totalAssets == 1045)
        #expect(model.todayPnl == 45)
        #expect(model.statusBarPerformance().amountInBaseCurrency == 45)
        #expect(OvernightQuoteStore(directoryURL: fixture.directory).load()["MSFT"]?.price == 225)
    }

    @Test("跨纽约午夜仍属同次夜盘，原成交与收益基准不改写")
    func midnightAndOldResponse() throws {
        let before = ny("2026-11-18T23:59:00")
        let after = ny("2026-11-19T00:01:00")
        let original = sale("NVDA", 110, time: before)
        let cache = OvernightQuotePolicy.recording([original], into: [:])
        let retained = try #require(OvernightQuotePolicy.merging([close("NVDA", 90, at: after)], requestedSymbols: ["NVDA"], cache: cache, at: after).first)
        #expect(retained.price == 110)
        #expect(retained.availability == .cached)
        #expect(retained.sourceTime == before)
        #expect(retained.change == 10)
        #expect(OvernightQuotePolicy.recording([sale("NVDA", 109, time: before.addingTimeInterval(-1))], into: cache)["NVDA"]?.price == 110)
        #expect(!PortfolioViewModel.quoteMatchesActiveSession(retained, market: .us, at: after))
    }

    @Test("从未取得夜盘时只展示真实阶段报价，不伪造夜盘缓存")
    func noSuccessfulSale() throws {
        let now = ny("2026-11-19T01:00:00")
        let regular = close("NVDA", 100, at: now)
        let result = OvernightQuotePolicy.merging([regular], requestedSymbols: ["NVDA"], cache: [:], at: now)
        #expect(result.first?.sessionPhase == .regularClose)
        #expect(OvernightQuotePolicy.recording([regular], into: [:]).isEmpty)
    }

    @Test("无效缓存文件安全忽略，缺失基准可保留真实价格但不制造收益")
    func invalidAndUnknownBasis() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let file = fixture.directory.appendingPathComponent("overnight-quotes-v1.json")
        try Data("not JSON".utf8).write(to: file)
        #expect(OvernightQuoteStore(directoryURL: fixture.directory).load().isEmpty)
        let now = ny("2026-11-19T01:00:00")
        let noBasis = Quote(symbol: "NVDA", name: "NVDA", price: 110, change: 0, changePct: 0, changeBasis: .unknown, sector: nil, source: "TradingView夜盘（BOATS）（基准暂缺）", sourceTime: now, sessionPhase: .overnight)
        OvernightQuoteStore(directoryURL: fixture.directory).save(["NVDA": noBasis])
        #expect(OvernightQuoteStore(directoryURL: fixture.directory).load()["NVDA"]?.price == 110)
        var partial = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        partial["MSFT"] = NSNull()
        try JSONSerialization.data(withJSONObject: partial).write(to: file)
        #expect(OvernightQuoteStore(directoryURL: fixture.directory).load()["NVDA"]?.price == 110)
        fixture.model.quoteRefreshNow = { now }
        fixture.model.quotes["NVDA"] = noBasis
        #expect(fixture.model.todayContribution(for: try #require(fixture.model.holdings.first { $0.code == "NVDA" })) == nil)
    }

    @MainActor private struct Fixture {
        let directory: URL
        let suite: String
        let defaults: UserDefaults
        let model: PortfolioViewModel
        init() throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("OvernightRetention-\(UUID().uuidString)")
            suite = "OvernightRetention.\(UUID().uuidString)"
            defaults = UserDefaults(suiteName: suite)!
            defaults.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
            let at = ny("2026-11-18T10:00:00")
            try #require(PortfolioLedgerStore(directoryURL: directory).save([
                PortfolioTransaction(sequence: 1, kind: .deposit, date: at, amount: 1000, currency: .usd),
                PortfolioTransaction(sequence: 2, kind: .buy, date: at, symbol: "NVDA", name: "NVDA", shares: 2, price: 100, amount: 200, currency: .usd),
                PortfolioTransaction(sequence: 3, kind: .buy, date: at, symbol: "MSFT", name: "MSFT", shares: 1, price: 200, amount: 200, currency: .usd)
            ]))
            let snapshot = PortfolioSnapshot(cash: 0, holdings: [], historyDates: [], priceHistory: [:], indices: [], etfExposures: [], usdCnyRate: 7, dataDate: "2026-11-18")
            SecurityProfileStore(directoryURL: directory).save(Dictionary(uniqueKeysWithValues: ["NVDA", "MSFT"].map { symbol in
                (symbol, SecurityProfile(symbol: symbol, name: symbol, sector: "科技", source: "测试资料", updatedAt: Date(), market: .us, instrumentKind: .stock, metadataUpdatedAt: Date()))
            }))
            model = PortfolioViewModel(snapshot: snapshot, storageDirectory: directory, preferences: defaults)
            model.quoteDataSourceMode = .automatic
            model.quoteRefreshExchangeRateFetcher = { _ in [] }
            model.quoteRefreshTencentFetcher = { _ in [] }
        }
        func restart(at date: Date) -> PortfolioViewModel {
            let next = PortfolioViewModel(snapshot: model.snapshot, storageDirectory: directory, preferences: defaults, initialQuoteDate: date)
            next.quoteRefreshExchangeRateFetcher = { _ in [] }
            next.quoteRefreshTencentFetcher = { _ in [] }
            return next
        }
        func cleanup() { try? FileManager.default.removeItem(at: directory); UserDefaults.standard.removePersistentDomain(forName: suite) }
    }
}

private func sale(_ symbol: String, _ price: Double, time: Date) -> Quote {
    let base = symbol == "NVDA" ? 100.0 : 200.0
    return Quote(symbol: symbol, name: symbol, price: price, change: price-base, changePct: (price-base)/base*100, changeBasis: .regularClose, sector: "科技", source: "TradingView夜盘（BOATS）", sourceTime: time, sessionPhase: .overnight, regularSessionPrice: base, regularSessionChange: 1, regularSessionChangePct: 1, vendorSymbol: "BOATS:\(symbol)", instrumentKind: .stock)
}
private func close(_ symbol: String, _ price: Double, at date: Date) -> Quote {
    Quote(symbol: symbol, name: symbol, price: price, change: 1, changePct: 1, changeBasis: .previousClose, sector: "科技", source: "TradingView常规收盘（夜盘不可用）", sourceTime: USMarketCalendar.latestRegularClose(at: date), sessionPhase: .regularClose, instrumentKind: .stock)
}
private func ny(_ value: String) -> Date {
    let f=DateFormatter(); f.locale=Locale(identifier:"en_US_POSIX"); f.timeZone=USMarketCalendar.timeZone; f.dateFormat="yyyy-MM-dd'T'HH:mm:ss"; return f.date(from:value)!
}
