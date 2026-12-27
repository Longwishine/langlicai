import Foundation

actor ChartMinuteHistoryService {
    static let shared = ChartMinuteHistoryService()

    struct Series: Sendable {
        let points: [TencentMinutePricePoint]
        let source: String
    }

    private var cache: [String: (Date, Series)] = [:]
    private var requests: [String: Task<Series, Never>] = [:]

    func fetch(_ symbol: String, days: Int = 1) async -> Series {
        let key = "\(symbol)|\(days)"
        if let (date, result) = cache[key], Date().timeIntervalSince(date) < 45 { return result }
        if let task = requests[key] { return await task.value }
        let task = Task { await Self.load(symbol, now: Date(), days: days) }
        requests[key] = task
        let result = await task.value
        requests[key] = nil
        if !result.points.isEmpty {
            if cache.count >= 256, let oldest = cache.min(by: { $0.value.0 < $1.value.0 }) {
                cache.removeValue(forKey: oldest.key)
            }
            cache[key] = (Date(), result)
        }
        return result
    }

    private static func load(_ symbol: String, now: Date, days: Int) async -> Series {
        let market = TradingMarket.inferred(from: symbol)
        let cutoff = now.addingTimeInterval((days > 1 ? -21 : -7) * 86_400)
        let tencent = (try? await MarketFeedActivity.track(
            .chart, hasData: { !$0.isEmpty }, sourceTime: { $0.last?.timestamp }
        ) { try await TencentMinuteHistoryService().fetch(symbol: symbol, allowsHongKong: true) }) ?? []
        let latest = latestSession(tencent.filter { $0.timestamp >= cutoff && $0.timestamp <= now }, market: market, days: days)
        let lastSession = latestSession(latest, market: market, days: 1)
        guard market == .us, needsMinuteFallback(lastSession)
        else { return Series(points: latest, source: "腾讯行情") }
        let alternative: [TencentMinutePricePoint] = (try? await MarketFeedActivity.track(
            .baiduMinutes, hasData: { (points: [TencentMinutePricePoint]) in !points.isEmpty },
            sourceTime: { $0.last?.timestamp }
        ) { () async throws -> [TencentMinutePricePoint] in
            let data = try await fetchBaidu(symbol)
            return latestSession(BaiduExtendedQuote.regularMinutes(data, symbol: symbol, now: now), market: .us, days: 1)
        }) ?? []
        return replacingFlatLastSession(tencent: latest, baidu: alternative, days: days)
    }

    static func needsMinuteFallback(_ latestDay: [TencentMinutePricePoint]) -> Bool {
        latestDay.isEmpty || (latestDay.count >= 10 && Set(latestDay.map(\.price)).count <= 1)
    }

    static func previousClose(quote: Quote?, on day: Date, market: TradingMarket) -> Double? {
        guard let quote, quote.availability != .stale, quote.changeBasis == .previousClose,
              quote.sessionPhase == .regular || quote.sessionPhase == .regularClose else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = MarketTradingStatus.timeZone(for: market)
        guard calendar.isDate(quote.sourceTime, inSameDayAs: day) else { return nil }
        let close = quote.price - quote.change
        return close.isFinite && close > 0 ? close : nil
    }

    static func replacingFlatLastSession(
        tencent: [TencentMinutePricePoint], baidu: [TencentMinutePricePoint], days: Int
    ) -> Series {
        let lastSession = latestSession(tencent, market: .us, days: 1)
        guard needsMinuteFallback(lastSession), let last = baidu.last,
              lastSession.last.map({ last.timestamp >= $0.timestamp.addingTimeInterval(-300) }) ?? true,
              tencent.isEmpty || Set(baidu.map(\.price)).count > 1 else {
            return Series(points: tencent, source: "腾讯行情")
        }
        guard days > 1, !tencent.isEmpty else { return Series(points: baidu, source: "百度股市通") }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = MarketTradingStatus.timeZone(for: .us)
        let preserved = tencent.filter { !calendar.isDate($0.timestamp, inSameDayAs: last.timestamp) }
        let merged = (preserved + baidu).sorted { $0.timestamp < $1.timestamp }
        return Series(points: latestSession(merged, market: .us, days: days),
                      source: preserved.isEmpty ? "百度股市通" : "腾讯行情 · 百度股市通")
    }

    private static func latestSession(_ points: [TencentMinutePricePoint], market: TradingMarket, days: Int) -> [TencentMinutePricePoint] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = MarketTradingStatus.timeZone(for: market)
        let dates = Set(points.map { calendar.startOfDay(for: $0.timestamp) }).sorted()
        let included = Set(dates.suffix(max(1, min(days, 5))))
        return points.filter { included.contains(calendar.startOfDay(for: $0.timestamp)) }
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
