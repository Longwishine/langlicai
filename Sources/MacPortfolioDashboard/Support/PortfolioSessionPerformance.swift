import Foundation

struct PortfolioSessionContribution: Identifiable {
    var id: String { code }
    let code: String
    let name: String
    let holding: Holding?
    let amount: Double?
}

struct PortfolioSessionPerformance {
    let rows: [PortfolioSessionContribution]
    let openingAssets: Double
    let hasData: Bool
    let missingExchangeRate: Bool

    var amount: Double { rows.compactMap(\.amount).reduce(0, +) }
    var percent: Double { openingAssets > 0 ? amount / openingAssets * 100 : 0 }
}

struct PortfolioQuoteWindow {
    let start: Date
    let end: Date

    func containsTrade(at date: Date) -> Bool {
        date > start && date <= end
    }

    static func selected(for market: TradingMarket, at now: Date, regularOnly: Bool) -> Self {
        guard market == .us else {
            let close = latestDomesticClose(for: market, at: now)
            let calendar = domesticCalendar(for: market)
            let today = calendar.startOfDay(for: now)
            if close < today && MarketTradingStatus.phase(for: market, at: now) != .closed {
                return Self(start: close, end: now)
            }
            return Self(start: latestDomesticClose(for: market, at: close.addingTimeInterval(-1)), end: close)
        }

        let close = USMarketCalendar.latestRegularClose(at: now)
        switch USMarketHours.session(at: now) {
        case .regular:
            return Self(start: close, end: now)
        case .premarket where !regularOnly:
            return Self(start: close, end: now)
        case .postmarket where !regularOnly, .overnight where !regularOnly:
            return Self(start: close, end: now)
        case .closed where !regularOnly:
            return Self(start: close, end: USMarketCalendar.latestPostmarketClose(at: now))
        default:
            return Self(start: USMarketCalendar.latestRegularClose(at: close.addingTimeInterval(-1)), end: close)
        }
    }

    static func quoted(_ quote: Quote, market: TradingMarket, now: Date) -> Self? {
        let reference = quote.sourceTime
        guard reference <= now else { return nil }
        let pricedThrough = min(quote.pricedThrough ?? reference, now)
        if market != .us {
            guard quote.changeBasis == .previousClose else { return nil }
            let calendar = domesticCalendar(for: market)
            let start = latestDomesticClose(for: market, at: calendar.startOfDay(for: reference))
            return Self(start: start, end: pricedThrough)
        }
        let calendar = USMarketCalendar.calendar
        if USMarketHours.session(at: now) == .regular,
           !calendar.isDate(reference, inSameDayAs: now) { return nil }
        switch quote.changeBasis {
        case .previousClose:
            let start = USMarketCalendar.latestRegularClose(at: calendar.startOfDay(for: reference))
            let end = quote.sessionPhase == .regularClose
                ? USMarketCalendar.latestRegularClose(at: now) : pricedThrough
            guard quote.sessionPhase != .regularClose || calendar.isDate(reference, inSameDayAs: end) else { return nil }
            return Self(start: start, end: end)
        case .regularClose:
            let start = USMarketCalendar.latestRegularClose(at: reference)
            let end: Date
            switch quote.sessionPhase {
            case .postmarketClose:
                end = USMarketCalendar.latestPostmarketClose(at: now)
                guard calendar.isDate(reference, inSameDayAs: end) else { return nil }
            case .overnightClose:
                let interval = USMarketCalendar.overnightInterval(containing: reference)
                    ?? USMarketCalendar.overnightInterval(containing: reference.addingTimeInterval(-1))
                end = min(interval?.end ?? pricedThrough, now)
            default:
                end = pricedThrough
            }
            return Self(start: start, end: end)
        case .postmarketClose, .manual, .unknown:
            return nil
        }
    }

