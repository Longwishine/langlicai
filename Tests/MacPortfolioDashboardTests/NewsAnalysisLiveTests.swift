import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("公开新闻生产链路", .serialized)
@MainActor
struct NewsAnalysisLiveTests {
    nonisolated private static let enabled = ProcessInfo.processInfo.environment["LANGLICAI_NEWS_LIVE_QA"] != nil

    private func isolatedModel() throws -> (PortfolioViewModel, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LanglicaiNewsQA-" + UUID().uuidString)
        let snapshot = PortfolioSnapshot(
            cash: 1_000,
            holdings: [
                Holding(code: "NVDA", name: "英伟达", shares: 5, cost: 100, price: 120, priceChange: 0, priceChangePct: 0, sector: "半导体"),
                Holding(code: "TSLA", name: "特斯拉", shares: 2, cost: 250, price: 290, priceChange: 0, priceChangePct: 0, sector: "汽车"),
                Holding(code: "MSFT", name: "微软", shares: 2, cost: 350, price: 410, priceChange: 0, priceChangePct: 0, sector: "云计算")
            ],
            historyDates: [], priceHistory: [:], indices: [], etfExposures: [], usdCnyRate: 7, dataDate: "2026-11-25"
        )
        let defaults = try #require(UserDefaults(suiteName: "LanglicaiNewsQA-" + UUID().uuidString))
        let service = DeepSeekAnalysisService(session: URLSession(configuration: .ephemeral), onlineAuditDirectory: directory)
        let model = PortfolioViewModel(snapshot: snapshot, storageDirectory: directory, preferences: defaults, deepSeekService: service)
        model.selectedAnalysisModel = .deepSeekFlash
        let now = Date()
        model.lastNewsFetchTime = now
        let local = MarketNewsCorpusStore().load()
            .filter { $0.publishedAt <= now && $0.publishedAt >= now.addingTimeInterval(-48 * 3_600) }
            .sorted { $0.publishedAt > $1.publishedAt }
        model.newsCorpusItems = local
        try #require(model.newsCorpusItems.count >= 1_400)
        return (model, directory)
    }

    @Test("真实语料通过分析 Tab 消息面评分入口", .enabled(if: enabled))
    func liveScore() async throws {
        let (model, directory) = try isolatedModel()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = ContinuousClock()
        let start = clock.now
        await model.refreshNewsImpactScore()
        print("Live score elapsed \(start.duration(to: clock.now)); input \(model.newsCorpusItems.count); state \(model.isNewsImpactReviewing); error \(model.newsImpactErrorMessage ?? "none")")
        let score = try #require(model.newsImpactScore)
        print("Live score batches \(score.reviewBatchCount); submitted \(score.submittedItemCount); corpus characters \(score.tokenMetrics.optimizedCorpusCharacters); prompt tokens \(score.tokenMetrics.actualInputTokens ?? 0); evidence \(score.evidence.count); score \(score.value)")
        #expect(!model.isNewsImpactReviewing)
        #expect(score.reviewBatchCount >= 4)
        #expect(score.tokenMetrics.actualInputTokens != nil)
        #expect(score.tokenMetrics.submittedCoverage == 1)
        #expect(score.submittedItemCount == score.windowItemCount)
        let stored = NewsImpactScoreStore(directoryURL: directory).load()
        #expect(stored?.value == score.value)
        #expect(stored?.evidence.count == score.evidence.count)
        let submittedIDs = Set(model.newsCorpusItems.map(\.id))
        #expect(!score.evidence.isEmpty)
        #expect(score.evidence.flatMap(\.articles).allSatisfy { submittedIDs.contains($0.id) })
        try assertOnlineEvidence(directory, label: "score")
    }

    @Test("真实语料通过分析 Tab 理财师导读入口", .enabled(if: enabled))
    func liveGuide() async throws {
        let (model, directory) = try isolatedModel()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = ContinuousClock()
        let start = clock.now
        await model.compressNewsCorpusForAnalysis()
        print("Live guide elapsed \(start.duration(to: clock.now)); input \(model.newsCorpusItems.count); state \(model.isNewsCorpusCompressing); error \(model.newsCompressionErrorMessage ?? "none")")
        let guide = try #require(model.aiNewsGuide)
        let saved = try #require(NewsCorpusDigestStore(directoryURL: directory).load())
        print("Live guide core characters \(guide.text.count); full characters \(saved.summary.count); sources \(saved.sources.count)")
        #expect(!model.isNewsCorpusCompressing)
        #expect(guide.text.count >= 70)
        #expect(saved.summary.contains("## 核心观点"))
        #expect(!saved.sources.isEmpty)
        try assertOnlineEvidence(directory, label: "guide")
    }

    @Test("真实理财师新闻提问走关键词规划和正式答复", .enabled(if: enabled))
    func liveAdvisor() async throws {
        let (model, directory) = try isolatedModel()
        defer { try? FileManager.default.removeItem(at: directory) }
        model.advisorWebSearchEnabled = true
        let start = ContinuousClock.now
        await model.sendAnalysisQuestion("请解读英伟达 NVDA 最近的公开新闻，区分已确认事实与待验证事项，并给出来源。")
        while model.isAnalysisLoading && start.duration(to: .now) < .seconds(160) {
            try await Task.sleep(for: .milliseconds(100))
        }
        let answer = model.currentAnalysisMessages.drop(while: { $0.role != .user }).filter { $0.role == .assistant }
        let sources = Set(answer.flatMap(\.sources))
        print("Live advisor elapsed \(start.duration(to: .now)); state \(model.isAnalysisLoading); answer segments \(answer.count); characters \(answer.map(\.text.count).reduce(0, +)); sources \(sources.count)")
        defer { model.cancelAnalysisResponse() }
        #expect(!model.isAnalysisLoading)
        #expect(!answer.isEmpty && !sources.isEmpty)
        #expect(answer.contains { $0.usedSearch })
        try assertOnlineEvidence(directory, label: "advisor")
    }

    private func assertOnlineEvidence(_ directory: URL, label: String) throws {
        let data = try Data(contentsOf: directory.appendingPathComponent("deepseek-online-evidence.json"))
        let audit = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let sources = try #require(audit["sources"] as? [[String: Any]])
        let mode = try #require(audit["provider"] as? String)
        let count = audit["completedSearchCount"] as? Int ?? 0
        #expect(!sources.isEmpty && sources.allSatisfy(DeepSeekOnlineClient.validSource))
        #expect(count > 0 || mode == "DeepSeek官方补充搜索")
        print("Live \(label) provider \(mode); completed search calls \(count); sources \(sources.count); citations \((audit["citations"] as? [[String: Any]])?.count ?? 0)")
    }
}
