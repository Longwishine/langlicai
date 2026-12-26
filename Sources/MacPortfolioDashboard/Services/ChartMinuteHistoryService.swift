import Foundation

actor ChartMinuteHistoryService {
    static let shared = ChartMinuteHistoryService()

    struct Series: Sendable {
        let points: [TencentMinutePricePoint]
        let source: String
    }

    private var cache: [String: (Date, Series)] = [:]
    private var requests: [String: Task<Series, Never>] = [:]

    func fetch(_ symbol: String) async -> Series {
        if let (date, result) = cache[symbol], Date().timeIntervalSince(date) < 45 { return result }
        if let task = requests[symbol] { return await task.value }
        let task = Task { await Self.load(symbol, now: Date()) }
        requests[symbol] = task
        let result = await task.value
        requests[symbol] = nil
        if !result.points.isEmpty {
            if cache.count >= 256, let oldest = cache.min(by: { $0.value.0 < $1.value.0 }) {
                cache.removeValue(forKey: oldest.key)
            }
            cache[symbol] = (Date(), result)
        }
        return result
    }

    private static func load(_ symbol: String, now: Date) async -> Series {
        let market = TradingMarket.inferred(from: symbol)
        let cutoff = now.addingTimeInterval(-7 * 86_400)
        let tencent = (try? await MarketFeedActivity.track(
            .chart, hasData: { !$0.isEmpty }, sourceTime: { $0.last?.timestamp }
        ) { try await TencentMinuteHistoryService().fetch(symbol: symbol, allowsHongKong: true) }) ?? []
        let latest = latestSession(tencent.filter { $0.timestamp >= cutoff && $0.timestamp <= now }, market: market)
        guard market == .us && (latest.isEmpty || (latest.count >= 10 && Set(latest.map(\.price)).count <= 1))
        else { return Series(points: latest, source: "腾讯行情") }
        let alternative = (try? await MarketFeedActivity.track(
            .baiduMinutes, hasData: { !$0.isEmpty }, sourceTime: { $0.last?.timestamp }
        ) {
            let data = try await fetchBaidu(symbol)
            return latestSession(BaiduExtendedQuote.regularMinutes(data, symbol: symbol, now: now), market: .us)
        }) ?? []
        if let last = alternative.last,
           latest.last.map({ last.timestamp >= $0.timestamp.addingTimeInterval(-300) }) ?? true,
           latest.isEmpty || Set(alternative.map(\.price)).count > 1 {
            return Series(points: alternative, source: "百度股市通")
        }
        return Series(points: latest, source: "腾讯行情")
    }

    private static func latestSession(_ points: [TencentMinutePricePoint], market: TradingMarket) -> [TencentMinutePricePoint] {
        guard let last = points.last else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = MarketTradingStatus.timeZone(for: market)
        return points.filter { calendar.isDate($0.timestamp, inSameDayAs: last.timestamp) }
    }

    private static func fetchBaidu(_ symbol: String) async throws -> Data {
        var url = URLComponents(string: "https://finance.pae.baidu.com/selfselect/getstockquotation")!
        url.queryItems = [
            .init(name: "group", value: "quotation_minute_us"), .init(name: "market_type", value: "us"),
            .init(name: "code", value: symbol), .init(name: "newFormat", value: "1"), .init(name: "all", value: "1")
        ]
        guard let endpoint = url.url else { throw URLError(.badURL) }
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: endpoint, timeoutInterval: 4))
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 2_097_152 else { throw URLError(.badServerResponse) }
        return data
    }
}
