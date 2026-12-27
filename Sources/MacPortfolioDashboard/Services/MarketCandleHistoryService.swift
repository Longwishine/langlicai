import Foundation

enum MarketChartPeriod: String, CaseIterable, Hashable, Sendable {
    case today, five, day, week, month, season, year, m1, m5, m15, m30, m60, m120

    var title: String {
        switch self {
        case .today: "分时"
        case .five: "五日"
        case .day: "日K"
        case .week: "周K"
        case .month: "月K"
        case .season: "季K"
        case .year: "年K"
        case .m1: "1分"
        case .m5: "5分"
        case .m15: "15分"
        case .m30: "30分"
        case .m60: "60分"
        case .m120: "120分"
        }
    }

    var isLine: Bool { self == .today || self == .five }
    var isMinute: Bool { rawValue.hasPrefix("m") && self != .month }

    static func options(market: TradingMarket?) -> [Self] {
        allCases.filter { period in
            if period.isMinute { return market == .chinaA }
            if period == .season || period == .year { return market == .us }
            return true
        }
    }

    var yahooQuery: (range: String, interval: String)? {
        switch self {
        case .day: ("1y", "1d")
        case .week: ("5y", "1wk")
        case .month: ("10y", "1mo")
        default: nil
        }
    }
}

actor MarketCandleHistoryService {
    static let shared = MarketCandleHistoryService()

    enum Subject: Hashable, Sendable {
        case stock(String, vendor: String?)
        case index(String)

        var market: TradingMarket? {
            switch self {
            case .stock(let symbol, _): TradingMarket.inferred(from: symbol)
            case .index(let code): IndexMinuteHistoryService.tencentIndex(code)?.0
            }
        }
    }

    struct Candle: Identifiable, Sendable {
        let date: Date
        let open: Double
        let high: Double
        let low: Double
        let close: Double

        var id: Date { date }
        var isValid: Bool {
            low.isFinite && high.isFinite && low > 0 && low <= high &&
                open.isFinite && close.isFinite && (low...high).contains(open) && (low...high).contains(close)
        }
    }

    struct Series: Sendable {
        let candles: [Candle]
        let source: String
        let adjusted: Bool
    }

    private struct Key: Hashable {
        let subject: Subject
        let period: MarketChartPeriod
    }

    private var cache: [Key: (Date, Series)] = [:]

    func fetch(subject: Subject, period: MarketChartPeriod) async throws -> Series {
        let key = Key(subject: subject, period: period)
        if let (date, history) = cache[key], Date().timeIntervalSince(date) < 45 { return history }
        let feed: MarketFeed = if case .index = subject { .indexChart } else { .kline }
        let history = try await MarketFeedActivity.track(
            feed, hasData: { !$0.candles.isEmpty }, sourceTime: { $0.candles.last?.date }
        ) {
            try await Self.load(subject: subject, period: period)
        }
        if !history.candles.isEmpty {
            if cache.count >= 150, let oldest = cache.min(by: { $0.value.0 < $1.value.0 }) {
                cache.removeValue(forKey: oldest.key)
            }
            cache[key] = (Date(), history)
        }
        return history
    }

    private static func load(subject: Subject, period: MarketChartPeriod) async throws -> Series {
        guard !period.isLine, MarketChartPeriod.options(market: subject.market).contains(period) else { throw URLError(.unsupportedURL) }
        if case .index(let code) = subject, let yahoo = IndexMinuteHistoryService.yahooSymbols[code],
           let query = period.yahooQuery {
            var url = URLComponents(string: "https://query1.finance.yahoo.com/v8/finance/chart")!
            url.path += "/" + yahoo
            url.queryItems = [URLQueryItem(name: "range", value: query.range), URLQueryItem(name: "interval", value: query.interval)]
            let data = try await request(url.url)
            return try parseYahoo(data, symbol: yahoo, interval: query.interval, now: .now)
        }

        let market: TradingMarket
        let isIndex: Bool
        let code: String
        switch subject {
        case .stock(let symbol, let vendor):
            guard symbol.range(of: #"^[A-Z0-9][A-Z0-9.-]{0,19}$"#, options: .regularExpression) != nil
            else { throw URLError(.badURL) }
            market = TradingMarket.inferred(from: symbol)
            isIndex = false
            if market == .us {
                let hint = validUSVendor(vendor, symbol: symbol)
                if let hint {
                    code = "us" + hint
                } else {
                    let quotes = try await TencentQuoteService().fetch(symbols: [symbol])
                    try Task.checkCancellation()
                    let rawCode = quotes.first(where: { $0.symbol == symbol })?.vendorSymbol
                    guard let verified = validUSVendor(rawCode, symbol: symbol) else {
                        throw URLError(.cannotParseResponse)
                    }
                    code = "us" + verified
                }
            } else {
                code = TencentQuoteService.tencentCode(for: symbol)
            }
        case .index(let index):
            guard let (venue, _, vendor) = IndexMinuteHistoryService.tencentIndex(index) else { throw URLError(.badURL) }
            market = venue
            isIndex = true
            code = vendor
        }

        try Task.checkCancellation()
        var url: URLComponents
        let query: String
        if period.isMinute {
            url = URLComponents(string: "https://ifzq.gtimg.cn/appstock/app/kline/mkline")!
            query = "\(code),\(period.rawValue),,120"
        } else {
            let path = isIndex ? "kline/kline" : market == .us ? "usfqkline/get" : "fqkline/get"
            url = URLComponents(string: "https://web.ifzq.gtimg.cn/appstock/app/\(path)")!
            query = "\(code),\(period.rawValue),,,120" + (isIndex ? "" : ",qfq")
        }
        url.queryItems = [URLQueryItem(name: "param", value: query)]
        let data = try await request(url.url)
        return try parseTencent(data, code: code, market: market, period: period, now: .now)
    }

    static func validUSVendor(_ vendor: String?, symbol: String) -> String? {
        guard let vendor, ["OQ", "N", "AM"].contains(where: { vendor == "\(symbol).\($0)" }) else { return nil }
        return vendor
    }

    static func parseTencent(_ data: Data, code: String, market: TradingMarket, period: MarketChartPeriod, now: Date) throws -> Series {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["code"] as? Int == 0, let payload = root["data"] as? [String: Any],
              let record = payload[code] as? [String: Any] else { throw URLError(.cannotParseResponse) }
        let adjusted = record["qfq" + period.rawValue] as? [[Any]]
        let rows = adjusted ?? record[period.rawValue] as? [[Any]] ?? []
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = MarketTradingStatus.timeZone(for: market)
        formatter.dateFormat = period.isMinute ? "yyyyMMddHHmm" : "yyyy-MM-dd"

        var values: [Date: Candle] = [:]
        for row in rows {
            guard row.count >= 5, let stamp = row[0] as? String,
                  let time = formatter.date(from: stamp), time <= now,
                  let open = price(row[1]), let close = price(row[2]),
                  let high = price(row[3]), let low = price(row[4]) else { continue }
            let candle = Candle(date: time, open: open, high: high, low: low, close: close)
            if candle.isValid { values[time] = candle }
        }
        return Series(candles: Array(values.values.sorted { $0.date < $1.date }.suffix(120)),
                      source: "腾讯行情", adjusted: adjusted != nil)
    }

    static func parseYahoo(_ data: Data, symbol: String, interval: String, now: Date) throws -> Series {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let chart = root["chart"] as? [String: Any], let rows = chart["result"] as? [[String: Any]],
              let result = rows.first, let meta = result["meta"] as? [String: Any],
              meta["symbol"] as? String == symbol, meta["instrumentType"] as? String == "INDEX",
              meta["dataGranularity"] as? String == interval,
              let zone = meta["exchangeTimezoneName"] as? String, TimeZone(identifier: zone) != nil,
              let dates = result["timestamp"] as? [Double], let indicators = result["indicators"] as? [String: Any],
              let streams = indicators["quote"] as? [[String: Any]], let stream = streams.first,
              let opens = stream["open"] as? [Any], let closes = stream["close"] as? [Any],
              let highs = stream["high"] as? [Any], let lows = stream["low"] as? [Any] else { throw URLError(.cannotParseResponse) }

        var values: [Date: Candle] = [:]
        for index in 0..<min(dates.count, opens.count, closes.count, highs.count, lows.count) {
            let seconds = dates[index]
            guard seconds.isFinite, seconds > 0, let open = price(opens[index]),
                  let close = price(closes[index]), let high = price(highs[index]), let low = price(lows[index]) else { continue }
            let time = Date(timeIntervalSince1970: seconds)
            let candle = Candle(date: time, open: open, high: high, low: low, close: close)
            if time <= now, candle.isValid { values[time] = candle }
        }
        let candles = values.count >= 2 ? Array(values.values.sorted { $0.date < $1.date }.suffix(120)) : []
        return Series(candles: candles, source: "Yahoo Finance", adjusted: false)
    }

    private static func price(_ value: Any) -> Double? {
        Double(String(describing: value)).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    private static func request(_ url: URL?) async throws -> Data {
        guard let url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 7.5)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 2_097_152 else { throw URLError(.badServerResponse) }
        return data
    }
}
