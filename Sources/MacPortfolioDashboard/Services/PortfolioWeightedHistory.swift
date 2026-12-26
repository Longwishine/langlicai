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
        let scope = AssetTrendSessionScope(markets: markets)
        let calendar = scope.calendar
        let primary: TradingMarket = markets.contains(.us) ? .us : markets.contains(.hongKong) ? .hongKong : .chinaA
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
                    guard MarketTradingStatus.phase(for: position.market, at: key) == .regular else { continue }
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
            keys = keys.filter { MarketTradingStatus.phase(for: primary, at: $0) == .regular }
        }
        guard let latest = keys.last else { return [] }
        let window: Double
        switch period {
        case .fiveSeconds: window = 300
        case .oneMinute: window = 3_600
        default: window = .infinity
        }
        if window.isFinite { keys = keys.filter { latest.timeIntervalSince($0) <= window } }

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
                start: stamp, end: stamp.addingTimeInterval(period.chartSlotDisplayDuration),
                open: open, high: max(high, open, close), low: min(low, open, close),
                close: close, sampleCount: input.positions.count
            ))
        }
        if period == .fiveDays { return aggregateHalfHours(rows) }
        return rows
    }

    private static func aggregateHalfHours(_ rows: [AssetTrendCandle]) -> [AssetTrendCandle] {
        var bucket: Date?
        var result: [AssetTrendCandle] = []
        for row in rows {
            let start = Date(timeIntervalSince1970: floor(row.start.timeIntervalSince1970 / 1_800) * 1_800)
            if bucket == start, let prior = result.popLast() {
                result.append(AssetTrendCandle(
                    start: start, end: row.end, open: prior.open, high: max(prior.high, row.high),
                    low: min(prior.low, row.low), close: row.close, sampleCount: prior.sampleCount + row.sampleCount
                ))
            } else {
                bucket = start
                result.append(AssetTrendCandle(
                    start: start, end: row.end, open: row.open, high: row.high, low: row.low,
                    close: row.close, sampleCount: row.sampleCount
                ))
            }
        }
        return result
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
