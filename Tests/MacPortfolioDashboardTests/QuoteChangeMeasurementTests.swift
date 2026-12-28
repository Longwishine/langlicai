import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("持仓日涨跌口径")
struct QuoteChangeMeasurementTests {
    @Test("盘前涨跌从昨收测算到盘前价")
    func resolvesPremarketWindow() {
        let result = resolve(source: "TradingView盘前延迟数据", basis: .previousClose)
        #expect(result.phase == .premarket)
        #expect(result.badgeTitle == "盘前变动")
        #expect(result.startTitle.contains("前一交易日"))
        #expect(result.endTitle.contains("盘前价"))
    }

    @Test("盘中涨跌从昨收测算到盘中价")
    func resolvesRegularWindow() {
        let result = resolve(source: "腾讯行情", basis: .previousClose)
        #expect(result.phase == .regular)
        #expect(result.badgeTitle == "盘中")
        #expect(result.endTitle.contains("盘中价"))
    }

    @Test("盘后涨跌从当日常规收盘测算到盘后价")
    func resolvesPostmarketWindow() {
        let result = resolve(source: "TradingView盘后收盘延迟数据", basis: .regularClose)
        #expect(result.phase == .postmarket)
        #expect(result.badgeTitle == "收盘后变动")
        #expect(result.startTitle.contains("常规收盘价"))
        #expect(result.endTitle.contains("盘后收盘价"))
        #expect(result.detail.contains("测算起点"))
        #expect(result.detail.contains("测算终点"))
    }

    @Test("无盘后报价时不会把常规收盘涨跌误标为盘后")
    func keepsRegularCloseFallbackInRegularWindow() {
        let result = resolve(source: "TradingView常规收盘延迟数据", basis: .previousClose)
        #expect(result.phase == .regular)
        #expect(result.badgeTitle == "盘中")
        #expect(result.endTitle == "当日常规收盘价")
    }

    @Test("盘后可切换为只看盘中的常规时段口径")
    func resolvesRegularSessionOnlyWindow() {
        let quote = makeQuote(source: "TradingView盘后收盘延迟数据", basis: .regularClose)
        let result = QuoteChangeMeasurementResolver.resolve(
            quote: quote,
            market: .us,
            mode: .regularSessionOnly
        )

        #expect(result.phase == .regular)
        #expect(result.badgeTitle == "只看盘中")
        #expect(result.startTitle == "前一交易日常规收盘价")
        #expect(result.endTitle == "最近交易日常规收盘价")
        #expect(result.detail.contains("本卡片"))
    }

    @Test("个股卡片的周末报价和盘后回退都可切换至常规时段并恢复")
    func weekendCardModes() {
        for phase in [QuoteSessionPhase.weekendPerp, .postmarketClose] {
            let quote = Quote(
                symbol: "AAPL", name: "Apple", price: 110, change: 10, changePct: 10,
                changeBasis: .regularClose, sector: nil, source: "测试行情", sourceTime: Date(),
                sessionPhase: phase, regularSessionPrice: 100, regularSessionChange: -2, regularSessionChangePct: -1.96
            )
            for mode in [QuoteChangeMeasurementMode.selectedQuote, .regularSessionOnly, .selectedQuote] {
                let result = QuoteChangeMeasurementResolver.resolve(
                    quote: quote, market: .us, mode: mode, isWeekendReference: phase == .postmarketClose
                )
                #expect((result.badgeTitle == "只看盘中") == (mode == .regularSessionOnly))
                #expect(result.phase.isWeekend == (mode == .selectedQuote))
            }
        }
    }

