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
