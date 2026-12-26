import Foundation

/// Select each symbol independently. Never race an active Baidu quote against Tencent.
struct ExtendedEquityQuoteService {
    let session: URLSession
    private let history = ExtendedSessionHistory()

    init(session: URLSession = .shared) { self.session = session }

    func fetch(symbols: [String], preferredSession: TradingViewQuoteService.ExtendedSession, regular: [String: Quote] = [:]) async throws -> [Quote] {
        // Keep the existing intraday IPO fallback and index futures separate from equity sessions.
        if preferredSession == .regular {
            return try await TradingViewQuoteService(session: session).fetch(symbols: symbols, preferredSession: .regular)
        }
        let indices: Set<String> = ["DJI", "IXIC", "SPX"]
        let requested = Set(symbols.map(TradingMarket.normalizedSymbol))
        let futures = Array(requested.intersection(indices))
        async let indexQuotes: [Quote] = futures.isEmpty ? [] :
            (try? await TradingViewQuoteService(session: session).fetch(symbols: futures, preferredSession: preferredSession)) ?? []
        let stocks = requested.subtracting(indices).filter {
            $0.range(of: #"^[A-Z][A-Z0-9.\-]{0,19}$"#, options: .regularExpression) != nil
        }.sorted()
        let started = Date()
        let rows = await withTaskGroup(of: Quote?.self, returning: [Quote].self) { group in
            var remaining = stocks.makeIterator()
            var result: [Quote] = []
            for _ in 0..<6 {
                if let symbol = remaining.next() { group.addTask { await snapshot(symbol, regular: regular[symbol], started: started) } }
            }
            for await item in group {
                if let item { result.append(item) }
                guard !Task.isCancelled, Date().timeIntervalSince(started) < 20 else { continue }
                if let symbol = remaining.next() { group.addTask { await snapshot(symbol, regular: regular[symbol], started: started) } }
            }
            return result
        }
        let indicesResult = await indexQuotes
        try Task.checkCancellation()
        guard USMarketHours.session(at: started) == USMarketHours.session(at: Date()) else { return [] }
        let withOvernightFallback = preferredSession == .overnight
            ? await fillOvernightGaps(rows, symbols: stocks, regular: regular) : rows
        let selected = await history.select(withOvernightFallback, symbols: stocks, at: Date())
        let combined = selected + indicesResult
        guard !combined.isEmpty || requested.isEmpty else { throw URLError(.cannotParseResponse) }
        return combined.sorted { $0.symbol < $1.symbol }
    }

    private func snapshot(_ symbol: String, regular: Quote?, started: Date) async -> Quote? {
        let sessionAtStart = USMarketHours.session(at: started)
        func request(_ url: URL, _ timeout: TimeInterval) async -> Data? {
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
            guard let (data, response) = try? await session.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 2_097_152 else { return nil }
            return data
        }
        var cachedBaidu: Quote?
        if sessionAtStart == .overnight {
            let first = regular?.instrumentKind == .etf ? "etf" : "stock"
            for source in ["merge", "blueocean"] {
                for kind in [first, first == "etf" ? "stock" : "etf"] {
                    guard !Task.isCancelled, USMarketHours.session() == .overnight,
                          Date().timeIntervalSince(started) < 16,
                          let url = URL(string: "https://finance.pae.baidu.com/sapi/v1/quotation?financeType=\(kind)&market=us&code=\(symbol)&period=overnight&nightSource=\(source)&quoteMode=realtime"),
                          let data = await request(url, 3) else { break }
                    if let trade = BaiduExtendedQuote.overnightTrade(data, symbol: symbol, now: .now, regular: regular) {
                        await MarketFeedActivity.shared.record(.baiduOvernight, .data, sourceTime: trade.sourceTime)
                        if trade.availability == .live { return trade }
                        if trade.sourceTime > (cachedBaidu?.sourceTime ?? .distantPast) { cachedBaidu = trade }
                    }
                }
            }
        }
        return await Self.route(
            symbol: symbol, regular: regular, started: started, now: Date.init,
            readSupplemental: {
                if let cachedBaidu { return cachedBaidu }
                for url in EastmoneyExtendedQuote.requestURLs(symbol: symbol, preferredVendor: regular?.vendorSymbol) {
                    guard !Task.isCancelled, Date().timeIntervalSince(started) < 20,
                          USMarketHours.session() == sessionAtStart else { break }
                    let secid = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "secid" }?.value
                    guard let marketText = secid?.split(separator: ".").first, let market = Int(marketText),
                          let data = await request(url, 3) else { continue }
                    if let quote = EastmoneyExtendedQuote.parse(data, symbol: symbol, market: market, now: .now, regular: regular) {
                        if let feed = MarketFeed.extended(sessionAtStart, eastmoney: true) {
                            await MarketFeedActivity.shared.record(feed, .data)
                        }
                        return quote
                    }
                }
                if !Task.isCancelled, let feed = MarketFeed.extended(sessionAtStart, eastmoney: true) {
                    await MarketFeedActivity.shared.record(feed, .empty)
                }
                return nil
            },
            request: request
        )
    }

