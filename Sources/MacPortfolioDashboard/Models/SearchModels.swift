import Foundation

struct WebSearchResult: Codable, Identifiable, Hashable {
    var id: String { url }

    let title: String
    let url: String
    let snippet: String
    let source: String?
    let publishedAt: String?
}

struct WebSearchOptions: Hashable {
    let query: String
    let count: Int
    let freshness: SearchFreshness
    let language: SearchLanguage
}

enum SearchFreshness: String, Codable {
    case day
    case week
    case month
    case year
    case any
}

enum SearchLanguage: String, Codable {
    case zhCN = "zh-CN"
    case en = "en"
}

struct WebSearchPayload: Codable {
    let query: String
    let provider: String
    let results: [WebSearchResult]
    let error: String?
}

struct ChatResponse {
    let answer: String
    let usedSearch: Bool
    let searchProvider: String?
    let sources: [WebSearchResult]
}
