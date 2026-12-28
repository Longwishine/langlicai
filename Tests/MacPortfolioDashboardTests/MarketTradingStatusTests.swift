import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("三市场交易状态")
struct MarketTradingStatusTests {
    @Test("美股区分盘前盘中盘后与半日市")
    func classifiesUSTradingSessions() {
        #expect(phase(.us, 2026, 6, 15, 3, 59, "America/New_York") == .overnight)
        #expect(phase(.us, 2026, 6, 15, 4, 0, "America/New_York") == .premarket)
        #expect(phase(.us, 2026, 6, 15, 9, 30, "America/New_York") == .regular)
        #expect(phase(.us, 2026, 6, 15, 16, 0, "America/New_York") == .postmarket)
        #expect(phase(.us, 2026, 6, 15, 20, 0, "America/New_York") == .overnight)

        #expect(phase(.us, 2026, 11, 27, 12, 59, "America/New_York") == .regular)
        #expect(phase(.us, 2026, 11, 27, 13, 0, "America/New_York") == .postmarket)
        #expect(phase(.us, 2026, 11, 27, 16, 59, "America/New_York") == .postmarket)
        #expect(phase(.us, 2026, 11, 27, 17, 0, "America/New_York") == .closed)
    }

    @Test("交易状态图标对应 Lite 五类 glyph，真实周末独立显示")
    func sessionPresentationUsesLiteIconKindsAndWeekendTitle() {
        var roofIsClosed = false
        MarketSessionGlyph.regularExchangeRoofPath().forEach { element in
            if case .closeSubpath = element { roofIsClosed = true }
        }
        #expect(roofIsClosed)

        let now = date(2026, 6, 15, 10, 0, "America/New_York")
        #expect(MarketSessionPresentation.current(market: .us, phase: .overnight, at: now).icon == .overnight)
        #expect(MarketSessionPresentation.current(market: .us, phase: .premarket, at: now).icon == .premarket)
        #expect(MarketSessionPresentation.current(market: .us, phase: .postmarket, at: now).icon == .postmarket)
        #expect(MarketSessionPresentation.current(market: .us, phase: .regular, at: now).icon == .regular)
        #expect(MarketSessionPresentation.current(market: .us, phase: .closed, at: now).icon == .weekend)

        let fridayBeforeWeekend = date(2026, 11, 27, 17, 0, "America/New_York")
        let fridayWeekend = date(2026, 11, 27, 20, 0, "America/New_York")
        let saturday = date(2026, 6, 13, 12, 0, "America/New_York")
        let sundayBeforeOvernight = date(2026, 6, 14, 19, 59, "America/New_York")
        let sundayOvernight = date(2026, 6, 14, 20, 0, "America/New_York")
        #expect(MarketSessionPresentation.current(market: .us, phase: .closed, at: fridayBeforeWeekend).title == "休市")
        #expect(MarketSessionPresentation.current(market: .us, phase: .closed, at: fridayWeekend).title == "周末")
        #expect(MarketSessionPresentation.current(market: .us, phase: .closed, at: saturday).title == "周末")
        #expect(MarketSessionPresentation.current(market: .us, phase: .closed, at: sundayBeforeOvernight).title == "周末")
        #expect(MarketSessionPresentation.current(market: .us, phase: .overnight, at: sundayOvernight).title == "夜盘")
    }

    @Test("持仓分享卡片按美股报价时段附加 session 标识")
    func holdingShareSessionPresentationFollowsQuotePhase() {
        let weekday = date(2026, 6, 15, 10, 0, "America/New_York")
        #expect(MarketSessionPresentation.forQuote(market: .us, phase: .overnight, isWeekendReference: false, at: weekday)?.title == "夜盘")
        #expect(MarketSessionPresentation.forQuote(market: .us, phase: .premarket, isWeekendReference: false, at: weekday)?.icon == .premarket)
        #expect(MarketSessionPresentation.forQuote(market: .us, phase: .postmarket, isWeekendReference: false, at: weekday)?.title == "盘后")
        #expect(MarketSessionPresentation.forQuote(market: .hongKong, phase: .regular, isWeekendReference: false, at: weekday) == nil)

        let saturday = date(2026, 6, 13, 12, 0, "America/New_York")
        #expect(MarketSessionPresentation.forQuote(market: .us, phase: .weekendPerp, isWeekendReference: false, at: saturday)?.title == "周末")
        #expect(MarketSessionPresentation.forQuote(market: .us, phase: .weekendReference, isWeekendReference: true, at: saturday)?.title == "盘后")
    }

