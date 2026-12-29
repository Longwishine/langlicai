import Testing
import Foundation
@testable import MacPortfolioDashboard

@Suite("理财师多气泡切分")
struct AdvisorBubbleSegmentationTests {
    @Test("所有 Skill 常用的标题与正文结构都会生成多气泡")
    func splitsStructuredAdvisorAnswer() {
        let answer = """
        当前更适合先看清组合结构，不要被单日波动带着走。

        ### 组合结构

        当前仓位的主要问题是科技与半导体暴露较高，需要结合 ETF 穿透一起看。

        ### 估值与基本面

        公司质量与买入价格是两个问题，需要等待财报继续验证。

        ### 消息与价格确认

        最新消息只有在价格和成交量同时确认时，才更值得纳入判断。

        ### 下一步观察

        继续跟踪指引、现金流和组合最大回撤，再决定是否调整。
        """

        let bubbles = PortfolioViewModel.assistantBubbleTexts(from: answer)

        #expect(bubbles.count == 5)
        #expect(bubbles[1].contains("组合结构"))
        #expect(bubbles[1].contains("ETF 穿透"))
        #expect(bubbles.last?.contains("下一步观察") == true)
    }

    @Test("超过上限的长回答会合并相邻段落而不退回单气泡")
    func capsLongAnswerWithoutLosingMultiBubbleLayout() {
        let paragraphs = (1...10).map { index in
            "第\(index)段是一段完整的理财师分析，用于验证长回答仍然会按自然段切分。"
        }

        let bubbles = PortfolioViewModel.assistantBubbleTexts(from: paragraphs.joined(separator: "\n\n"))

        #expect(bubbles.count == 6)
        #expect(bubbles.first?.contains("第1段") == true)
        #expect(bubbles.last?.contains("第10段") == true)
    }

    @Test("单段简短回答仍保持单气泡")
    func keepsSingleParagraphTogether() {
        #expect(PortfolioViewModel.assistantBubbleTexts(from: "我在，你想从哪里聊起？") == ["我在，你想从哪里聊起？"])
    }
}

@Test func tencentCodesDistinguishShanghaiETFsAndShenzhenStocks() {
    #expect(TencentQuoteService.tencentCode(for: "512400") == "sh512400")
    #expect(TencentQuoteService.tencentCode(for: "600519") == "sh600519")
    #expect(TencentQuoteService.tencentCode(for: "000001") == "sz000001")
    #expect(TencentQuoteService.tencentCode(for: "HK00700") == "hk00700")
    #expect(TencentQuoteService.quotePageURL(for: "512400")?.absoluteString == "https://gu.qq.com/sh512400")
}

@Test func premarketRejectsPreviousDayFieldAndUsesLatestPostmarketClose() throws {
    let now = nyDate(year: 2026, month: 7, day: 30, hour: 4, minute: 10)
    let regular = tradingViewSessionQuote(
        price: 390.54,
        change: -2.81,
        changePct: -0.714_376_509,
        time: nyDate(year: 2026, month: 7, day: 29, hour: 9, minute: 30)
    )
    let stalePremarket = tradingViewSessionQuote(
        price: 393.54,
        change: 0.19,
        changePct: 0.048_303_038,
        time: nyDate(year: 2026, month: 7, day: 29, hour: 4, minute: 0)
    )
    let latestPostmarket = tradingViewSessionQuote(
        price: 425.21,
        change: 34.67,
        changePct: 8.877_451_733,
        time: nyDate(year: 2026, month: 7, day: 29, hour: 16, minute: 0)
    )

    let selected = try #require(TradingViewQuoteService.selectQuote(
        preferredSession: .premarket,
        regular: regular,
        premarket: stalePremarket,
        postmarket: latestPostmarket,
        at: now,
        delaySeconds: 900
    ))

    #expect(selected.values == latestPostmarket.values)
    #expect(selected.phase == .postmarketClose)
    #expect(selected.sourceTime == latestPostmarket.sessionTime)
}

@Test func premarketUsesOnlyCurrentTradingDayField() throws {
    let now = nyDate(year: 2026, month: 7, day: 30, hour: 4, minute: 20)
    let currentPremarket = tradingViewSessionQuote(
        price: 418.79,
        change: 28.25,
        changePct: 7.23,
        time: nyDate(year: 2026, month: 7, day: 30, hour: 4, minute: 0)
    )
    let selected = try #require(TradingViewQuoteService.selectQuote(
        preferredSession: .premarket,
        regular: tradingViewSessionQuote(
            price: 390.54,
            change: -2.81,
            changePct: -0.71,
            time: nyDate(year: 2026, month: 7, day: 29, hour: 9, minute: 30)
        ),
        premarket: currentPremarket,
        postmarket: nil,
        at: now,
        delaySeconds: 900
    ))

    #expect(selected.values == currentPremarket.values)
    #expect(selected.phase == .premarket)
}

@Test func postmarketRolloverDoesNotCallDelayedRegularQuoteAClosingPrice() throws {
    let regular = tradingViewSessionQuote(
        price: 410,
        change: 2,
        changePct: 0.49,
        time: nyDate(year: 2026, month: 7, day: 30, hour: 9, minute: 30)
    )
    let stalePostmarket = tradingViewSessionQuote(
        price: 425.21,
        change: 34.67,
        changePct: 8.88,
        time: nyDate(year: 2026, month: 7, day: 29, hour: 16, minute: 0)
    )
    let duringDelay = try #require(TradingViewQuoteService.selectQuote(
        preferredSession: .postmarket,
        regular: regular,
        premarket: nil,
        postmarket: stalePostmarket,
        at: nyDate(year: 2026, month: 7, day: 30, hour: 16, minute: 5),
        delaySeconds: 900
    ))
    let afterDelay = try #require(TradingViewQuoteService.selectQuote(
        preferredSession: .postmarket,
        regular: regular,
        premarket: nil,
        postmarket: stalePostmarket,
        at: nyDate(year: 2026, month: 7, day: 30, hour: 16, minute: 16),
        delaySeconds: 900
    ))

    #expect(duringDelay.values == regular.values)
    #expect(duringDelay.phase == .regular)
    #expect(afterDelay.values == regular.values)
    #expect(afterDelay.phase == .regularClose)
}

@Test func postmarketCloseLabelWaitsForVendorDelayWindow() throws {
    let postmarket = tradingViewSessionQuote(
        price: 411,
        change: 1,
        changePct: 0.24,
        time: nyDate(year: 2026, month: 7, day: 30, hour: 16, minute: 0)
    )
    let regular = tradingViewSessionQuote(
        price: 410,
        change: 2,
        changePct: 0.49,
        time: nyDate(year: 2026, month: 7, day: 30, hour: 9, minute: 30)
    )
    let duringDelay = try #require(TradingViewQuoteService.selectQuote(
        preferredSession: .delayed,
        regular: regular,
        premarket: nil,
        postmarket: postmarket,
        at: nyDate(year: 2026, month: 7, day: 30, hour: 20, minute: 5),
        delaySeconds: 900
    ))
    let afterDelay = try #require(TradingViewQuoteService.selectQuote(
        preferredSession: .delayed,
        regular: regular,
        premarket: nil,
        postmarket: postmarket,
        at: nyDate(year: 2026, month: 7, day: 30, hour: 20, minute: 16),
        delaySeconds: 900
    ))

    #expect(duringDelay.phase == .postmarket)
    #expect(afterDelay.phase == .postmarketClose)
}

@Test func tradingViewRejectsIncompleteQuoteTripletsAndMissingSessionTime() {
    #expect(TradingViewQuoteService.validatedQuoteValues(price: 100, change: nil, changePct: 1) == nil)
    #expect(TradingViewQuoteService.validatedQuoteValues(price: 0, change: 1, changePct: 1) == nil)
    #expect(TradingViewQuoteService.sessionQuoteValues(
        price: 100,
        change: 1,
        changePct: 1,
        sessionTimestamp: nil
    ) == nil)
}

