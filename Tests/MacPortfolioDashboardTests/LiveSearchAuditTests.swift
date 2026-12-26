import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("联网检索原始语料审计")
struct LiveSearchAuditTests {
    @Test("规划输入、模型返回和清洗后语料会完整保留")
    func snapshotKeepsBothTraceableStages() {
        let plan = LiveSearchPlan(
            queries: [
                LiveSearchQuery(
                    query: "英伟达 NVDA 最新公告",
                    channels: [.eastmoneyNews],
                    rationale: "核对持仓公司的最新站内资讯",
                    targetCode: "NVDA",
                    targetName: "英伟达"
                )
            ]
        )
        let result = EastmoneyLiveContextResult(
            context: "【东财实时联网检索】\n【东方财富站内资讯】\n英伟达最新公告正文",
            sources: [
                WebSearchResult(
                    title: "英伟达最新公告",
                    url: "https://finance.eastmoney.com/a/test.html",
                    snippet: "公告正文",
                    source: "东方财富资讯",
                    publishedAt: "2026-09-01 10:00:00"
                )
            ],
            capturedAt: Date(timeIntervalSince1970: 1_000),
            didAttempt: true,
            matchedCodes: ["NVDA"],
            cleanedRecordCount: 2,
            warning: nil
        )
        let snapshot = LiveSearchAuditSnapshot(
            recordedAt: Date(timeIntervalSince1970: 2_000),
            question: "英伟达最近有什么公告",
            conversationContext: "刚才讨论了半导体持仓。",
            securityHints: "D: NVDA 英伟达 w=0.20",
            modelName: "DeepSeek",
            plannerPlan: plan,
            plannerRawResponse: #"{"should_search":true,"queries":[{"query":"英伟达 NVDA 最新公告"}]}"#,
            plannerError: nil,
            effectivePlan: plan,
            result: result
        )

        #expect(snapshot.plannerInputCorpus.contains("英伟达最近有什么公告"))
        #expect(snapshot.plannerInputCorpus.contains("D: NVDA 英伟达"))
        #expect(snapshot.plannerOutputCorpus.contains("英伟达 NVDA 最新公告"))
        #expect(snapshot.effectivePlanCorpus.contains("eastmoneyNews"))
        #expect(snapshot.cleanedContext.contains("英伟达最新公告正文"))
        #expect(snapshot.cleanedRecordCount == 2)
        #expect(snapshot.planQueryCount == 1)
    }

    @Test("审计快照不截断超过旧上限的清洗后语料")
    func snapshotKeepsLongCleanedCorpus() {
        let corpus = String(repeating: "清洗后语料片段", count: 4_000) + "AUDIT-END"
        let result = EastmoneyLiveContextResult(
            context: corpus,
            sources: [],
            capturedAt: Date(timeIntervalSince1970: 5_000),
            didAttempt: true,
            matchedCodes: [],
            cleanedRecordCount: 1,
            warning: nil
        )
        let snapshot = LiveSearchAuditSnapshot(
            question: "读取完整联网语料",
            conversationContext: "",
            securityHints: "",
            modelName: "DeepSeek",
            plannerPlan: nil,
            plannerRawResponse: nil,
            plannerError: nil,
            effectivePlan: nil,
            result: result
        )

        #expect(snapshot.cleanedContext == corpus)
        #expect(snapshot.cleanedContext.contains("AUDIT-END"))
        #expect(snapshot.cleanedContext.count > 24_000)
    }

    @Test("最新联网审计快照可以从本地存储重载")
    func storeRoundTripsSnapshot() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacPortfolioDashboardAuditTests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let result = EastmoneyLiveContextResult(
            context: "清洗后语料",
            sources: [],
            capturedAt: Date(timeIntervalSince1970: 3_000),
            didAttempt: true,
            matchedCodes: [],
            cleanedRecordCount: 1,
            warning: "部分来源超时"
        )
        let snapshot = LiveSearchAuditSnapshot(
            recordedAt: Date(timeIntervalSince1970: 4_000),
            question: "最近市场有什么变化",
            conversationContext: "",
            securityHints: "暂无",
            modelName: "DeepSeek",
            plannerPlan: nil,
            plannerRawResponse: nil,
            plannerError: "规划服务暂不可用",
            effectivePlan: LiveSearchPlan(queries: [], origin: "local_fallback"),
            result: result
        )

        let store = LiveSearchAuditStore(directoryURL: directory)
        store.save(snapshot)

        #expect(store.load() == snapshot)
    }
}
