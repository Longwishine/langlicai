import Foundation

struct TradingViewQuoteService {
    enum ExtendedSession: String {
        case regular = "盘中"
        case premarket = "盘前"
        case postmarket = "盘后"
        case overnight = "夜盘"
        case delayed = "收盘"

        var quoteSource: String {
            switch self {
            case .regular:
                return "TradingView常规盘中延迟数据"
            case .overnight:
                return "TradingView夜盘（BOATS）"
            case .premarket, .postmarket:
                return "TradingView\(rawValue)延迟数据"
            case .delayed:
                return "TradingView盘后收盘延迟数据"
            }
        }

        var valuationLabel: String {
            switch self {
            case .regular:
                return "（常规盘中报价核算）"
            case .overnight:
                return "（夜盘价核算，相对最近常规收盘）"
            case .premarket, .postmarket:
                return "（非盘中交易报价核算）"
            case .delayed:
                return "（最新盘后收盘价核算）"
            }
        }
    }

    private let session: URLSession
    private let clock: () -> Date
    private let overnightFetcher: (([String]) async throws -> [TradingViewSocketQuote])?

    init(
        session: URLSession = .shared,
        overnightFetcher: (([String]) async throws -> [TradingViewSocketQuote])? = nil,
        clock: @escaping () -> Date = Date.init
    ) {
        self.session = session
        self.clock = clock
        self.overnightFetcher = overnightFetcher
    }

    func fetch(
        symbols: [String],
        preferredSession: ExtendedSession,
        at date: Date? = nil
    ) async throws -> [Quote] {
        let requestedDate = date ?? clock()
        var candidatesBySymbol: [String: [TradingViewQuoteCandidate]] = [:]

        for requestGroup in Self.tradingViewRequests(for: symbols) {
            do {
                let payload = try await scan(endpoint: requestGroup.endpoint, tickers: requestGroup.tickers)
                for row in payload.data {
                    guard let candidate = parse(row: row, preferredSession: preferredSession, at: requestedDate) else { continue }
                    candidatesBySymbol[candidate.quote.symbol, default: []].append(candidate)
                }
            } catch {
                try Task.checkCancellation()
                // A missing/failed scanner must not suppress independent BOATS
                // subscriptions (particularly a new listing with no close yet).
                if preferredSession != .overnight { throw error }
            }
        }

        let fallbackQuotes = candidatesBySymbol.keys.sorted().compactMap { symbol in
            Self.preferredCandidate(from: candidatesBySymbol[symbol] ?? [])
        }
        guard preferredSession == .overnight || (preferredSession == .premarket
            && fallbackQuotes.contains(where: { $0.sessionPhase != .premarket && $0.sessionPhase != .continuous })) else { return fallbackQuotes }
        guard USMarketHours.session(at: requestedDate) == .overnight || USMarketHours.session(at: requestedDate) == .premarket else { return fallbackQuotes }
        let requestedStocks = Array(Set(symbols.map(TradingMarket.normalizedSymbol))).sorted()
            .filter { !["DJI", "IXIC", "SPX"].contains($0) }
        let fallbackMap = Dictionary(fallbackQuotes.map { ($0.symbol, $0) }, uniquingKeysWith: { _, new in new })
        let tickers = requestedStocks.flatMap { symbol -> [String] in
            let primary = fallbackMap[symbol]?.vendorSymbol ?? USSecurityIdentity.primaryTicker(for: symbol)
            return ["BOATS:\(symbol)"] + (primary.map { [$0] }
                ?? ["NASDAQ:\(symbol)", "NYSE:\(symbol)", "AMEX:\(symbol)"])
        }
        do {
            let snapshots: [TradingViewSocketQuote]
            if let overnightFetcher { snapshots = try await overnightFetcher(tickers) }
            else { snapshots = try await TradingViewOvernightService(session: session).fetch(tickers: tickers) }
            var result = fallbackMap
            for symbol in requestedStocks {
                if let night = Self.overnightQuote(for: symbol, fallback: fallbackMap[symbol], snapshots: snapshots, at: date ?? clock()) {
                    result[symbol] = night
                }
            }
            return result.values.sorted { $0.symbol < $1.symbol }
        } catch {
            try Task.checkCancellation()
            return fallbackQuotes
        }
    }