@Test func tradingViewReadsDeclaredDelayInsteadOfAssumingRealtime() {
    #expect(TradingViewQuoteService.delaySeconds(from: "delayed_streaming_900") == 900)
    #expect(TradingViewQuoteService.delaySeconds(from: "delayed_streaming_600") == 600)
    #expect(TradingViewQuoteService.delaySeconds(from: "streaming") == 0)
}

@Test func tradingViewCandidateSelectionPrefersUniquePrimaryAndRejectsAmbiguity() {
    let time = nyDate(year: 2026, month: 7, day: 30, hour: 4, minute: 0)
    let secondary = TradingViewQuoteCandidate(
        quote: sessionTestQuote(symbol: "TEST", price: 100, phase: .premarket, sourceTime: time),
        isPrimary: false
    )
    let primary = TradingViewQuoteCandidate(
        quote: sessionTestQuote(symbol: "TEST", price: 101, phase: .premarket, sourceTime: time),
        isPrimary: true
    )

    #expect(TradingViewQuoteService.preferredCandidate(from: [secondary, primary])?.price == 101)
    #expect(TradingViewQuoteService.preferredCandidate(from: [secondary])?.price == 100)
    #expect(TradingViewQuoteService.preferredCandidate(from: [secondary, secondary]) == nil)
}

@Test func valuationLabelDisclosesFallbackInsteadOfClaimingCurrentPremarket() {
    let time = nyDate(year: 2026, month: 7, day: 29, hour: 16, minute: 0)
    let fallback = sessionTestQuote(
        symbol: "MSFT",
        price: 425.21,
        phase: .postmarketClose,
        sourceTime: time
    )
    let mixed = sessionTestQuote(
        symbol: "AAPL",
        price: 200,
        phase: .premarket,
        sourceTime: nyDate(year: 2026, month: 7, day: 30, hour: 4, minute: 0)
    )

    #expect(
        TradingViewQuoteService.valuationLabel(for: [fallback], preferredSession: .premarket)
            == "（最新盘后收盘价核算）"
    )
    #expect(
        TradingViewQuoteService.valuationLabel(for: [fallback, mixed], preferredSession: .premarket)
            == "（按最近有效报价核算）"
    )
}

@Test func assetTrendRejectsFallbackQuoteAsCurrentPremarketSample() {
    let now = nyDate(year: 2026, month: 7, day: 30, hour: 4, minute: 10)
    let fallback = sessionTestQuote(
        symbol: "MSFT",
        price: 425.21,
        phase: .postmarketClose,
        sourceTime: nyDate(year: 2026, month: 7, day: 29, hour: 16, minute: 0)
    )
    let current = sessionTestQuote(
        symbol: "MSFT",
        price: 418.79,
        phase: .premarket,
        sourceTime: nyDate(year: 2026, month: 7, day: 30, hour: 4, minute: 0)
    )

    #expect(!PortfolioViewModel.quoteMatchesActiveSession(fallback, market: .us, at: now))
    #expect(PortfolioViewModel.quoteMatchesActiveSession(current, market: .us, at: now))
}

@Test @MainActor func refreshedAssetTrendRejectsRegularFallbackDuringPostmarket() {
    let storageDirectory = temporaryStorageDirectory(prefix: "asset-trend-session-rollover")
    let preferences = temporaryPreferences(prefix: "asset-trend-session-rollover")
    let model = PortfolioViewModel(
        assetTrendStore: AssetTrendStore(filename: "asset-trend.json", directoryURL: storageDirectory),
        storageDirectory: storageDirectory,
        preferences: preferences
    )
    model.assetTrend = []
    model.holdings = [
        Holding(
            code: "MSFT",
            name: "Microsoft",
            shares: 1,
            cost: 390,
            price: 425.21,
            priceChange: 34.67,
            priceChangePct: 8.88,
            sector: "科技"
        )
    ]
    let sampledAt = nyDate(year: 2026, month: 7, day: 30, hour: 16, minute: 5)
    let regularFallback = sessionTestQuote(
        symbol: "MSFT",
        price: 425.21,
        phase: .regular,
        sourceTime: nyDate(year: 2026, month: 7, day: 30, hour: 15, minute: 59)
    )
    let currentPostmarket = sessionTestQuote(
        symbol: "MSFT",
        price: 426,
        phase: .postmarket,
        sourceTime: nyDate(year: 2026, month: 7, day: 30, hour: 16, minute: 1)
    )

    model.updateAssetTrend(usingVerifiedQuotes: [regularFallback], sampledAt: sampledAt)
    #expect(model.assetTrend.isEmpty)

    model.updateAssetTrend(usingVerifiedQuotes: [currentPostmarket], sampledAt: sampledAt)
    #expect(model.assetTrend.map(\.timestamp) == [sampledAt])
}

@Test func marketHoursUseNewYorkTradingSessions() {
    #expect(session(year: 2026, month: 6, day: 15, hour: 9, minute: 0) == .premarket)
    #expect(session(year: 2026, month: 6, day: 15, hour: 10, minute: 0) == .regular)
    #expect(session(year: 2026, month: 6, day: 15, hour: 17, minute: 0) == .postmarket)
    #expect(session(year: 2026, month: 6, day: 15, hour: 21, minute: 0) == .overnight)
}

@Test func earlyCloseDaysSwitchToPostmarketAfterOnePM() {
    #expect(session(year: 2026, month: 11, day: 27, hour: 12, minute: 30) == .regular)
    #expect(session(year: 2026, month: 11, day: 27, hour: 14, minute: 0) == .postmarket)
    #expect(session(year: 2026, month: 11, day: 27, hour: 17, minute: 0) == .closed)
}

@Test func julyEarlyCloseDoesNotMoveToAnEarlierTradingDay() {
    #expect(session(year: 2025, month: 7, day: 3, hour: 14, minute: 0) == .postmarket)
    #expect(session(year: 2026, month: 7, day: 2, hour: 15, minute: 0) == .regular)
    #expect(!USMarketCalendar.isTradingDay(nyDate(year: 2026, month: 7, day: 3, hour: 12, minute: 0)))
}

@Test func latestCloseKeepsPreviousTradingDayOnWeekend() {
    let date = nyDate(year: 2026, month: 6, day: 13, hour: 10, minute: 0)
    let regularClose = USMarketCalendar.latestRegularClose(at: date)
    let postmarketClose = USMarketCalendar.latestPostmarketClose(at: date)

    #expect(USMarketCalendar.tradingDayKey(for: regularClose) == "2026-06-12")
    #expect(USMarketCalendar.minutesSinceStartOfDay(regularClose) == 16 * 60)
    #expect(USMarketCalendar.tradingDayKey(for: postmarketClose) == "2026-06-12")
    #expect(USMarketCalendar.minutesSinceStartOfDay(postmarketClose) == 20 * 60)
}

@Test func tradingViewChangeBasisMatchesSession() {
    #expect(TradingViewQuoteService.changeBasis(for: .premarket) == .previousClose)
    #expect(TradingViewQuoteService.changeBasis(for: .regularClose) == .previousClose)
    #expect(TradingViewQuoteService.changeBasis(for: .postmarket) == .regularClose)
    #expect(TradingViewQuoteService.changeBasis(for: .postmarketClose) == .regularClose)
}

