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
        var openingAssets = Decimal.zero
        var hasData = false
        var missingExchangeRate = false

        func convertToUSD(_ value: Decimal, currency: Currency) -> Decimal? {
            if value == .zero { return .zero }
            guard PortfolioDecimal.isFinite(value) else { return nil }
            guard let rate = confirmedUSDRate(for: currency, at: now) else {
                missingExchangeRate = true
                return nil
            }
            guard let preciseRate = PortfolioDecimal.fromDouble(rate), preciseRate > .zero else { return nil }
            let converted = value / preciseRate
            return PortfolioDecimal.isFinite(converted) ? converted : nil
        }

        func convertToUSD(_ value: Double, currency: Currency) -> Decimal? {
            guard let preciseValue = PortfolioDecimal.fromDouble(value) else { return nil }
            return convertToUSD(preciseValue, currency: currency)
        }

        func convertedDoubleToUSD(_ value: Decimal, currency: Currency) -> Double? {
            convertToUSD(value, currency: currency).map { PortfolioDecimal.double($0) }
        }

        for (currency, balance) in cashBalances {
            openingAssets += convertToUSD(balance, currency: currency) ?? .zero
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
            var baseline: Decimal?
            if weekend != nil {
                if market == .us {
                    baseline = weekendRegularSnapshot(for: code, at: now).flatMap { PortfolioDecimal.fromDouble($0.price) }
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
                    if let price = PortfolioDecimal.fromDouble(quote.price),
                       let change = PortfolioDecimal.fromDouble(quote.change) {
                        let openingPrice = price - change
                        if PortfolioDecimal.isFinite(openingPrice), openingPrice > .zero { baseline = openingPrice }
                    }
                } else if quote.changeBasis == .unknown, quote.sessionPhase == .regular,
                          quote.sourceTime > selected.start, quote.sourceTime <= selected.end {
                    let pricedThrough = min(quote.pricedThrough ?? quote.sourceTime, now)
                    window = PortfolioQuoteWindow(start: selected.start, end: pricedThrough)
                    mark = quote.price
                }
            }

            let epsilon = PortfolioDecimal.parse("0.000001")!
            var openingShares = fills.isEmpty
                ? (holding.flatMap { PortfolioDecimal.fromDouble($0.shares) } ?? .zero)
                : Decimal.zero
            var shareChange = Decimal.zero
            var netCost = Decimal.zero
            var cashAdjustment = Decimal.zero
            var hasWindowTrade = false
            var hasUnpricedTrade = false
            // A selected closing quote stays frozen. During a live window, an
            // execution later than the quote requires a fresh mark if shares remain.
            let frozen = quote.map { [.regularClose, .postmarketClose, .overnightClose].contains($0.sessionPhase) } ?? false
            let through = !frozen && window.start == selected.start ? max(window.end, selected.end) : window.end
            for trade in fills {
                let direction = trade.kind == .buy ? Decimal(1) : Decimal(-1)
                let preciseShares = trade.preciseShares
                let preciseAmount = trade.preciseAmount
                guard PortfolioDecimal.isFinite(preciseShares), PortfolioDecimal.isFinite(preciseAmount) else { continue }
                if trade.date <= window.start {
                    openingShares += direction * preciseShares
                } else {
                    let cost = direction * preciseAmount
                    cashAdjustment += cost
                    if trade.date <= through {
                        hasWindowTrade = true
                        shareChange += direction * preciseShares
                        netCost += cost
                        hasUnpricedTrade = hasUnpricedTrade || trade.date > window.end
                    }
                }
            }

            let endingShares = openingShares + shareChange
            let needsOpeningMark = openingShares > epsilon || openingShares < -epsilon
            let needsEndingMark = endingShares > epsilon || endingShares < -epsilon
            guard holding != nil || hasWindowTrade else { continue }
            let amount: Double?
            let openingValue: Decimal
            let fallbackPrice = (weekend == nil ? nil : stockQuote?.regularSessionPrice) ?? holding?.price ?? 0
            let estimatedOpeningPrice = baseline ?? PortfolioDecimal.fromDouble(
                fallbackPrice.isFinite && fallbackPrice > 0 ? fallbackPrice : 0
            ) ?? .zero
            let preciseMark = mark.flatMap(PortfolioDecimal.fromDouble)
            if weekend != nil, market != .us {
                amount = 0
                openingValue = openingShares * estimatedOpeningPrice
            } else if openingShares >= -epsilon, endingShares >= -epsilon,
               !needsOpeningMark || baseline != nil, !needsEndingMark || (preciseMark != nil && !hasUnpricedTrade) {
                openingValue = openingShares * (baseline ?? .zero)
                let endingValue = endingShares * (preciseMark ?? .zero)
                let priceChange = weekend == nil
                    ? (quote.flatMap { PortfolioDecimal.fromDouble($0.change) } ?? .zero)
                    : (preciseMark ?? .zero) - (baseline ?? .zero)
                let value = hasWindowTrade ? endingValue - openingValue - netCost : openingShares * priceChange
                amount = convertedDoubleToUSD(value, currency: currency)
            } else {
                amount = nil
                openingValue = openingShares * estimatedOpeningPrice
            }
            openingAssets += convertToUSD(openingValue + cashAdjustment, currency: currency) ?? .zero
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
            let flow = trade.kind == .deposit ? trade.preciseAmount : -trade.preciseAmount
            openingAssets -= convertToUSD(flow, currency: trade.currency) ?? .zero
        }
        if hasData, confirmedUSDRate(for: currency, at: now) == nil { missingExchangeRate = true }
        return PortfolioSessionPerformance(rows: rows, openingAssets: PortfolioDecimal.double(openingAssets),
                                           hasData: hasData && !missingExchangeRate && PortfolioDecimal.isFinite(openingAssets),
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
