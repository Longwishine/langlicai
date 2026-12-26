import Foundation

enum FinanceFeedKind: String, Codable, Sendable {
    case flash, press, forum
}

struct FinanceFeedItem: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let kind: FinanceFeedKind
    let title: String
    let summary: String?
    let outlet: String
    let url: URL
    let publishedAt: Date
    var symbol: String? = nil

    init(flash: MarketNewsItem) {
        id = "flash|" + flash.id
        kind = .flash
        title = flash.title
        summary = flash.summary
        outlet = flash.source.rawValue
        url = flash.url
        publishedAt = flash.publishedAt
    }

    init(id: String, kind: FinanceFeedKind, title: String, summary: String?, outlet: String, url: URL,
         publishedAt: Date, symbol: String? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.summary = summary
        self.outlet = outlet
        self.url = url
        self.publishedAt = publishedAt
        self.symbol = symbol
    }

    var hasEnglishHeadline: Bool {
        title.range(of: #"[A-Za-z]{3}"#, options: .regularExpression) != nil &&
            title.range(of: #"\p{Han}"#, options: .regularExpression) == nil
    }
}

struct ArchivedFinanceFeedItem: Identifiable, Sendable {
    let item: FinanceFeedItem
    let isSaved: Bool
    let translatedTitle: String?
    var isLiked = false
    var isRead = false

    var id: String { item.id }
}
