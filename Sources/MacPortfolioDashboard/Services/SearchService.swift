import Foundation

protocol SearchProvider {
    var name: String { get }

    func search(options: WebSearchOptions) async throws -> [WebSearchResult]
}

final class SearchService {
    static let shared = SearchService()

    private let provider: SearchProvider
    private var cache: [String: (date: Date, results: [WebSearchResult])] = [:]
    private let cacheTTL: TimeInterval = 600
    private let lock = NSLock()

    init(provider: SearchProvider = BingSearchProvider()) {
        self.provider = provider
    }

    func searchWeb(options: WebSearchOptions) async -> WebSearchPayload {
        let normalizedOptions = WebSearchOptions(
            query: options.query.trimmingCharacters(in: .whitespacesAndNewlines).limited(to: 200),
            count: min(max(options.count, 1), AppConfig.searchMaxResults),
            freshness: options.freshness,
            language: options.language
        )
        guard !normalizedOptions.query.isEmpty else {
            return WebSearchPayload(query: options.query, provider: provider.name, results: [], error: "搜索 query 为空。")
        }

        if let cached = cachedPayload(for: normalizedOptions) {
            return WebSearchPayload(query: normalizedOptions.query, provider: provider.name, results: cached, error: nil)
        }

        do {
            let results = SearchRelevanceScorer.rankedRelevantResults(
                try await provider.search(options: normalizedOptions),
                queries: [normalizedOptions.query],
                limit: normalizedOptions.count
            )
                .prefix(normalizedOptions.count)
                .map { $0 }
            guard !results.isEmpty else {
                return WebSearchPayload(query: normalizedOptions.query, provider: provider.name, results: [], error: "\(provider.name) 未获得高相关来源")
            }
            saveCache(results, options: normalizedOptions)
            return WebSearchPayload(query: normalizedOptions.query, provider: provider.name, results: results, error: nil)
        } catch {
            return WebSearchPayload(query: normalizedOptions.query, provider: provider.name, results: [], error: "\(provider.name)：\(error.localizedDescription)")
        }
    }

    func searchWebBatch(queries: [String], count: Int, freshness: SearchFreshness, language: SearchLanguage) async -> WebSearchPayload {
        let normalizedQueries = uniqueStrings(queries
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).limited(to: 200) }
            .filter { !$0.isEmpty })

        guard !normalizedQueries.isEmpty else {
            return WebSearchPayload(query: "", provider: provider.name, results: [], error: "搜索 query 为空。")
        }

        var combinedResults: [WebSearchResult] = []
        var errors: [String] = []
        let targetCount = min(max(count, 1), AppConfig.searchMaxResults)
        let perQueryCount = max(2, min(targetCount, 4))

        for query in normalizedQueries.prefix(8) {
            let payload = await searchWeb(options: WebSearchOptions(
                query: query,
                count: perQueryCount,
                freshness: freshness,
                language: language
            ))
            combinedResults.append(contentsOf: payload.results)
            if let error = payload.error, !error.isEmpty {
                errors.append("\(query): \(error)")
            }
            if uniqueByURL(combinedResults).count >= targetCount {
                break
            }
        }

        let results = SearchRelevanceScorer.rankedRelevantResults(
            uniqueByURL(combinedResults),
            queries: normalizedQueries,
            limit: targetCount
        )
        return WebSearchPayload(
            query: normalizedQueries.joined(separator: " | "),
            provider: provider.name,
            results: results,
            error: results.isEmpty ? (errors.isEmpty ? "\(provider.name) 未获得高相关来源" : errors.joined(separator: "；")) : nil
        )
    }

    private func cachedPayload(for options: WebSearchOptions) -> [WebSearchResult]? {
        let key = cacheKey(options: options)
        lock.lock()
        defer { lock.unlock() }
        guard let cached = cache[key], Date().timeIntervalSince(cached.date) < cacheTTL else {
            cache.removeValue(forKey: key)
            return nil
        }
        return cached.results
    }

    private func saveCache(_ results: [WebSearchResult], options: WebSearchOptions) {
        let key = cacheKey(options: options)
        lock.lock()
        cache[key] = (Date(), results)
        lock.unlock()
    }

    private func uniqueByURL(_ results: [WebSearchResult]) -> [WebSearchResult] {
        var seen: Set<String> = []
        return results.filter { result in
            seen.insert(result.url).inserted
        }
    }

    private func uniqueStrings(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { value in
            seen.insert(value).inserted
        }
    }

    private func cacheKey(options: WebSearchOptions) -> String {
        "\(provider.name)|\(options.query)|\(options.count)|\(options.freshness.rawValue)|\(options.language.rawValue)"
    }
}

enum SearchProviderError: LocalizedError {
    case invalidEndpoint(String)
    case requestFailed(String)
    case emptyResults
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint(let provider):
            return "\(provider) Endpoint 不是合法 URL"
        case .requestFailed(let message):
            return message
        case .emptyResults:
            return "搜索 API 返回空结果"
        case .invalidResponse:
            return "搜索 API 返回格式异常"
        }
    }
}

extension String {
    func limited(to maxLength: Int) -> String {
        guard count > maxLength else { return self }
        return String(prefix(maxLength))
    }
}
