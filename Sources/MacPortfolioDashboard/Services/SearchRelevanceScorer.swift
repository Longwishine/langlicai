import Foundation

enum SearchRelevanceScorer {
    static func rankedRelevantResults(_ results: [WebSearchResult], queries: [String], limit: Int) -> [WebSearchResult] {
        let queryTerms = normalizedTerms(from: queries.joined(separator: " "))
        let ranked = results
            .map { result in (result: result, score: score(result, queryTerms: queryTerms)) }
            .filter { $0.score >= 3 }
            .sorted { lhs, rhs in
                if lhs.score == rhs.score {
                    return lhs.result.title.count > rhs.result.title.count
                }
                return lhs.score > rhs.score
            }
            .map(\.result)

        return Array(ranked.prefix(limit))
    }

    private static func score(_ result: WebSearchResult, queryTerms: Set<String>) -> Int {
        let title = normalized(result.title)
        let snippet = normalized(result.snippet)
        let url = normalized(result.url)
        let source = normalized(result.source ?? "")
        let domain = URL(string: result.url)?.host(percentEncoded: false)?.lowercased() ?? ""
        var value = 0

        for term in queryTerms where term.count >= 2 {
            if title.contains(term) { value += 4 }
            if snippet.contains(term) { value += 2 }
            if url.contains(term) { value += 1 }
            if source.contains(term) { value += 1 }
        }

        if containsAny(title + " " + snippet + " " + url, ["news", "finance", "market", "stock", "etf", "index", "earnings", "nasdaq", "s&p", "sp500", "标普", "指数", "行情", "财经", "财报", "股票"]) {
            value += 3
        }

        if isTrustedDomain(domain) {
            value += 3
        }

        if isWeakSource(domain: domain, title: title, url: url) {
            value -= 8
        }

        if isHomepageLike(result.url) {
            value -= 4
        }

        return value
    }

    private static func normalizedTerms(from text: String) -> Set<String> {
        let normalizedText = normalized(text)
        var terms = Set(normalizedText
            .split { !$0.isLetter && !$0.isNumber && $0 != "&" }
            .map(String.init)
            .filter { $0.count >= 2 && !stopWords.contains($0) })

        let synonyms: [(String, [String])] = [
            ("标普", ["s&p", "sp500", "500", "index", "指数"]),
            ("s&p", ["标普", "sp500", "500", "index"]),
            ("sp500", ["s&p", "标普", "500", "index"]),
            ("nvda", ["nvidia", "英伟达"]),
            ("nvidia", ["nvda", "英伟达"]),
            ("smh", ["semiconductor", "vaneck", "etf"]),
            ("qqqm", ["invesco", "nasdaq", "etf"])
        ]

        for (term, additions) in synonyms where terms.contains(term) || normalizedText.contains(term) {
            additions.forEach { terms.insert($0) }
        }

        return terms
    }

    private static func normalized(_ text: String) -> String {
        text
            .lowercased()
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "standard & poor", with: "s&p")
            .replacingOccurrences(of: "standard and poor", with: "s&p")
            .replacingOccurrences(of: "s&p 500", with: "sp500")
            .replacingOccurrences(of: "s＆p 500", with: "sp500")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func containsAny(_ text: String, _ needles: [String]) -> Bool {
        needles.contains { text.contains($0) }
    }

    static func isTrustedDomain(_ domain: String) -> Bool {
        let normalizedDomain = domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return trustedDomains.contains { trustedDomain in
            normalizedDomain == trustedDomain || normalizedDomain.hasSuffix("." + trustedDomain)
        }
    }

    private static func isWeakSource(domain: String, title: String, url: String) -> Bool {
        containsAny(domain, ["baike.baidu.com", "wikipedia.org", "wikimedia.org"])
            || title.contains("百度百科")
            || title.contains("百科")
            || title.contains("官网客户端下载")
            || title == "home"
            || title.hasPrefix("home |")
            || url.contains("/item/")
    }

    private static func isHomepageLike(_ rawURL: String) -> Bool {
        guard let url = URL(string: rawURL) else { return false }
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return path.isEmpty || path == "home" || path == "en/home"
    }

    private static let stopWords: Set<String> = [
        "today", "news", "latest", "stock", "market", "finance", "the", "and", "for", "with",
        "今日", "最新", "消息", "消息面", "查询", "请", "一下", "相关", "来源"
    ]

    private static let trustedDomains = [
        "finance.yahoo.com", "marketwatch.com", "investopedia.com", "reuters.com", "bloomberg.com",
        "cnbc.com", "wsj.com", "barrons.com", "nasdaq.com", "morningstar.com", "seekingalpha.com",
        "schaeffersresearch.com", "techtimes.com", "msn.com"
    ]
}
