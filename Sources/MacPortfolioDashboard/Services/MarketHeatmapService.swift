import Foundation

actor MarketHeatmapService {
    private let tencent = TencentQuoteService()
    private let extended = ExtendedEquityQuoteService()
    private let perpetual = PolymarketPerpQuoteService()
    private let overnightStore: OvernightQuoteStore
    private var nights: [String: Quote]?
    private var history: [String: (date: Date, bars: [DailyBar])] = [:]

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        overnightStore = OvernightQuoteStore(directoryURL: support.appendingPathComponent("MacPortfolioDashboard/Heatmap", isDirectory: true))
    }

    func regular(symbols: [String]) async -> [String: HeatmapQuote] {
        await tencent.fetchHeatmapQuotes(symbols: symbols)
    }

    func smart(symbols: [String], regular: [String: HeatmapQuote], now: Date) async -> [String: HeatmapMark] {
        let phase = USMarketHours.session(at: now)
        guard phase != .regular, !Task.isCancelled else { return [:] }
        let weekend = USMarketCalendar.weekendPerpInterval(containing: now)
        async let spot = extended.fetch(symbols: symbols, preferredSession: phase.tradingViewSession, regular: regular.mapValues(\.quote))
        async let weekendMarks: [String: PolymarketPerpMark] = weekend == nil ? [:] : (try? await perpetual.fetch(symbols: symbols)) ?? [:]
        let incoming = (try? await spot) ?? []
        let marks = await weekendMarks
        guard !Task.isCancelled else { return [:] }
        var quotes = incoming
        if phase == .overnight || phase == .premarket {
            let previous = nights ?? overnightStore.load()
            let saved = OvernightQuotePolicy.recording(incoming, into: previous)
            nights = saved
            if saved != previous { overnightStore.save(saved) }
            let alreadyTrading = Set(incoming.filter { $0.sessionPhase == .premarket }.map(\.symbol))
            quotes = OvernightQuotePolicy.merging(
                incoming, requestedSymbols: symbols.filter { !alreadyTrading.contains($0) }, cache: saved, at: now
            )
        }
        var result: [String: HeatmapMark] = [:]
        let current = Date()
        guard phase == USMarketHours.session(at: current),
              weekend == USMarketCalendar.weekendPerpInterval(containing: current) else { return [:] }
        for quote in quotes { result[quote.symbol] = HeatmapMark(quote) }
        if let weekend {
            let end = USMarketCalendar.latestPostmarketClose(at: weekend.start)
            let close = USMarketCalendar.latestRegularClose(at: end)
            let spots = Dictionary(quotes.map { ($0.symbol, $0) }, uniquingKeysWith: { _, new in new })
            for symbol in symbols {
                let regularQuote = regular[symbol]?.quote
                let spot = spots[symbol]
                let baseline = Self.weekendBaseline(regular: regularQuote, spot: spot, close: close)
                if let mark = marks[symbol], mark.sourceTime >= weekend.start,
                   mark.sourceTime < weekend.end, mark.isFresh(at: current) {
                    result[symbol] = HeatmapMark(price: mark.price, relativeTo: baseline, quote: nil,
                        time: mark.sourceTime, source: "Polymarket PERP 标记价", phase: .weekendPerp)
                } else if let spot, spot.sourceTime >= close, spot.sourceTime <= end,
                          spot.sessionPhase == .postmarketClose ||
                            (spot.sessionPhase == .postmarket && (spot.pricedThrough ?? spot.sourceTime) >= end),
                          let baseline {
                    result[symbol] = HeatmapMark(price: spot.price, relativeTo: baseline, quote: spot,
                        time: spot.sourceTime, source: spot.source, phase: spot.sessionPhase)
                }
            }
        }
        return result
    }

    static func weekendBaseline(regular: Quote?, spot: Quote?, close: Date) -> Double? {
        let calendar = USMarketCalendar.calendar
        if let regular, regular.availability == .live, regular.source == "腾讯行情",
           regular.sessionPhase == .regular, regular.price > 0,
           calendar.isDate(regular.sourceTime, equalTo: close, toGranularity: .minute) {
            return regular.price
        }
        if let spot, calendar.isDate(spot.sourceTime, inSameDayAs: close),
           let price = spot.regularSessionPrice, price.isFinite, price > 0 {
            return price
        }
        return nil
    }

    func performance(symbol: String, quote: HeatmapQuote?, period: HeatmapPeriod, now: Date) async -> HeatmapHistory? {
        let market = TradingMarket.inferred(from: symbol)
        var calendar = USMarketCalendar.calendar
        calendar.timeZone = MarketTradingStatus.timeZone(for: market)
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = calendar.timeZone
        fmt.dateFormat = "yyyy-MM-dd"
        if period == .year, let quote, let percent = quote.annualPercent,
           calendar.isDate(quote.quote.sourceTime, equalTo: now, toGranularity: .year) {
            return HeatmapHistory(percent: percent, date: quote.quote.sourceTime, source: "腾讯行情 · 前复权")
        }
        if period == .fiveMinutes {
            guard let bars = try? await TencentMinuteHistoryService().fetch(symbol: symbol),
                  let last = bars.last(where: { $0.timestamp <= now }),
                  let first = bars.last(where: { $0.timestamp <= last.timestamp.addingTimeInterval(-300) }),
                  last.timestamp.timeIntervalSince(first.timestamp) <= 360,
                  calendar.isDate(first.timestamp, inSameDayAs: last.timestamp)
            else { return nil }
            return HeatmapHistory(percent: (last.price / first.price - 1) * 100,
                                  date: last.timestamp, source: "腾讯行情 · 最近常规交易五分钟")
        }
        guard period != .day else { return nil }
        let bars: [DailyBar]
        if let cache = history[symbol], now.timeIntervalSince(cache.date) < 120 {
            bars = cache.bars
        } else {
            let vendor = quote?.quote.vendorSymbol ?? TencentQuoteService.tencentCode(for: symbol).dropFirst(2).description
            guard let fetched = try? await Self.dailyBars(symbol: market == .us ? "us" + vendor : TencentQuoteService.tencentCode(for: symbol), market: market),
                  !fetched.isEmpty else { return nil }
            history[symbol] = (now, fetched)
            bars = fetched
        }
        let key = fmt.string(from: now)
        let current = bars.filter { $0.key <= key }
        guard let last = current.last else { return nil }
        let value: Double
        let date: Date
        let closes: [DailyBar]
        if let quote, fmt.string(from: quote.quote.sourceTime) >= last.key,
           quote.quote.sourceTime <= now, quote.quote.price > 0 {
            value = quote.quote.price
            date = quote.quote.sourceTime
            let quoteDay = fmt.string(from: date)
            closes = current.filter { $0.key < quoteDay }
        } else {
            value = last.close
            date = last.date
            closes = Array(current.dropLast())
        }
        guard let anchor = Self.baseline(in: closes, period: period, time: date, calendar: calendar) else { return nil }
        return HeatmapHistory(percent: (value / anchor.close - 1) * 100, date: date, source: "腾讯行情 · 前复权")
    }

    struct DailyBar {
        let key: String
        let date: Date
        let close: Double
    }

    static func baseline(in bars: [DailyBar], period: HeatmapPeriod, time: Date, calendar: Calendar = USMarketCalendar.calendar) -> DailyBar? {
        switch period {
        case .fiveDays: return bars.count >= 5 ? bars[bars.count - 5] : nil
        case .tenDays: return bars.count >= 10 ? bars[bars.count - 10] : nil
        case .week, .month, .year:
            var marketCalendar = calendar
            marketCalendar.firstWeekday = 2
            let component: Calendar.Component = period == .week ? .weekOfYear : period == .month ? .month : .year
            guard let start = marketCalendar.dateInterval(of: component, for: time)?.start else { return nil }
            return bars.last { $0.date < start }
        default: return nil
        }
    }

    private static func dailyBars(symbol: String, market: TradingMarket) async throws -> [DailyBar] {
        let path = market == .us ? "usfqkline" : "fqkline"
        var components = URLComponents(string: "https://web.ifzq.gtimg.cn/appstock/app/\(path)/get")!
        components.queryItems = [URLQueryItem(name: "param", value: "\(symbol),day,,,270,qfq")]
        let request = URLRequest(url: components.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let contents = root["data"] as? [String: Any],
              let payload = contents[symbol] as? [String: Any],
              let rows = (payload["qfqday"] ?? payload["day"]) as? [[Any]] else { return [] }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = MarketTradingStatus.timeZone(for: market)
        format.dateFormat = "yyyy-MM-dd"
        return rows.compactMap { row in
            guard row.count > 2, let key = row[0] as? String, let close = Double(String(describing: row[2])), close.isFinite, close > 0,
                  let date = format.date(from: key) else { return nil }
            return DailyBar(key: key, date: date, close: close)
        }.sorted { $0.key < $1.key }
    }
}