    static func overnightQuote(replacing fallback: Quote, snapshots: [TradingViewSocketQuote], at date: Date) -> Quote? {
        overnightQuote(for: fallback.symbol, fallback: fallback, snapshots: snapshots, at: date)
    }

    static func overnightQuote(for symbol: String, fallback: Quote?, snapshots: [TradingViewSocketQuote], at date: Date) -> Quote? {
        guard fallback?.sessionPhase != .premarket, fallback?.sessionPhase != .continuous else { return nil }
        let isPremarket = USMarketHours.session(at: date) == .premarket
        let intervalDate = isPremarket
            ? USMarketCalendar.calendar.date(bySettingHour: 3, minute: 59, second: 0, of: date) ?? date : date
        guard let interval = USMarketCalendar.overnightInterval(containing: intervalDate),
              let night = snapshots.first(where: { $0.ticker == "BOATS:\(symbol)" }),
              night.price.isFinite, night.price > 0,
              (symbol != "ANT" || (night.volume ?? 0) > 0),
              night.time >= interval.start, night.time < interval.end, night.time <= date else { return nil }
        let close = USMarketCalendar.latestRegularClose(at: date)
        let primaryCandidates = snapshots.filter { snapshot in
            let expected = fallback?.vendorSymbol ?? USSecurityIdentity.primaryTicker(for: symbol)
            let correctTicker = expected.map { snapshot.ticker == $0 }
                ?? ["NASDAQ:\(symbol)", "NYSE:\(symbol)", "AMEX:\(symbol)"].contains(snapshot.ticker)
            return correctTicker && (symbol != "ANT" || (snapshot.volume ?? 0) > 0) && sameTradingDay(snapshot.time, close) && snapshot.time <= date
                && USMarketCalendar.minutesSinceStartOfDay(snapshot.time) >= 9 * 60 + 30
                && USMarketCalendar.minutesSinceStartOfDay(snapshot.time) <= USMarketCalendar.regularCloseMinutes(on: close)
        }
        let regular = primaryCandidates.count == 1 ? primaryCandidates.first : nil
        let fallbackBaseline = fallback.flatMap { sameTradingDay($0.sourceTime, close) ? $0.regularSessionPrice : nil }
        let baseline = regular?.price ?? fallbackBaseline
        let hasBasis = baseline.map { $0.isFinite && $0 > 0 } ?? false
        let change = hasBasis ? night.price - baseline! : 0
        let age = (isPremarket ? interval.end : date).timeIntervalSince(night.time)
        let isRecent = age <= 15 * 60
        let lacksRegularChangeBasis = USSecurityIdentity.lacksPreviousRegularClose(symbol: symbol, at: close)
        let tradeDay = USMarketCalendar.overnightTradingDayKey(for: night.time) ?? "未知"
        let listing = USSecurityIdentity.listing(for: symbol)
        let name = listing?.name ?? fallback?.name ?? symbol
        return Quote(
            symbol: symbol, name: name, price: night.price, change: change,
            changePct: hasBasis ? change / baseline! * 100 : 0,
            changeBasis: hasBasis ? .regularClose : .unknown, sector: fallback?.sector ?? listing?.sector,
            source: (isPremarket ? "TradingView夜盘收盘（BOATS）" : ExtendedSession.overnight.quoteSource)
                + (!isRecent ? "（最近成交缓存；交易日 \(tradeDay)）" : "")
                + (!hasBasis ? "（常规收盘基准暂缺）" : ""),
            sourceTime: night.time, sessionPhase: isPremarket ? .overnightClose : .overnight,
            regularSessionPrice: hasBasis ? baseline : nil,
            regularSessionChange: lacksRegularChangeBasis ? nil : (regular == nil ? fallback?.regularSessionChange : regular?.change),
            regularSessionChangePct: lacksRegularChangeBasis ? nil : (regular == nil ? fallback?.regularSessionChangePct : regular?.changePct),
            vendorSymbol: night.ticker, instrumentKind: fallback?.instrumentKind ?? .stock,
            availability: isRecent ? .live : .cached
        )
    }

    private func scan(endpoint: String, tickers: [String]) async throws -> TradingViewScanResponse {
        guard !tickers.isEmpty else { return TradingViewScanResponse(data: []) }

        var request = URLRequest(url: URL(string: "https://scanner.tradingview.com/\(endpoint)/scan")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X) AppleWebKit/605.1.15 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONEncoder().encode(TradingViewScanRequest(
            symbols: TradingViewScanRequest.Symbols(tickers: tickers, query: .init(types: [])),
            columns: Self.columns
        ))

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }

        return try JSONDecoder().decode(TradingViewScanResponse.self, from: data)
    }

    private func parse(
        row: TradingViewScanRow,
        preferredSession: ExtendedSession,
        at date: Date
    ) -> TradingViewQuoteCandidate? {
        guard row.d.count >= Self.columns.count - 1 else { return nil }
        let rawSymbol = row.s.split(separator: ":").last.map(String.init) ?? row.s
        let symbol = normalizeSymbol(rawSymbol)
        let listing = USSecurityIdentity.listing(for: symbol)
        if let listing, row.s.uppercased() != listing.primaryTicker { return nil }
        let name = listing?.name ?? value(.description, in: row)?.stringValue ?? symbol
        let isIndexFuture = Self.indexFuturesSymbols.contains(row.s.uppercased())

        // Regular and extended sessions are independent observations. An IPO
        // may have a real regular price but no previous close, so its daily
        // change columns are null. Do not discard its valid postmarket fields.
        // The volume guard still rejects untraded regular IPO reference prices;
        // a regular volume of zero/missing does not veto an extended-session row.
        let hasRegularTrade = symbol != "ANT" || (value(.volume, in: row)?.doubleValue ?? 0) > 0
        let regular: TradingViewSessionQuote? = hasRegularTrade ? (
            Self.sessionQuoteValues(
                price: value(.close, in: row)?.doubleValue,
                change: value(.changeAbs, in: row)?.doubleValue,
                changePct: value(.change, in: row)?.doubleValue,
                sessionTimestamp: value(.regularTime, in: row)?.doubleValue
            ) ?? Self.ipoRegularPrice(
                symbol: symbol, price: value(.close, in: row)?.doubleValue,
                sessionTimestamp: value(.regularTime, in: row)?.doubleValue
            )
        ) : nil
        let premarket = Self.sessionQuoteValues(
            price: value(.premarketClose, in: row)?.doubleValue,
            change: value(.premarketChangeAbs, in: row)?.doubleValue,
            changePct: value(.premarketChange, in: row)?.doubleValue,
            sessionTimestamp: value(.premarketTime, in: row)?.doubleValue
        )
        ?? Self.extendedQuoteFromClose(
            price: value(.premarketClose, in: row)?.doubleValue,
            timestamp: value(.premarketTime, in: row)?.doubleValue,
            regular: regular, at: date, premarket: true
        )
        let postmarket = Self.sessionQuoteValues(
            price: value(.postmarketClose, in: row)?.doubleValue,
            change: value(.postmarketChangeAbs, in: row)?.doubleValue,
            changePct: value(.postmarketChange, in: row)?.doubleValue,
            sessionTimestamp: value(.postmarketTime, in: row)?.doubleValue
        )
        ?? Self.extendedQuoteFromClose(
            price: value(.postmarketClose, in: row)?.doubleValue,
            timestamp: value(.postmarketTime, in: row)?.doubleValue,
            regular: regular, at: date, premarket: false
        )
        let updateMode = value(.updateMode, in: row)?.stringValue
        guard let selected = Self.selectQuote(
            preferredSession: preferredSession,
            regular: regular,
            premarket: premarket,
            postmarket: postmarket,
            at: date,
            delaySeconds: Self.delaySeconds(from: updateMode),
            isIndexFuture: isIndexFuture
        ) else {
            return nil
        }

        guard !symbol.isEmpty else { return nil }
        let instrumentKind: SecurityInstrumentKind = listing != nil ? .stock : Self.instrumentKind(
            type: value(.instrumentType, in: row)?.stringValue,
            subtype: value(.subtype, in: row)?.stringValue,
            isIndexFuture: isIndexFuture
        )
        let hasCurrentRegularSession = !isIndexFuture && regular.map {
            Self.sameTradingDay($0.sessionTime, USMarketCalendar.latestRegularClose(at: date)) && $0.sessionTime <= date
        } == true
        let hasRegularChangeBasis = hasCurrentRegularSession && regular.map {
            !USSecurityIdentity.lacksPreviousRegularClose(symbol: symbol, at: $0.sessionTime)
        } == true
        let quote = Quote(
            symbol: symbol,
            name: name,
            price: selected.values.price,
            change: selected.values.change,
            changePct: selected.values.changePct,
            changeBasis: symbol == "ANT" && [.regular, .regularClose].contains(selected.phase) && USSecurityIdentity.lacksPreviousRegularClose(symbol: symbol, at: selected.sourceTime)
                ? .unknown : Self.changeBasis(for: selected.phase),
            sector: listing?.sector,
            source: quoteSource(for: row.s, phase: selected.phase)
                + (preferredSession == .overnight && !isIndexFuture ? "（夜盘不可用，回退）" : ""),
            sourceTime: selected.sourceTime,
            sessionPhase: selected.phase,
            regularSessionPrice: hasCurrentRegularSession ? regular?.values.price : nil,
            regularSessionChange: hasRegularChangeBasis ? regular?.values.change : nil,
            regularSessionChangePct: hasRegularChangeBasis ? regular?.values.changePct : nil,
            vendorSymbol: row.s,
            instrumentKind: instrumentKind,
            pricedThrough: Self.scannerValuationTime(for: selected, observedAt: date, updateMode: updateMode)
        )
        return TradingViewQuoteCandidate(
            quote: quote,
            isPrimary: value(.isPrimary, in: row)?.boolValue == true
        )
    }

    private func value(_ column: TradingViewColumn, in row: TradingViewScanRow) -> TradingViewValue? {
        guard let index = Self.columnIndices[column], row.d.indices.contains(index) else { return nil }
        return row.d[index]
    }

    static func validatedQuoteValues(
        price: Double?,
        change: Double?,
        changePct: Double?
    ) -> QuoteValues? {
        guard let price,
              let change,
              let changePct,
              price.isFinite,
              price > 0,
              change.isFinite,
              changePct.isFinite else {
            return nil
        }
        return QuoteValues(price: price, change: change, changePct: changePct)
    }

    static func sessionQuoteValues(
        price: Double?,
        change: Double?,
        changePct: Double?,
        sessionTimestamp: Double?
    ) -> TradingViewSessionQuote? {
        guard let values = validatedQuoteValues(price: price, change: change, changePct: changePct),
              let sessionTimestamp,
              sessionTimestamp.isFinite,
              sessionTimestamp > 0 else {
            return nil
        }
        let sessionTime = Date(timeIntervalSince1970: sessionTimestamp)
        let year = USMarketCalendar.calendar.component(.year, from: sessionTime)
        guard (1990...2100).contains(year) else { return nil }
        return TradingViewSessionQuote(values: values, sessionTime: sessionTime)
    }

    static func extendedQuoteFromClose(price: Double?, timestamp: Double?, regular: TradingViewSessionQuote?, at date: Date, premarket: Bool) -> TradingViewSessionQuote? {
        guard let price, price.isFinite, price > 0, let timestamp, timestamp.isFinite,
              let regular, regular.values.price > 0 else { return nil }
        let observed = Date(timeIntervalSince1970: timestamp)
        guard observed <= date, sameTradingDay(observed, date),
              sameTradingDay(regular.sessionTime, USMarketCalendar.latestRegularClose(at: observed)),
              !premarket || !sameTradingDay(regular.sessionTime, observed) else { return nil }
        let change = price - regular.values.price
        return sessionQuoteValues(price: price, change: change, changePct: change / regular.values.price * 100, sessionTimestamp: timestamp)
    }

    private static func ipoRegularPrice(symbol: String, price: Double?, sessionTimestamp: Double?) -> TradingViewSessionQuote? {
        guard let sessionTimestamp, sessionTimestamp.isFinite,
              USSecurityIdentity.lacksPreviousRegularClose(symbol: symbol, at: Date(timeIntervalSince1970: sessionTimestamp)) else { return nil }
        // Quote's unknown-basis representation uses zero values internally;
        // parse marks this regular quote .unknown and omits regular change data.
        // No issue/offer price is supplied as a previous regular close.
        return sessionQuoteValues(price: price, change: 0, changePct: 0, sessionTimestamp: sessionTimestamp)
    }

    static func selectQuote(
        preferredSession: ExtendedSession,
        regular: TradingViewSessionQuote?,
        premarket: TradingViewSessionQuote?,
        postmarket: TradingViewSessionQuote?,
        at date: Date,
        delaySeconds: TimeInterval,
        isIndexFuture: Bool = false
    ) -> TradingViewQuoteSelection? {
        if isIndexFuture {
            guard let regular, regular.sessionTime <= date else { return nil }
            return TradingViewQuoteSelection(
                values: regular.values,
                phase: .continuous,
                sourceTime: regular.sessionTime
            )
        }

        let regularClose = USMarketCalendar.latestRegularClose(at: date)
        let regularSelection: TradingViewQuoteSelection?
        if let regular, regular.sessionTime <= date, sameTradingDay(regular.sessionTime, regularClose) {
            let isFinalClose = date.timeIntervalSince(regularClose) >= max(0, delaySeconds)
            regularSelection = TradingViewQuoteSelection(
                values: regular.values,
                phase: isFinalClose ? .regularClose : .regular,
                sourceTime: regular.sessionTime
            )
        } else {
            regularSelection = nil
        }

        switch preferredSession {
        case .regular:
            guard let regular, USMarketHours.session(at: date) == .regular,
                  sameTradingDay(regular.sessionTime, date), regular.sessionTime <= date else { return nil }
            return TradingViewQuoteSelection(values: regular.values, phase: .regular, sourceTime: regular.sessionTime)
        case .premarket:
            if let premarket, premarket.sessionTime <= date, sameTradingDay(premarket.sessionTime, date) {
                return TradingViewQuoteSelection(
                    values: premarket.values,
                    phase: .premarket,
                    sourceTime: premarket.sessionTime
                )
            }
            let latestPostmarketClose = USMarketCalendar.latestPostmarketClose(at: date)
            if let postmarket, postmarket.sessionTime <= date, sameTradingDay(postmarket.sessionTime, latestPostmarketClose) {
                return TradingViewQuoteSelection(
                    values: postmarket.values,
                    phase: .postmarketClose,
                    sourceTime: postmarket.sessionTime
                )
            }
            return regularSelection
        case .postmarket:
            if let postmarket, postmarket.sessionTime <= date, sameTradingDay(postmarket.sessionTime, date) {
                return TradingViewQuoteSelection(
                    values: postmarket.values,
                    phase: .postmarket,
                    sourceTime: postmarket.sessionTime
                )
            }
            return regularSelection
        case .overnight, .delayed:
            let latestPostmarketClose = USMarketCalendar.latestPostmarketClose(at: date)
            if let postmarket, postmarket.sessionTime <= date, sameTradingDay(postmarket.sessionTime, latestPostmarketClose) {
                let isFinalClose = date.timeIntervalSince(latestPostmarketClose) >= max(0, delaySeconds)
                return TradingViewQuoteSelection(
                    values: postmarket.values,
                    phase: isFinalClose ? .postmarketClose : .postmarket,
                    sourceTime: postmarket.sessionTime
                )
            }
            return regularSelection
        }
    }

    static func scannerValuationTime(
        for selection: TradingViewQuoteSelection, observedAt date: Date, updateMode: String?
    ) -> Date? {
        let delay = delaySeconds(from: updateMode)
        guard delay > 0 || updateMode == "streaming" else { return nil }
        let cutoff = date.addingTimeInterval(-delay)
        let calendar = USMarketCalendar.calendar
        let endMinutes: Int
        switch selection.phase {
        case .premarket:
            endMinutes = 9 * 60 + 30
        case .regular, .regularClose:
            endMinutes = USMarketCalendar.regularCloseMinutes(on: selection.sourceTime)
        case .postmarket, .postmarketClose:
            endMinutes = USMarketCalendar.postmarketCloseMinutes(on: selection.sourceTime)
        default:
            return nil
        }
        let end = calendar.date(bySettingHour: endMinutes / 60, minute: endMinutes % 60, second: 0, of: selection.sourceTime)
        return max(selection.sourceTime, min(cutoff, end ?? cutoff))
    }

    static func delaySeconds(from updateMode: String?) -> TimeInterval {
        guard let updateMode,
              updateMode.hasPrefix("delayed_streaming_"),
              let rawSeconds = updateMode.split(separator: "_").last,
              let seconds = TimeInterval(rawSeconds),
              seconds.isFinite,
              seconds >= 0 else {
            return 0
        }
        return seconds
    }

    static func changeBasis(for phase: QuoteSessionPhase) -> QuoteChangeBasis {
        switch phase {
        case .overnight, .overnightClose, .postmarket, .postmarketClose:
            return .regularClose
        case .premarket, .regular, .regularClose, .continuous:
            return .previousClose
        case .manual:
            return .manual
        case .weekendPerp, .unknown:
            return .unknown
        }
    }

    static func valuationLabel(
        for quotes: [Quote],
        preferredSession: ExtendedSession
    ) -> String {
        let cachedCount = quotes.filter { $0.availability == .cached }.count
        let staleCount = quotes.filter { $0.availability == .stale }.count
        if quotes.contains(where: { $0.availability == .cached && [.premarket, .postmarket].contains($0.sessionPhase) }) {
            return "（部分行情沿用本时段缓存）"
        }
        if cachedCount + staleCount > 0 {
            return staleCount > 0 ? "（沿用历史夜盘价，待更新）" : "（夜盘部分未更新，沿用上次报价）"
        }
        let phases = Set(quotes.map(\.sessionPhase).filter { $0 != .continuous })
        guard !phases.isEmpty else { return preferredSession.valuationLabel }
        if preferredSession == .overnight {
            if phases == Set([.overnight]) { return preferredSession.valuationLabel }
            return "（夜盘未更新，沿用最近报价）"
        }
        if phases == Set([.premarket]) || phases == Set([.postmarket]) {
            return "（非盘中交易报价核算）"
        }
        if phases == Set([.overnightClose]) {
            return "（最近夜盘收盘价核算，等待盘前报价）"
        }
        if phases == Set([.postmarketClose]) {
            return "（最新盘后收盘价核算）"
        }
        if phases == Set([.regularClose]) {
            return "（最新常规收盘价核算）"
        }
        if phases == Set([.regular]) {
            return "（最近常规盘中延迟报价核算）"
        }
        return "（按最近有效报价核算）"
    }

    static func sourceSummary(
        for quotes: [Quote],
        preferredSession: ExtendedSession
    ) -> String {
        let sources = Set(quotes.filter { $0.sessionPhase != .continuous }.map(\.source))
        if sources.count == 1, let source = sources.first {
            return source
        }
        if sources.contains(where: { $0.hasPrefix("百度股市通") }) {
            return sources.contains(where: { $0.hasPrefix("腾讯自选股") }) ? "百度股市通、腾讯自选股" : "百度股市通"
        }
        if sources.allSatisfy({ $0.hasPrefix("腾讯自选股") }) && !sources.isEmpty { return "腾讯自选股非盘中行情" }
        if sources.contains(where: { $0.hasPrefix("腾讯自选股") }) { return "腾讯自选股及历史行情" }
        return sources.isEmpty ? preferredSession.quoteSource : "TradingView非盘中延迟数据"
    }

    static func preferredCandidate(from candidates: [TradingViewQuoteCandidate]) -> Quote? {
        let primaryCandidates = candidates.filter(\.isPrimary)
        if primaryCandidates.count == 1 {
            return primaryCandidates[0].quote
        }
        guard primaryCandidates.isEmpty, candidates.count == 1 else {
            return nil
        }
        return candidates[0].quote
    }

    private static func sameTradingDay(_ lhs: Date, _ rhs: Date) -> Bool {
        USMarketCalendar.tradingDayKey(for: lhs) == USMarketCalendar.tradingDayKey(for: rhs)
    }

    private static func instrumentKind(
        type: String?,
        subtype: String?,
        isIndexFuture: Bool
    ) -> SecurityInstrumentKind {
        if isIndexFuture { return .index }
        if subtype?.lowercased() == "etf" { return .etf }
        switch type?.lowercased() {
        case "stock":
            return .stock
        case "fund":
            return .fund
        case "index":
            return .index
        case "bond":
            return .bond
        default:
            return .unknown
        }
    }

    private func quoteSource(for tradingViewSymbol: String, phase: QuoteSessionPhase) -> String {
        if Self.indexFuturesSymbols.contains(tradingViewSymbol.uppercased()) {
            return "TradingView股指期货延迟数据"
        }
        switch phase {
        case .overnight:
            return ExtendedSession.overnight.quoteSource
        case .overnightClose:
            return "TradingView夜盘收盘（BOATS）"
        case .premarket:
            return ExtendedSession.premarket.quoteSource
        case .postmarket:
            return ExtendedSession.postmarket.quoteSource
        case .postmarketClose:
            return ExtendedSession.delayed.quoteSource
        case .regular:
            return "TradingView常规盘中延迟数据"
        case .regularClose:
            return "TradingView常规收盘延迟数据"
        case .continuous:
            return "TradingView连续交易延迟数据"
        case .weekendPerp, .manual, .unknown:
            return "TradingView延迟数据"
        }
    }

    private func normalizeSymbol(_ symbol: String) -> String {
        switch symbol.uppercased() {
        case "DJI":
            return "DJI"
        case "IXIC":
            return "IXIC"
        case "SPX":
            return "SPX"
        case "NQ1!", "MNQ1!":
            return "IXIC"
        case "ES1!", "MES1!":
            return "SPX"
        case "YM1!", "MYM1!":
            return "DJI"
        default:
            return symbol.uppercased()
        }
    }

    private static func tradingViewRequests(for symbols: [String]) -> [TradingViewRequestGroup] {
        var america: Set<String> = []
        var futures: Set<String> = []

        for symbol in symbols {
            switch symbol.uppercased() {
            case "DJI":
                futures.insert("CBOT_MINI:YM1!")
            case "IXIC":
                futures.insert("CME_MINI:NQ1!")
            case "SPX":
                futures.insert("CME_MINI:ES1!")
            default:
                let normalized = TradingMarket.normalizedSymbol(symbol)
                if let primary = USSecurityIdentity.primaryTicker(for: normalized) {
                    america.insert(primary)
                    continue
                }
                america.insert("NASDAQ:\(normalized)")
                america.insert("NYSE:\(normalized)")
                america.insert("AMEX:\(normalized)")
            }
        }

        return [
            TradingViewRequestGroup(endpoint: "america", tickers: Array(america).sorted()),
            TradingViewRequestGroup(endpoint: "futures", tickers: Array(futures).sorted())
        ].filter { !$0.tickers.isEmpty }
    }

    private static let indexFuturesSymbols: Set<String> = [
        "CME_MINI:NQ1!",
        "CME_MINI:ES1!",
        "CBOT_MINI:YM1!"
    ]

    private static let columns = TradingViewColumn.allCases.map(\.rawValue)
    private static let columnIndices = Dictionary(
        uniqueKeysWithValues: TradingViewColumn.allCases.enumerated().map { ($0.element, $0.offset) }
    )
}

