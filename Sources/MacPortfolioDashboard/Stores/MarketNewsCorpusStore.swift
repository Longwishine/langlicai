import Foundation

struct MarketNewsCorpusStore {
    private let fileURL: URL

    init(filename: String = "market-news-corpus.json", directoryURL: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let directory = directoryURL ?? support.appendingPathComponent("MacPortfolioDashboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.fileURL = directory.appendingPathComponent(filename)
    }

    func load() -> [MarketNewsItem] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        do {
            return try JSONDecoder.marketNews.decode([MarketNewsItem].self, from: data)
        } catch {
            return []
        }
    }

    func append(_ items: [MarketNewsItem], limit: Int? = nil) -> [MarketNewsItem] {
        appendResult(items, limit: limit).merged
    }

    func appendResult(_ items: [MarketNewsItem], limit: Int? = nil) -> (merged: [MarketNewsItem], inserted: [MarketNewsItem]) {
        let existing = load()
        let existingKeys = Set(existing.map { Self.dedupeKey(for: $0) })
        let inserted = items.filter { !existingKeys.contains(Self.dedupeKey(for: $0)) }
        guard !inserted.isEmpty else {
            return (existing, [])
        }
        let merged = Self.merge(existing + inserted, limit: limit)
        save(merged)
        return (merged, inserted)
    }

    func delete(_ item: MarketNewsItem) -> [MarketNewsItem] {
        let remaining = load().filter { $0.id != item.id }
        save(remaining)
        return remaining
    }

    func deleteAll() -> [MarketNewsItem] {
        save([])
        return []
    }

    func recentContext(limit: Int = 80) -> String {
        load()
            .sorted { $0.publishedAt > $1.publishedAt }
            .prefix(limit)
            .map(\.corpusLine)
            .joined(separator: "\n")
    }

    private func save(_ items: [MarketNewsItem]) {
        guard let data = try? JSONEncoder.marketNews.encode(items) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }

    private static func merge(_ items: [MarketNewsItem], limit: Int?) -> [MarketNewsItem] {
        var seen: Set<String> = []
        let merged = items
            .sorted { $0.publishedAt > $1.publishedAt }
            .filter { item in
                seen.insert(Self.dedupeKey(for: item)).inserted
            }
        guard let limit else { return merged }
        return Array(merged.prefix(limit))
    }

    private static func dedupeKey(for item: MarketNewsItem) -> String {
        item.source.rawValue + "|" + item.url.absoluteString + "|" + item.title
    }
}

private extension JSONEncoder {
    static var marketNews: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var marketNews: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
