import Foundation
import AppKit
import SwiftUI
import Testing
@testable import MacPortfolioDashboard

@Suite("状态栏与应用收益一致性")
@MainActor
struct PortfolioStatusBarTests {
    @Test("持仓滚动容器禁用系统滚动条，停止滚动后独立隐藏指示条")
    func contributionScrollbarActuallyHides() async throws {
        let scroll = PortfolioContributionNativeScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        scroll.setContent(AnyView(Text("持仓列表").frame(height: 600)), height: 600)
        scroll.layoutSubtreeIfNeeded()
        #expect(!scroll.hasVerticalScroller)
        #expect(!scroll.hasHorizontalScroller)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 80))
        scroll.reflectScrolledClipView(scroll.contentView)
        await Task.yield()
        #expect(scroll.contentView.bounds.minY == 80)
        #expect(scroll.indicatorOpacity == 1)
        try await Task.sleep(for: .milliseconds(1100))
        #expect(scroll.indicatorOpacity == 0)
        #expect(!scroll.hasVerticalScroller)
    }

    @Test("默认宽松，旧版布局迁移一次后记住用户选择")
    func relaxedStatusBarDefaultAndMigration() throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let preferences = try #require(UserDefaults(suiteName: fixture.suite))
        #expect(!fixture.model.statusBarCompactMode)
        preferences.set(false, forKey: "statusBarDisplayLayoutV2Configured")
        preferences.set(true, forKey: "statusBarCompactMode")
        let migrated = PortfolioViewModel(snapshot: fixture.model.snapshot, storageDirectory: fixture.directory, preferences: preferences)
        #expect(!migrated.statusBarCompactMode)
        migrated.statusBarCompactMode = true
        let reloaded = PortfolioViewModel(snapshot: fixture.model.snapshot, storageDirectory: fixture.directory, preferences: preferences)
        #expect(reloaded.statusBarCompactMode)
    }

    @Test("持仓单价与成本使用标的原币，不随显示币种或汇率变化")
    func nativeHoldingPricesIgnoreDisplayCurrencyAndFX() {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let model = fixture.model
        let holding = Holding(code: "512400", name: "南方中证申万有色金属ETF", shares: 100, cost: 2.265, price: 2.163, priceChange: -0.01, priceChangePct: -0.46, sector: "ETF")
        for currency in Currency.allCases {
            model.currency = currency
            for rate in [5.0, 7.0, 10.0] {
                model.currentUsdCnyRate = rate
                #expect(model.displayHoldingAmount(holding.cost, for: holding) == "¥2.265")
                #expect(model.displayHoldingAmount(holding.price, for: holding) == "¥2.163")
            }
        }
        let us = Self.holding("MSFT", shares: 1, change: 0)
        let hk = Self.holding("HK00700", shares: 1, change: 0)
        model.currency = .cny
        #expect(model.displayHoldingAmount(100, for: us) == "$100.00")
        #expect(model.displayHoldingAmount(100, for: hk) == "$100.00")
    }

    @Test("持仓金额和未实现盈亏按显示币种折算，并使用所选行情时段")
    func holdingPositionAmountsFollowDisplayCurrency() {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let model = fixture.model
        model.currentUsdCnyRate = 7
        model.currentUsdHkdRate = 7.8
        let holding = Holding(
            code: "AAPL",
            name: "Apple",
            shares: 1,
            cost: 105,
            price: 100,
            priceChange: -10,
            priceChangePct: -9.09,
            sector: "测试"
        )
        let quote = Self.quote(holding, phase: .postmarket, regularChange: 5)
        let selected = HoldingRowQuoteValueResolver.resolve(
            holding: holding, quote: quote, currentPositionWeight: 20, mode: .selectedQuote
        )
        let regular = HoldingRowQuoteValueResolver.resolve(
            holding: holding, quote: quote, currentPositionWeight: 20, mode: .regularSessionOnly
        )
        let sourceRates: [(Currency, Double)] = [(.usd, 1), (.cny, 7), (.hkd, 7.8)]
        let expected: [(currency: Currency, selectedValue: String, selectedPnl: String, regularValue: String, regularPnl: String)] = [
            (.usd, "$100.00", "-$5.00", "$110.00", "$5.00"),
            (.cny, "¥700.00", "-¥35.00", "¥770.00", "¥35.00"),
            (.hkd, "$780.00", "-$39.00", "$858.00", "$39.00")
        ]

        for display in expected {
            model.currency = display.currency
            for (sourceCurrency, rate) in sourceRates {
                #expect(model.displayPositionAmount(selected.marketValue * rate, currency: sourceCurrency) == display.selectedValue)
                #expect(model.displayPositionAmount(selected.pnl * rate, currency: sourceCurrency) == display.selectedPnl)
                #expect(model.displayPositionAmount(regular.marketValue * rate, currency: sourceCurrency) == display.regularValue)
                #expect(model.displayPositionAmount(regular.pnl * rate, currency: sourceCurrency) == display.regularPnl)
            }
        }
    }

    @Test("浮窗先按盈利降序，再按亏损绝对额降序，持平与缺失行情置后")
    func contributionListOrder() {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let model = fixture.model
        let holdings = [
            Self.holding("MSFT", shares: 1, change: -2),
            Self.holding("AAPL", shares: 1, change: 5),
            Self.holding("NIO", shares: 1, change: 0),
            Self.holding("GOOG", shares: 1, change: -10),
            Self.holding("NVDA", shares: 1, change: 20),
            Self.holding("FUTU", shares: 1, change: 500)
        ]
        model.holdings = holdings
        model.quotes = Dictionary(uniqueKeysWithValues: holdings.filter { $0.code != "FUTU" }.map { ($0.code, Self.quote($0)) })
        for currency in Currency.allCases {
            model.currency = currency
            #expect(model.statusBarHoldingsByContribution.map(\.code) == ["NVDA", "AAPL", "GOOG", "MSFT", "NIO", "FUTU"])
        }
        model.holdings = []
        #expect(model.statusBarHoldingsByContribution.isEmpty)
    }

    @Test("各时段使用当前行情收益，不回退到旧盘中快照", arguments: [QuoteSessionPhase.overnight, .overnightClose, .premarket, .regular, .postmarket, .postmarketClose, .regularClose])
    func selectedSessionMatchesDashboard(phase: QuoteSessionPhase) throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let model = fixture.model
        let holding = Self.holding("AAPL", shares: 3, change: -2)
        model.holdings = [holding]
        let marketDate = ISO8601DateFormatter().date(from: "2026-11-24T16:00:00-05:00")!
        model.quoteRefreshNow = { marketDate.addingTimeInterval(3600) }
        model.quotes = [holding.code: Self.quote(holding, phase: phase, regularChange: 10, date: marketDate)]

        let snapshot = model.statusBarPerformance()
        #expect(snapshot.hasData)
        #expect(snapshot.amountInBaseCurrency == -6)
        #expect(snapshot.amountInBaseCurrency == model.todayPnl)
        #expect(snapshot.percent == model.todayPnlPct)
        #expect(model.todayContribution(for: holding) == -6)
    }

    @Test("混合币种每项贡献之和等于应用和状态栏，人民币折算一致")
    func mixedCurrenciesAndDisplayCurrency() throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let model = fixture.model
        model.currentUsdCnyRate = 7
        model.currentUsdHkdRate = 7.8
        model.holdings = [
            Self.holding("AAPL", shares: 5, change: 2),
            Self.holding("600000", shares: 7, change: 2),
            Self.holding("HK00700", shares: 2, change: -3.9)
        ]
        model.quotes = Dictionary(uniqueKeysWithValues: model.holdings.map { ($0.code, Self.quote($0)) })
        let breakdown = model.statusBarContributionBreakdown()
        #expect(abs(breakdown.gainTotal - 12) < 0.000001)
        #expect(abs(breakdown.lossTotal - 1) < 0.000001)
        #expect(abs(breakdown.gainTotal - breakdown.lossTotal - model.todayPnl) < 0.000001)
        for currency in Currency.allCases {
            model.currency = currency
            let sum = model.holdings.compactMap { model.todayContribution(for: $0) }.reduce(0, +)
            #expect(abs(sum - 11) < 0.000001)
            #expect(sum == model.todayPnl)
            #expect(sum == model.statusBarPerformance().amountInBaseCurrency)
            #expect(abs(model.valueFromBaseCurrency(sum, to: .cny) - 77) < 0.000001)
            let converted = model.valueFromBaseCurrency(sum, to: model.currency)
            let expectedAmount: Double = currency == .usd ? 11 : (currency == .cny ? 77 : 85.8)
            #expect(abs(converted - expectedAmount) < 0.000001)
            #expect(PortfolioStatusBarStyle.signedAmount(converted, currency: model.currency).hasPrefix("+\(currency.symbol)"))
            #expect(PortfolioStatusBarStyle.signedAmount(-converted, currency: model.currency).hasPrefix("-\(currency.symbol)"))
        }
    }

    @Test("手动、初始、缺失及非有限行情不冒充零收益")
    func unavailableQuotesAreExcluded() {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let model = fixture.model
        model.holdings = [Self.holding("AAPL", shares: 2, change: 20)]
        let holding = model.holdings[0]
        for source in ["手动录入价格", "本地初始数据"] {
            model.quotes = [holding.code: Self.quote(holding, source: source)]
            #expect(model.todayContribution(for: holding) == nil)
            #expect(!model.statusBarPerformance().hasData)
            #expect(model.todayPnl == 0)
        }
        model.quotes = [:]
        #expect(!model.statusBarPerformance().hasData)
        model.holdings[0].priceChange = .nan
        model.quotes = [holding.code: Self.quote(model.holdings[0])]
        #expect(!model.statusBarPerformance().hasData)
        #expect(model.todayPnl == 0)
    }

    @Test("部分行情缺失仍显示有效贡献，真实零变动视为有数据")
    func partialCoverageAndZero() {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let model = fixture.model
        let live = Self.holding("AAPL", shares: 2, change: 0)
        let missing = Self.holding("MSFT", shares: 2, change: 100)
        model.holdings = [live, missing]
        model.quotes = [live.code: Self.quote(live)]
        #expect(model.statusBarPerformance().hasData)
        #expect(model.todayContribution(for: live) == 0)
        #expect(model.todayContribution(for: missing) == nil)
        #expect(model.statusBarPerformance().amountInBaseCurrency == 0)
        model.holdings = []
        #expect(!model.statusBarPerformance().hasData)
    }

    @Test("切换行情后立即使用新贡献并重新换算汇率")
    func refreshedQuotesReplaceRegularPerformance() {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let model = fixture.model
        let regular = Self.holding("AAPL", shares: 4, change: 5)
        model.holdings = [regular]
        model.quotes = [regular.code: Self.quote(regular, phase: .regular)]
        #expect(model.statusBarPerformance().amountInBaseCurrency == 20)
        let extended = Self.holding("AAPL", shares: 4, change: -1)
        model.holdings = [extended]
        model.quotes = [extended.code: Self.quote(extended, phase: .postmarket, regularChange: 5)]
        #expect(model.statusBarPerformance().amountInBaseCurrency == -4)
        #expect(model.statusBarPerformance().percent == model.todayPnlPct)
        model.currentUsdCnyRate = 8
        #expect(model.valueFromBaseCurrency(model.statusBarPerformance().amountInBaseCurrency, to: .cny) == -32)
    }

    @Test("盈亏饼图分组、净额和加权分化排除缺失行情")
    func contributionChartsHaveSeparateDenominators() {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let model = fixture.model
        let gain = Self.holding("AAPL", shares: 1, change: 4)
        let loss = Self.holding("MSFT", shares: 1, change: -2)
        let missing = Self.holding("NVDA", shares: 1, change: 100)
        model.holdings = [gain, loss, missing]
        model.quotes = [gain.code: Self.quote(gain), loss.code: Self.quote(loss)]
        var breakdown = model.statusBarContributionBreakdown()
        #expect(breakdown.gains.map(\.id) == [gain.code])
        #expect(breakdown.losses.map(\.id) == [loss.code])
        #expect(breakdown.gainTotal == 4)
        #expect(breakdown.lossTotal == 2)
        #expect(breakdown.gainTotal - breakdown.lossTotal == model.todayPnl)
        #expect(breakdown.missingCount == 1)
        #expect(breakdown.unchangedCount == 0)
        #expect(abs(breakdown.dispersion - 3) < 0.000001)

        let flat = Self.holding("GOOG", shares: 1, change: 0)
        model.holdings.append(flat)
        model.quotes[flat.code] = Self.quote(flat)
        breakdown = model.statusBarContributionBreakdown()
        #expect(breakdown.unchangedCount == 1)
        #expect(breakdown.gains.count == 1 && breakdown.losses.count == 1)
        model.holdings = []
        breakdown = model.statusBarContributionBreakdown()
        #expect(breakdown.gainTotal == 0 && breakdown.lossTotal == 0)
        #expect(breakdown.dispersion == 0)
    }

    private struct Fixture {
        let model: PortfolioViewModel
        let directory: URL
        let suite: String
        @MainActor func cleanup() {
            _ = AssetTrendStore(directoryURL: directory).save(model.assetTrend)
            try? FileManager.default.removeItem(at: directory)
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
    }

    private func makeFixture() -> Fixture {
        let suite = "PortfolioStatusBarTests.\(UUID().uuidString)"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        let preferences = UserDefaults(suiteName: suite)!
        preferences.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
        let snapshot = PortfolioSnapshot(cash: 1000, holdings: [], historyDates: [], priceHistory: [:], indices: [], etfExposures: [], usdCnyRate: 7, dataDate: "2026-11-13")
        let model = PortfolioViewModel(snapshot: snapshot, storageDirectory: directory, preferences: preferences)
        model.quoteRefreshNow = { Self.quoteTime }
        model.quotes["USDCNY"] = Quote(symbol: "USDCNY", name: "美元人民币", price: 7, change: 0,
                                        changePct: 0, changeBasis: .previousClose, sector: nil,
                                        source: "腾讯行情", sourceTime: Self.quoteTime, sessionPhase: .regular,
                                        instrumentKind: .exchangeRate)
        model.quotes["USDHKD"] = Quote(symbol: "USDHKD", name: "美元港币", price: 7.8, change: 0,
                                        changePct: 0, changeBasis: .previousClose, sector: nil,
                                        source: "腾讯行情", sourceTime: Self.quoteTime, sessionPhase: .regular,
                                        instrumentKind: .exchangeRate)
        return Fixture(model: model, directory: directory, suite: suite)
    }

    private static func holding(_ code: String, shares: Double, change: Double) -> Holding {
        Holding(code: code, name: code, shares: shares, cost: 90, price: 100, priceChange: change, priceChangePct: change, sector: "测试")
    }

    private static let quoteTime = ISO8601DateFormatter().date(from: "2026-11-24T22:00:00Z")!

    private static func quote(_ holding: Holding, phase: QuoteSessionPhase = .regular, regularChange: Double? = nil, source: String = "TradingView测试行情", date: Date? = nil) -> Quote {
        Quote(symbol: holding.code, name: holding.name, price: holding.price, change: holding.priceChange, changePct: holding.priceChangePct, changeBasis: phase == .postmarket ? .regularClose : .previousClose, sector: nil, source: source, sourceTime: date ?? quoteTime, sessionPhase: phase, regularSessionPrice: regularChange == nil ? nil : 110, regularSessionChange: regularChange)
    }
}