    @Test("周末永续从周五盘后收盘持续至周一交易日夜盘开盘，并跨越夏令时")
    func weekendPerpWindow() {
        let fridayClose = date(2026, 3, 6, 20, 0, "America/New_York")
        let thursdayAfterhours = date(2026, 6, 11, 20, 0, "America/New_York")
        let overnightOpen = date(2026, 3, 8, 20, 0, "America/New_York")
        let weekend = DateInterval(start: fridayClose, end: overnightOpen)
        #expect(weekend.duration == 47 * 60 * 60)
        #expect(USMarketCalendar.weekendPerpInterval(containing: thursdayAfterhours) == nil)
        #expect(USMarketCalendar.weekendPerpInterval(containing: fridayClose.addingTimeInterval(-1)) == nil)
        #expect(USMarketCalendar.weekendPerpInterval(containing: fridayClose) == weekend)
        #expect(USMarketCalendar.weekendPerpInterval(containing: overnightOpen.addingTimeInterval(-1)) == weekend)
        #expect(USMarketCalendar.weekendPerpInterval(containing: overnightOpen) == nil)
        #expect(USMarketHours.session(at: overnightOpen) == .overnight)
    }

    @Test("半日市周五以 17 点盘后收盘切换，周一休市时持续到下一次夜盘")
    func weekendPerpHalfDayAndMondayHoliday() {
        let thanksgiving = date(2026, 11, 26, 12, 0, "America/New_York")
        let blackFridayClose = date(2026, 11, 27, 17, 0, "America/New_York")
        #expect(USMarketCalendar.weekendPerpInterval(containing: thanksgiving) == nil)
        #expect(USMarketCalendar.weekendPerpInterval(containing: blackFridayClose.addingTimeInterval(-1)) == nil)
        #expect(USMarketCalendar.weekendPerpInterval(containing: blackFridayClose)?.start == blackFridayClose)

        let laborDay = date(2026, 9, 7, 14, 0, "America/New_York")
        let overnightOpen = date(2026, 9, 7, 20, 0, "America/New_York")
        #expect(USMarketCalendar.weekendPerpInterval(containing: laborDay)?.end == overnightOpen)
        #expect(USMarketCalendar.weekendPerpInterval(containing: overnightOpen) == nil)
        #expect(USMarketHours.session(at: overnightOpen) == .overnight)
    }

    @Test("周五休市时，周末时段引用最近一次实际盘后收盘")
    func weekendPerpFridayHoliday() {
        let thursdayClose = date(2026, 4, 2, 20, 0, "America/New_York")
        let fridayCutoff = date(2026, 4, 3, 20, 0, "America/New_York")
        #expect(USMarketCalendar.weekendPerpInterval(containing: thursdayClose) == nil)
        #expect(USMarketCalendar.weekendPerpInterval(containing: fridayCutoff.addingTimeInterval(-1)) == nil)
        #expect(USMarketCalendar.weekendPerpInterval(containing: fridayCutoff)?.start == fridayCutoff)
        #expect(USMarketCalendar.latestPostmarketClose(at: fridayCutoff) == thursdayClose)
    }

    @Test("A 股区分竞价、连续交易、午休与官方休市日")
    func classifiesChinaATradingSessions() {
        #expect(phase(.chinaA, 2026, 7, 21, 9, 14, "Asia/Shanghai") == .closed)
        #expect(phase(.chinaA, 2026, 7, 21, 9, 15, "Asia/Shanghai") == .regular)
        #expect(phase(.chinaA, 2026, 7, 21, 9, 26, "Asia/Shanghai") == .closed)
        #expect(phase(.chinaA, 2026, 7, 21, 9, 30, "Asia/Shanghai") == .regular)
        #expect(phase(.chinaA, 2026, 7, 21, 11, 45, "Asia/Shanghai") == .middayBreak)
        #expect(phase(.chinaA, 2026, 7, 21, 13, 0, "Asia/Shanghai") == .regular)
        #expect(phase(.chinaA, 2026, 7, 21, 15, 0, "Asia/Shanghai") == .closed)
        #expect(phase(.chinaA, 2026, 5, 4, 10, 0, "Asia/Shanghai") == .closed)
    }

    @Test("盘中背景只覆盖所选市场的正常交易时段")
    func regularSessionHighlightUsesSelectedMarketOnly() {
        let china = RegularSessionHighlightMarket.chinaA
        #expect(china.contains(date(2026, 7, 21, 10, 0, "Asia/Shanghai")))
        #expect(!china.contains(date(2026, 7, 21, 12, 0, "Asia/Shanghai")))

        let us = RegularSessionHighlightMarket.us
        #expect(!us.contains(date(2026, 7, 21, 8, 0, "America/New_York")))
        #expect(us.contains(date(2026, 7, 21, 10, 0, "America/New_York")))
        #expect(!us.contains(date(2026, 7, 21, 17, 0, "America/New_York")))
    }

    @Test("仅持有 A 股时盘中背景默认选择 A 股")
    func regularSessionHighlightDefaultsToActivePortfolioMarket() {
        let chinaHolding = Holding(
            code: "510300",
            name: "沪深300ETF",
            shares: 10,
            cost: 4,
            price: 4.2,
            priceChange: 0,
            priceChangePct: 0,
            sector: "ETF"
        )
        #expect(RegularSessionHighlightMarket.portfolioDefault(for: [chinaHolding]) == .chinaA)
        #expect(RegularSessionHighlightMarket.portfolioDefault(for: []) == .us)
    }

