import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("按报价基准计算交易窗口收益")
@MainActor
struct PortfolioSessionPerformanceTests {
    @Test("新仓从成交价起算，覆盖零收益、盈利以及昨晚盘后买入")
    func entry() throws {
        try withModel { model in
            let tuesday = "2026-11-24"
            model.quoteRefreshNow = { Self.at(tuesday, "10:50") }
            try fill(model, .buy, shares: 10, price: 90, at: Self.at("2026-11-23", "18:00"))
            mark(model, price: 90, baseline: 100, at: Self.at(tuesday, "10:45"), phase: .regular)
            #expect(model.todayPnl == 0)
            #expect(model.statusBarPerformance().hasData)
            mark(model, price: 91, baseline: 100, at: Self.at(tuesday, "10:46"), phase: .regular)
            #expect(model.todayPnl == 10)
            #expect(model.sessionPerformance().openingAssets == 2_000)

            model.quoteRefreshNow = { Self.at(tuesday, "08:05") }
            mark(model, price: 91, baseline: 100, at: Self.at(tuesday, "08:00"), phase: .premarket)
            #expect(model.todayPnl == 10)
        }
    }

    @Test("扫描器时段锚点之后的成交使用有效估值截止时间")
    func scannerAnchor() throws {
        try withModel { model in
            let day = "2026-11-24"
            let anchor = Self.at(day, "09:30")
            let measuredAt = Self.at(day, "10:45")
            model.quoteRefreshNow = { measuredAt }
            try fill(model, .buy, shares: 10, price: 90, at: Self.at(day, "10:00"))
            let selection = TradingViewQuoteSelection(
                values: QuoteValues(price: 91, change: -9, changePct: -9),
                phase: .regular, sourceTime: anchor
            )
            let pricedThrough = TradingViewQuoteService.scannerValuationTime(
                for: selection, observedAt: measuredAt, updateMode: "delayed_streaming_900"
            )
            #expect(pricedThrough == Self.at(day, "10:30"))
            mark(model, price: 91, baseline: 100, at: anchor, phase: .regular, pricedThrough: pricedThrough)
            #expect(model.todayPnl == 10)

            try fill(model, .buy, shares: 1, price: 90, at: Self.at(day, "10:35"))
            #expect(!model.statusBarPerformance().hasData)
        }
    }

    @Test("缺少展示币种汇率时，不将预设汇率当作当日收益")
    func waitsForDisplayExchangeRate() throws {
        try withModel { model in
            let now = Self.at("2026-11-24", "10:50")
            model.quoteRefreshNow = { now }
            try fill(model, .buy, shares: 10, price: 90, at: Self.at("2026-11-23", "18:00"))
            mark(model, price: 92, baseline: 100, at: now, phase: .regular)
            model.currency = .hkd

            let pending = model.sessionPerformance()
            #expect(pending.missingExchangeRate)
            #expect(!pending.hasData)
            #expect(model.portfolioReturnSharePayload(scope: .daily) == nil)

            model.quotes["USDHKD"] = Quote(symbol: "USDHKD", name: "USD/HKD", price: 7.8, change: 0,
                                           changePct: 0, changeBasis: .unknown, sector: nil,
                                           source: "腾讯外汇", sourceTime: now)
            model.quotes["USDCNY"] = Quote(symbol: "USDCNY", name: "USD/CNY", price: 7, change: 0,
                                           changePct: 0, changeBasis: .unknown, sector: nil,
                                           source: "腾讯外汇", sourceTime: now)
            let ready = model.sessionPerformance()
            #expect(ready.hasData && !ready.missingExchangeRate)
            #expect(ready.amount == 20)
        }
    }

