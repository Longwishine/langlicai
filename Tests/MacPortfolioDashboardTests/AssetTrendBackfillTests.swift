import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("腾讯分钟资产走势回填")
struct AssetTrendBackfillTests {
    @Test("2.1.10 及更早趋势样本缺少来源字段时一律视为真实样本")
    func legacySamplesRemainAuthoritative() throws {
        let timestamp = shanghaiDate(2026, 7, 22, 10, 0, 5)
        let data = try JSONSerialization.data(withJSONObject: [
            "timestamp": timestamp.timeIntervalSinceReferenceDate,
            "totalAssets": 1_234.5
        ])

        let decoded = try JSONDecoder().decode(AssetTrendSample.self, from: data)

        #expect(decoded.source == nil)
        #expect(decoded.resolvedSource == .liveFiveSecond)
        #expect(!decoded.isSynthetic)
    }

    @Test("腾讯 A 股分钟解析保留官方收盘点并排除十五点后的杂项记录")
    func parsesAndFiltersChinaMinuteHistory() throws {
        let data = try minutePayload(
            vendorCode: "sh510300",
            date: "20260722",
            lines: [
                "0930 4.70 10",
                "1130 4.71 20",
                "1300 4.72 30",
                "1500 4.73 40",
                "1506 4.73 41",
                "1530 4.73 42"
            ]
        )

        let points = try TencentMinuteHistoryService.parseResponse(
            data,
            symbol: "510300",
            vendorCode: "sh510300",
            market: .chinaA
        )

        #expect(points.map(\.price) == [4.70, 4.71, 4.72, 4.73])
        #expect(points.map { shanghaiMinute($0.timestamp) } == [570, 690, 780, 900])
    }

    @Test("腾讯美股历史分钟只接受常规盘，盘前盘后缺口不以错误价格回填")
    func parsesAndFiltersUSMinuteHistory() throws {
        let data = try minutePayload(
            vendorCode: "usAAPL",
            date: "20260722",
            lines: [
                "0700 324.00 5",
                "0930 325.00 10",
                "1200 326.00 20",
                "1600 327.00 30",
                "1700 328.00 40"
            ]
        )

        let points = try TencentMinuteHistoryService.parseResponse(
            data,
            symbol: "AAPL",
            vendorCode: "usAAPL",
            market: .us
        )

        #expect(points.map(\.price) == [325, 326, 327])
        #expect(points.map { newYorkMinute($0.timestamp) } == [570, 720, 960])
    }

    @Test("同一分钟存在任意真实五秒点时合成分钟点必须被删除")
    func liveSamplesAlwaysWinTheMinuteBucket() {
        let minute = shanghaiDate(2026, 7, 22, 10, 0)
        let synthetic = AssetTrendSample(
            timestamp: minute,
            totalAssets: 1_000,
            source: .tencentMinuteBackfill
        )
        let live = AssetTrendSample(
            timestamp: minute.addingTimeInterval(5),
            totalAssets: 1_010
        )
        let nextSynthetic = AssetTrendSample(
            timestamp: minute.addingTimeInterval(60),
            totalAssets: 1_020,
            source: .tencentMinuteBackfill
        )

        let merged = AssetTrendSampleMerger.merging(
            existing: [synthetic, nextSynthetic],
            incoming: [live]
        )

        #expect(merged == [live, nextSynthetic])
    }

    @Test("被五秒采样频率拒绝的过密点不会误删该分钟原有回填")
    func rejectedLiveTickDoesNotEraseSyntheticMinute() {
        let minute = shanghaiDate(2026, 7, 22, 10, 0)
        let priorLive = AssetTrendSample(
            timestamp: minute.addingTimeInterval(-2),
            totalAssets: 990
        )
        let synthetic = AssetTrendSample(
            timestamp: minute,
            totalAssets: 1_000,
            source: .tencentMinuteBackfill
        )

        let rejected = PortfolioViewModel.recordedAssetTrend(
            existing: [priorLive, synthetic],
            newPoint: AssetTrendSample(timestamp: minute.addingTimeInterval(2), totalAssets: 1_005)
        )
        let accepted = PortfolioViewModel.recordedAssetTrend(
            existing: [priorLive, synthetic],
            newPoint: AssetTrendSample(timestamp: minute.addingTimeInterval(5), totalAssets: 1_010)
        )

        #expect(rejected == [priorLive, synthetic])
        #expect(accepted.count == 2)
        #expect(accepted.last?.timestamp == minute.addingTimeInterval(5))
        #expect(accepted.allSatisfy { !$0.isSynthetic })
    }