    @Test("港股区分全日市、午休、半日市与休市日")
    func classifiesHongKongTradingSessions() {
        #expect(phase(.hongKong, 2026, 7, 21, 9, 0, "Asia/Hong_Kong") == .regular)
        #expect(phase(.hongKong, 2026, 7, 21, 12, 30, "Asia/Hong_Kong") == .middayBreak)
        #expect(phase(.hongKong, 2026, 7, 21, 13, 0, "Asia/Hong_Kong") == .regular)
        #expect(phase(.hongKong, 2026, 7, 21, 16, 9, "Asia/Hong_Kong") == .regular)
        #expect(phase(.hongKong, 2026, 7, 21, 16, 10, "Asia/Hong_Kong") == .closed)

        #expect(phase(.hongKong, 2026, 2, 16, 12, 9, "Asia/Hong_Kong") == .regular)
        #expect(phase(.hongKong, 2026, 2, 16, 12, 10, "Asia/Hong_Kong") == .closed)
        #expect(phase(.hongKong, 2026, 7, 1, 10, 0, "Asia/Hong_Kong") == .closed)
    }

    @Test("中国与香港 2027 年交易日和港股半日市跟随最新日历")
    func classifies2027ChinaAndHongKongSessions() {
        #expect(phase(.chinaA, 2027, 2, 4, 10, 0, "Asia/Shanghai") == .regular)
        #expect(phase(.chinaA, 2027, 2, 5, 10, 0, "Asia/Shanghai") == .closed)
        #expect(phase(.chinaA, 2027, 2, 8, 10, 0, "Asia/Shanghai") == .closed)
        #expect(phase(.chinaA, 2027, 2, 18, 10, 0, "Asia/Shanghai") == .regular)

        #expect(phase(.hongKong, 2027, 2, 5, 12, 9, "Asia/Hong_Kong") == .regular)
        #expect(phase(.hongKong, 2027, 2, 5, 12, 10, "Asia/Hong_Kong") == .closed)
        #expect(phase(.hongKong, 2027, 2, 8, 10, 0, "Asia/Hong_Kong") == .closed)
        #expect(phase(.hongKong, 2027, 2, 10, 10, 0, "Asia/Hong_Kong") == .regular)
        #expect(MarketTradingStatus.regularCloseMinutes(
            for: .hongKong, on: date(2027, 12, 24, 10, 0, "Asia/Hong_Kong")
        ) == 12 * 60 + 10)
    }

    @Test("夜盘时给出盘前切换倒计时节点")
    func resolvesNextOpeningAfterUSMarketClose() {
        let now = date(2026, 6, 15, 21, 0, "America/New_York")
        let transition = MarketTradingStatus.nextTransition(for: .us, after: now)

        #expect(transition?.date == date(2026, 6, 16, 4, 0, "America/New_York"))
        #expect(transition?.nextPhase == .premarket)
        #expect(transition?.eventTitle == "夜盘结束")
        #expect(transition?.sentenceSuffix == "后结束，进入盘前")
    }

    @Test("交易中给出常规收盘倒计时节点")
    func resolvesUSRegularClose() {
        let now = date(2026, 6, 15, 15, 0, "America/New_York")
        let transition = MarketTradingStatus.nextTransition(for: .us, after: now)

        #expect(transition?.date == date(2026, 6, 15, 16, 0, "America/New_York"))
        #expect(transition?.nextPhase == .postmarket)
        #expect(transition?.eventTitle == "常规收盘")
    }

    @Test("午休时给出午后复市倒计时节点")
    func resolvesChinaAAfternoonOpening() {
        let now = date(2026, 7, 21, 12, 30, "Asia/Shanghai")
        let transition = MarketTradingStatus.nextTransition(for: .chinaA, after: now)

        #expect(transition?.date == date(2026, 7, 21, 13, 0, "Asia/Shanghai"))
        #expect(transition?.nextPhase == .regular)
        #expect(transition?.eventTitle == "午后开市")
    }

    @Test("港股半日市使用十二点十分收市节点")
    func resolvesHongKongHalfDayClose() {
        let now = date(2026, 2, 16, 11, 0, "Asia/Hong_Kong")
        let transition = MarketTradingStatus.nextTransition(for: .hongKong, after: now)

        #expect(transition?.date == date(2026, 2, 16, 12, 10, "Asia/Hong_Kong"))
        #expect(transition?.nextPhase == .closed)
        #expect(transition?.eventTitle == "当日收市")
    }

    private func phase(
        _ market: TradingMarket,
        _ year: Int,
        _ month: Int,
        _ day: Int,
        _ hour: Int,
        _ minute: Int,
        _ timeZoneID: String
    ) -> MarketTradingPhase {
        MarketTradingStatus.phase(for: market, at: date(year, month, day, hour, minute, timeZoneID))
    }

    private func date(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        _ hour: Int,
        _ minute: Int,
        _ timeZoneID: String
    ) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZoneID)!
        return calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        ))!
    }
}
