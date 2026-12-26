import Foundation

struct TencentMinutePricePoint: Hashable, Sendable {
    let symbol: String
    let market: TradingMarket
    let timestamp: Date
    let price: Double
}

enum TencentMinuteHistoryError: LocalizedError {
    case unsupportedMarket(String)
    case invalidResponse(String)
    case emptyHistory(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedMarket(let symbol):
            return "\(symbol) 暂不支持腾讯分钟回填"
        case .invalidResponse(let symbol):
            return "\(symbol) 的腾讯分钟数据格式无效"
        case .emptyHistory(let symbol):
            return "\(symbol) 没有返回可用的常规交易分钟数据"
        }
    }
}

struct TencentMinuteHistoryService: Sendable {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetch(symbols: [String]) async throws -> [String: [TencentMinutePricePoint]] {
        let normalizedSymbols = Array(Set(symbols.map(TradingMarket.normalizedSymbol))).sorted()
        guard !normalizedSymbols.isEmpty else { return [:] }

        return try await withThrowingTaskGroup(
            of: (String, [TencentMinutePricePoint]).self,
            returning: [String: [TencentMinutePricePoint]].self
        ) { group in
            for symbol in normalizedSymbols {
                group.addTask {
                    (symbol, try await fetch(symbol: symbol))
                }
            }

            var result: [String: [TencentMinutePricePoint]] = [:]
            for try await (symbol, points) in group {
                result[symbol] = points
            }
            return result
        }
    }

    func fetch(symbol: String, allowsHongKong: Bool = false) async throws -> [TencentMinutePricePoint] {
        let normalized = TradingMarket.normalizedSymbol(symbol)
        let market = TradingMarket.inferred(from: normalized)
        guard market != .hongKong || allowsHongKong else {
            throw TencentMinuteHistoryError.unsupportedMarket(normalized)
        }

        let vendorCode = TencentQuoteService.tencentCode(for: normalized)
        let path = market == .us ? "dayus/query" : "day/query"
        var components = URLComponents(
            string: "https://proxy.finance.qq.com/ifzqgtimg/appstock/app/\(path)"
        )!
        components.queryItems = [URLQueryItem(name: "code", value: vendorCode)]
        guard let url = components.url else {
            throw TencentMinuteHistoryError.invalidResponse(normalized)
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let points = try Self.parseResponse(
            data,
            symbol: normalized,
            vendorCode: vendorCode,
            market: market
        )
        guard !points.isEmpty else {
            throw TencentMinuteHistoryError.emptyHistory(normalized)
        }
        return points
    }

    static func parseResponse(
        _ data: Data,
        symbol: String,
        vendorCode: String,
        market: TradingMarket
    ) throws -> [TencentMinutePricePoint] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["code"] as? NSNumber)?.intValue == 0,
              let dataObject = root["data"] as? [String: Any],
              let payload = dataObject[vendorCode] as? [String: Any],
              let days = payload["data"] as? [[String: Any]] else {
            throw TencentMinuteHistoryError.invalidResponse(symbol)
        }

        var byMinute: [Int64: TencentMinutePricePoint] = [:]
        for day in days {
            guard let dateText = day["date"] as? String,
                  let lines = day["data"] as? [String] else { continue }
            for line in lines {
                let fields = line.split(whereSeparator: \.isWhitespace)
                guard fields.count >= 2,
                      let timestamp = minuteDate(
                        dateText: dateText,
                        timeText: String(fields[0]),
                        market: market
                      ),
                      isVerifiedRegularMinute(timestamp, market: market),
                      let price = Double(fields[1]),
                      price.isFinite,
                      price > 0 else { continue }
                let point = TencentMinutePricePoint(
                    symbol: symbol,
                    market: market,
                    timestamp: timestamp,
                    price: price
                )
                byMinute[AssetTrendSampleMerger.minuteKey(for: timestamp)] = point
            }
        }
        return byMinute.values.sorted { $0.timestamp < $1.timestamp }
    }

    private static func minuteDate(
        dateText: String,
        timeText: String,
        market: TradingMarket
    ) -> Date? {
        guard dateText.count == 8,
              timeText.count == 4,
              let year = Int(dateText.prefix(4)),
              let month = Int(dateText.dropFirst(4).prefix(2)),
              let day = Int(dateText.suffix(2)),
              let hour = Int(timeText.prefix(2)),
              let minute = Int(timeText.suffix(2)) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = MarketTradingStatus.timeZone(for: market)
        return calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        ))
    }

    private static func isVerifiedRegularMinute(_ date: Date, market: TradingMarket) -> Bool {
        if MarketTradingStatus.phase(for: market, at: date) == .regular { return true }
        switch market {
        case .us:
            return USMarketCalendar.isTradingDay(date)
                && USMarketCalendar.minutesSinceStartOfDay(date) == USMarketCalendar.regularCloseMinutes(on: date)
        case .chinaA:
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = MarketTradingStatus.timeZone(for: .chinaA)
            let components = calendar.dateComponents([.hour, .minute], from: date)
            let minutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)
            return MarketTradingStatus.isTradingDay(for: .chinaA, at: date)
                && (minutes == 11 * 60 + 30 || minutes == 15 * 60)
        case .hongKong:
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = MarketTradingStatus.timeZone(for: .hongKong)
            let components = calendar.dateComponents([.hour, .minute], from: date)
            let minutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)
            return MarketTradingStatus.isTradingDay(for: .hongKong, at: date) && (minutes == 720 || minutes == 960)
        }
    }
}