@Test func assetTrendAppendsFiveSecondRegularSessionSample() {
    let trend = PortfolioViewModel.recordedAssetTrend(
        existing: baselineTrend(),
        newPoint: AssetTrendSample(timestamp: nyDate(year: 2026, month: 6, day: 8, hour: 10, minute: 30, second: 5), totalAssets: 1_100)
    )

    #expect(trend.map(\.timestamp) == [
        nyDate(year: 2026, month: 6, day: 8, hour: 10, minute: 30),
        nyDate(year: 2026, month: 6, day: 8, hour: 10, minute: 30, second: 5)
    ])
    #expect(trend.last?.totalAssets == 1_100)
}

@Test func assetTrendKeepsFiveSecondSamplingInterval() {
    let trend = PortfolioViewModel.recordedAssetTrend(
        existing: baselineTrend(),
        newPoint: AssetTrendSample(timestamp: nyDate(year: 2026, month: 6, day: 8, hour: 10, minute: 30, second: 3), totalAssets: 1_200)
    )

    #expect(trend == baselineTrend())
}

@Test @MainActor func assetTrendUsesLocalSampleTimeWhenQuoteSourceTimeStalls() {
    let storageDirectory = temporaryStorageDirectory(prefix: "asset-trend-test")
    let preferences = temporaryPreferences(prefix: "asset-trend-test")
    let model = PortfolioViewModel(
        assetTrendStore: AssetTrendStore(filename: "asset-trend.json", directoryURL: storageDirectory),
        storageDirectory: storageDirectory,
        preferences: preferences
    )
    model.assetTrend = baselineTrend()
    model.holdings = testHoldings()

    model.updateAssetTrend(
        usingVerifiedQuotes: testQuotes(sourceTime: nyDate(year: 2026, month: 6, day: 8, hour: 10, minute: 30)),
        sampledAt: nyDate(year: 2026, month: 6, day: 8, hour: 10, minute: 30, second: 5)
    )
    model.updateAssetTrend(
        usingVerifiedQuotes: testQuotes(sourceTime: nyDate(year: 2026, month: 6, day: 8, hour: 10, minute: 30)),
        sampledAt: nyDate(year: 2026, month: 6, day: 8, hour: 10, minute: 30, second: 10)
    )

    #expect(model.assetTrend.map(\.timestamp) == [
        nyDate(year: 2026, month: 6, day: 8, hour: 10, minute: 30),
        nyDate(year: 2026, month: 6, day: 8, hour: 10, minute: 30, second: 5),
        nyDate(year: 2026, month: 6, day: 8, hour: 10, minute: 30, second: 10)
    ])
}

@Test func assetTrendIgnoresOlderSampleTime() {
    let trend = PortfolioViewModel.recordedAssetTrend(
        existing: baselineTrend(),
        newPoint: AssetTrendSample(timestamp: nyDate(year: 2026, month: 6, day: 8, hour: 10, minute: 29, second: 55), totalAssets: 900)
    )

    #expect(trend == baselineTrend())
}

@Test func assetTrendBuildsHourlyCandlesWithoutFillingMissingHours() {
    let candles = PortfolioViewModel.assetTrendCandles(from: hourlyTrend(), interval: .oneHour)

    #expect(candles.count == 2)
    #expect(candles.first?.open == 1_000)
    #expect(candles.first?.high == 1_006)
    #expect(candles.first?.low == 1_000)
    #expect(candles.first?.close == 1_006)
    #expect(candles.first?.sampleCount == 2)
    #expect(candles.last?.close == 1_012)
}

@Test func assetTrendBuildsWeekCandlesAndLastFiveTradingSessions() {
    let sundayNight = nyDate(year: 2026, month: 6, day: 7, hour: 22, minute: 0)
    let dates = [8, 9, 10, 11, 12, 15, 16].map {
        nyDate(year: 2026, month: 6, day: $0, hour: 10, minute: 0)
    }
    let samples = ([sundayNight] + dates).enumerated().map {
        AssetTrendSample(timestamp: $0.element, totalAssets: 1_000 + Double($0.offset))
    }
    let series = PortfolioViewModel.assetTrendCandlesByInterval(from: samples, intervals: [.fullDay, .fiveDays, .week])
    let daily = series[.fullDay, default: []]
    let fiveDays = series[.fiveDays, default: []]
    let weekly = series[.week, default: []]

    #expect(AssetTrendInterval.fullDay.chartWindowCandles(from: daily, endingAt: 2, slotCount: 60).count == 2)
    #expect(AssetTrendInterval.fiveDays.chartWindowCandles(from: fiveDays, endingAt: fiveDays.count, slotCount: 60).map(\.start) == Array(dates.suffix(5)))
    #expect(weekly.map(\.sampleCount) == [6, 2])
    #expect(weekly.first?.start == nyDate(year: 2026, month: 6, day: 8, hour: 0, minute: 0))
    #expect(weekly.last?.close == 1_007)
}

@Test func assetTrendSessionScopeFollowsImportedMarkets() {
    let chinaOnly = AssetTrendSessionScope(markets: [.chinaA])
    #expect(chinaOnly.contains(shanghaiDate(year: 2026, month: 7, day: 22, hour: 10, minute: 0)))
    #expect(!chinaOnly.contains(shanghaiDate(year: 2026, month: 7, day: 22, hour: 12, minute: 0)))
    #expect(!chinaOnly.contains(shanghaiDate(year: 2026, month: 7, day: 22, hour: 21, minute: 0)))

    let usOnly = AssetTrendSessionScope(markets: [.us])
    #expect(usOnly.contains(nyDate(year: 2026, month: 7, day: 22, hour: 8, minute: 0)))
    #expect(usOnly.contains(nyDate(year: 2026, month: 7, day: 22, hour: 10, minute: 0)))
    #expect(usOnly.contains(nyDate(year: 2026, month: 7, day: 22, hour: 18, minute: 0)))
    #expect(usOnly.contains(nyDate(year: 2026, month: 7, day: 22, hour: 21, minute: 0)))

    let mixed = AssetTrendSessionScope(markets: [.chinaA, .us])
    #expect(mixed.contains(shanghaiDate(year: 2026, month: 7, day: 22, hour: 8, minute: 0)))
    #expect(!mixed.contains(shanghaiDate(year: 2026, month: 7, day: 25, hour: 12, minute: 0)))
}

@Test func assetTrendCandlesFilterAgainstTheImportedMarketScope() {
    let samples = [
        AssetTrendSample(timestamp: shanghaiDate(year: 2026, month: 7, day: 22, hour: 10, minute: 0), totalAssets: 1_000),
        AssetTrendSample(timestamp: shanghaiDate(year: 2026, month: 7, day: 22, hour: 12, minute: 0), totalAssets: 1_100),
        AssetTrendSample(timestamp: shanghaiDate(year: 2026, month: 7, day: 22, hour: 14, minute: 0), totalAssets: 1_200)
    ]

    let chinaCandles = PortfolioViewModel.assetTrendCandles(
        from: samples,
        interval: .oneHour,
        sessionScope: AssetTrendSessionScope(markets: [.chinaA])
    )
    let mixedCandles = PortfolioViewModel.assetTrendCandles(
        from: samples,
        interval: .oneHour,
        sessionScope: AssetTrendSessionScope(markets: [.chinaA, .us])
    )

    #expect(chinaCandles.map(\.close) == [1_000, 1_200])
    #expect(mixedCandles.map(\.close) == [1_000, 1_100, 1_200])
}