    @Test("旧仓加仓、部分卖出、清仓、出入金与分享统一计算")
    func executions() throws {
        try withModel { model in
            let day = "2026-11-24"
            model.quoteRefreshNow = { Self.at(day, "11:30") }
            try fill(model, .buy, shares: 10, price: 100, at: Self.at("2026-11-23", "12:00"))
            try fill(model, .buy, shares: 10, price: 90, at: Self.at(day, "10:10"))
            try fill(model, .deposit, price: 500, at: Self.at(day, "10:12"))
            try fill(model, .withdrawal, price: 75, at: Self.at(day, "10:13"))
            mark(model, price: 91, baseline: 100, at: Self.at(day, "11:05"), phase: .regular)
            #expect(model.todayPnl == -80)
            #expect(model.todayPnlPct == -4)
            try fill(model, .sell, shares: 4, price: 92, at: Self.at(day, "10:23"))
            #expect(model.todayPnl == -76)
            #expect(model.sessionPerformance().openingAssets == 2_000)

            try fill(model, .sell, shares: 16, price: 91, at: Self.at(day, "11:10"))
            #expect(model.holdings.isEmpty)
            #expect(model.quoteSymbols(includeETFConstituents: false).contains("AAPL"))
            #expect(model.todayPnl == -76)
            #expect(model.todayPnlPct == -3.8)
            #expect(model.statusBarContributionBreakdown().lossTotal == 76)
            let minibar = model.minibarSharePayload()
            #expect(minibar.amount == -76)
            #expect(minibar.rows.first?.positionText == "已清仓")
            #expect(minibar.rows.first?.contributionValue == -76)
            #expect(model.portfolioReturnSharePayload(scope: .daily)?.unrealizedReturnPct == -3.8)
        }
    }

    @Test("无行情的窗口内完整往返用成交价，换到下个窗口后移出明细")
    func closedRoundTrip() throws {
        try withModel { model in
            let day = "2026-11-24"
            model.quoteRefreshNow = { Self.at(day, "11:30") }
            try fill(model, .buy, shares: 10, price: 90, at: Self.at(day, "10:00"))
            try fill(model, .sell, shares: 10, price: 92, at: Self.at(day, "11:00"))
            #expect(model.todayPnl == 20)
            #expect(model.todayPnlPct == 1)
            model.quoteRefreshNow = { Self.at("2026-11-25", "11:30") }
            #expect(!model.statusBarPerformance().hasData)
            #expect(!model.quoteSymbols(includeETFConstituents: false).contains("AAPL"))
        }
    }

    @Test("窗口内高频买卖以流水精度汇总，不累积二进制浮点误差")
    func preciseWindowTradeAccumulation() throws {
        try withModel { model in
            let now = Self.at("2026-11-24", "11:30")
            model.quoteRefreshNow = { now }
            let tradeDate = now.addingTimeInterval(-30)
            var transactions: [PortfolioTransaction] = []
            transactions.reserveCapacity(2_000)
            for index in 0..<1_000 {
                let firstSequence = Int64(index * 2 + 1)
                transactions.append(PortfolioTransaction(
                    sequence: firstSequence, kind: .buy, date: tradeDate,
                    symbol: "AAPL", name: "Apple", shares: 1, price: 0.01, amount: 0.01
                ))
                transactions.append(PortfolioTransaction(
                    sequence: firstSequence + 1, kind: .sell, date: tradeDate,
                    symbol: "AAPL", name: "Apple", shares: 1, price: 0.02, amount: 0.02
                ))
            }
            try model.importLedgerCSV(transactions, mode: .replace)
            model.quotes["AAPL"] = Quote(
                symbol: "AAPL", name: "Apple", price: 0.02, change: 0.01, changePct: 100,
                changeBasis: .previousClose, sector: nil, source: "test", sourceTime: now,
                sessionPhase: .regular
            )

            let performance = model.sessionPerformance()
            #expect(performance.hasData)
            #expect(performance.rows.first { $0.code == "AAPL" }?.amount == 10)
            #expect(performance.amount == 10)
        }
    }

    @Test("收盘报价冻结窗口收益，之后成交只还原开盘资产")
    func frozenCloseKeepsWindowAndCashAdjustment() throws {
        try withModel { model in
            let now = Self.at("2026-11-24", "18:00")
            model.quoteRefreshNow = { now }
            try fill(model, .buy, shares: 10, price: 90, at: Self.at("2026-11-23", "12:00"))
            try fill(model, .buy, shares: 1, price: 110, at: Self.at("2026-11-24", "16:30"))
            mark(model, price: 110, baseline: 100, at: Self.at("2026-11-24", "16:00"), phase: .regularClose)

            let performance = model.sessionPerformance()
            #expect(performance.rows.first { $0.code == "AAPL" }?.amount == 100)
            #expect(performance.openingAssets == 2_100)
        }
    }