    private static func domesticCalendar(for market: TradingMarket) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = MarketTradingStatus.timeZone(for: market)
        return calendar
    }

    private static func latestDomesticClose(for market: TradingMarket, at time: Date) -> Date {
        let calendar = domesticCalendar(for: market)
        var day = calendar.startOfDay(for: time)
        while true {
            if MarketTradingStatus.isTradingDay(for: market, at: day) {
                let minutes = MarketTradingStatus.regularCloseMinutes(for: market, on: day)
                let close = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)!
                if close <= time { return close }
            }
            day = calendar.date(byAdding: .day, value: -1, to: day)!
        }
    }
}

extension PortfolioViewModel {
    func soldSymbolsInSelectedWindows(at now: Date) -> [String] {
        let windows = performanceWindows(at: now)
        return transactions.compactMap { transaction in
            guard !transaction.isVoided, transaction.kind == .sell,
                  windows[transaction.market]?.containsTrade(at: transaction.date) == true else { return nil }
            return transaction.symbol
        }
    }

    func sessionPerformance() -> PortfolioSessionPerformance {
        let now = quoteRefreshNow()
        let weekend = weekendPerpInterval(at: now)
        let windows = performanceWindows(at: now)
        let active = transactions.filter { !$0.isVoided && $0.date <= now }
        let trades = Dictionary(grouping: active.filter { $0.kind == .buy || $0.kind == .sell }, by: \.symbol)
        let open = Dictionary(holdings.filter { $0.shares > 0 }.map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })
        let codes = Set(open.keys).union(soldSymbolsInSelectedWindows(at: now))
        var rows: [PortfolioSessionContribution] = []
        var earliestStartByCurrency: [Currency: Date] = [:]
        var openingAssets = 0.0
        var hasData = false
        var missingExchangeRate = false

        func convertToUSD(_ value: Double, currency: Currency) -> Double? {
            if value == 0 { return 0 }
            guard let rate = confirmedUSDRate(for: currency, at: now) else {
                missingExchangeRate = true
                return nil
            }
            let converted = value / rate
            return converted.isFinite ? converted : nil
        }

        for (currency, balance) in cashBalances {
            openingAssets += convertToUSD(balance, currency: currency) ?? 0
        }

