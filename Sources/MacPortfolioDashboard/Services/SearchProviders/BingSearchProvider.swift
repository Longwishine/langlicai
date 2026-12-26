import Foundation

struct BingSearchProvider: SearchProvider {
    let name = "Bing 新闻"
    private let session: URLSession = .shared

    func search(options: WebSearchOptions) async throws -> [WebSearchResult] {
        try await requestSearch(options: options)
    }

    private func requestSearch(options: WebSearchOptions) async throws -> [WebSearchResult] {
        let searchURL = try makeSearchURL(for: options)
        var request = URLRequest(url: searchURL)
        request.timeoutInterval = AppConfig.searchTimeoutSeconds
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("\(options.language.rawValue),zh;q=0.9,en;q=0.7", forHTTPHeaderField: "Accept-Language")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SearchProviderError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw SearchProviderError.requestFailed("HTTP \(http.statusCode)")
        }

        let xml = String(data: data, encoding: .utf8) ?? ""
        let results = parseRSS(xml)
            .filter { !$0.title.isEmpty && !$0.url.isEmpty }
            .prefix(options.count)
            .map { $0 }
        guard !results.isEmpty else {
            throw SearchProviderError.emptyResults
        }
        return results
    }

    private func makeSearchURL(for options: WebSearchOptions) throws -> URL {
        let query = options.query.trimmingCharacters(in: .whitespacesAndNewlines).limited(to: 200)
        guard !query.isEmpty else {
            throw SearchProviderError.emptyResults
        }
        let market = marketCode(for: options, query: query)

        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.bing.com"
        components.path = "/news/search"
        components.queryItems = [
            URLQueryItem(name: "format", value: "rss"),
            URLQueryItem(name: "setlang", value: market),
            URLQueryItem(name: "mkt", value: market),
            URLQueryItem(name: "q", value: query)
        ]
        guard let url = components.url else {
            throw SearchProviderError.invalidEndpoint(name)
        }
        return url
    }

    private func marketCode(for options: WebSearchOptions, query: String) -> String {
        if prefersEnglishFinanceNews(query) {
            return "en-US"
        }
        return options.language == .en ? "en-US" : "zh-CN"
    }

    private func prefersEnglishFinanceNews(_ query: String) -> Bool {
        let uppercased = query.uppercased()
        let keywords = [
            " STOCK ", " ETF ", " NEWS", " TODAY", " MARKET", " EARNINGS",
            "NVDA", "SMH", "QQQM", "QQQ", "ASML", "AVGO", "AMD", "TSM"
        ]
        let padded = " \(uppercased) "
        return keywords.contains { padded.contains($0) }
    }

    private func parseRSS(_ xml: String) -> [WebSearchResult] {
        let itemPattern = #"<item\b[^>]*>(.*?)</item>"#
        guard let regex = try? NSRegularExpression(pattern: itemPattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return []
        }
        let range = NSRange(xml.startIndex..<xml.endIndex, in: xml)
        var seen: Set<String> = []
        return regex.matches(in: xml, options: [], range: range).compactMap { match in
            guard let itemRange = Range(match.range(at: 1), in: xml) else { return nil }
            let item = String(xml[itemRange])
            let title = firstTag("title", in: item)
            let url = normalizeBingURL(firstTag("link", in: item))
            let snippet = firstTag("description", in: item)
            let publishedAt = firstTag("pubDate", in: item)
            let source = firstTag("source", in: item)
            guard !title.isEmpty, !url.isEmpty, seen.insert(url).inserted else {
                return nil
            }
            return WebSearchResult(
                title: title,
                url: url,
                snippet: snippet,
                source: source.isEmpty ? name : source,
                publishedAt: publishedAt.isEmpty ? nil : publishedAt
            )
        }
    }

    private func firstTag(_ tag: String, in text: String) -> String {
        let pattern = #"<\#(tag)\b[^>]*>(.*?)</\#(tag)>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]),
              let match = regex.firstMatch(in: text, options: [], range: NSRange(text.startIndex..<text.endIndex, in: text)),
              let range = Range(match.range(at: 1), in: text) else {
            return ""
        }
        return decodeHTML(stripTags(String(text[range])))
    }

    private func normalizeBingURL(_ rawURL: String) -> String {
        if let url = URL(string: rawURL),
           url.host?.contains("bing.com") == true,
           url.path.contains("apiclick"),
           let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let target = components.queryItems?.first(where: { $0.name == "url" })?.value,
           !target.isEmpty {
            return target
        }
        if rawURL.hasPrefix("http://www.bing.com:80") {
            return rawURL.replacingOccurrences(of: "http://www.bing.com:80", with: "https://cn.bing.com")
        }
        if rawURL.hasPrefix("http://") {
            return rawURL.replacingOccurrences(of: "http://", with: "https://")
        }
        return rawURL
    }

    private func stripTags(_ text: String) -> String {
        text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
    }

    private func decodeHTML(_ text: String) -> String {
        var result = text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
        result = result.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