    private func fillOvernightGaps(_ rows: [Quote], symbols: [String], regular: [String: Quote]) async -> [Quote] {
        let initial = Dictionary(uniqueKeysWithValues: rows.map { ($0.symbol, $0) })
        let gaps = symbols.filter { initial[$0]?.sessionPhase != .overnight || initial[$0]?.availability != .live }
        guard !gaps.isEmpty, !Task.isCancelled else { return rows }
        let tickers = gaps.flatMap { symbol in
            ["BOATS:\(symbol)"] + (USSecurityIdentity.primaryTicker(for: symbol).map { [$0] }
                ?? ["NASDAQ:\(symbol)", "NYSE:\(symbol)", "AMEX:\(symbol)"])
        }
        guard let snapshots = try? await MarketFeedActivity.track(
            .boats, hasData: { $0.contains { $0.ticker.hasPrefix("BOATS:") } },
            sourceTime: { $0.filter { $0.ticker.hasPrefix("BOATS:") }.map(\.time).max() },
            action: { try await TradingViewOvernightService(session: session).fetch(tickers: tickers) }
        ),
              USMarketHours.session() == .overnight else { return rows }
        var result = initial
        let now = Date()
        for symbol in gaps {
            guard let quote = TradingViewQuoteService.overnightQuote(
                for: symbol, fallback: regular[symbol], snapshots: snapshots, at: now
            ) else { continue }
            if let current = result[symbol], current.sessionPhase == .overnight,
               !EastmoneyExtendedQuote.isEstimatedSnapshot(current), current.sourceTime > quote.sourceTime { continue }
            result[symbol] = quote
        }
        return Array(result.values)
    }

    static func route(symbol: String, regular: Quote?, started: Date, now: () -> Date,
                      readSupplemental: () async -> Quote? = { nil },
                      request: (URL, TimeInterval) async -> Data?) async -> Quote? {
        let session = USMarketHours.session(at: started)
        guard session != .regular, !Task.isCancelled else { return nil }
        if session != .closed,
           let url = URL(string: "https://finance.pae.baidu.com/selfselect/getstockquotation?group=quotation_minute_us&market_type=us&code=\(symbol)&newFormat=1&all=1"),
           let feed = MarketFeed.extended(session, eastmoney: false) {
            let data = await request(url, 3)
            guard !Task.isCancelled, USMarketHours.session(at: now()) == session else { return nil }
            if let data, let quote = BaiduExtendedQuote.parse(data, symbol: symbol, now: now(), regular: regular) {
                await MarketFeedActivity.shared.record(feed, .data, sourceTime: quote.sourceTime)
                return quote
            }
            await MarketFeedActivity.shared.record(feed, data == nil ? .failed : .empty)
        }
        if session != .closed, let quote = await readSupplemental(),
           !Task.isCancelled, USMarketHours.session(at: now()) == session { return quote }
        // The weekend PERP flow still uses Tencent for the separate, closed spot reference.
        guard !Task.isCancelled, USMarketHours.session(at: now()) == session,
              let url = URL(string: "https://web.ifzq.gtimg.cn/appstock/app/usfqkline/get?param=us\(symbol),day,,,1,qfq"),
              let data = await request(url, 5), !Task.isCancelled,
              USMarketHours.session(at: now()) == session else { return nil }
        return parse(data, symbol: symbol, now: now())
    }

