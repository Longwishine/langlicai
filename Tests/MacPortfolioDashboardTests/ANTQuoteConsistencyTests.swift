import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("ANT 分时段取价与估值一致", .serialized)
@MainActor struct ANTQuoteConsistencyTests {
    @Test("盘后新价替换旧夜盘估值但不覆盖夜盘存档；池单查、搜索、持仓和minibar一致")
    func postmarketReplacesDisplayedNightButKeepsSavedSale() async throws {
        let suite = "ANTQuoteConsistency.\(UUID().uuidString)"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
        let bought = date("2026-11-19T17:00:00Z")
        try #require(PortfolioLedgerStore(directoryURL: directory).save([
            PortfolioTransaction(sequence: 1, kind: .deposit, date: bought, amount: 1000, currency: .usd),
            PortfolioTransaction(sequence: 2, kind: .buy, date: bought, symbol: "ANT", name: "Anthropic", shares: 5, price: 100, amount: 500, currency: .usd)
        ]))
        SecurityProfileStore(directoryURL: directory).save(["ANT": SecurityProfile(symbol: "ANT", name: "Anthropic", sector: "软件服务", source: "本地身份", updatedAt: Date(), market: .us, vendorSymbol: "NASDAQ:ANT", instrumentKind: .stock, metadataUpdatedAt: Date())])
        let snapshot = PortfolioSnapshot(cash: 0, holdings: [], historyDates: [], priceHistory: [:], indices: [], etfExposures: [], usdCnyRate: 7, dataDate: "2026-11-20")
        let nightTime = date("2026-11-20T07:00:00Z")
        let model = PortfolioViewModel(snapshot: snapshot, storageDirectory: directory, preferences: defaults, initialQuoteDate: nightTime)
        #expect(model.tokenFullName(for: "ANT") == "Anthropic, PBC")
        #expect(model.securityProfiles["ANT"]?.fullName == "Anthropic, PBC")
        model.quoteDataSourceMode = .automatic
        model.quoteRefreshExchangeRateFetcher = { _ in [] }
        model.quoteRefreshTencentFetcher = { _ in [Quote(symbol: "ANT", name: "Anthropic", price: 97.17, change: 0, changePct: 0, changeBasis: .unknown, sector: nil, source: "腾讯行情", sourceTime: bought, sessionPhase: .regular)] }
        let night = Quote(symbol: "ANT", name: "Anthropic", price: 94, change: -3.17, changePct: -3.17 / 97.17 * 100, changeBasis: .regularClose, sector: nil, source: "TradingView夜盘（BOATS）", sourceTime: nightTime, sessionPhase: .overnight, regularSessionPrice: 97.17, vendorSymbol: "BOATS:ANT", instrumentKind: .stock)
        model.quoteRefreshNow = { nightTime }
        model.quoteRefreshExtendedFetcher = { _, _ in [night] }
        await model.fetchLatestQuotes()
        #expect(model.quotes["ANT"]?.price == 94)

        let postTime = date("2026-11-20T22:00:00Z")
        model.quoteRefreshNow = { postTime }
        var postPrice = 92.01
        model.quoteRefreshExtendedFetcher = { _, phase in
            #expect(phase == .postmarket)
            return [Quote(symbol: "ANT", name: "Anthropic", price: postPrice, change: postPrice - 97.17, changePct: (postPrice - 97.17) / 97.17 * 100, changeBasis: .regularClose, sector: nil, source: "TradingView盘后延迟数据", sourceTime: postTime, sessionPhase: .postmarket, regularSessionPrice: 97.17, vendorSymbol: "NASDAQ:ANT", instrumentKind: .stock)]
        }
        let ledgerBefore = model.transactions
        await model.fetchLatestQuotes()
        let holding = try #require(model.holdings.first)
        #expect(model.quotes["ANT"]?.sessionPhase == .postmarket)
        #expect(model.quotes["ANT"]?.price == 92.01)
        #expect(holding.currency == .usd && holding.price == 92.01)
        #expect(abs(holding.pnl + 39.95) < 0.000001)
        #expect(abs(try #require(model.todayContribution(for: holding)) + 25.8) < 0.000001)
        #expect(model.statusBarPerformance().amountInBaseCurrency == model.todayPnl)
        #expect(model.statusBarPerformance().percent == model.todayPnlPct)
        #expect(model.minibarSharePayload().rows.first?.priceText == "$92.01")
        #expect(model.minibarSharePayload().rows.first?.contributionText == "-$25.80")
        #expect(OvernightQuoteStore(directoryURL: directory).load()["ANT"]?.sourceTime == nightTime)
        #expect(OvernightQuoteStore(directoryURL: directory).load()["ANT"]?.price == 94)

        postPrice = 93
        await model.fetchTokenQuote(for: "ANT")
        #expect(model.tokenQuote(for: "ANT")?.price == 93)
        #expect(abs(model.todayPnl + 20.85) < 0.000001)
        await model.searchTencentQuote(input: "Anthropic", market: .us)
        #expect(model.tencentSymbolSearchResult?.price == 93)
        #expect(model.quotes["ANT"]?.sessionPhase == .postmarket)
        #expect(model.holdings.first?.price == 93)
        #expect(model.transactions == ledgerBefore)

        model.quoteDataSourceMode = .tencentOnly
        await model.searchTencentQuote(input: "ANT", market: .us)
        #expect(model.tencentSymbolSearchResult?.price == 97.17)
        #expect(model.quotes["ANT"]?.source == "腾讯行情")
        #expect(model.quoteDataSourceMode == .tencentOnly)
        #expect(OvernightQuoteStore(directoryURL: directory).load()["ANT"]?.price == 94)

        // A response started under automatic mode cannot overwrite the user's
        // regular-session quote if they switch modes while the search awaits it.
        model.quoteDataSourceMode = .automatic
        model.quoteRefreshExtendedFetcher = { _, _ in
            model.quoteDataSourceMode = .tencentOnly
            return [night]
        }
        await model.searchTencentQuote(input: "ANT", market: .us)
        #expect(model.quoteDataSourceMode == .tencentOnly)
        #expect(model.quotes["ANT"]?.price == 97.17 && model.quotes["ANT"]?.source == "腾讯行情")
    }

    @Test("真实公共行情修复后采样", .enabled(if: ProcessInfo.processInfo.environment["LANGLICAI_ANT_LIVE_QA"] != nil))
    func liveProductionSampling() async throws {
        let service = TradingViewQuoteService()
        let delayed = try await service.fetch(symbols: ["ANT", "MSFT"], preferredSession: .delayed)
        let ant = try #require(delayed.first { $0.symbol == "ANT" })
        #expect(ant.price.isFinite && ant.price > 0)
        #expect(ant.changeBasis == .regularClose)
        let baseline = try #require(ant.regularSessionPrice)
        #expect(abs(ant.price - baseline - ant.change) < 0.000001)
        let automatic = try await service.fetch(symbols: ["ANT"], preferredSession: .overnight)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let output: [String: Any] = [
            "capturedAtUTC": ISO8601DateFormatter().string(from: Date()),
            "delayedPostmarket": try JSONSerialization.jsonObject(with: encoder.encode(delayed)),
            "currentOvernightOrExplicitFallback": try JSONSerialization.jsonObject(with: encoder.encode(automatic)),
            "note": "Scanner times are session anchors. This is a snapshot after 20:00 ET, not continuous after-hours price movement. BOATS is an independent overnight session."
        ]
        let folder = try #require(ProcessInfo.processInfo.environment["LANGLICAI_ANT_LIVE_QA"])
        try JSONSerialization.data(withJSONObject: output, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: folder).appendingPathComponent("fixed-production-quotes.json"))
    }

    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
}
