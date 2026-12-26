import Foundation

struct NewsCorpusDigestStore {
    private static let maxSummaryLength = 8_000
    private static let maxCoveredItemIDCount = 800
    private let fileURL: URL

    init(filename: String = "market-news-corpus-digest.json", directoryURL: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let directory = directoryURL ?? support.appendingPathComponent("MacPortfolioDashboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.fileURL = directory.appendingPathComponent(filename)
    }

    func load() -> NewsCorpusDigest? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        guard let digest = try? JSONDecoder.newsCorpusDigest.decode(NewsCorpusDigest.self, from: data) else { return nil }
        let normalizedDigest = normalized(digest)
        if normalizedDigest != digest {
            save(normalizedDigest)
        }
        return normalizedDigest
    }

    func save(_ digest: NewsCorpusDigest) {
        guard let data = try? JSONEncoder.newsCorpusDigest.encode(normalized(digest)) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }

    func delete() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func normalized(_ digest: NewsCorpusDigest) -> NewsCorpusDigest {
        NewsCorpusDigest(
            summary: digest.summary.trimmingCharacters(in: .whitespacesAndNewlines).limited(to: Self.maxSummaryLength),
            sourceItemCount: digest.sourceItemCount,
            createdAt: digest.createdAt,
            coveredItemIDs: Array(digest.coveredItemIDs.prefix(Self.maxCoveredItemIDCount)),
            sources: digest.sources
        )
    }
}

private extension JSONEncoder {
    static var newsCorpusDigest: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var newsCorpusDigest: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
