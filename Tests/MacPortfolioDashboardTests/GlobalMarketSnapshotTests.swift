import AppKit
import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("环球市场完整快照", .serialized)
@MainActor
struct GlobalMarketSnapshotTests {
    @Test("十三个指数渲染为完整长图")
    func rendersCompleteLongImage() throws {
        let payload = samplePayload()
        let data = try GlobalMarketSnapshotExporter.pngData(for: payload)
        let bitmap = try #require(NSBitmapImageRep(data: data))
        let expectedHeight = GlobalMarketSnapshotExporter.canvasHeight(
            for: payload.displayedQuotes.count
        )

        #expect(GlobalMarketSnapshotExporter.canvasWidth == 1_280)
        #expect(
            GlobalMarketSnapshotExporter.headerHeight
                == GlobalMarketSnapshotExporter.tileHeight
        )
        #expect(expectedHeight == 1_561)
        #expect(
            bitmap.pixelsWide
                == Int(
                    GlobalMarketSnapshotExporter.canvasWidth
                        * GlobalMarketSnapshotExporter.renderScale
                )
        )
        #expect(
            bitmap.pixelsHigh
                == Int(
                    expectedHeight
                        * GlobalMarketSnapshotExporter.renderScale
                )
        )
        #expect(data.count > 100_000)
    }

    @Test("使用月日时间命名且同一分钟连续导出不会覆盖")
    func createsUniqueDestinationURL() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("global-snapshot-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        defer {
            try? FileManager.default.removeItem(at: directory)
        }

        let payload = samplePayload()
        let first = GlobalMarketSnapshotExporter.uniqueDestinationURL(
            for: payload,
            in: directory
        )
        try Data([0x01]).write(to: first)
        let second = GlobalMarketSnapshotExporter.uniqueDestinationURL(
            for: payload,
            in: directory
        )

        #expect(first.lastPathComponent == "7月29日全球市场快照(12:24).png")
        #expect(second.lastPathComponent == "7月29日全球市场快照(12:24)_2.png")
        #expect(first != second)
    }

    @Test("股指点位不使用千分位逗号")
    func formatsIndexValueWithoutGroupingSeparator() {
        #expect(
            GlobalMarketSnapshotExporter.formattedIndexValue(25_657.66)
                == "25657.66"
        )
    }

    private func samplePayload() -> GlobalMarketSnapshotPayload {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let generatedAt = calendar.date(
            from: DateComponents(
                year: 2026,
                month: 7,
                day: 29,
                hour: 12,
                minute: 24,
                second: 2
            )
        )!
        let quotes = [
            quote("sh000001", "上证指数", "中国", "上海", 31.2304, 121.4737, 3_813.47, 0, 0),
            quote("gzKS11", "韩国首尔综合", "韩国", "首尔", 37.5665, 126.9780, 5_711.68, -312.03, -5.18),
            quote("sh000300", "沪深300", "中国", "上海", 31.2304, 121.4737, 4_576.42, 6.90, 0.15),
            quote("sh000688", "科创50", "中国", "上海", 31.2304, 121.4737, 1_649.25, -44.23, -2.61),
            quote("sh000905", "中证500", "中国", "上海", 31.2304, 121.4737, 7_473.01, 29.58, 0.40),
            quote("sz399001", "深证成指", "中国", "深圳", 22.5431, 114.0579, 13_578.88, 69.20, 0.51),
            quote("sz399006", "创业板指", "中国", "深圳", 22.5431, 114.0579, 3_353.34, 26.31, 0.79),
            quote("hkHSI", "恒生指数", "中国香港", "香港", 22.3193, 114.1694, 25_722.45, 412.55, 1.63),
            quote("hkHSTECH", "恒生科技指数", "中国香港", "香港", 22.3193, 114.1694, 4_841.80, 111.19, 2.35),
            quote("ftXIN9", "富时中国A50指数", "中国", "上海", 31.2304, 121.4737, 14_854.89, 1.49, 0.01),
            quote("gzTWII", "台湾加权指数", "中国台湾", "台北", 25.0330, 121.5654, 40_522.50, -1_081.71, -2.60),
            quote("gzFTSTI", "新加坡海峡时报", "新加坡", "新加坡", 1.3521, 103.8198, 5_642.31, 26.39, 0.47),
            quote("ftFBMKLCI", "富时马来西亚KLCI", "马来西亚", "吉隆坡", 3.1390, 101.6869, 1_715.47, 2.91, 0.17)
        ]
        return GlobalMarketSnapshotPayload(
            allQuotes: quotes,
            displayedQuotes: quotes,
            selectedRegion: "亚洲",
            weatherBasis: .tradingDay,
            favoriteQuoteCodes: ["sh000001", "gzKS11"],
            colorScheme: .american,
            lastRefresh: generatedAt.addingTimeInterval(-11),
            generatedAt: generatedAt
        )
    }

    private func quote(
        _ quoteCode: String,
        _ name: String,
        _ country: String,
        _ location: String,
        _ latitude: Double,
        _ longitude: Double,
        _ price: Double,
        _ change: Double,
        _ changePct: Double
    ) -> GlobalIndexQuote {
        GlobalIndexQuote(
            region: "亚洲",
            country: country,
            name: name,
            quoteCode: quoteCode,
            location: location,
            latitude: latitude,
            longitude: longitude,
            price: price,
            change: change,
            changePct: changePct,
            updatedAt: "2026-07-29 10:33:14",
            source: "腾讯亚洲指数",
            marketState: "open"
        )
    }
}