struct AssetTrendBackfillPosition: Hashable, Sendable {
    let symbol: String
    let shares: Double
    let market: TradingMarket
    let currency: Currency
}

struct AssetTrendBackfillRates: Hashable, Sendable {
    let usdCny: Double
    let usdHkd: Double

    func valueInBaseCurrency(_ value: Double, currency: Currency) -> Double? {
        guard value.isFinite else { return nil }
        switch currency {
        case .usd:
            return value
        case .cny:
            guard usdCny.isFinite, usdCny > 0 else { return nil }
            return value / usdCny
        case .hkd:
            guard usdHkd.isFinite, usdHkd > 0 else { return nil }
            return value / usdHkd
        }
    }

    func totalInBaseCurrency(_ balances: [Currency: Double]) -> Double? {
        var total = 0.0
        for (currency, balance) in balances {
            guard let converted = valueInBaseCurrency(balance, currency: currency) else {
                return nil
            }
            total += converted
        }
        return total.isFinite ? total : nil
    }
}

struct AssetTrendBackfillBuildResult: Sendable {
    let samples: [AssetTrendSample]
    let candidateMinuteCount: Int
    let skippedForLiveDataCount: Int
    let skippedForIncompletePricesCount: Int
}

enum AssetTrendMinuteBackfillEngine {
    static let maximumBackfillLookback: TimeInterval = 5 * 60 * 60
    private static let maximumClosedMarketCarryInterval: TimeInterval = 7 * 24 * 60 * 60

    static func build(
        existing: [AssetTrendSample],
        inactiveFrom _: Date,
        resumedAt: Date,
        positions: [AssetTrendBackfillPosition],
        cashInBaseCurrency: Double,
        rates: AssetTrendBackfillRates,
        histories: [String: [TencentMinutePricePoint]],
        sessionScope: AssetTrendSessionScope
    ) -> AssetTrendBackfillBuildResult {
        let start = firstEligibleMinute(
            atOrAfter: resumedAt.addingTimeInterval(-maximumBackfillLookback)
        )
        let end = AssetTrendSampleMerger.minuteStart(for: resumedAt)
        guard start < end,
              cashInBaseCurrency.isFinite,
              positions.allSatisfy({ $0.shares.isFinite && $0.shares > 0 }),
              positions.allSatisfy({ histories[$0.symbol]?.isEmpty == false }) else {
            return AssetTrendBackfillBuildResult(
                samples: [],
                candidateMinuteCount: 0,
                skippedForLiveDataCount: 0,
                skippedForIncompletePricesCount: 0
            )
        }

        let lookups = Dictionary(uniqueKeysWithValues: positions.compactMap { position in
            histories[position.symbol].map { (position.symbol, MinuteSeriesLookup(points: $0)) }
        })
        let existingLiveMinutes = Set(existing.lazy
            .filter { !$0.isSynthetic }
            .map { AssetTrendSampleMerger.minuteKey(for: $0.timestamp) })
        let candidateKeys = Set(histories.values
            .joined()
            .lazy
            .filter { $0.timestamp >= start && $0.timestamp < end && sessionScope.contains($0.timestamp) }
            .map { AssetTrendSampleMerger.minuteKey(for: $0.timestamp) })
        let orderedKeys = candidateKeys.sorted()

        var samples: [AssetTrendSample] = []
        samples.reserveCapacity(orderedKeys.count)
        var skippedForLiveDataCount = 0
        var skippedForIncompletePricesCount = 0

        for key in orderedKeys {
            if existingLiveMinutes.contains(key) {
                skippedForLiveDataCount += 1
                continue
            }
            let timestamp = AssetTrendSampleMerger.date(forMinuteKey: key)
            var total = cashInBaseCurrency
            var isComplete = true

            for position in positions {
                guard let lookup = lookups[position.symbol],
                      let price = lookup.price(
                        at: timestamp,
                        market: position.market,
                        maximumCarryInterval: maximumClosedMarketCarryInterval
                      ),
                      let marketValue = rates.valueInBaseCurrency(
                        price * position.shares,
                        currency: position.currency
                      ) else {
                    isComplete = false
                    break
                }
                total += marketValue
            }

            guard isComplete, total.isFinite else {
                skippedForIncompletePricesCount += 1
                continue
            }
            samples.append(AssetTrendSample(
                timestamp: timestamp,
                totalAssets: total,
                source: .tencentMinuteBackfill
            ))
        }

        return AssetTrendBackfillBuildResult(
            samples: samples,
            candidateMinuteCount: orderedKeys.count,
            skippedForLiveDataCount: skippedForLiveDataCount,
            skippedForIncompletePricesCount: skippedForIncompletePricesCount
        )
    }

