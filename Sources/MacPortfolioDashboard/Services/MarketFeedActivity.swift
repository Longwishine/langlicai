import Foundation

enum MarketFeed: String, Hashable, Sendable {
    case regular, chart, baiduMinutes, kline, backfill, search, names, token
    case baiduPremarket, baiduPostmarket, baiduOvernight
    case eastmoneyPremarket, eastmoneyPostmarket, eastmoneyOvernight, boats
    case tradeXYZ, binance, polymarket, weekendSpot
    case indices, indexChart, fx, map, mapMinutes, mapDaily, finviz
    case wallstreet, jin10, cls, ths, tencentNews, press, forum, translator, region

    static func extended(_ session: USMarketHours.Session, eastmoney: Bool) -> Self? {
        switch session {
        case .premarket: return eastmoney ? .eastmoneyPremarket : .baiduPremarket
        case .postmarket: return eastmoney ? .eastmoneyPostmarket : .baiduPostmarket
        case .overnight: return eastmoney ? .eastmoneyOvernight : .baiduOvernight
        case .closed, .regular: return nil
        }
    }

    static func weekend(_ provider: WeekendPerpProvider) -> Self {
        switch provider {
        case .tradeXYZ: return .tradeXYZ
        case .binance: return .binance
        case .polymarket: return .polymarket
        }
    }
}

actor MarketFeedActivity {
    static let shared = MarketFeedActivity()

    enum Outcome: Equatable, Sendable {
        case data
        case empty
        case failed
    }

    struct Observation: Sendable {
        let outcome: Outcome
        let checkedAt: Date
        let sourceTime: Date?
        let lastSuccess: Date?
    }

    private var latest: [MarketFeed: Observation] = [:]

    func snapshot() -> [MarketFeed: Observation] { latest }

    func record(_ feed: MarketFeed, _ outcome: Outcome, checkedAt: Date = .now, sourceTime: Date? = nil) {
        let prior = latest[feed]
        guard prior.map({ $0.checkedAt <= checkedAt }) ?? true else { return }
        latest[feed] = Observation(
            outcome: outcome, checkedAt: checkedAt, sourceTime: sourceTime,
            lastSuccess: outcome == .data ? sourceTime ?? checkedAt : prior?.lastSuccess
        )
    }

    static func track<T>(_ feed: MarketFeed, hasData: (T) -> Bool, sourceTime: (T) -> Date? = { _ in nil },
                         action: () async throws -> T) async rethrows -> T {
        let started = Date()
        do {
            let value = try await action()
            if !Task.isCancelled {
                await shared.record(feed, hasData(value) ? .data : .empty, checkedAt: started, sourceTime: sourceTime(value))
            }
            return value
        } catch {
            if !Task.isCancelled { await shared.record(feed, .failed, checkedAt: started) }
            throw error
        }
    }

    static func quotes(_ feed: MarketFeed, action: () async throws -> [Quote]) async rethrows -> [Quote] {
        try await track(feed, hasData: { !$0.isEmpty }, sourceTime: { $0.map(\.sourceTime).max() }, action: action)
    }

    static func news(_ feed: MarketFeed, action: () async throws -> [MarketNewsItem]) async rethrows -> [MarketNewsItem] {
        try await track(feed, hasData: { !$0.isEmpty }, sourceTime: { $0.map(\.publishedAt).max() }, action: action)
    }
}