    @Test("A 股后台分钟按持仓和汇率重算且跳过已有五秒数据的分钟")
    func rebuildsChinaPortfolioAndSkipsLiveMinutes() throws {
        let start = shanghaiDate(2026, 7, 22, 9, 30, 20)
        let points = [
            chinaPoint("510300", 2026, 7, 22, 9, 31, 4.70),
            chinaPoint("510300", 2026, 7, 22, 9, 32, 4.76),
            chinaPoint("510300", 2026, 7, 22, 9, 33, 4.83)
        ]
        let live = AssetTrendSample(
            timestamp: shanghaiDate(2026, 7, 22, 9, 32, 5),
            totalAssets: 99
        )

        let result = AssetTrendMinuteBackfillEngine.build(
            existing: [live],
            inactiveFrom: start,
            resumedAt: shanghaiDate(2026, 7, 22, 9, 34, 10),
            positions: [AssetTrendBackfillPosition(
                symbol: "510300",
                shares: 100,
                market: .chinaA,
                currency: .cny
            )],
            cashInBaseCurrency: 10,
            rates: AssetTrendBackfillRates(usdCny: 7, usdHkd: 7.8),
            histories: ["510300": points],
            sessionScope: AssetTrendSessionScope(markets: [.chinaA])
        )

        #expect(result.candidateMinuteCount == 3)
        #expect(result.skippedForLiveDataCount == 1)
        #expect(result.samples.map(\.timestamp) == [points[0].timestamp, points[2].timestamp])
        #expect(abs(try #require(result.samples.first).totalAssets - (10 + 470 / 7)) < 0.000_001)
        #expect(result.samples.allSatisfy { $0.isSynthetic })
    }

    @Test("A 美混合组合在 A 股分钟使用美股上一常规收盘价")
    func carriesClosedMarketPriceForMixedPortfolio() throws {
        let aMinute = shanghaiDate(2026, 7, 22, 10, 0)
        let usPriorClose = newYorkDate(2026, 7, 21, 16, 0)
        let result = AssetTrendMinuteBackfillEngine.build(
            existing: [],
            inactiveFrom: shanghaiDate(2026, 7, 22, 9, 59, 30),
            resumedAt: shanghaiDate(2026, 7, 22, 10, 1, 30),
            positions: [
                AssetTrendBackfillPosition(symbol: "510300", shares: 100, market: .chinaA, currency: .cny),
                AssetTrendBackfillPosition(symbol: "AAPL", shares: 2, market: .us, currency: .usd)
            ],
            cashInBaseCurrency: 50,
            rates: AssetTrendBackfillRates(usdCny: 7, usdHkd: 7.8),
            histories: [
                "510300": [TencentMinutePricePoint(symbol: "510300", market: .chinaA, timestamp: aMinute, price: 4.9)],
                "AAPL": [TencentMinutePricePoint(symbol: "AAPL", market: .us, timestamp: usPriorClose, price: 320)]
            ],
            sessionScope: AssetTrendSessionScope(markets: [.chinaA, .us])
        )

        let sample = try #require(result.samples.first)
        #expect(result.samples.count == 1)
        #expect(sample.timestamp == aMinute)
        #expect(abs(sample.totalAssets - (50 + 490 / 7 + 640)) < 0.000_001)
    }