    @Test("切换至盘后基准时，旧仓重置到常规收盘，新仓从成交价起算")
    func postmarketBasis() throws {
        try withModel { model in
            let day = "2026-11-24"
            model.quoteRefreshNow = { Self.at(day, "18:15") }
            try fill(model, .buy, shares: 10, price: 90, at: Self.at(day, "15:00"))
            try fill(model, .buy, shares: 1, price: 97, at: Self.at(day, "17:00"))
            mark(model, price: 96, baseline: 95, at: Self.at(day, "18:10"), phase: .postmarket)
            #expect(model.todayPnl == 9)
            #expect(model.sessionPerformance().openingAssets == 2_050)
        }
    }

    @Test("周末按周五常规收盘分别计量 PERP 和盘后变动")
    func weekendPerformance() async throws {
        let (model, cleanup) = try makeModel()
        defer { cleanup() }
        let friday = "2026-12-04"
        let now = Self.at("2026-12-05", "18:00")
        model.quoteRefreshNow = { now }
        model.quotes["USDCNY"] = Quote(
            symbol: "USDCNY", name: "USD/CNY", price: 7, change: 0, changePct: 0,
            changeBasis: .unknown, sector: nil, source: "Test", sourceTime: now
        )
        model.quotes["USDHKD"] = Quote(
            symbol: "USDHKD", name: "USD/HKD", price: 7.8, change: 0, changePct: 0,
            changeBasis: .unknown, sector: nil, source: "Test", sourceTime: now
        )
        try fill(model, .buy, shares: 10, price: 90, at: Self.at(friday, "12:00"))
        try fill(model, .buy, shares: 2, price: 40, at: Self.at(friday, "12:00"), symbol: "KO")
        try fill(model, .buy, shares: 1, price: 100, at: Self.at(friday, "12:00"), symbol: "NVDA")
        try #require(model.addTransaction(
            kind: .deposit, symbol: "", name: "", shares: 0, price: 0, amount: 700,
            currency: .cny, date: Self.at(friday, "12:00")
        ))
        try fill(model, .buy, shares: 1, price: 70, at: Self.at(friday, "12:00"), symbol: "600000")
        #expect(!model.sessionPerformance().hasData)
        #expect(model.sessionPerformance().rows.first { $0.code == "600000" }?.amount == 0)
        mark(model, price: 100, baseline: 96, at: Self.at(friday, "20:00"), phase: .postmarketClose)
        mark(model, price: 50, baseline: 48, at: Self.at(friday, "20:00"), phase: .postmarketClose, symbol: "KO")
        mark(model, price: 105, baseline: 102, at: Self.at(friday, "16:00"), phase: .regularClose, symbol: "NVDA")
        mark(model, price: 77, baseline: 74, at: Self.at(friday, "02:00"), phase: .regularClose, symbol: "600000")
        try fill(model, .deposit, price: 100, at: Self.at("2026-12-05", "15:00"))

        model.quoteRefreshExtendedFetcher = { _, _ in [] }
        model.quoteRefreshTencentFetcher = { _ in [] }
        model.quoteRefreshExchangeRateFetcher = { _ in [] }
        model.quoteRefreshPerpFetcher = { _ in
            ["AAPL": WeekendPerpMark(price: 103, sourceTime: now, vendorSymbol: "AAPL"),
             "NVDA": WeekendPerpMark(price: 107, sourceTime: now, vendorSymbol: "NVDA")]
        }
        model.isQuoteFetchingPaused = false
        await model.fetchLatestQuotes()

        let performance = model.sessionPerformance()
        #expect(performance.hasData)
        #expect(performance.amount == 76)
        #expect(performance.openingAssets == 2_182)
        #expect(performance.rows.first { $0.code == "KO" }?.amount == 4)
        #expect(performance.rows.first { $0.code == "600000" }?.amount == 0)
        #expect(performance.rows.contains { $0.code == "NVDA" && $0.amount == 2 })
        #expect(model.displayQuote(for: "AAPL")?.price == 103)
        #expect(model.displayQuote(for: "KO")?.price == 50)
        #expect(model.displayQuote(for: "NVDA")?.price == 107)
        let share = model.holdingsProfitCollagePayload(scope: .daily, generatedAt: now)
        #expect(share.scope == .weekend)
        #expect(share.scope.metricTitle == "周末变动率")
        #expect(share.cards.allSatisfy { $0.scope == .weekend })
        #expect(share.summary?.returnPct != nil)
        #expect(abs((share.summary?.returnPct ?? 0) - performance.percent) > 0.1)

        model.isQuoteFetchingPaused = true
        try fill(model, .sell, shares: 2, price: 102, at: Self.at("2026-12-05", "16:00"))
        #expect(model.todayPnl == 74)
        try fill(model, .sell, shares: 8, price: 104, at: Self.at("2026-12-05", "17:00"))
        let afterSale = model.sessionPerformance()
        #expect(afterSale.rows.contains { $0.code == "AAPL" && $0.holding == nil && $0.amount == 76 })
        #expect(afterSale.openingAssets == 2_182)

        model.quoteRefreshNow = { Self.at("2026-12-06", "20:00") }
        #expect(model.weekendPerpQuote(for: "AAPL") == nil)
        #expect(model.displayQuote(for: "AAPL")?.price == 100)
    }

    private func withModel(_ test: (PortfolioViewModel) throws -> Void) throws {
        let (model, cleanup) = try makeModel()
        defer { cleanup() }
        try test(model)
    }

    private func makeModel() throws -> (PortfolioViewModel, () -> Void) {
        let suite = "PortfolioSessionPerformanceTests.\(UUID().uuidString)"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let preferences = try #require(UserDefaults(suiteName: suite))
        preferences.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
        preferences.set(7.0, forKey: "currentUsdCnyRate")
        preferences.set(7.8, forKey: "currentUsdHkdRate")
        let portfolio = PortfolioSnapshot(
            cash: 2_000, holdings: [], historyDates: [], priceHistory: [:], indices: [], etfExposures: [], usdCnyRate: 7, dataDate: "2026-11-20"
        )
        let model = PortfolioViewModel(snapshot: portfolio, storageDirectory: directory, preferences: preferences)
        model.currency = .usd
        model.isQuoteFetchingPaused = true
        model.quoteDataSourceMode = .automatic
        return (model, {
            try? FileManager.default.removeItem(at: directory)
            UserDefaults.standard.removePersistentDomain(forName: suite)
        })
    }

    private func fill(
        _ model: PortfolioViewModel, _ kind: PortfolioTransactionKind, shares: Double = 0,
        price: Double, at date: Date, symbol: String = "AAPL"
    ) throws {
        let saved = model.addTransaction(
            kind: kind, symbol: symbol, name: symbol, shares: shares, price: price, amount: price, date: date
        )
        try #require(saved, Comment(rawValue: model.transactionErrorMessage ?? ""))
    }

    private func mark(
        _ model: PortfolioViewModel, price: Double, baseline: Double, at date: Date,
        phase: QuoteSessionPhase, pricedThrough: Date? = nil, symbol: String = "AAPL"
    ) {
        model.quotes[symbol] = Quote(
            symbol: symbol, name: symbol, price: price, change: price - baseline,
            changePct: (price / baseline - 1) * 100,
            changeBasis: phase == .postmarket || phase == .postmarketClose ? .regularClose : .previousClose,
            sector: nil, source: "TradingView Test", sourceTime: date,
            sessionPhase: phase, pricedThrough: pricedThrough
        )
    }

    private static func at(_ day: String, _ clock: String) -> Date {
        ISO8601DateFormatter().date(from: "\(day)T\(clock):00-05:00")!
    }
}