@Test func legacyAShareETFMarketMetadataIsCanonicalizedFromItsSymbol() throws {
    let holding = Holding(
        code: "510300",
        name: "沪深300ETF",
        shares: 100,
        cost: 4.5,
        price: 4.7,
        priceChange: 0.1,
        priceChangePct: 2,
        sector: "ETF",
        market: .us,
        currency: .usd
    )
    #expect(holding.market == .chinaA)
    #expect(holding.currency == .cny)
    #expect(MarketTradingStatus.phase(for: holding.market, at: nyDate(year: 2026, month: 7, day: 22, hour: 10, minute: 0)) == .closed)

    let legacy = PortfolioTransaction(
        kind: .buy,
        symbol: "AAPL",
        shares: 1,
        price: 100,
        amount: 100,
        market: .us,
        currency: .usd
    )
    var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy)) as? [String: Any])
    object["symbol"] = "510300"
    object["name"] = "沪深300ETF"
    object["market"] = "us"
    object["currency"] = "USD"
    let decoded = try JSONDecoder().decode(
        PortfolioTransaction.self,
        from: JSONSerialization.data(withJSONObject: object)
    )

    #expect(decoded.market == .chinaA)
    #expect(decoded.currency == .cny)
}

@Test func assetTrendCandleBuildKeepsOutOfOrderCompatibility() {
    let orderedSamples = hourlyTrend()
    let reversedSamples = Array(orderedSamples.reversed())

    #expect(
        PortfolioViewModel.assetTrendCandles(from: reversedSamples, interval: .oneHour) ==
        PortfolioViewModel.assetTrendCandles(from: orderedSamples, interval: .oneHour)
    )
}

@Test func portfolioLedgerRestoresLatestGoodBackupAfterPrimaryCorruption() throws {
    let directory = temporaryStorageDirectory(prefix: "ledger-recovery")
    let store = PortfolioLedgerStore(directoryURL: directory)
    let transactions = [
        PortfolioTransaction(sequence: 1, kind: .deposit, amount: 1_000, note: "test")
    ]

    #expect(store.save(transactions))
    let primaryURL = directory.appendingPathComponent("portfolio-ledger.json")
    try Data("{broken-json".utf8).write(to: primaryURL, options: [.atomic])

    let result = store.loadResult { [] }
    #expect(result.transactions.count == 1)
    #expect(result.transactions.first?.id == transactions.first?.id)
    #expect(result.transactions.first?.sequence == 1)
    #expect(result.transactions.first?.kind == .deposit)
    #expect(result.transactions.first?.amount == 1_000)
    #expect(abs((result.transactions.first?.date ?? .distantPast).timeIntervalSince(transactions[0].date)) < 1)
    #expect(result.recoveryNotice != nil)
    let quarantineURL = directory.appendingPathComponent("portfolio-ledger-corrupt", isDirectory: true)
    let quarantinedFiles = try FileManager.default.contentsOfDirectory(at: quarantineURL, includingPropertiesForKeys: nil)
    #expect(!quarantinedFiles.isEmpty)
}

@Test func portfolioLedgerRejectsSemanticallyInvalidDecodedPrimary() throws {
    let directory = temporaryStorageDirectory(prefix: "ledger-semantic-recovery")
    let store = PortfolioLedgerStore(directoryURL: directory)
    let valid = [PortfolioTransaction(sequence: 1, kind: .deposit, amount: 1_000, note: "valid")]
    #expect(store.save(valid))

    let primaryURL = directory.appendingPathComponent("portfolio-ledger.json")
    let originalData = try Data(contentsOf: primaryURL)
    var json = try #require(JSONSerialization.jsonObject(with: originalData) as? [[String: Any]])
    json[0]["amount"] = -1_000
    try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
        .write(to: primaryURL, options: [.atomic])

    let result = store.loadResult { [] }
    #expect(result.transactions.count == 1)
    #expect(result.transactions.first?.id == valid[0].id)
    #expect(result.transactions.first?.amount == 1_000)
    #expect(result.recoveryNotice != nil)
}

@Test func assetTrendStoreAppendsJournalWithoutRewritingCheckpoint() async throws {
    let directory = temporaryStorageDirectory(prefix: "trend-journal")
    let store = AssetTrendStore(directoryURL: directory)
    let baseline = AssetTrendSample(
        timestamp: nyDate(year: 2026, month: 6, day: 8, hour: 10, minute: 30),
        totalAssets: 1_000
    )
    let next = AssetTrendSample(
        timestamp: nyDate(year: 2026, month: 6, day: 8, hour: 10, minute: 30, second: 5),
        totalAssets: 1_006
    )

    #expect(store.save([baseline]))
    let checkpointURL = directory.appendingPathComponent("asset-trend-v2.json")
    let checkpointBeforeAppend = try Data(contentsOf: checkpointURL)
    await store.append(next)
    let checkpointAfterAppend = try Data(contentsOf: checkpointURL)

    #expect(checkpointAfterAppend == checkpointBeforeAppend)
    let journalURL = directory.appendingPathComponent("asset-trend-v2.journal.jsonl")
    #expect((try Data(contentsOf: journalURL)).count > 0)
    let reloaded = AssetTrendStore(directoryURL: directory).load { [] }
    #expect(reloaded == [baseline, next])
}

@Test @MainActor func portfolioLedgerPreservesSameSecondTransactionOrder() {
    let directory = temporaryStorageDirectory(prefix: "ledger-order")
    let preferences = temporaryPreferences(prefix: "ledger-order")
    let store = PortfolioLedgerStore(directoryURL: directory)
    let time = nyDate(year: 2026, month: 6, day: 8, hour: 10, minute: 30)
    let transactions = [
        PortfolioTransaction(kind: .sell, date: time, symbol: "TEST", shares: 1, price: 120, amount: 120),
        PortfolioTransaction(kind: .buy, date: time, symbol: "TEST", shares: 1, price: 100, amount: 100),
        PortfolioTransaction(kind: .deposit, date: time, amount: 100)
    ]
    #expect(store.save(transactions))

    let model = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    #expect(abs(model.cashBalance(for: .usd) - 120) < 0.000001)
    #expect(!model.holdings.contains(where: { $0.code == "TEST" }))
    #expect(model.transactions.map(\.sequence) == [3, 2, 1])
}

@Test @MainActor func portfolioRejectsVoidingBuyRequiredByLaterSell() {
    let directory = temporaryStorageDirectory(prefix: "ledger-dependency")
    let preferences = temporaryPreferences(prefix: "ledger-dependency")
    let store = PortfolioLedgerStore(directoryURL: directory)
    let transactions = [
        PortfolioTransaction(sequence: 3, kind: .sell, symbol: "TEST", shares: 1, price: 120, amount: 120),
        PortfolioTransaction(sequence: 2, kind: .buy, symbol: "TEST", shares: 1, price: 100, amount: 100),
        PortfolioTransaction(sequence: 1, kind: .deposit, amount: 100)
    ]
    #expect(store.save(transactions))
    let model = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    let buy = model.transactions.first { $0.kind == .buy }!

    #expect(model.voidTransaction(buy) == false)
    #expect(model.transactions.first(where: { $0.id == buy.id })?.isVoided == false)
    #expect(abs(model.cashBalance(for: .usd) - 120) < 0.000001)
    #expect(model.transactionErrorMessage?.contains("卖出超过持仓") == true)
}

@Test @MainActor func portfolioRecordsLiteCompatibleFinancingWithoutRejectingValidSales() {
    let directory = temporaryStorageDirectory(prefix: "ledger-financing")
    let preferences = temporaryPreferences(prefix: "ledger-financing")
    #expect(PortfolioLedgerStore(directoryURL: directory).save([]))
    let model = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    if !model.isQuoteFetchingPaused { model.toggleQuoteFetching() }

    #expect(model.addTransaction(kind: .buy, symbol: "TEST", name: "Sample", shares: 2, price: 50, amount: 0))
    #expect(model.cashBalance(for: .usd) == -100)
    #expect(model.addTransaction(kind: .withdrawal, symbol: "", name: "", shares: 0, price: 0, amount: 25, currency: .usd))
    #expect(model.cashBalance(for: .usd) == -125)
    #expect(model.addTransaction(kind: .sell, symbol: "TEST", name: "Sample", shares: 1, price: 65, amount: 0))
    #expect(model.cashBalance(for: .usd) == -60)
    #expect(model.holdings.first { $0.code == "TEST" }?.shares == 1)
    #expect(!model.addTransaction(kind: .sell, symbol: "TEST", name: "Sample", shares: 2, price: 65, amount: 0))

    let reloaded = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    #expect(reloaded.cashBalance(for: .usd) == -60)
}