    @Test("每次恢复都扫描完整最近五小时而不是只看最近一次中断")
    func scansAllGapsInTheLatestFiveHours() {
        let resumedAt = newYorkDate(2026, 7, 22, 15, 0)
        let tooOld = TencentMinutePricePoint(
            symbol: "AAPL",
            market: .us,
            timestamp: newYorkDate(2026, 7, 22, 9, 30),
            price: 320
        )
        let boundary = TencentMinutePricePoint(
            symbol: "AAPL",
            market: .us,
            timestamp: newYorkDate(2026, 7, 22, 10, 0),
            price: 321
        )
        let latestCompleteMinute = TencentMinutePricePoint(
            symbol: "AAPL",
            market: .us,
            timestamp: newYorkDate(2026, 7, 22, 14, 59),
            price: 322
        )

        let result = AssetTrendMinuteBackfillEngine.build(
            existing: [],
            inactiveFrom: newYorkDate(2026, 7, 22, 14, 55),
            resumedAt: resumedAt,
            positions: [AssetTrendBackfillPosition(
                symbol: "AAPL",
                shares: 1,
                market: .us,
                currency: .usd
            )],
            cashInBaseCurrency: 0,
            rates: AssetTrendBackfillRates(usdCny: 7, usdHkd: 7.8),
            histories: ["AAPL": [tooOld, boundary, latestCompleteMinute]],
            sessionScope: AssetTrendSessionScope(markets: [.us])
        )

        #expect(result.candidateMinuteCount == 2)
        #expect(result.samples.map(\.timestamp) == [boundary.timestamp, latestCompleteMinute.timestamp])
        #expect(result.samples.allSatisfy {
            $0.timestamp >= resumedAt.addingTimeInterval(-AssetTrendMinuteBackfillEngine.maximumBackfillLookback)
        })
    }

    @Test("趋势持久化重载后仍执行五秒数据优先规则")
    func persistenceMaintainsLivePriority() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("trend-backfill-\(UUID().uuidString)", isDirectory: true)
        let store = AssetTrendStore(filename: "trend.json", directoryURL: directory)
        let minute = shanghaiDate(2026, 7, 22, 10, 0)
        let synthetic = AssetTrendSample(
            timestamp: minute,
            totalAssets: 1_000,
            source: .tencentMinuteBackfill
        )
        let live = AssetTrendSample(timestamp: minute.addingTimeInterval(5), totalAssets: 1_005)

        #expect(store.save([synthetic, live]))
        let reloaded = store.load { [] }

        #expect(reloaded == [live])
    }
}

private func minutePayload(vendorCode: String, date: String, lines: [String]) throws -> Data {
    try JSONSerialization.data(withJSONObject: [
        "code": 0,
        "msg": "",
        "data": [
            vendorCode: [
                "data": [["date": date, "data": lines]]
            ]
        ]
    ])
}

private func chinaPoint(
    _ symbol: String,
    _ year: Int,
    _ month: Int,
    _ day: Int,
    _ hour: Int,
    _ minute: Int,
    _ price: Double
) -> TencentMinutePricePoint {
    TencentMinutePricePoint(
        symbol: symbol,
        market: .chinaA,
        timestamp: shanghaiDate(year, month, day, hour, minute),
        price: price
    )
}

private func shanghaiDate(
    _ year: Int,
    _ month: Int,
    _ day: Int,
    _ hour: Int,
    _ minute: Int,
    _ second: Int = 0
) -> Date {
    marketDate(year, month, day, hour, minute, second, timeZoneID: "Asia/Shanghai")
}

private func newYorkDate(
    _ year: Int,
    _ month: Int,
    _ day: Int,
    _ hour: Int,
    _ minute: Int,
    _ second: Int = 0
) -> Date {
    marketDate(year, month, day, hour, minute, second, timeZoneID: "America/New_York")
}

private func marketDate(
    _ year: Int,
    _ month: Int,
    _ day: Int,
    _ hour: Int,
    _ minute: Int,
    _ second: Int,
    timeZoneID: String
) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: timeZoneID)!
    return calendar.date(from: DateComponents(
        timeZone: calendar.timeZone,
        year: year,
        month: month,
        day: day,
        hour: hour,
        minute: minute,
        second: second
    ))!
}

private func shanghaiMinute(_ date: Date) -> Int {
    minuteOfDay(date, timeZoneID: "Asia/Shanghai")
}

private func newYorkMinute(_ date: Date) -> Int {
    minuteOfDay(date, timeZoneID: "America/New_York")
}

private func minuteOfDay(_ date: Date, timeZoneID: String) -> Int {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: timeZoneID)!
    let components = calendar.dateComponents([.hour, .minute], from: date)
    return (components.hour ?? 0) * 60 + (components.minute ?? 0)
}