    private static func firstEligibleMinute(atOrAfter date: Date) -> Date {
        let minuteStart = AssetTrendSampleMerger.minuteStart(for: date)
        if abs(date.timeIntervalSince(minuteStart)) < 0.001 {
            return minuteStart
        }
        return minuteStart.addingTimeInterval(60)
    }
}

private struct MinuteSeriesLookup {
    private let exactPrices: [Int64: Double]
    private let orderedPoints: [TencentMinutePricePoint]

    init(points: [TencentMinutePricePoint]) {
        orderedPoints = points.sorted { $0.timestamp < $1.timestamp }
        exactPrices = Dictionary(
            orderedPoints.map { (AssetTrendSampleMerger.minuteKey(for: $0.timestamp), $0.price) },
            uniquingKeysWith: { _, latest in latest }
        )
    }

    func price(
        at timestamp: Date,
        market: TradingMarket,
        maximumCarryInterval: TimeInterval
    ) -> Double? {
        let key = AssetTrendSampleMerger.minuteKey(for: timestamp)
        if let exact = exactPrices[key] { return exact }

        // While this security's market is trading we never invent an interpolated
        // price. Carry-forward is allowed only while that market is closed, so a
        // mixed A/US portfolio can value the closed side at its latest verified close.
        guard MarketTradingStatus.phase(for: market, at: timestamp) != .regular,
              let previous = latestPoint(atOrBefore: timestamp),
              timestamp.timeIntervalSince(previous.timestamp) <= maximumCarryInterval else {
            return nil
        }
        return previous.price
    }

    private func latestPoint(atOrBefore timestamp: Date) -> TencentMinutePricePoint? {
        var lower = 0
        var upper = orderedPoints.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if orderedPoints[middle].timestamp <= timestamp {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        guard lower > 0 else { return nil }
        return orderedPoints[lower - 1]
    }
}

enum AssetTrendSampleMerger {
    static func minuteKey(for date: Date) -> Int64 {
        Int64(floor(date.timeIntervalSince1970 / 60))
    }

    static func date(forMinuteKey key: Int64) -> Date {
        Date(timeIntervalSince1970: TimeInterval(key) * 60)
    }

    static func minuteStart(for date: Date) -> Date {
        self.date(forMinuteKey: minuteKey(for: date))
    }

    static func merging(
        existing: [AssetTrendSample],
        incoming: [AssetTrendSample]
    ) -> [AssetTrendSample] {
        normalized(existing + incoming)
    }

    static func normalized(_ samples: [AssetTrendSample]) -> [AssetTrendSample] {
        let indexed = samples.enumerated().filter { $0.element.totalAssets.isFinite }
        let groups = Dictionary(grouping: indexed) {
            minuteKey(for: $0.element.timestamp)
        }

        var result: [AssetTrendSample] = []
        result.reserveCapacity(indexed.count)
        for key in groups.keys.sorted() {
            guard let group = groups[key] else { continue }
            let live = group.filter { !$0.element.isSynthetic }
            let candidates: [(offset: Int, element: AssetTrendSample)]
            if live.isEmpty {
                guard let latestSynthetic = group.max(by: { $0.offset < $1.offset }) else { continue }
                candidates = [latestSynthetic]
            } else {
                candidates = live
            }

            let ordered = candidates.sorted {
                if $0.element.timestamp != $1.element.timestamp {
                    return $0.element.timestamp < $1.element.timestamp
                }
                return $0.offset < $1.offset
            }
            for item in ordered {
                if let last = result.last,
                   minuteKey(for: last.timestamp) == key,
                   abs(item.element.timestamp.timeIntervalSince(last.timestamp)) < 0.35 {
                    result[result.count - 1] = item.element
                } else {
                    result.append(item.element)
                }
            }
        }
        return result
    }
}
