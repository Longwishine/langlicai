import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("Analysis response validation")
struct AnalysisResponseValidationTests {
    @Test("repeated tool-call text is rejected instead of becoming unrelated advice")
    func rejectsToolCallText() {
        #expect(throws: Error.self) {
            try DeepSeekAnalysisService().validatedResponse(
                answer: #"<tool_call><function=web_search><parameter=query>任意问题</parameter></function></tool_call>"#,
                usedSearch: false,
                searchProvider: "eastmoney",
                sources: []
            )
        }
    }

    @Test("ordinary text and response metadata pass through unchanged")
    func preservesTextAndMetadata() throws {
        let source = WebSearchResult(title: "来源", url: "https://example.test", snippet: "原文", source: "东财", publishedAt: "2026-09-06")
        let response = try DeepSeekAnalysisService().validatedResponse(
            answer: "这是模型返回的普通文本。",
            usedSearch: true,
            searchProvider: "eastmoney",
            sources: [source]
        )

        #expect(response.answer == "这是模型返回的普通文本。")
        #expect(response.usedSearch)
        #expect(response.searchProvider == "eastmoney")
        #expect(response.sources.map(\.title) == ["来源"])
        #expect(response.sources.first?.url == source.url)
        #expect(response.sources.first?.snippet == source.snippet)
        #expect(response.sources.first?.source == source.source)
        #expect(response.sources.first?.publishedAt == source.publishedAt)
    }

    @Test("blank text is rejected")
    func rejectsBlankText() {
        #expect(throws: Error.self) {
            try DeepSeekAnalysisService().validatedResponse(
                answer: " \n\t ", usedSearch: false, searchProvider: nil, sources: []
            )
        }
    }
}
