import Foundation

enum PortfolioWeightedHistory {
    struct Position: Hashable, Sendable {
        let symbol: String
        let market: TradingMarket
        let vendor: String?
        let dollarShares: Double
    }

    struct Input: Hashable, Sendable {
        let positions: [Position]
        let cash: Double

        var primaryMarket: TradingMarket {
            let markets = Set(positions.map(\.market))
            if markets.contains(.us) { return .us }
            return markets.contains(.hongKong) ? .hongKong : .chinaA
        }

        var calendarMarket: TradingMarket {
            let markets = Set(positions.map(\.market))
            if markets.contains(.chinaA) { return .chinaA }
            return markets.contains(.hongKong) ? .hongKong : .us
        }
    }

    struct Projection: Hashable, Sendable {
        let input: Input
        let displayRate: Double
        let costBasis: Double?
    }

    static func fetch(_ input: Input, period: AssetTrendInterval) async throws -> [AssetTrendCandle] {
        guard !input.positions.isEmpty, input.cash.isFinite,
              input.positions.allSatisfy({ $0.dollarShares.isFinite && $0.dollarShares > 0 }) else { return [] }
        let series = try await withThrowingTaskGroup(
            of: (Position, [MarketCandleHistoryService.Candle]).self,
            returning: [Position: [MarketCandleHistoryService.Candle]].self
        ) { group in
            var pending = input.positions.makeIterator()
            for _ in 0..<4 {
                guard let position = pending.next() else { break }
                group.addTask { (position, try await load(position, period: period)) }
            }

            var result: [Position: [MarketCandleHistoryService.Candle]] = [:]
            for try await (position, candles) in group {
                try Task.checkCancellation()
                guard !candles.isEmpty else {
                    group.cancelAll()
                    return [:]
                }
                result[position] = candles
                if let next = pending.next() { group.addTask { (next, try await load(next, period: period)) } }
            }
            return result
        }
        guard series.count == input.positions.count else { return [] }
        return combine(input, period: period, series: series)
    }

    static func combine(
        _ input: Input, period: AssetTrendInterval,
        series: [Position: [MarketCandleHistoryService.Candle]]
    ) -> [AssetTrendCandle] {
        let markets = Set(input.positions.map(\.market))
        let primary = input.primaryMarket
        var calendar = Calendar(identifier: .gregorian)
        // K-line dates are exchange-local midnights. Grouping an Asian midnight in
        // New York would assign its bar to the previous date, week, or month.
        calendar.timeZone = MarketTradingStatus.timeZone(for: period.usesCalendarWindow ? input.calendarMarket : primary)
        var indexed: [Position: [Date: MarketCandleHistoryService.Candle]] = [:]
        var dates = Set<Date>()
        for position in input.positions {
            guard let bars = series[position], !bars.isEmpty else { return [] }
            var values: [Date: MarketCandleHistoryService.Candle] = [:]
            for candle in bars.sorted(by: { $0.date < $1.date }) {
                let key: Date
                switch period {
                case .day: key = calendar.startOfDay(for: candle.date)
                case .week: key = AssetTrendInterval.weekStart(for: candle.date, calendar: calendar)
                case .month: key = calendar.dateInterval(of: .month, for: candle.date)?.start ?? candle.date
                default:
                    let minutes = floor(candle.date.timeIntervalSince1970 / 60)
                    key = Date(timeIntervalSince1970: minutes * 60)
                    guard TencentMinuteHistoryService.isVerifiedRegularMinute(key, market: position.market) else { continue }
                }
                values[key] = candle
                dates.insert(key)
            }
            guard !values.isEmpty else { return [] }
            indexed[position] = values
        }
        var keys = dates.sorted()
        if period.usesCalendarWindow {
            keys = Array(keys.suffix(60))
        } else if markets.count > 1 {
            keys = keys.filter { TencentMinuteHistoryService.isVerifiedRegularMinute($0, market: primary) }
        }
        guard !keys.isEmpty else { return [] }
        if period.usesSessionWindow {
            let count = period == .fiveDays ? 5 : 1
            let dates = Set(keys.map { calendar.startOfDay(for: $0) }).sorted()
            let visible = Set(dates.suffix(count))
            keys = keys.filter { visible.contains(calendar.startOfDay(for: $0)) }
        }

        let ordered = indexed.mapValues { $0.keys.sorted() }
        var cursors: [Position: Int] = [:]
        var rows: [AssetTrendCandle] = []
        for stamp in keys {
            var open = input.cash
            var high = input.cash
            var low = input.cash
            var close = input.cash
            for position in input.positions {
                guard let times = ordered[position] else { return [] }
                var offset = cursors[position, default: 0]
                while offset + 1 < times.count && times[offset + 1] <= stamp { offset += 1 }
                cursors[position] = offset
                guard let value = indexed[position]?[times[offset]] else { return [] }
                open += value.open * position.dollarShares
                high += value.high * position.dollarShares
                low += value.low * position.dollarShares
                close += value.close * position.dollarShares
            }
            guard [open, high, low, close].allSatisfy(\.isFinite) else { return [] }
            rows.append(AssetTrendCandle(
                start: stamp, end: stamp.addingTimeInterval(period.usesCalendarWindow ? period.chartSlotDisplayDuration : 60),
                open: open, high: max(high, open, close), low: min(low, open, close),
                close: close, sampleCount: input.positions.count
            ))
        }
        return rows
    }

    private static func load(_ position: Position, period: AssetTrendInterval) async throws -> [MarketCandleHistoryService.Candle] {
        let calendarPeriod: MarketChartPeriod? = switch period {
        case .day: .day
        case .week: .week
        case .month: .month
        default: nil
        }
        if let calendarPeriod {
            let history = try await MarketCandleHistoryService.shared.fetch(
                subject: .stock(position.symbol, vendor: position.vendor), period: calendarPeriod
            )
            return history.candles
        }

        let history = await ChartMinuteHistoryService.shared.fetch(position.symbol, days: period == .fiveDays ? 5 : 1)
        return history.points.map {
            MarketCandleHistoryService.Candle(date: $0.timestamp, open: $0.price, high: $0.price, low: $0.price, close: $0.price)
        }
    }
}
