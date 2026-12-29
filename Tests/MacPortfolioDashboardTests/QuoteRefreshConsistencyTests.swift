import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("行情刷新一致性")
@MainActor
struct QuoteRefreshConsistencyTests {
    @Test("成功获取新汇率后总资产与趋势尾点均为190美元")
    func successfulRefreshUsesNewExchangeRateInAssetsAndTrend() async throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        let model = fixture.model
        model.quoteDataSourceMode = .tencentOnly
        model.quoteRefreshNow = { Self.fixedNow }
        model.quoteRefreshTencentFetcher = { symbols in
            symbols.compactMap { symbol in
                symbol == "600000" ? Self.quote(symbol: symbol, price: 140, source: "腾讯行情") : nil
            }
        }
        model.quoteRefreshExtendedFetcher = { _, _ in [] }
        model.quoteRefreshExchangeRateFetcher = { _ in
            [Self.quote(symbol: "USDCNY", price: 10, source: "腾讯行情", instrumentKind: .exchangeRate),
             Self.quote(symbol: "USDHKD", price: 7.8, source: "腾讯行情", instrumentKind: .exchangeRate)]
        }
        await model.fetchLatestQuotes()
        #expect(abs(model.totalAssets - 190) < 0.000001)
        #expect(abs(try #require(model.assetTrend.last?.totalAssets) - 190) < 0.000001)
        #expect(model.quotes["600000"]?.source == "腾讯行情")
        #expect(model.currentUsdCnyRate == 10)
    }

    @Test("汇率失败仍提交股票、沿用旧汇率并清除旧非盘中标签")
    func exchangeFailureCommitsStockAndRetainsPreviousRate() async throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        let model = fixture.model
        model.quoteDataSourceMode = .tencentOnly
        model.quoteRefreshNow = { Self.fixedNow }
        model.quoteValuationLabel = "旧非盘中估值标签"
        model.quoteRefreshTencentFetcher = { symbols in
            symbols.compactMap { symbol in
                symbol == "600000" ? Self.quote(symbol: symbol, price: 140, source: "腾讯行情") : nil
            }
        }
        model.quoteRefreshExtendedFetcher = { _, _ in [] }
        model.quoteRefreshExchangeRateFetcher = { _ in throw URLError(.notConnectedToInternet) }
        await model.fetchLatestQuotes()
        #expect(model.quotes["600000"]?.price == 140)
        #expect(model.quotes["600000"]?.source == "腾讯行情")
        #expect(model.currentUsdCnyRate == 7)
        #expect(abs(model.totalAssets - 228.57142857142856) < 0.000001)
        #expect(model.quoteValuationLabel == nil)
        #expect(model.logs.contains { $0.summary.contains("汇率同步失败") })
    }

    @Test("仅输入 A 股代码后，延长时段行情故障不阻塞腾讯取名和持仓明细")
    func chinaStockNamesSurviveExtendedQuoteFailure() async throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        let model = fixture.model
        try recordChinaNamesFixture(in: model)
        model.quoteRefreshTencentFetcher = { symbols in
            Self.chinaNames.compactMap { symbol, name in
                symbols.contains(symbol) ? Self.quote(symbol: symbol, name: name, price: 100, source: "腾讯行情") : nil
            }
        }

        await model.fetchLatestQuotes()

        try verifyChinaNames(in: model)
        #expect(model.detailTitle(for: "600000") == "浦发银行")
        #expect(model.logs.contains { $0.source.hasPrefix("美股") && $0.summary.contains("抓取失败") })
    }

    @Test("真实腾讯行情补齐沪深与北交所持仓名称",
          .enabled(if: ProcessInfo.processInfo.environment["TENCENT_LIVE_INTEGRATION"] == "1"),
          .timeLimit(.minutes(2)))
    func liveChinaStockNamesReachHoldingDetails() async throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        let model = fixture.model
        try recordChinaNamesFixture(in: model)

        await model.fetchLatestQuotes()

        try verifyChinaNames(in: model)
    }

    @Test("自动模式切换为只看盘中再切回时旧请求不能提交，二次请求可完成", .timeLimit(.minutes(1)))
    func obsoleteRequestCannotCommitDuringModeSwitch() async throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        let model = fixture.model
        let firstFX = AsyncGate()
        let secondFX = AsyncGate()
        let requestCounter = RequestCounter()
        model.quoteRefreshNow = { Self.fixedNow }
        model.quoteValuationLabel = "旧非盘中估值标签"
        model.quoteRefreshTencentFetcher = { symbols in
            let request = await requestCounter.next()
            let price = request == 1 ? 120.0 : 140.0
            return symbols.compactMap { symbol in
                symbol == "600000" ? Self.quote(symbol: symbol, price: price, source: "腾讯行情") : nil
            }
        }
        model.quoteRefreshExtendedFetcher = { _, _ in [] }
        model.quoteRefreshExchangeRateFetcher = { _ in
            let request = await requestCounter.fxRequest()
            if request == 1 { await firstFX.arriveAndWait() }
            else { await secondFX.arriveAndWait() }
            return [Self.quote(symbol: "USDCNY", price: request == 1 ? 8 : 10, source: "腾讯行情", instrumentKind: .exchangeRate),
                    Self.quote(symbol: "USDHKD", price: request == 1 ? 7.7 : 7.8, source: "腾讯行情", instrumentKind: .exchangeRate)]
        }

        let firstTask = Task { await model.fetchLatestQuotes() }
        await firstFX.waitUntilStarted()
        model.setQuoteDataSourceMode(.tencentOnly)
        model.setQuoteDataSourceMode(.automatic)
        await firstFX.release()
        await secondFX.waitUntilStarted()

        #expect(model.quotes["600000"] == nil)
        #expect(model.currentUsdCnyRate == 7)
        #expect(model.quoteValuationLabel == "旧非盘中估值标签")

        await secondFX.release()
        await Self.waitUntilFetchingFinishes(model)
        _ = await firstTask.value
        #expect(model.quotes["600000"]?.price == 140)
        #expect(model.currentUsdCnyRate == 10)
        #expect(model.quoteValuationLabel == nil)
        #expect(abs(model.totalAssets - 190) < 0.000001)
    }

    @Test("可以在暂停自动刷新时手动更新，停用状态继续保存")
    func manualRefreshWhileAutoRefreshIsPaused() async throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        let model = fixture.model
        model.quoteDataSourceMode = .tencentOnly
        model.quoteRefreshNow = { Self.fixedNow }
        model.isQuoteFetchingPaused = true
        var requests = 0
        model.quoteRefreshTencentFetcher = { _ in
            requests += 1
            return [Self.quote(symbol: "600000", price: 110, source: "腾讯行情")]
        }
        model.quoteRefreshExchangeRateFetcher = { _ in [] }

        await model.fetchLatestQuotes()
        #expect(requests == 0)
        await model.fetchLatestQuotes(manual: true)
        #expect(requests == 1)
        #expect(model.quotes["600000"]?.price == 110)
        #expect(model.isQuoteFetchingPaused)
        #expect(UserDefaults(suiteName: fixture.suiteName)?.bool(forKey: "autoQuoteRefreshPaused") == true)
    }

    private struct Fixture {
        let directory: URL
        let suiteName: String
        let model: PortfolioViewModel
        @MainActor func cleanup() {
            _ = AssetTrendStore(directoryURL: directory).save(model.assetTrend)
            try? FileManager.default.removeItem(at: directory)
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
        }
    }

    private func makeFixture() throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("QuoteRefreshConsistencyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suiteName = "QuoteRefreshConsistencyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defaults.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
        let ledger = PortfolioLedgerStore(directoryURL: directory)
        let transactions = [
            PortfolioTransaction(sequence: 1, kind: .deposit, date: Self.fixedNow, amount: 100, currency: .usd),
            PortfolioTransaction(sequence: 2, kind: .deposit, date: Self.fixedNow, amount: 700, currency: .cny),
            PortfolioTransaction(sequence: 3, kind: .buy, date: Self.fixedNow, symbol: "600000", name: "浦发银行", shares: 5, price: 100, amount: 500, currency: .cny)
        ]
        try #require(ledger.save(transactions))
        SecurityProfileStore(directoryURL: directory).save([
            "600000": SecurityProfile(symbol: "600000", name: "浦发银行", sector: "银行", source: "腾讯行情", updatedAt: Date(), market: .chinaA, instrumentKind: .stock, metadataUpdatedAt: Date())
        ])
        let snapshot = PortfolioSnapshot(cash: 0, holdings: [], historyDates: [], priceHistory: [:], indices: [], etfExposures: [], usdCnyRate: 7, dataDate: "2026-09-04")
        let model = PortfolioViewModel(snapshot: snapshot, storageDirectory: directory, preferences: defaults)
        return Fixture(directory: directory, suiteName: suiteName, model: model)
    }

    private static let fixedNow = ISO8601DateFormatter().date(from: "2026-09-04T02:00:00Z")!
    private static let chinaNames = ["600519": "贵州茅台", "000001": "平安银行", "920002": "万达轴承"]

    private func recordChinaNamesFixture(in model: PortfolioViewModel) throws {
        model.isQuoteFetchingPaused = true
        model.quoteDataSourceMode = .automatic
        model.quoteRefreshNow = { Self.fixedNow }
        model.trackedSecurities = [TrackedSecurity(symbol: "AAPL", name: "Apple", market: .us, instrumentKind: .stock)]
        model.quoteRefreshExtendedFetcher = { _, _ in throw URLError(.timedOut) }
        model.quoteRefreshExchangeRateFetcher = { _ in
            [Self.quote(symbol: "USDCNY", price: 7, source: "腾讯行情", instrumentKind: .exchangeRate)]
        }
        for symbol in Self.chinaNames.keys.sorted() {
            model.securityProfiles[symbol] = SecurityProfile(
                symbol: symbol, name: symbol, sector: "A股", source: "腾讯公司资料",
                updatedAt: Date(), market: .chinaA, instrumentKind: .stock, metadataUpdatedAt: Date()
            )
            try #require(model.addTransaction(kind: .buy, symbol: symbol, name: "", shares: 1, price: 10, amount: 0))
        }
        model.isQuoteFetchingPaused = false
    }

    private func verifyChinaNames(in model: PortfolioViewModel) throws {
        for (symbol, name) in Self.chinaNames {
            let holding = try #require(model.holdings.first { $0.code == symbol })
            #expect(holding.market == .chinaA && holding.currency == .cny)
            #expect(model.quotes[symbol]?.source == "腾讯行情")
            #expect(model.quotes[symbol]?.name == name)
            #expect(holding.name == name)
            #expect(model.detailTitle(for: symbol, fallbackName: holding.name) == name)
        }
    }

    private static func quote(symbol: String, name: String? = nil, price: Double, source: String, instrumentKind: SecurityInstrumentKind = .stock) -> Quote {
        Quote(symbol: symbol, name: name ?? symbol, price: price, change: 1, changePct: 1, changeBasis: .previousClose, sector: "银行", source: source, sourceTime: fixedNow, sessionPhase: .regular, instrumentKind: instrumentKind)
    }
    private static func waitUntilFetchingFinishes(_ model: PortfolioViewModel) async {
        for _ in 0..<2_000 where model.isFetching { await Task.yield() }
        #expect(!model.isFetching)
    }
}

private actor AsyncGate {
    private var started = false
    private var startedWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseContinuation: CheckedContinuation<Void, Never>?
    func arriveAndWait() async {
        started = true
        startedWaiters.forEach { $0.resume() }
        startedWaiters.removeAll()
        await withCheckedContinuation { continuation in releaseContinuation = continuation }
    }
    func waitUntilStarted() async {
        guard !started else { return }
        await withCheckedContinuation { continuation in startedWaiters.append(continuation) }
    }
    func release() { releaseContinuation?.resume(); releaseContinuation = nil }
}

private actor RequestCounter {
    private var quoteCount = 0
    private var fxCount = 0
    func next() -> Int { quoteCount += 1; return quoteCount }
    func fxRequest() -> Int { fxCount += 1; return fxCount }
}