@Test @MainActor func portfolioRejectsNonFiniteDeposit() {
    let directory = temporaryStorageDirectory(prefix: "ledger-nonfinite")
    let preferences = temporaryPreferences(prefix: "ledger-nonfinite")
    let model = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    let transactionCount = model.transactions.count

    #expect(model.addTransaction(kind: .deposit, symbol: "", name: "", shares: 0, price: 0, amount: .infinity) == false)
    #expect(model.transactions.count == transactionCount)
    #expect(model.totalAssets.isFinite)
}

@Test @MainActor func portfolioKeepsFractionalRemainderAndBookedSaleAmount() throws {
    let directory = temporaryStorageDirectory(prefix: "ledger-fractional-remainder")
    let preferences = temporaryPreferences(prefix: "ledger-fractional-remainder")
    defer { try? FileManager.default.removeItem(at: directory) }
    #expect(PortfolioLedgerStore(directoryURL: directory).save([]))
    let model = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    model.isQuoteFetchingPaused = true
    let startingCash = model.cashBalance(for: .usd)
    #expect(model.addTransaction(kind: .deposit, symbol: "", name: "", shares: 0, price: 0, amount: 200, currency: .usd))
    #expect(model.addTransaction(kind: .buy, symbol: "TEST", name: "Sample", shares: 1, price: 100, amount: 0))
    let didRecordFractionalSale = model.addTransaction(
        kind: .sell, symbol: "TEST", name: "Sample", shares: 0.9999995, price: 110, amount: 0,
        preciseValues: .init(shares: "0.9999995", price: "110", amount: "")
    )
    #expect(didRecordFractionalSale, Comment(rawValue: model.transactionErrorMessage ?? "Fractional sale was rejected"))
    let recorded = model.transactions.filter { $0.symbol == "TEST" }
    let transactionDump = model.transactions.map { "\($0.kind.rawValue):\($0.symbol):seq\($0.sequence)" }.joined(separator: ", ")
    #expect(recorded.count == 2, "Loaded ledger: \(transactionDump)")
    #expect(recorded.contains { $0.kind == .buy } && recorded.contains { $0.kind == .sell })
    let sale = try #require(recorded.first { $0.kind == .sell })
    #expect(sale.preciseShares == PortfolioDecimal.parse("0.9999995"))
    #expect(sale.precisePrice == PortfolioDecimal.parse("110"))
    #expect(sale.preciseAmount == PortfolioDecimal.parse("109.999945"))
    #expect(PortfolioDecimal.matchesDouble(sale.preciseShares, sale.shares))
    #expect(PortfolioDecimal.matchesDouble(sale.precisePrice, sale.price))
    let holding = try #require(model.holdings.first { $0.code == "TEST" })
    #expect(abs(holding.shares - 0.0000005) < 0.000000000001)
    #expect(abs(model.cashBalance(for: .usd) - startingCash - 209.999945) < 0.000000001)
    #expect(abs((model.realizedSaleDetails.first { $0.symbol == "TEST" }?.proceeds ?? 0) - 109.999945) < 0.000000001)
    let reloaded = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    reloaded.isQuoteFetchingPaused = true
    #expect(abs((reloaded.holdings.first { $0.code == "TEST" }?.shares ?? 0) - 0.0000005) < 0.000000000001)
    #expect(!model.addTransaction(kind: .sell, symbol: "ABSENT", name: "", shares: 0.0000001, price: 110, amount: 0))
    #expect(!model.addTransaction(kind: .sell, symbol: "TEST", name: "", shares: 0.0000006, price: 110, amount: 0))
}

@Test @MainActor func portfolioRestoresLastKnownUsdCnyRate() {
    let directory = temporaryStorageDirectory(prefix: "exchange-rate")
    let preferences = temporaryPreferences(prefix: "exchange-rate")
    preferences.set(7.2345, forKey: "currentUsdCnyRate")

    let model = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    #expect(abs(model.usdCnyRate - 7.2345) < 0.000001)
}

@Test @MainActor func exchangeRatesUpdateAsOneFreshPair() throws {
    let directory = temporaryStorageDirectory(prefix: "exchange-rate-pair")
    let preferences = temporaryPreferences(prefix: "exchange-rate-pair")
    defer { try? FileManager.default.removeItem(at: directory) }
    preferences.set(7.1, forKey: "currentUsdCnyRate")
    preferences.set(7.8, forKey: "currentUsdHkdRate")
    let now = try #require(ISO8601DateFormatter().date(from: "2026-12-02T15:30:00Z"))
    let model = PortfolioViewModel(storageDirectory: directory, preferences: preferences, initialQuoteDate: now)
    model.quoteRefreshNow = { now }
    #expect(model.confirmedUSDRate(for: .cny, at: now) == nil)
    #expect(model.confirmedUSDRate(for: .hkd, at: now) == nil)

    let partial = Quote(symbol: "USDCNY", name: "USD/CNY", price: 7.2, change: 0, changePct: 0,
                        changeBasis: .previousClose, sector: nil, source: "腾讯行情", sourceTime: now)
    model.applyExchangeRates([partial])
    #expect(model.usdCnyRate == 7.1)
    #expect(model.usdHkdRate == 7.8)
    #expect(model.quotes["USDCNY"] == nil)

    let cny = partial
    let hkd = Quote(symbol: "USDHKD", name: "USD/HKD", price: 7.9, change: 0, changePct: 0,
                    changeBasis: .previousClose, sector: nil, source: "腾讯行情", sourceTime: now)
    model.applyExchangeRates([cny, hkd])
    #expect(model.usdCnyRate == 7.2)
    #expect(model.usdHkdRate == 7.9)
    #expect(model.confirmedUSDRate(for: .cny, at: now) == 7.2)
    #expect(model.confirmedUSDRate(for: .hkd, at: now) == 7.9)

    model.applyExchangeRates([
        Quote(symbol: "USDCNY", name: "USD/CNY", price: 7.3, change: 0, changePct: 0,
              changeBasis: .previousClose, sector: nil, source: "腾讯行情", sourceTime: now),
        Quote(symbol: "USDHKD", name: "USD/HKD", price: 0, change: 0, changePct: 0,
              changeBasis: .previousClose, sector: nil, source: "腾讯行情", sourceTime: now)
    ])
    #expect(model.usdCnyRate == 7.2)
    #expect(model.usdHkdRate == 7.9)

    let future = now.addingTimeInterval(121)
    model.applyExchangeRates([
        Quote(symbol: "USDCNY", name: "USD/CNY", price: 7.3, change: 0, changePct: 0,
              changeBasis: .previousClose, sector: nil, source: "腾讯行情", sourceTime: future),
        Quote(symbol: "USDHKD", name: "USD/HKD", price: 8.0, change: 0, changePct: 0,
              changeBasis: .previousClose, sector: nil, source: "腾讯行情", sourceTime: future)
    ])
    #expect(model.usdCnyRate == 7.2)
    #expect(model.usdHkdRate == 7.9)

    let older = now.addingTimeInterval(-1)
    model.applyExchangeRates([
        Quote(symbol: "USDCNY", name: "USD/CNY", price: 6.8, change: 0, changePct: 0,
              changeBasis: .previousClose, sector: nil, source: "腾讯行情", sourceTime: older),
        Quote(symbol: "USDHKD", name: "USD/HKD", price: 7.6, change: 0, changePct: 0,
              changeBasis: .previousClose, sector: nil, source: "腾讯行情", sourceTime: older)
    ])
    #expect(model.usdCnyRate == 7.2)
    #expect(model.usdHkdRate == 7.9)
}