    static func parse(_ data: Data, symbol: String, now: Date) -> Quote? {
        let key = "us" + symbol
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["code"] as? Int == 0,
              let records = root["data"] as? [String: Any],
              let row = records[key] as? [String: Any],
              let qt = row["qt"] as? [String: Any],
              let fields = qt[key] as? [String], fields.count > 35, fields[35] == "USD",
              let regular = TencentQuoteService.parseFields(fields), regular.symbol == symbol,
              regular.sourceTime <= now else { return nil }
        let close = USMarketCalendar.latestRegularClose(at: now)
        let calendar = USMarketCalendar.calendar
        guard calendar.isDate(regular.sourceTime, inSameDayAs: close),
              regular.sourceTime >= close else { return nil }
        let current = USMarketHours.session(at: now)
        guard current != .regular else { return nil }
        func quote(_ price: Double, _ time: Date, _ phase: QuoteSessionPhase, _ label: String, cached: Bool = false) -> Quote {
            let fallback = phase == .regularClose
            let delta = fallback ? regular.change : price - regular.price
            return Quote(symbol: symbol, name: regular.name, price: price, change: delta,
                changePct: fallback ? regular.changePct : delta / regular.price * 100,
                changeBasis: fallback ? regular.changeBasis : (phase == .premarket ? .previousClose : .regularClose),
                sector: regular.sector, source: "腾讯自选股" + label, sourceTime: time, sessionPhase: phase,
                regularSessionPrice: regular.price, regularSessionChange: regular.regularSessionChange,
                regularSessionChangePct: regular.regularSessionChangePct, vendorSymbol: regular.vendorSymbol,
                instrumentKind: regular.instrumentKind, availability: cached ? .cached : .live, pricedThrough: time)
        }
        let fallback = quote(regular.price, regular.sourceTime, .regularClose, "常规收盘")
        guard let pan = row["pandata"] as? [String: Any], let tag = pan["tag"] as? String,
              let raw = pan["time"] as? String, let time = TencentQuoteService.usTimestamp(raw), time <= now,
              let value = pan["last"], let price = Double(String(describing: value)), price.isFinite, price > 0,
              let size = pan["volume"], let volume = Double(String(describing: size)), volume.isFinite, volume > 0
        else { return fallback }
        switch tag {
        case "before" where current == .premarket && calendar.isDate(time, inSameDayAs: now)
                && USMarketHours.session(at: time) == .premarket:
            return quote(price, time, .premarket, "盘前")
        case "after":
            let minutes = USMarketCalendar.postmarketCloseMinutes(on: close)
            let end = USMarketCalendar.time(onSameDayAs: close, hour: minutes / 60, minute: minutes % 60)
            guard calendar.isDate(time, inSameDayAs: close), time >= close,
                  time <= end
            else { return fallback }
            if current == .postmarket { return quote(price, time, .postmarket, "盘后") }
            if now >= end {
                return quote(price, time, .postmarketClose, "盘后收盘")
            }
        case "night", "overnight":
            let pre = current == .premarket
            let reference = pre ? USMarketCalendar.time(onSameDayAs: now, hour: 3, minute: 59) : now
            guard let window = USMarketCalendar.overnightInterval(containing: reference),
                  time >= window.start, time < window.end else { return fallback }
            return quote(price, time, pre ? .overnightClose : .overnight, pre ? "夜盘收盘" : "夜盘",
                         cached: (pre ? window.end : now).timeIntervalSince(time) > 900)
        default: break
        }
        return fallback
    }
}

// Tencent can clear pandata shortly before the opening bell. Keep a verified same-session
// trade, with its original valuation cutoff, instead of replaying yesterday's regular move.
actor ExtendedSessionHistory {
    private var trades: [String: Quote] = [:]

    func select(_ incoming: [Quote], symbols: [String], at now: Date) -> [Quote] {
        let session = USMarketHours.session(at: now)
        guard session == .premarket || session == .postmarket else { return incoming }
        let phase: QuoteSessionPhase = session == .premarket ? .premarket : .postmarket
        var result = Dictionary(uniqueKeysWithValues: incoming.map { ($0.symbol, $0) })
        for symbol in symbols {
            let prior = trades[symbol].flatMap { quote in
                quote.sessionPhase == phase && quote.sourceTime <= now &&
                    USMarketCalendar.calendar.isDate(quote.sourceTime, inSameDayAs: now) ? quote : nil
            }
            if let new = result[symbol], new.sessionPhase == phase, !EastmoneyExtendedQuote.isEstimatedSnapshot(new),
               new.sourceTime >= (prior?.sourceTime ?? .distantPast) {
                trades[symbol] = new
            } else if let old = prior {
                result[symbol] = Quote(symbol: symbol, name: old.name, price: old.price, change: old.change,
                    changePct: old.changePct, changeBasis: old.changeBasis, sector: old.sector,
                    source: old.source + "（缓存）", sourceTime: old.sourceTime, sessionPhase: phase,
                    regularSessionPrice: old.regularSessionPrice, regularSessionChange: old.regularSessionChange,
                    regularSessionChangePct: old.regularSessionChangePct, vendorSymbol: old.vendorSymbol,
                    instrumentKind: old.instrumentKind, availability: .cached, pricedThrough: old.pricedThrough)
            }
        }
        return Array(result.values)
    }
}
