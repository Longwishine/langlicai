import AppKit
import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("持仓天气分享图", .serialized)
@MainActor
struct PortfolioWeatherSnapshotTests {
    @Test("竖版分享图包含真实品牌资源并渲染为标准尺寸")
    func rendersBrandedPortraitSnapshot() throws {
        let payload = try samplePayload()
        let data = try PortfolioWeatherSnapshotExporter.pngData(for: payload)
        let bitmap = try #require(NSBitmapImageRep(data: data))

        #expect(PortfolioWeatherSnapshotExporter.canvasWidth == 1_080)
        #expect(PortfolioWeatherSnapshotExporter.canvasHeight == 1_920)
        #expect(bitmap.pixelsWide == 1_080)
        #expect(bitmap.pixelsHigh == 1_920)
        #expect(data.count > 100_000)
        #expect(PortfolioWeatherSnapshotExporter.hasBundledBrandLogo)
        #expect(PortfolioWeatherSnapshotExporter.hasBrandQRCode)
        #expect(
            PortfolioWeatherSnapshotExporter.hasBundledMeteocon(
                named: payload.holdingsWeather.animationName
            )
        )
        #expect(
            PortfolioWeatherSnapshotExporter.hasBundledMeteocon(
                named: payload.marketWeather.animationName
            )
        )
    }

    @Test("分享图按月日时间命名且连续导出不覆盖")
    func createsUniqueDestinationURL() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "portfolio-weather-snapshot-\(UUID().uuidString)",
                isDirectory: true
            )
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        defer {
            try? FileManager.default.removeItem(at: directory)
        }

        let payload = try samplePayload()
        let first = PortfolioWeatherSnapshotExporter.uniqueDestinationURL(
            for: payload,
            in: directory
        )
        try Data([0x01]).write(to: first)
        let second = PortfolioWeatherSnapshotExporter.uniqueDestinationURL(
            for: payload,
            in: directory
        )

        #expect(first.lastPathComponent == "7月31日持仓天气快照(14:32).png")
        #expect(second.lastPathComponent == "7月31日持仓天气快照(14:32)_2.png")
        #expect(first != second)
    }

    @Test("理财师对话与新闻导读分享图包含标准品牌页脚")
    func rendersAdvisorContentSnapshots() throws {
        let generatedAt = try #require(
            Calendar(identifier: .gregorian).date(
                from: DateComponents(
                    timeZone: TimeZone(identifier: "Asia/Shanghai"),
                    year: 2026,
                    month: 8,
                    day: 4,
                    hour: 20,
                    minute: 56
                )
            )
        )
        let messages = [
            AnalysisMessage(
                role: .user,
                text: "请帮我看看今天组合的风险变化。",
                time: generatedAt
            ),
            AnalysisMessage(
                role: .assistant,
                text: "今天组合的消息面偏中性，硬件与软件出现分化，建议继续观察。",
                time: generatedAt.addingTimeInterval(45)
            )
        ]
        let conversation = AdvisorContentSnapshotPayload(
            kind: .conversation(messages: messages, customerName: "测试用户"),
            generatedAt: generatedAt
        )
        let guide = AdvisorContentSnapshotPayload(
            kind: .newsGuide(
                guide: AINewsGuide(
                    text: "AI 理财师：今天最值得关注的是算力需求与云服务订单的变化。",
                    generatedAt: generatedAt
                ),
                corpusCount: 18
            ),
            generatedAt: generatedAt
        )

        for payload in [conversation, guide] {
            let data = try AdvisorContentSnapshotExporter.pngData(for: payload)
            let bitmap = try #require(NSBitmapImageRep(data: data))
            #expect(bitmap.pixelsWide == 1_080)
            #expect(bitmap.pixelsHigh >= 500)
            #expect(bitmap.pixelsHigh < 1_920)
            #expect(data.count > 100_000)
        }
        #expect(AdvisorContentSnapshotExporter.hasBundledBrandLogo)
        #expect(AdvisorContentSnapshotExporter.hasBrandQRCode)
        #expect(AdvisorContentSnapshotExporter.hasBundledAdvisorAvatar)
        #expect(conversation.title == "理财师对话")
        #expect(guide.title == "理财师新闻导读")
        #expect(
            !AdvisorContentSnapshotPayload(
                kind: .newsGuide(guide: nil, corpusCount: 0),
                generatedAt: generatedAt
            ).isAvailable
        )
    }

    @Test("没有评分时消息面分享图明确提示先刷新")
    func rejectsEmptyNewsImpactExport() throws {
        let payload = AdvisorContentSnapshotPayload(
            kind: .newsImpact(score: nil, colorScheme: .american),
            generatedAt: Date()
        )
        #expect(!payload.isAvailable)
        do {
            _ = try AdvisorContentSnapshotExporter.pngData(for: payload)
            Issue.record("没有内容时不应生成消息面分享图")
        } catch let error as AdvisorContentSnapshotExportError {
            #expect(error == .noContent)
        } catch {
            Issue.record("捕获到非预期错误：\(error.localizedDescription)")
        }
    }

    @Test("消息面评分分享图渲染具体事件与 AI 简短分析")
    func rendersNewsImpactSnapshot() throws {
        let generatedAt = try #require(
            Calendar(identifier: .gregorian).date(
                from: DateComponents(
                    timeZone: TimeZone(identifier: "Asia/Shanghai"),
                    year: 2026,
                    month: 8,
                    day: 4,
                    hour: 20,
                    minute: 56
                )
            )
        )
        let article = NewsImpactArticle(
            id: "event-1",
            title: "云服务订单超预期，算力链需求保持韧性",
            summary: "企业客户继续上调算力采购计划。",
            source: "测试资讯",
            publishedAt: generatedAt,
            url: URL(string: "https://example.com/event-1")!
        )
        let denseEvidence = (0..<8).map { index in
            let direction: NewsImpactDirection = index == 1 || index == 5 ? .negative : .positive
            let denseArticle = NewsImpactArticle(
                id: "event-\(index + 1)",
                title: index == 0
                    ? article.title
                    : "事件\(index + 1)：\(article.title)（算力、云服务、半导体与软件链条变化）",
                summary: article.summary,
                source: article.source,
                publishedAt: generatedAt.addingTimeInterval(-Double(index) * 60),
                url: URL(string: "https://example.com/event-\(index + 1)")!
            )
            return NewsImpactEvidence(
                id: "evidence-\(index + 1)",
                direction: direction,
                articles: [denseArticle],
                affectedExposures: [],
                impact: direction == .positive ? 4 : -3,
                relevance: 0.9,
                modelConfidence: 0.86,
                novelty: 0.8,
                recencyWeight: 0.92,
                corroboration: 1,
                transmission: .sector,
                horizon: .short,
                rationale: "AI 判断：订单与资本开支预期同步改善，短期对组合中的算力相关资产形成正向行业链传导；同时继续观察后续财报和资金兑现情况。",
                rawContribution: direction == .positive ? 0.42 : -0.32,
                scorePointContribution: direction == .positive ? 8 : -6,
                origin: .incremental
            )
        }
        let score = NewsImpactScore(
            value: 83,
            baseline: 60,
            generatedAt: generatedAt,
            modelName: "NIS-4.0.0",
            confidence: "高",
            windowHours: 48,
            windowItemCount: denseEvidence.count,
            submittedItemCount: denseEvidence.count,
            positivePressure: 0.42,
            negativePressure: -0.32,
            positiveEvidence: denseEvidence.filter { $0.direction == .positive },
            negativeEvidence: denseEvidence.filter { $0.direction == .negative }
        )
        let payload = AdvisorContentSnapshotPayload(
            kind: .newsImpact(score: score, colorScheme: .american),
            generatedAt: generatedAt
        )

        let data = try AdvisorContentSnapshotExporter.pngData(for: payload)
        let bitmap = try #require(NSBitmapImageRep(data: data))
        #expect(bitmap.pixelsWide == 1_080)
        #expect(bitmap.pixelsHigh >= 1_000)
        #expect(data.count > 100_000)
        #expect(score.evidence.first?.title == "云服务订单超预期，算力链需求保持韧性")
        #expect(score.evidence.first?.rationale.contains("AI 判断") == true)
    }

    @Test("总资产走势分享图按当前周期渲染折线与成本线")
    func rendersAssetTrendSnapshot() throws {
        let calendar = Calendar(identifier: .gregorian)
        let first = try #require(
            calendar.date(
                from: DateComponents(
                    timeZone: TimeZone(identifier: "Asia/Shanghai"),
                    year: 2026,
                    month: 8,
                    day: 4,
                    hour: 20,
                    minute: 0
                )
            )
        )
        let candles = [
            AssetTrendCandle(
                start: first,
                end: first.addingTimeInterval(60),
                open: 100_000,
                high: 100_600,
                low: 99_800,
                close: 100_400,
                sampleCount: 60
            ),
            AssetTrendCandle(
                start: first.addingTimeInterval(60),
                end: first.addingTimeInterval(120),
                open: 100_400,
                high: 101_200,
                low: 100_200,
                close: 101_000,
                sampleCount: 60
            ),
            AssetTrendCandle(
                start: first.addingTimeInterval(120),
                end: first.addingTimeInterval(180),
                open: 101_000,
                high: 101_100,
                low: 100_700,
                close: 100_900,
                sampleCount: 60
            )
        ]

        for chartStyle in AssetTrendChartStyle.allCases {
            let payload = AdvisorContentSnapshotPayload(
                kind: .assetTrend(
                    candles: candles,
                    interval: .oneMinute,
                    chartStyle: chartStyle,
                    subtitle: "每分钟 K · 最近 1 小时",
                    currency: .usd,
                    colorScheme: .american,
                    cost: 99_500
                ),
                generatedAt: first.addingTimeInterval(180)
            )
            let data = try AdvisorContentSnapshotExporter.pngData(for: payload)
            let bitmap = try #require(NSBitmapImageRep(data: data))
            #expect(bitmap.pixelsWide == 1_080)
            #expect(bitmap.pixelsHigh >= 1_000)
            #expect(bitmap.pixelsHigh < 1_920)
            #expect(data.count > 100_000)
        }
    }

    private func samplePayload() throws -> PortfolioWeatherSnapshotPayload {
        let holdingsWeather = MarketWeatherScoring.holdings(samples: [
            WeatherWeightedSample(changePct: 1.80, weight: 52),
            WeatherWeightedSample(changePct: 0.85, weight: 31),
            WeatherWeightedSample(changePct: -0.25, weight: 17)
        ])
        let marketWeather = MarketWeatherScoring.market(changes: [
            0.72, 0.44, 0.18, -0.12
        ])
        let relativePerformance = try #require(
            MarketWeatherScoring.holdingRelativePerformance(
                holdings: holdingsWeather,
                market: marketWeather
            )
        )
        let calendar = Calendar(identifier: .gregorian)
        let generatedAt = try #require(
            calendar.date(
                from: DateComponents(
                    timeZone: TimeZone(identifier: "Asia/Shanghai"),
                    year: 2026,
                    month: 7,
                    day: 31,
                    hour: 14,
                    minute: 32
                )
            )
        )

        return PortfolioWeatherSnapshotPayload(
            holdingsWeather: holdingsWeather,
            marketWeather: marketWeather,
            relativePerformance: relativePerformance,
            colorScheme: .american,
            generatedAt: generatedAt
        )
    }
}