    @Test("自选常规时段视图同时切换价格、涨跌基准和图表参考报价")
    @MainActor
    func watchlistQuoteModeUsesRegularSessionValues() throws {
        let selected = Quote(
            symbol: "AAPL", name: "Apple", price: 110, change: 10, changePct: 10,
            changeBasis: .regularClose, sector: "Technology", source: "TradingView盘后数据",
            sourceTime: Date(timeIntervalSince1970: 1_784_111_400), sessionPhase: .postmarket,
            regularSessionPrice: 108, regularSessionChange: 1, regularSessionChangePct: 0.93,
            vendorSymbol: "NASDAQ:AAPL"
        )
        let regular = try #require(PortfolioViewModel.quoteForWatchlistMode(
            selected, symbol: "AAPL", regularSessionOnly: true
        ))
        #expect(regular.price == 108)
        #expect(regular.change == 1)
        #expect(regular.changePct == 0.93)
        #expect(regular.changeBasis == .previousClose)
        #expect(regular.sessionPhase == .regularClose)
        #expect(regular.vendorSymbol == selected.vendorSymbol)

        let premarket = Quote(
            symbol: "AAPL", name: "Apple", price: 112, change: 2, changePct: 1.82,
            changeBasis: .previousClose, sector: "Technology", source: "TradingView盘前数据",
            sourceTime: selected.sourceTime, sessionPhase: .premarket,
            regularSessionPrice: 110, regularSessionChange: 3, regularSessionChangePct: 2.80
        )
        let premarketRegular = try #require(PortfolioViewModel.quoteForWatchlistMode(
            premarket, symbol: "AAPL", regularSessionOnly: true
        ))
        #expect(premarketRegular.price == 110)
        #expect(premarketRegular.sessionPhase == .regularClose)

        let selectedAgain = PortfolioViewModel.quoteForWatchlistMode(
            selected, symbol: "AAPL", regularSessionOnly: false
        )
        #expect(selectedAgain == selected)

        let nonUS = PortfolioViewModel.quoteForWatchlistMode(
            selected, symbol: "600000", regularSessionOnly: true
        )
        #expect(nonUS == selected)

        let manual = Quote(
            symbol: "AAPL", name: "Apple", price: 111, change: 0, changePct: 0,
            changeBasis: .manual, sector: nil, source: "手动录入价格", sourceTime: Date(), sessionPhase: .manual
        )
        #expect(PortfolioViewModel.quoteForWatchlistMode(
            manual, symbol: "AAPL", regularSessionOnly: true
        ) == manual)
        #expect(!PortfolioViewModel.effectiveWatchlistRegularSessionOnly(
            true, selectedQuote: manual, market: .us
        ))
        #expect(PortfolioViewModel.effectiveWatchlistRegularSessionOnly(
            true, selectedQuote: selected, market: .us
        ))
    }

    @Test("自选分享沿用行内的常规时段选择")
    @MainActor
    func watchlistShareUsesSelectedSessionQuote() throws {
        let now = Date()
        let suite = "WatchlistShareSession.\(UUID().uuidString)"
        let preferences = try #require(UserDefaults(suiteName: suite))
        preferences.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
        defer { preferences.removePersistentDomain(forName: suite) }
        let snapshot = PortfolioSnapshot(cash: 0, holdings: [], historyDates: [], priceHistory: [:],
                                         indices: [], etfExposures: [], usdCnyRate: 7, dataDate: "2026-06-15")
        let model = PortfolioViewModel(snapshot: snapshot,
                                       storageDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(suite),
                                       preferences: preferences)
        model.quoteRefreshNow = { now }
        model.quotes["AAPL"] = Quote(
            symbol: "AAPL", name: "Apple", price: 110, change: 10, changePct: 10,
            changeBasis: .regularClose, sector: "Technology", source: "测试盘后", sourceTime: now,
            sessionPhase: .postmarket, regularSessionPrice: 100,
            regularSessionChange: 5, regularSessionChangePct: 5
        )
        let item = TrackedSecurity(symbol: "AAPL", name: "Apple", market: .us, instrumentKind: .stock,
                                   addedAt: now, addedBasis: WatchlistAddedBasis(price: 90, date: now, isDailyLow: false))

        let selectedQuote = WatchlistShareSnapshot(items: [item], scope: "全部", mode: .latest, viewModel: model,
                                                   generatedAt: now)
        let regularQuote = WatchlistShareSnapshot(items: [item], scope: "全部", mode: .latest, viewModel: model,
                                                  generatedAt: now, regularSessionOnlySymbols: ["AAPL"])
        #expect(selectedQuote.rows.first?.rate == 10)
        #expect(regularQuote.rows.first?.rate == 5)
        #expect(selectedQuote.rows.first?.current == "$110.00")
        #expect(regularQuote.rows.first?.current == "$100.00")
    }

    @Test("盘后与周末选择报价不替代图表的常规昨收参考")
    func selectedExtendedQuoteDoesNotReplaceRegularChartReference() throws {
        let date = Date(timeIntervalSince1970: 1_784_111_400)
        let regular = Quote(
            symbol: "AAPL", name: "Apple", price: 110, change: 10, changePct: 10,
            changeBasis: .previousClose, sector: nil, source: "常规报价", sourceTime: date,
            sessionPhase: .regularClose
        )
        let extended = Quote(
            symbol: "AAPL", name: "Apple", price: 112, change: 2, changePct: 1.82,
            changeBasis: .regularClose, sector: nil, source: "盘后报价", sourceTime: date,
            sessionPhase: .postmarket, regularSessionPrice: 110,
            regularSessionChange: 10, regularSessionChangePct: 10
        )
        let weekend = Quote(
            symbol: "AAPL", name: "Apple", price: 113, change: 3, changePct: 2.73,
            changeBasis: .regularClose, sector: nil, source: "PERP", sourceTime: date,
            sessionPhase: .weekendPerp, regularSessionPrice: 110,
            regularSessionChange: 10, regularSessionChangePct: 10
        )

        #expect(ChartMinuteHistoryService.previousClose(quote: regular, on: date, market: .us) == 100)
        #expect(ChartMinuteHistoryService.previousClose(quote: extended, on: date, market: .us) == nil)
        #expect(ChartMinuteHistoryService.previousClose(quote: weekend, on: date, market: .us) == nil)
    }

    @Test("缺少独立常规时段报价时不冒充延长时段价格")
    @MainActor
    func watchlistRegularModeDoesNotReuseExtendedPriceWithoutBaseline() {
        let extended = Quote(
            symbol: "AAPL", name: "Apple", price: 110, change: 10, changePct: 10,
            changeBasis: .regularClose, sector: nil, source: "测试盘后报价", sourceTime: Date(),
            sessionPhase: .postmarket
        )
        #expect(PortfolioViewModel.quoteForWatchlistMode(
            extended, symbol: "AAPL", regularSessionOnly: true
        ) == nil)
    }

    @Test("扩展源缺少常规字段时优先采用单独的常规行情快照")
    @MainActor
    func watchlistRegularModeFallsBackToRegularQuoteSnapshot() throws {
        let selected = Quote(
            symbol: "AAPL", name: "Apple", price: 110, change: 10, changePct: 10,
            changeBasis: .regularClose, sector: nil, source: "扩展行情", sourceTime: Date(),
            sessionPhase: .postmarket
        )
        let regular = Quote(
            symbol: "AAPL", name: "Apple", price: 101, change: 1, changePct: 1,
            changeBasis: .previousClose, sector: nil, source: "常规行情", sourceTime: Date(),
            sessionPhase: .regularClose, vendorSymbol: "NASDAQ:AAPL"
        )
        let resolved = try #require(PortfolioViewModel.quoteForWatchlistMode(
            selected, regularQuote: regular, symbol: "AAPL", regularSessionOnly: true
        ))
        #expect(resolved == regular)
        #expect(resolved.price == 101)
        #expect(resolved.changePct == 1)
        #expect(resolved.changeBasis == .previousClose)
    }

    @Test("只看盘中会同步重算该标的整行行情数据")
    func regularSessionOnlyRecalculatesTheSelectedHoldingRow() {
        let holding = Holding(
            code: "AAPL",
            name: "Apple",
            shares: 10,
            cost: 100,
            price: 110,
            priceChange: 2,
            priceChangePct: 1.85,
            sector: "Technology",
            market: .us
        )
        let quote = Quote(
            symbol: "AAPL",
            name: "Apple",
            price: 110,
            change: 2,
            changePct: 1.85,
            changeBasis: .regularClose,
            sector: "Technology",
            source: "TradingView盘后延迟数据",
            sourceTime: Date(timeIntervalSince1970: 1_784_111_400),
            regularSessionPrice: 108,
            regularSessionChange: 1,
            regularSessionChangePct: 0.93
        )

        let result = HoldingRowQuoteValueResolver.resolve(
            holding: holding,
            quote: quote,
            currentPositionWeight: 20,
            mode: .regularSessionOnly
        )

        #expect(result.price == 108)
        #expect(result.dailyChange == 1)
        #expect(result.dailyChangePct == 0.93)
        #expect(result.marketValue == 1_080)
        #expect(result.pnl == 80)
        #expect(result.pnlPct == 8)
        #expect(abs(result.positionWeight - 19.636_363_636) < 0.000_001)
    }

    @Test("周末报价覆盖展示价且不会把 PERP 用于现货估值")
    func weekendDisplayKeepsSpotValuation() throws {
        let time = try #require(ISO8601DateFormatter().date(from: "2026-12-05T00:59:00Z"))
        let spot = Quote(symbol: "AAPL", name: "Apple", price: 100, change: 2, changePct: 2.04,
                         changeBasis: .regularClose, sector: nil, source: "TradingView测试", sourceTime: time,
                         sessionPhase: .postmarketClose)
        let perp = Quote(symbol: "AAPL", name: "Apple", price: 105, change: 5, changePct: 5,
                         changeBasis: .postmarketClose, sector: nil, source: "Polymarket PERP 标记价",
                         sourceTime: time.addingTimeInterval(120), sessionPhase: .weekendPerp)
        let holding = Holding(code: "AAPL", name: "Apple", shares: 10, cost: 90, price: 100,
                              priceChange: 2, priceChangePct: 2.04, sector: "Technology", market: .us)

        let measurement = QuoteChangeMeasurementResolver.resolve(quote: perp, market: .us)
        let values = HoldingRowQuoteValueResolver.resolve(
            holding: holding, quote: perp, currentPositionWeight: 25, mode: .selectedQuote, phase: measurement.phase
        )
        #expect(measurement.badgeTitle == "PERP报价")
        #expect(values.price == 105)
        #expect(values.dailyChangePct == 5)
        #expect(values.marketValue == 1_000)
        #expect(values.pnl == 100)

        let fallback = QuoteChangeMeasurementResolver.resolve(quote: spot, market: .us, isWeekendReference: true)
        #expect(fallback.badgeTitle == "周五盘后价")
        #expect(QuoteChangeMeasurementResolver.weekendChangePct(for: spot, isReference: true) == spot.changePct)
        #expect(QuoteChangeMeasurementResolver.weekendChangePct(for: spot, isReference: false) == nil)
    }

    private func resolve(source: String, basis: QuoteChangeBasis) -> QuoteChangeMeasurement {
        QuoteChangeMeasurementResolver.resolve(quote: makeQuote(source: source, basis: basis), market: .us)
    }

    private func makeQuote(source: String, basis: QuoteChangeBasis) -> Quote {
        Quote(
            symbol: "AAPL",
            name: "Apple",
            price: 200,
            change: 2,
            changePct: 1,
            changeBasis: basis,
            sector: "Technology",
            source: source,
            sourceTime: Date(timeIntervalSince1970: 1_784_111_400),
            regularSessionPrice: 198,
            regularSessionChange: 3,
            regularSessionChangePct: 1.54
        )
    }
}
