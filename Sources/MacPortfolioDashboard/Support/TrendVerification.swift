import Foundation

@MainActor
enum TrendVerification {
    static func run() throws {
        try verifyRegularSessionPointAppends()
        try verifyCurrentSnapshotAppendsFromCachedQuotes()
        try verifySamplingIntervalIsRespected()
        try verifyOlderTradingDayIsIgnored()
        try verifyDefaultModeAcceptsExtendedSession()
        try verifyRegularOnlyModeIgnoresExtendedSession()
        try verifyIncompleteDirectHoldingQuotesAreIgnored()
        try verifyHourlyCandlesAreGenerated()
        try verifyChartWindowScales()
    }

    private static func verifyRegularSessionPointAppends() throws {
        let model = makeModel()
        model.assetTrend = baselineTrend()
        model.holdings = pricedHoldings(smh: 100, qqqm: 100, nvda: 100)
        model.updateAssetTrend(
            usingVerifiedQuotes: quotes(at: "2026-06-08 14:30:05"),
            sampledAt: date("2026-06-08 14:30:05")
        )

        try expect(model.assetTrend.count == 2, "盘中完整报价应追加一个 5 秒资产采样点")
        try expect(model.assetTrend.last?.timestamp == date("2026-06-08 14:30:05"), "新增采样点应使用本地采样时间")
        try expect(approximatelyEqual(model.assetTrend.last?.totalAssets, model.totalAssets), "新增采样资产值应等于当前总资产")
    }

    private static func verifySamplingIntervalIsRespected() throws {
        let model = makeModel()
        model.assetTrend = baselineTrend()
        let originalTrend = model.assetTrend
        model.holdings = pricedHoldings(smh: 100, qqqm: 100, nvda: 100)
        model.updateAssetTrend(
            usingVerifiedQuotes: quotes(at: "2026-06-08 14:30:03"),
            sampledAt: date("2026-06-08 14:30:03")
        )

        try expect(model.assetTrend == originalTrend, "距离上次采样不足 5 秒不应写入")
    }

    private static func verifyCurrentSnapshotAppendsFromCachedQuotes() throws {
        let model = makeModel()
        model.assetTrend = baselineTrend()
        model.holdings = pricedHoldings(smh: 102, qqqm: 101, nvda: 103)
        model.quotes = Dictionary(uniqueKeysWithValues: quotes(at: "2026-06-08 14:30:05").map { ($0.symbol, $0) })
        model.recordCurrentAssetTrendSnapshot(sampledAt: date("2026-06-08 14:30:05"))

        try expect(model.assetTrend.count == 2, "当前已缓存完整行情时，应无需等待新网络批次即可写入趋势快照")
        try expect(model.assetTrend.last?.timestamp == date("2026-06-08 14:30:05"), "当前快照应使用本地采样时间")
        try expect(approximatelyEqual(model.assetTrend.last?.totalAssets, model.totalAssets), "当前快照资产值应等于界面正在核算的总资产")
    }

    private static func verifyOlderTradingDayIsIgnored() throws {
        let model = makeModel()
        model.assetTrend = baselineTrend()
        let originalTrend = model.assetTrend

        model.holdings = pricedHoldings(smh: 610, qqqm: 305, nvda: 215)
        model.updateAssetTrend(
            usingVerifiedQuotes: quotes(at: "2026-06-05 14:30:05"),
            sampledAt: date("2026-06-05 14:30:05")
        )

        try expect(model.assetTrend == originalTrend, "早于最后采样时间的行情不应改写趋势")
    }

    private static func verifyDefaultModeAcceptsExtendedSession() throws {
        let model = makeModel()
        model.assetTrend = baselineTrend()
        model.holdings = pricedHoldings(smh: 610, qqqm: 305, nvda: 215)
        model.updateAssetTrend(
            usingVerifiedQuotes: quotes(at: "2026-06-08 13:00:00"),
            sampledAt: date("2026-06-08 13:00:00")
        )

        try expect(model.assetTrend.count == 2, "默认行情同步模式下，盘前完整报价应写入趋势")
        try expect(model.assetTrend.contains(where: { $0.timestamp == date("2026-06-08 13:00:00") }), "默认模式盘前采样点应使用本地采样时间")
        try expect(model.assetTrend.map(\.timestamp) == model.assetTrend.map(\.timestamp).sorted(), "补录的盘前采样应保持趋势时间轴有序")
    }

    private static func verifyRegularOnlyModeIgnoresExtendedSession() throws {
        let model = makeModel()
        model.quoteDataSourceMode = .tencentOnly
        model.assetTrend = baselineTrend()
        let originalTrend = model.assetTrend

        model.holdings = pricedHoldings(smh: 610, qqqm: 305, nvda: 215)
        model.updateAssetTrend(
            usingVerifiedQuotes: quotes(at: "2026-06-08 13:00:00"),
            sampledAt: date("2026-06-08 13:00:00")
        )
        model.updateAssetTrend(
            usingVerifiedQuotes: quotes(at: "2026-06-07 14:30:00"),
            sampledAt: date("2026-06-07 14:30:00")
        )

        try expect(model.assetTrend == originalTrend, "只看盘中行情模式下，盘前或周末不应写入趋势")
    }

    private static func verifyIncompleteDirectHoldingQuotesAreIgnored() throws {
        let model = makeModel()
        model.assetTrend = baselineTrend()
        let originalTrend = model.assetTrend

        model.holdings = pricedHoldings(smh: 610, qqqm: 305, nvda: 215)
        model.updateAssetTrend(
            usingVerifiedQuotes: Array(quotes(at: "2026-06-08 14:30:05").prefix(2)),
            sampledAt: date("2026-06-08 14:30:05")
        )

        try expect(model.assetTrend == originalTrend, "SMH/QQQM/NVDA 不全时不应写入趋势")
    }