        for code in codes.sorted() {
            let holding = open[code]
            let market = holding?.market ?? TradingMarket.inferred(from: code)
            guard let selected = windows[market] else { continue }
            let fills = trades[code] ?? []
            let name = holding?.name ?? fills.last(where: { !$0.name.isEmpty })?.name ?? code
            let currency = holding?.currency ?? market.currency
            let stockQuote = quotes[code]
            let perpQuote = weekend != nil && market == .us ? weekendPerpQuote(for: code, at: now) : nil
            let weekendReference = weekend != nil && market == .us ? weekendReferenceQuote(for: code, at: now) : nil
            let quote = weekend == nil ? stockQuote : perpQuote ?? weekendReference
            var window = selected
            var mark: Double?
            var baseline: Double?
            if weekend != nil {
                if market == .us {
                    baseline = weekendRegularSnapshot(for: code, at: now)?.price
                    mark = quote?.price
                }
                if let perpQuote {
                    let pricedThrough = min(perpQuote.pricedThrough ?? perpQuote.sourceTime, now)
                    window = PortfolioQuoteWindow(start: selected.start, end: pricedThrough)
                }
            } else if let quote, isLiveQuote(quote), quote.availability != .stale, quote.price.isFinite, quote.price > 0 {
                if let quoted = PortfolioQuoteWindow.quoted(quote, market: market, now: now), quoted.start <= quoted.end {
                    window = quoted
                    mark = quote.price
                    let openingPrice = quote.price - quote.change
                    if openingPrice.isFinite, openingPrice > 0 { baseline = openingPrice }
                } else if quote.changeBasis == .unknown, quote.sessionPhase == .regular,
                          quote.sourceTime > selected.start, quote.sourceTime <= selected.end {
                    let pricedThrough = min(quote.pricedThrough ?? quote.sourceTime, now)
                    window = PortfolioQuoteWindow(start: selected.start, end: pricedThrough)
                    mark = quote.price
                }
            }

            var openingShares = fills.isEmpty ? (holding?.shares ?? 0) : 0
            var shareChange = 0.0
            var netCost = 0.0
            var cashAdjustment = 0.0
            var hasWindowTrade = false
            var hasUnpricedTrade = false
            // A selected closing quote stays frozen. During a live window, an
            // execution later than the quote requires a fresh mark if shares remain.
            let frozen = quote.map { [.regularClose, .postmarketClose, .overnightClose].contains($0.sessionPhase) } ?? false
            let through = !frozen && window.start == selected.start ? max(window.end, selected.end) : window.end
            for trade in fills {
                let direction = trade.kind == .buy ? 1.0 : -1.0
                if trade.date <= window.start {
                    openingShares += direction * trade.shares
                } else {
                    let cost = direction * trade.amount
                    cashAdjustment += cost
                    if trade.date <= through {
                        hasWindowTrade = true
                        shareChange += direction * trade.shares
                        netCost += cost
                        hasUnpricedTrade = hasUnpricedTrade || trade.date > window.end
                    }
                }
            }

            let endingShares = openingShares + shareChange
            let needsOpeningMark = abs(openingShares) > 0.000001
            let needsEndingMark = abs(endingShares) > 0.000001
            guard holding != nil || hasWindowTrade else { continue }
            let amount: Double?
            let openingValue: Double
            let fallbackPrice = (weekend == nil ? nil : stockQuote?.regularSessionPrice) ?? holding?.price ?? 0
            let estimatedOpeningPrice = baseline ?? (fallbackPrice.isFinite && fallbackPrice > 0 ? fallbackPrice : 0)
            if weekend != nil, market != .us {
                amount = 0
                openingValue = openingShares * estimatedOpeningPrice
            } else if openingShares >= -0.000001, endingShares >= -0.000001,
               !needsOpeningMark || baseline != nil, !needsEndingMark || (mark != nil && !hasUnpricedTrade) {
                openingValue = openingShares * (baseline ?? 0)
                let endingValue = endingShares * (mark ?? 0)
                let priceChange = weekend == nil ? (quote?.change ?? 0) : (mark ?? 0) - (baseline ?? 0)
                let value = hasWindowTrade ? endingValue - openingValue - netCost : openingShares * priceChange
                amount = convertToUSD(value, currency: currency)
            } else {
                amount = nil
                openingValue = openingShares * estimatedOpeningPrice
            }
            openingAssets += convertToUSD(openingValue + cashAdjustment, currency: currency) ?? 0
            if amount != nil, weekend == nil || market == .us { hasData = true }
            let previousStart = earliestStartByCurrency[currency] ?? window.start
            earliestStartByCurrency[currency] = min(previousStart, window.start)
            rows.append(PortfolioSessionContribution(code: code, name: name, holding: holding, amount: amount))
        }

        for trade in active where trade.kind == .deposit || trade.kind == .withdrawal {
            let market: TradingMarket = switch trade.currency {
            case .usd: .us
            case .cny: .chinaA
            case .hkd: .hongKong
            }
            guard let start = earliestStartByCurrency[trade.currency] ?? windows[market]?.start, trade.date > start else { continue }
            let flow = trade.kind == .deposit ? trade.amount : -trade.amount
            openingAssets -= convertToUSD(flow, currency: trade.currency) ?? 0
        }
        if hasData, confirmedUSDRate(for: currency, at: now) == nil { missingExchangeRate = true }
        return PortfolioSessionPerformance(rows: rows, openingAssets: openingAssets,
                                           hasData: hasData && !missingExchangeRate && openingAssets.isFinite,
                                           missingExchangeRate: missingExchangeRate)
    }

    private func performanceWindows(at now: Date) -> [TradingMarket: PortfolioQuoteWindow] {
        let weekend = weekendPerpInterval(at: now).map {
            PortfolioQuoteWindow(start: USMarketCalendar.latestRegularClose(at: $0.start), end: now)
        }
        return Dictionary(uniqueKeysWithValues: TradingMarket.allCases.map { market in
            let window = weekend ?? PortfolioQuoteWindow.selected(for: market, at: now, regularOnly: quoteDataSourceMode == .tencentOnly)
            return (market, window)
        })
    }
}
