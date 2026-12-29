import Foundation

actor MarketHeatmapService {
    private let tencent = TencentQuoteService()
    private let extended = ExtendedEquityQuoteService()
    private let perpetual = WeekendPerpQuoteService.shared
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

    func smart(
        symbols: [String], regular: [String: HeatmapQuote], now: Date,
        publish: @Sendable ([String: HeatmapMark]) async -> Void
    ) async -> [String: HeatmapMark] {
        let phase = USMarketHours.session(at: now)
        guard phase != .regular, !Task.isCancelled else { return [:] }
        let weekend = USMarketCalendar.weekendPerpInterval(containing: now)
        if let weekend {
            return await weekendQuotes(symbols: symbols, regular: regular, window: weekend, phase: phase, publish: publish)
        }

        var result: [String: HeatmapMark] = [:]
        for start in stride(from: 0, to: symbols.count, by: 30) {
            let current = Date()
            guard !Task.isCancelled, phase == USMarketHours.session(at: current),
                  USMarketCalendar.weekendPerpInterval(containing: current) == nil else { return [:] }
            let batch = Array(symbols[start..<min(start + 30, symbols.count)])
            let input = Dictionary(uniqueKeysWithValues: batch.compactMap { symbol in regular[symbol].map { (symbol, $0.quote) } })
            let incoming = (try? await extended.fetch(symbols: batch, preferredSession: phase.tradingViewSession, regular: input)) ?? []
            let completed = Date()
            guard !Task.isCancelled, phase == USMarketHours.session(at: completed),
                  USMarketCalendar.weekendPerpInterval(containing: completed) == nil else { return [:] }
            let quotes = retainOvernight(incoming, symbols: batch, phase: phase, at: completed)
            let updates = Dictionary(quotes.map { ($0.symbol, HeatmapMark($0)) }, uniquingKeysWith: { _, last in last })
            result.merge(updates) { _, last in last }
            await publish(updates)
        }
        return result
    }

    private func retainOvernight(_ incoming: [Quote], symbols: [String], phase: USMarketHours.Session, at now: Date) -> [Quote] {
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
        return quotes
    }

    private func weekendQuotes(
        symbols: [String], regular: [String: HeatmapQuote], window: DateInterval, phase: USMarketHours.Session,
        publish: @Sendable ([String: HeatmapMark]) async -> Void
    ) async -> [String: HeatmapMark] {
        let end = USMarketCalendar.latestPostmarketClose(at: window.start)
        let close = USMarketCalendar.latestRegularClose(at: end)
        var baselines: [String: Double] = [:]
        for symbol in symbols {
            baselines[symbol] = Self.weekendBaseline(regular: regular[symbol]?.quote, spot: nil, close: close)
        }
        let marks = await perpetual.fetch(baselines: baselines, window: window)
        guard !Task.isCancelled, USMarketCalendar.weekendPerpInterval(containing: Date()) == window else { return [:] }
        var result: [String: HeatmapMark] = [:]
        for (symbol, mark) in marks {
            result[symbol] = HeatmapMark(price: mark.price, relativeTo: baselines[symbol], quote: nil,
                                         time: mark.sourceTime, source: mark.provider.quoteSource, phase: .weekendPerp)
        }
        await publish(result)
        let remaining = symbols.filter { marks[$0] == nil }
        let spots = await weekendSpots(symbols: remaining, regular: regular, window: window, phase: phase)
        guard !Task.isCancelled, USMarketCalendar.weekendPerpInterval(containing: Date()) == window else { return [:] }
        for spot in spots where spot.sourceTime >= close && spot.sourceTime <= end {
            guard spot.sessionPhase == .postmarketClose ||
                  (spot.sessionPhase == .postmarket && (spot.pricedThrough ?? spot.sourceTime) >= end),
                  let baseline = Self.weekendBaseline(regular: regular[spot.symbol]?.quote, spot: spot, close: close) else { continue }
            result[spot.symbol] = HeatmapMark(price: spot.price, relativeTo: baseline, quote: spot,
                                              time: spot.sourceTime, source: spot.source, phase: spot.sessionPhase)
        }
        return result
    }

    private var spotWindow: DateInterval?
    private var cachedWeekendSpots: [String: Quote] = [:]
    private var checkedWeekendSpots: Set<String> = []

    private func weekendSpots(
        symbols: [String], regular: [String: HeatmapQuote], window: DateInterval, phase: USMarketHours.Session
    ) async -> [Quote] {
        if spotWindow != window {
            spotWindow = window
            cachedWeekendSpots.removeAll()
            checkedWeekendSpots.removeAll()
        }
        let pending = Array(symbols.filter { !checkedWeekendSpots.contains($0) }.prefix(60))
        for start in stride(from: 0, to: pending.count, by: 30) {
            guard !Task.isCancelled, USMarketCalendar.weekendPerpInterval(containing: Date()) == window else { break }
            let batch = Array(pending[start..<min(start + 30, pending.count)])
            let scope = Set(batch)
            let input = regular.filter { scope.contains($0.key) }.mapValues(\.quote)
            guard let quotes = try? await extended.fetch(symbols: batch, preferredSession: phase.tradingViewSession, regular: input),
                  !Task.isCancelled, spotWindow == window else { continue }
            checkedWeekendSpots.formUnion(batch)
            for quote in quotes where scope.contains(quote.symbol) { cachedWeekendSpots[quote.symbol] = quote }
        }
        return symbols.compactMap { cachedWeekendSpots[$0] }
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
            let series = await ChartMinuteHistoryService.shared.fetch(symbol)
            let bars = series.points
            guard let last = bars.last(where: { $0.timestamp <= now }),
                  let first = bars.last(where: { $0.timestamp <= last.timestamp.addingTimeInterval(-300) }),
                  last.timestamp.timeIntervalSince(first.timestamp) <= 360,
                  calendar.isDate(first.timestamp, inSameDayAs: last.timestamp)
            else { return nil }
            return HeatmapHistory(percent: (last.price / first.price - 1) * 100,
                                  date: last.timestamp, source: "\(series.source) · 最近常规交易五分钟")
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
        let low: Double?
    }

    static func watchlistDailyLow(symbol: String, vendor: String?, market: TradingMarket, addedAt: Date, now: Date) async -> WatchlistAddedBasis? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = MarketTradingStatus.timeZone(for: market)
        guard addedAt <= now,
              let start = calendar.date(byAdding: .day, value: -12, to: addedAt),
              let end = calendar.date(byAdding: .day, value: 12, to: addedAt) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        let fallback = TencentQuoteService.tencentCode(for: symbol)
        let ticker = market == .us ? vendor.map { "us" + $0 } ?? fallback : fallback
        let lowerBound = formatter.string(from: start)
        let upperBound = formatter.string(from: min(end, now))
        let result = (try? await dailyBars(symbol: ticker, market: market, start: lowerBound, end: upperBound)) ?? []
        let bars: [DailyBar]
        if result.isEmpty && ticker != fallback {
            bars = (try? await dailyBars(symbol: fallback, market: market, start: lowerBound, end: upperBound)) ?? []
        } else {
            bars = result
        }
        return watchlistDailyLow(in: bars, addedAt: addedAt, now: now, calendar: calendar)
    }

    static func watchlistDailyLow(in bars: [DailyBar], addedAt: Date, now: Date, calendar: Calendar) -> WatchlistAddedBasis? {
        let day = calendar.startOfDay(for: addedAt)
        let valid = bars.filter { ($0.low ?? 0) > 0 && $0.date <= now }.sorted { $0.date < $1.date }
        let bar = valid.first { calendar.isDate($0.date, inSameDayAs: day) }
            ?? valid.last { $0.date < day }
            ?? valid.first
        guard let bar, let low = bar.low else { return nil }
        return WatchlistAddedBasis(price: low, date: bar.date, isDailyLow: true)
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

    private static func dailyBars(symbol: String, market: TradingMarket, start: String = "", end: String = "") async throws -> [DailyBar] {
        let path = market == .us ? "usfqkline" : "fqkline"
        var components = URLComponents(string: "https://web.ifzq.gtimg.cn/appstock/app/\(path)/get")!
        components.queryItems = [URLQueryItem(name: "param", value: "\(symbol),day,\(start),\(end),270,qfq")]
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
            let low = row.count > 4 ? Double(String(describing: row[4])) : nil
            return DailyBar(key: key, date: date, close: close, low: low.flatMap { $0.isFinite && $0 > 0 ? $0 : nil })
        }.sorted { $0.key < $1.key }
    }
}