@Test @MainActor func accountOverviewRequiresSpotQuotesAndKnownExchangeRates() throws {
    let directory = temporaryStorageDirectory(prefix: "overview-valuation")
    let preferences = temporaryPreferences(prefix: "overview-valuation")
    defer { try? FileManager.default.removeItem(at: directory) }
    let now = try #require(ISO8601DateFormatter().date(from: "2026-12-02T15:30:00Z"))
    let snapshot = PortfolioSnapshot(cash: 0, holdings: [], historyDates: [], priceHistory: [:], indices: [],
                                     etfExposures: [], usdCnyRate: 7, dataDate: "2026-12-02")
    let ledger = [
        PortfolioTransaction(sequence: 1, kind: .deposit, date: now, amount: 200, currency: .usd),
        PortfolioTransaction(sequence: 2, kind: .buy, date: now, symbol: "TEST", shares: 1, price: 100, amount: 100)
    ]
    try #require(PortfolioLedgerStore(directoryURL: directory).save(ledger))
    let model = PortfolioViewModel(snapshot: snapshot, storageDirectory: directory, preferences: preferences)
    model.quoteRefreshNow = { now }
    model.currency = .usd
    #expect(!model.overviewValuation.isComplete)
    #expect(model.overviewValuation.missingQuoteCount == 1)
    #expect(model.portfolioReturnSharePayload(scope: .total) == nil)

    model.quotes["TEST"] = Quote(symbol: "TEST", name: "Synthetic", price: 120, change: 10, changePct: 9.09,
                                 changeBasis: .previousClose, sector: nil, source: "腾讯行情", sourceTime: now,
                                 sessionPhase: .regular)
    #expect(model.overviewValuation.isComplete)
    #expect(model.overviewValuation.total == 220)
    #expect(model.overviewValuation.pnlPercent == 10)

    model.currency = .cny
    #expect(!model.overviewValuation.isComplete)
    #expect(model.overviewValuation.missingExchangeRate)
    #expect(model.weightedTrendProjection == nil)
    model.quotes["USDCNY"] = Quote(symbol: "USDCNY", name: "USD/CNY", price: 7, change: 0, changePct: 0,
                                   changeBasis: .unknown, sector: nil, source: "腾讯外汇", sourceTime: now)
    model.quotes["USDHKD"] = Quote(symbol: "USDHKD", name: "USD/HKD", price: 7.8, change: 0, changePct: 0,
                                   changeBasis: .unknown, sector: nil, source: "腾讯外汇", sourceTime: now)
    #expect(model.overviewValuation.isComplete)
    #expect(model.overviewValuation.total == 1_540)
    #expect(model.overviewValuation.pnl == 140)
    #expect(model.weightedTrendProjection?.displayRate == 7)
    #expect(model.weightedTrendProjection?.costBasis == 1_400)
    let position = try #require(model.holdings.first)
    let intraday = model.holdingShareValuation(for: position, intraday: true, at: now)
    #expect(intraday.referencePrice == 110)
    #expect(intraday.pnl == 10)
}

@Test @MainActor func holdingsSortByConvertedPositionSize() {
    let directory = temporaryStorageDirectory(prefix: "holding-position-order")
    let preferences = temporaryPreferences(prefix: "holding-position-order")
    let model = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    model.currentUsdCnyRate = 7
    model.currentUsdHkdRate = 7.8
    model.holdings = [
        Holding(code: "AAPL", name: "Apple", shares: 1, cost: 100, price: 120, priceChange: 0, priceChangePct: 0, sector: "Technology", market: .us, currency: .usd),
        Holding(code: "HK00700", name: "Tencent", shares: 2, cost: 400, price: 500, priceChange: 0, priceChangePct: 0, sector: "Technology", market: .hongKong, currency: .hkd),
        Holding(code: "600519", name: "Kweichow Moutai", shares: 1, cost: 900, price: 1_000, priceChange: 0, priceChangePct: 0, sector: "Consumer", market: .chinaA, currency: .cny)
    ]

    #expect(model.holdingsByPositionSize.map(\.code) == ["600519", "HK00700", "AAPL"])
}

@Test @MainActor func trackedSecuritiesPersistRefreshAndProtectFavoritesFromDeletion() {
    let directory = temporaryStorageDirectory(prefix: "tracked-security")
    let preferences = temporaryPreferences(prefix: "tracked-security")
    let quote = Quote(
        symbol: "SPY",
        name: "SPDR S&P 500 ETF Trust",
        price: 745.78,
        change: 2.49,
        changePct: 0.33,
        changeBasis: .previousClose,
        sector: "ETF",
        source: "腾讯行情",
        sourceTime: Date(),
        instrumentKind: .etf
    )

    let model = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    model.addTrackedSecurity(from: quote)
    #expect(model.trackedSecuritySymbols == ["SPY"])
    #expect(model.quoteSymbols(includeETFConstituents: true).contains("SPY"))

    model.toggleTrackedSecurityFavorite("SPY")
    #expect(model.trackedSecurities.first?.isFavorite == true)
    #expect(model.removeTrackedSecurity("SPY") == false)

    let reloaded = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    #expect(reloaded.trackedSecurities.first?.symbol == "SPY")
    #expect(reloaded.trackedSecurities.first?.isFavorite == true)
    reloaded.toggleTrackedSecurityFavorite("SPY")
    #expect(reloaded.removeTrackedSecurity("SPY"))

    let afterDeletion = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    #expect(afterDeletion.trackedSecurities.isEmpty)
}

@Test @MainActor func advisorWebSearchSwitchPersistsAcrossReload() {
    let directory = temporaryStorageDirectory(prefix: "advisor-web-search-switch")
    let preferences = temporaryPreferences(prefix: "advisor-web-search-switch")
    let model = PortfolioViewModel(storageDirectory: directory, preferences: preferences)

    #expect(!model.advisorWebSearchEnabled)
    model.advisorWebSearchEnabled = true

    let reloaded = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    #expect(reloaded.advisorWebSearchEnabled)

    reloaded.advisorWebSearchEnabled = false
    let disabled = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    #expect(!disabled.advisorWebSearchEnabled)
}

@Test @MainActor func advisorContextIncludesTrackedSecuritiesAndLiveCorpus() {
    let directory = temporaryStorageDirectory(prefix: "advisor-context-live-corpus")
    let preferences = temporaryPreferences(prefix: "advisor-context-live-corpus")
    let model = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    model.addTrackedSecurity(
        from: Quote(
            symbol: "688111",
            name: "金山办公",
            price: 300,
            change: 2,
            changePct: 0.67,
            changeBasis: .previousClose,
            sector: "软件",
            source: "Test",
            sourceTime: Date()
        )
    )

    let context = PortfolioAnalyst().context(
        for: model,
        newsImpactScore: nil,
        liveMarketContext: "【测试东财语料】金山办公近期讨论"
    )
    #expect(context.contains("688111 金山办公"))
    #expect(context.contains("【自选目录｜不代表持仓】"))
    #expect(context.contains("【东财实时联网检索语料｜仅本次问答】"))
    #expect(context.contains("金山办公近期讨论"))
}