    private static func verifyHourlyCandlesAreGenerated() throws {
        let candles = PortfolioViewModel.assetTrendCandles(from: hourlyTrend(), interval: .oneHour)

        try expect(candles.count == 2, "两个小时段应生成两根时K")
        try expect(approximatelyEqual(candles.first?.open, 1_000), "第一根时K开盘应来自首个样本")
        try expect(approximatelyEqual(candles.first?.high, 1_006), "第一根时K高点应来自小时内最高样本")
        try expect(approximatelyEqual(candles.first?.close, 1_006), "第一根时K收盘应来自小时内最后样本")
    }

    private static func verifyChartWindowScales() throws {
        let anchor = date("2026-06-08 15:00:00")

        try expect(windowSpan(for: .fiveSeconds, endingAt: anchor) == 295, "5分钟视图必须使用 60 根 5 秒槽位")
        try expect(windowSpan(for: .oneMinute, endingAt: anchor) == 3_540, "1小时视图必须使用 60 根 1 分钟槽位")
        try expect(windowSpan(for: .fiveMinutes, endingAt: anchor) == 17_700, "5小时视图必须使用 60 根 5 分钟槽位")

        let dailyStart = marketDate(year: 2026, month: 6, day: 8)
        let shortDailyCandles = (0..<5).map { offset in
            let start = USMarketCalendar.calendar.date(byAdding: .day, value: offset, to: dailyStart) ?? dailyStart.addingTimeInterval(Double(offset) * 86_400)
            return AssetTrendCandle(start: start, end: start.addingTimeInterval(86_400), open: 1, high: 1, low: 1, close: 1, sampleCount: 1)
        }
        let visibleDailyCandles = AssetTrendInterval.day.chartWindowCandles(from: shortDailyCandles, endingAt: shortDailyCandles.count, slotCount: 60)
        let dailySlots = AssetTrendInterval.day.chartSlotStarts(from: visibleDailyCandles.first!.start, endingAt: visibleDailyCandles.last!.start, count: 60)

        try expect(visibleDailyCandles.count == 5, "日K不足60根时只能填已有K线")
        try expect(dailySlots.count == 60, "日K仍应保留60个占位槽")
        try expect(dailySlots.first == visibleDailyCandles.first?.start, "日K不足60根时应从左侧第一根开始占位")
    }

    private static func windowSpan(for interval: AssetTrendInterval, endingAt anchor: Date) -> Int {
        let slots = interval.chartSlotStarts(from: anchor, endingAt: anchor, count: 60)
        guard let first = slots.first, let last = slots.last else { return -1 }
        return Int(last.timeIntervalSince(first).rounded())
    }

    private static func marketDate(year: Int, month: Int, day: Int) -> Date {
        USMarketCalendar.calendar.date(from: DateComponents(timeZone: USMarketCalendar.timeZone, year: year, month: month, day: day))!
    }

    private static func pricedHoldings(smh: Double, qqqm: Double, nvda: Double) -> [Holding] {
        [
            Holding(code: "SMH", name: "SMH", shares: 1, cost: 623.80, price: smh, priceChange: 0, priceChangePct: 0, sector: "半导体"),
            Holding(code: "QQQM", name: "QQQM", shares: 2, cost: 306.90, price: qqqm, priceChange: 0, priceChangePct: 0, sector: "科技综合"),
            Holding(code: "NVDA", name: "NVDA", shares: 1, cost: 208.90, price: nvda, priceChange: 0, priceChangePct: 0, sector: "半导体-GPU")
        ]
    }

    private static func makeModel() -> PortfolioViewModel {
        let identifier = UUID().uuidString
        let storageDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacPortfolioDashboardTrendVerification", isDirectory: true)
            .appendingPathComponent(identifier, isDirectory: true)
        let suiteName = "com.longwishine.MacPortfolioDashboardTrendVerification.\(identifier)"
        let preferences = UserDefaults(suiteName: suiteName)!
        preferences.removePersistentDomain(forName: suiteName)
        let model = PortfolioViewModel(
            assetTrendStore: AssetTrendStore(filename: "asset-trend.json", directoryURL: storageDirectory),
            storageDirectory: storageDirectory,
            preferences: preferences
        )
        model.quoteDataSourceMode = .automatic
        return model
    }

    private static func quotes(at timestamp: String) -> [Quote] {
        ["SMH", "QQQM", "NVDA"].map {
            Quote(symbol: $0, name: $0, price: 100, change: 0, changePct: 0, changeBasis: .previousClose, sector: "测试行业", source: "测试行情", sourceTime: date(timestamp))
        }
    }

    private static func baselineTrend() -> [AssetTrendSample] {
        [
            AssetTrendSample(timestamp: date("2026-06-08 14:30:00"), totalAssets: 1_000)
        ]
    }

    private static func hourlyTrend() -> [AssetTrendSample] {
        [
            AssetTrendSample(timestamp: date("2026-06-08 14:30:00"), totalAssets: 1_000),
            AssetTrendSample(timestamp: date("2026-06-08 14:30:05"), totalAssets: 1_006),
            AssetTrendSample(timestamp: date("2026-06-08 15:30:00"), totalAssets: 1_012)
        ]
    }

    private static func date(_ timestamp: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: timestamp)!
    }

    private static func approximatelyEqual(_ lhs: Double?, _ rhs: Double) -> Bool {
        guard let lhs else { return false }
        return abs(lhs - rhs) < 0.001
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else {
            throw VerificationError(message)
        }
    }

    private struct VerificationError: Error, CustomStringConvertible {
        let description: String

        init(_ description: String) {
            self.description = description
        }
    }
}