struct QuoteValues: Equatable {
    let price: Double
    let change: Double
    let changePct: Double
}

struct TradingViewSessionQuote: Equatable {
    let values: QuoteValues
    let sessionTime: Date
}

struct TradingViewQuoteSelection: Equatable {
    let values: QuoteValues
    let phase: QuoteSessionPhase
    let sourceTime: Date
}

struct TradingViewQuoteCandidate {
    let quote: Quote
    let isPrimary: Bool
}

private enum TradingViewColumn: String, CaseIterable {
    case name
    case description
    case close
    case change
    case changeAbs = "change_abs"
    case regularTime = "time"
    case premarketClose = "premarket_close"
    case premarketChange = "premarket_change"
    case premarketChangeAbs = "premarket_change_abs"
    case premarketTime = "premarket_time"
    case postmarketClose = "postmarket_close"
    case postmarketChange = "postmarket_change"
    case postmarketChangeAbs = "postmarket_change_abs"
    case postmarketTime = "postmarket_time"
    case updateMode = "update_mode"
    case isPrimary = "is_primary"
    case instrumentType = "type"
    case subtype
    case volume
}

private struct TradingViewScanRequest: Encodable {
    struct Symbols: Encodable {
        struct Query: Encodable {
            let types: [String]
        }

        let tickers: [String]
        let query: Query
    }

    let symbols: Symbols
    let columns: [String]
}

private struct TradingViewRequestGroup {
    let endpoint: String
    let tickers: [String]
}

private struct TradingViewScanResponse: Decodable {
    let data: [TradingViewScanRow]
}

private struct TradingViewScanRow: Decodable {
    let s: String
    let d: [TradingViewValue]
}

private enum TradingViewValue: Decodable {
    case string(String)
    case double(Double)
    case bool(Bool)
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else {
            self = .string((try? container.decode(String.self)) ?? "")
        }
    }

    var stringValue: String? {
        if case .string(let value) = self {
            return value
        }
        return nil
    }

    var doubleValue: Double? {
        if case .double(let value) = self {
            return value
        }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let value) = self {
            return value
        }
        return nil
    }
}