@Test @MainActor func systemRecommendationsSeedOnceAcrossAllMarketsAndStayDeleted() {
    let directory = temporaryStorageDirectory(prefix: "system-recommendations")
    let preferences = temporaryPreferences(prefix: "system-recommendations")
    preferences.removeObject(forKey: PortfolioViewModel.systemRecommendationsSeededKey)

    let model = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    let recommendations = model.trackedSecurities.filter { $0.isSystemRecommended == true }
    #expect(recommendations.count == 15)
    #expect(recommendations.allSatisfy { $0.instrumentKind == .stock })
    #expect(recommendations.allSatisfy { !$0.isFavorite })
    for market in [TradingMarket.chinaA, .hongKong, .us] {
        #expect(recommendations.filter { $0.market == market }.count == 5)
    }
    #expect(model.trackedSecuritySymbols.contains("AAPL"))
    #expect(model.removeTrackedSecurity("AAPL"))

    let reloaded = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    #expect(!reloaded.trackedSecuritySymbols.contains("AAPL"))
    #expect(reloaded.trackedSecurities.filter { $0.isSystemRecommended == true }.count == 14)
}

@Test @MainActor func systemRecommendationMigrationPreservesLegacyTrackedSecurities() {
    let directory = temporaryStorageDirectory(prefix: "system-recommendations-legacy")
    let preferences = temporaryPreferences(prefix: "system-recommendations-legacy")
    let legacyJSON = #"[{"symbol":"QQQ","name":"纳指100ETF","market":"us","instrumentKind":"etf","isFavorite":false,"addedAt":0}]"#
    preferences.set(Data(legacyJSON.utf8), forKey: "trackedSecurities.v1")
    preferences.removeObject(forKey: PortfolioViewModel.systemRecommendationsSeededKey)

    let model = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    let legacyItem = model.trackedSecurities.first { $0.symbol == "QQQ" }
    #expect(legacyItem != nil)
    #expect(legacyItem?.name == "纳指100ETF")
    #expect(legacyItem?.instrumentKind == .etf)
    #expect(legacyItem?.isSystemRecommended != true)
    #expect(model.trackedSecurities.filter { $0.isSystemRecommended == true }.count == 15)
}

@Test @MainActor func trackedSecuritiesMarketPersistsAndFiltersTheDirectory() {
    let directory = temporaryStorageDirectory(prefix: "tracked-security-market")
    let preferences = temporaryPreferences(prefix: "tracked-security-market")
    let model = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    model.addTrackedSecurity(from: Quote(symbol: "600519", name: "贵州茅台", price: 1_300, change: 1, changePct: 0.1, changeBasis: .previousClose, sector: "白酒", source: "Test", sourceTime: Date()))
    model.addTrackedSecurity(from: Quote(symbol: "HK00700", name: "腾讯控股", price: 500, change: 1, changePct: 0.2, changeBasis: .previousClose, sector: "互联网", source: "Test", sourceTime: Date()))
    model.addTrackedSecurity(from: Quote(symbol: "AAPL", name: "Apple", price: 200, change: 1, changePct: 0.5, changeBasis: .previousClose, sector: "Technology", source: "Test", sourceTime: Date()))

    for market in [TradingMarket.chinaA, .hongKong, .us] {
        model.setTrackedSecuritiesMarket(market)
        let displayed = model.displayedTrackedSecurities(for: market)
        let tokenRows = StockTokenCatalog.rows(for: market)
        #expect(displayed.count == 1)
        #expect(displayed.allSatisfy { $0.market == market })
        #expect(tokenRows.count == 4)
        #expect(tokenRows.allSatisfy { !$0.isEmpty })
        #expect(tokenRows.flatMap { $0 }.allSatisfy { TradingMarket.inferred(from: $0) == market })
    }

    model.setTrackedSecuritiesMarket(.hongKong)
    let reloaded = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    #expect(reloaded.trackedSecuritiesMarket == .hongKong)
    #expect(reloaded.displayedTrackedSecurities(for: .hongKong).map(\.symbol) == ["HK00700"])
}

@Test @MainActor func analysisArchiveExcludesDaysWithOnlyTheFixedGreeting() {
    let directory = temporaryStorageDirectory(prefix: "analysis-valid-days")
    let preferences = temporaryPreferences(prefix: "analysis-valid-days")
    let model = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    let fixedGreeting = model.currentAnalysisMessages.first?.text ?? ""
    model.analysisMessages = [
        AnalysisMessage(role: .assistant, text: fixedGreeting, time: calendarDaysAgo(1)),
        AnalysisMessage(role: .user, text: "day-2 question", time: calendarDaysAgo(2)),
        AnalysisMessage(role: .assistant, text: "day-2 answer", time: calendarDaysAgo(2).addingTimeInterval(60)),
        AnalysisMessage(role: .user, text: "day-3 question", time: calendarDaysAgo(3)),
        AnalysisMessage(role: .assistant, text: "day-3 answer", time: calendarDaysAgo(3).addingTimeInterval(60)),
        AnalysisMessage(role: .user, text: "day-4 question", time: calendarDaysAgo(4)),
        AnalysisMessage(role: .assistant, text: "day-4 answer", time: calendarDaysAgo(4).addingTimeInterval(60))
    ]

    model.ensureTodayAnalysisConversation()

    #expect(model.analysisHistoryGroups.count == 3)
    #expect(!model.analysisHistoryGroups.flatMap(\.messages).contains { $0.text == fixedGreeting })
    #expect(model.analysisHistoryGroups.allSatisfy { $0.messages.contains(where: { $0.role == .user }) })
}

@Test @MainActor func analysisArchiveKeepsOnlyThreeMostRecentValidDaysWithinFiveDayWindow() {
    let directory = temporaryStorageDirectory(prefix: "analysis-three-days")
    let preferences = temporaryPreferences(prefix: "analysis-three-days")
    let model = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    model.analysisMessages = (1...4).flatMap { daysAgo in
        [
            AnalysisMessage(role: .user, text: "day-\(daysAgo) question", time: calendarDaysAgo(daysAgo)),
            AnalysisMessage(role: .assistant, text: "day-\(daysAgo) answer", time: calendarDaysAgo(daysAgo).addingTimeInterval(60))
        ]
    }

    model.ensureTodayAnalysisConversation()

    let archivedText = model.analysisHistoryGroups.flatMap(\.messages).map(\.text)
    #expect(model.analysisHistoryGroups.count == 3)
    #expect(archivedText.contains("day-1 question"))
    #expect(archivedText.contains("day-2 question"))
    #expect(archivedText.contains("day-3 question"))
    #expect(!archivedText.contains("day-4 question"))
}

@Test @MainActor func newsFilterKeywordsSupportPersistentAddAndDelete() {
    let directory = temporaryStorageDirectory(prefix: "news-keywords")
    let preferences = temporaryPreferences(prefix: "news-keywords")
    let model = PortfolioViewModel(storageDirectory: directory, preferences: preferences)

    #expect(model.addNewsFilterKeyword("自定义业务别名"))
    #expect(model.newsFilterKeywords.contains("自定义业务别名"))
    model.removeNewsFilterKeyword("自定义业务别名")
    #expect(!model.newsFilterKeywords.contains("自定义业务别名"))

    if let automatic = model.automaticNewsFilterKeywords.first {
        model.removeNewsFilterKeyword(automatic)
        #expect(!model.newsFilterKeywords.contains { $0.localizedCaseInsensitiveCompare(automatic) == .orderedSame })

        let reloaded = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
        #expect(!reloaded.newsFilterKeywords.contains { $0.localizedCaseInsensitiveCompare(automatic) == .orderedSame })
        reloaded.restoreAutomaticNewsFilterKeywords()
        #expect(reloaded.newsFilterKeywords.contains { $0.localizedCaseInsensitiveCompare(automatic) == .orderedSame })
    }
}

@Test func jin10NewsRequiresARealProviderTimestamp() {
    #expect(MarketNewsService.parseJin10PublishedAt(nil) == nil)
    #expect(MarketNewsService.parseJin10PublishedAt("") == nil)
    #expect(MarketNewsService.parseJin10PublishedAt("not-a-time") == nil)
}

