import Foundation

struct NewsImpactReviewedItem: Codable, Hashable {
    let id: String
    let publishedAt: Date
    let reviewedAt: Date
}

struct NewsImpactReviewState: Codable, Hashable {
    let schemaVersion: Int
    var lastSuccessfulReviewAt: Date?
    var contextFingerprint: String?
    var reviewedItems: [NewsImpactReviewedItem]
    var observedItems: [NewsImpactReviewedItem]

    init(
        schemaVersion: Int = 2,
        lastSuccessfulReviewAt: Date? = nil,
        contextFingerprint: String? = nil,
        reviewedItems: [NewsImpactReviewedItem] = [],
        observedItems: [NewsImpactReviewedItem] = []
    ) {
        self.schemaVersion = schemaVersion
        self.lastSuccessfulReviewAt = lastSuccessfulReviewAt
        self.contextFingerprint = contextFingerprint
        self.reviewedItems = reviewedItems
        self.observedItems = observedItems
    }

    var reviewedItemIDs: Set<String> {
        Set(reviewedItems.map(\.id))
    }

    var observedItemIDs: Set<String> {
        Set(observedItems.map(\.id))
    }

    func pruned(at now: Date, windowHours: Int = 48) -> NewsImpactReviewState {
        let cutoff = now.addingTimeInterval(-Double(windowHours) * 3_600)
        var copy = self
        copy.reviewedItems = reviewedItems.filter { $0.publishedAt >= cutoff && $0.publishedAt <= now }
        copy.observedItems = observedItems.filter { $0.publishedAt >= cutoff && $0.publishedAt <= now }
        return copy
    }

    func recording(
        _ reviewed: [MarketNewsItem],
        observed: [MarketNewsItem],
        reviewedAt: Date,
        contextFingerprint: String
    ) -> NewsImpactReviewState {
        var byID = reviewedItems.reduce(into: [String: NewsImpactReviewedItem]()) { result, item in
            if let current = result[item.id] {
                result[item.id] = Self.latest(current, item)
            } else {
                result[item.id] = item
            }
        }
        for item in reviewed {
            let record = NewsImpactReviewedItem(
                id: item.id,
                publishedAt: item.publishedAt,
                reviewedAt: reviewedAt
            )
            if let current = byID[item.id] {
                byID[item.id] = Self.latest(current, record)
            } else {
                byID[item.id] = record
            }
        }
        let observedByID = observed.reduce(into: [String: NewsImpactReviewedItem]()) { result, item in
            let record = NewsImpactReviewedItem(id: item.id, publishedAt: item.publishedAt, reviewedAt: reviewedAt)
            if let current = result[item.id] {
                result[item.id] = Self.latest(current, record)
            } else {
                result[item.id] = record
            }
        }

        return NewsImpactReviewState(
            lastSuccessfulReviewAt: reviewedAt,
            contextFingerprint: contextFingerprint,
            reviewedItems: Array(byID.values)
                .filter { $0.publishedAt >= reviewedAt.addingTimeInterval(-48 * 3_600) && $0.publishedAt <= reviewedAt }
                .sorted { $0.publishedAt > $1.publishedAt },
            observedItems: Array(observedByID.values)
                .filter { $0.publishedAt >= reviewedAt.addingTimeInterval(-48 * 3_600) && $0.publishedAt <= reviewedAt }
                .sorted { $0.publishedAt > $1.publishedAt }
        )
    }

    private static func latest(_ lhs: NewsImpactReviewedItem, _ rhs: NewsImpactReviewedItem) -> NewsImpactReviewedItem {
        if rhs.reviewedAt != lhs.reviewedAt { return rhs.reviewedAt > lhs.reviewedAt ? rhs : lhs }
        return rhs.publishedAt >= lhs.publishedAt ? rhs : lhs
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, lastSuccessfulReviewAt, contextFingerprint, reviewedItems, observedItems
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        self.lastSuccessfulReviewAt = try container.decodeIfPresent(Date.self, forKey: .lastSuccessfulReviewAt)
        self.contextFingerprint = try container.decodeIfPresent(String.self, forKey: .contextFingerprint)
        self.reviewedItems = try container.decodeIfPresent([NewsImpactReviewedItem].self, forKey: .reviewedItems) ?? []
        self.observedItems = try container.decodeIfPresent([NewsImpactReviewedItem].self, forKey: .observedItems) ?? []
    }
}

struct NewsImpactReviewStateStore {
    private let fileURL: URL

    init(directoryURL: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let directory = directoryURL ?? support.appendingPathComponent("MacPortfolioDashboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.fileURL = directory.appendingPathComponent("news-impact-review-state.json")
    }

    func load() -> NewsImpactReviewState? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(NewsImpactReviewState.self, from: data)
    }

    func save(_ state: NewsImpactReviewState) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(state) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }
}