@Test func jin10NewsTimestampUsesTheProvidersShanghaiTimezone() throws {
    let parsed = try #require(
        MarketNewsService.parseJin10PublishedAt(" 2026-07-30 09:05:06 ")
    )
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    let components = calendar.dateComponents(
        [.year, .month, .day, .hour, .minute, .second],
        from: parsed
    )

    #expect(components.year == 2026)
    #expect(components.month == 7)
    #expect(components.day == 30)
    #expect(components.hour == 9)
    #expect(components.minute == 5)
    #expect(components.second == 6)
}

@Test func thsNewsTimestampUsesShanghaiTimezoneAndHandlesYearRollover() throws {
    let now = shanghaiDate(year: 2026, month: 1, day: 1, hour: 0, minute: 30)
    let parsed = try #require(
        MarketNewsService.parseTHSPublishedAt("12月31日 23:59", now: now)
    )
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    let components = calendar.dateComponents(
        [.year, .month, .day, .hour, .minute],
        from: parsed
    )

    #expect(components.year == 2025)
    #expect(components.month == 12)
    #expect(components.day == 31)
    #expect(components.hour == 23)
    #expect(components.minute == 59)
    #expect(MarketNewsService.parseTHSPublishedAt("", now: now) == nil)
    #expect(MarketNewsService.parseTHSPublishedAt("invalid", now: now) == nil)
}

@Test @MainActor func advisorPromptIncludesDataEnhancementContextWithSourceBoundaries() {
    let directory = temporaryStorageDirectory(prefix: "advisor-data-enhancement")
    let preferences = temporaryPreferences(prefix: "advisor-data-enhancement")
    let model = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
    #expect(model.addNewsFilterKeyword("自定义供应链主题"))

    let snapshot = model.advisorBackendPromptSnapshot()

    #expect(snapshot.contains("【消息面新闻评分｜持仓分析中优先参考】"))
    #expect(snapshot.contains(NewsImpactScoringPolicy.version))
    #expect(snapshot.contains("优先级适度高于 AI 新闻摘要和普通增量快讯"))
    #expect(snapshot.contains("【用户手动新闻关注词】"))
    #expect(snapshot.contains("数据 > 数据增强 > 新闻白名单"))
    #expect(snapshot.contains("自定义供应链主题"))
    #expect(snapshot.contains("不是利好/利空词典"))

    let sections = parseBackendPromptSections(from: snapshot)
    let scoreSection = sections.first { $0.title.contains("消息面新闻评分") }
    #expect(scoreSection != nil)
    #expect(scoreSection?.body.contains("API 只提取事件因子") == true)
}

@Test func trustedSearchDomainsRequireHostBoundary() {
    #expect(SearchRelevanceScorer.isTrustedDomain("www.reuters.com"))
    #expect(SearchRelevanceScorer.isTrustedDomain("markets.reuters.com"))
    #expect(!SearchRelevanceScorer.isTrustedDomain("notreuters.com"))
    #expect(!SearchRelevanceScorer.isTrustedDomain("reuters.com.attacker.example"))
}

@Test func searchCacheSeparatesRequestedResultCounts() async {
    let provider = CountingSearchProvider()
    let service = SearchService(provider: provider)
    let oneResult = await service.searchWeb(options: WebSearchOptions(query: "NVDA", count: 1, freshness: .day, language: .en))
    let threeResults = await service.searchWeb(options: WebSearchOptions(query: "NVDA", count: 3, freshness: .day, language: .en))
    let providerCallCount = await provider.callCount

    #expect(oneResult.results.count == 1)
    #expect(threeResults.results.count == 3)
    #expect(providerCallCount == 2)
}

private func session(year: Int, month: Int, day: Int, hour: Int, minute: Int) -> USMarketHours.Session {
    USMarketHours.session(at: nyDate(year: year, month: month, day: day, hour: hour, minute: minute))
}

private func nyDate(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
}

private func shanghaiDate(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
}

private func tradingViewSessionQuote(
    price: Double,
    change: Double,
    changePct: Double,
    time: Date
) -> TradingViewSessionQuote {
    TradingViewSessionQuote(
        values: QuoteValues(price: price, change: change, changePct: changePct),
        sessionTime: time
    )
}

private func sessionTestQuote(
    symbol: String,
    price: Double,
    phase: QuoteSessionPhase,
    sourceTime: Date
) -> Quote {
    Quote(
        symbol: symbol,
        name: symbol,
        price: price,
        change: 0,
        changePct: 0,
        changeBasis: TradingViewQuoteService.changeBasis(for: phase),
        sector: nil,
        source: "TradingView测试延迟数据",
        sourceTime: sourceTime,
        sessionPhase: phase
    )
}

private func baselineTrend() -> [AssetTrendSample] {
    [
        AssetTrendSample(timestamp: nyDate(year: 2026, month: 6, day: 8, hour: 10, minute: 30), totalAssets: 1_000)
    ]
}

private func hourlyTrend() -> [AssetTrendSample] {
    [
        AssetTrendSample(timestamp: nyDate(year: 2026, month: 6, day: 8, hour: 10, minute: 30), totalAssets: 1_000),
        AssetTrendSample(timestamp: nyDate(year: 2026, month: 6, day: 8, hour: 10, minute: 30, second: 5), totalAssets: 1_006),
        AssetTrendSample(timestamp: nyDate(year: 2026, month: 6, day: 8, hour: 11, minute: 30), totalAssets: 1_012)
    ]
}

private func testHoldings() -> [Holding] {
    [
        Holding(code: "SMH", name: "SMH", shares: 1, cost: 623.80, price: 100, priceChange: 0, priceChangePct: 0, sector: "半导体"),
        Holding(code: "QQQM", name: "QQQM", shares: 2, cost: 306.90, price: 100, priceChange: 0, priceChangePct: 0, sector: "科技综合"),
        Holding(code: "NVDA", name: "NVDA", shares: 1, cost: 208.90, price: 100, priceChange: 0, priceChangePct: 0, sector: "半导体-GPU")
    ]
}

private func testQuotes(sourceTime: Date) -> [Quote] {
    ["SMH", "QQQM", "NVDA"].map {
        Quote(
            symbol: $0,
            name: $0,
            price: 100,
            change: 0,
            changePct: 0,
            changeBasis: .previousClose,
            sector: "测试行业",
            source: "TradingView测试延迟数据",
            sourceTime: sourceTime,
            sessionPhase: .regular
        )
    }
}

private func temporaryStorageDirectory(prefix: String) -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("MacPortfolioDashboardTests", isDirectory: true)
        .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
}

private func temporaryPreferences(prefix: String) -> UserDefaults {
    let suiteName = "com.longwishine.MacPortfolioDashboardTests.\(prefix).\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: suiteName)!
    preferences.removePersistentDomain(forName: suiteName)
    preferences.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
    return preferences
}

private func calendarDaysAgo(_ days: Int) -> Date {
    let calendar = Calendar.current
    let today = calendar.startOfDay(for: Date())
    return calendar.date(byAdding: .day, value: -days, to: today)?.addingTimeInterval(12 * 60 * 60) ?? Date()
}

private actor CountingSearchProvider: SearchProvider {
    nonisolated let name = "Test Search"
    private(set) var callCount = 0

    func search(options: WebSearchOptions) async throws -> [WebSearchResult] {
        callCount += 1
        return (1...6).map { index in
            WebSearchResult(
                title: "\(options.query) market news \(index)",
                url: "https://www.reuters.com/markets/test-\(index)",
                snippet: "Latest \(options.query) finance update",
                source: "Reuters",
                publishedAt: nil
            )
        }
    }
}
