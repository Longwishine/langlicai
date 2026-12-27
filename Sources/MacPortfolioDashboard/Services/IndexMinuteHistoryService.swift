import Foundation

actor IndexMinuteHistoryService {
    static let shared = IndexMinuteHistoryService()

    struct Point: Sendable {
        let date: Date
        let price: Double
    }

    struct Series: Sendable {
        let points: [Point]
        let previousClose: Double?
        let source: String
    }

    private var cache: [String: (Date, Series)] = [:]
    private var requests: [String: Task<Series, Never>] = [:]

    func fetch(code: String, days: Int = 1) async -> Series {
        let key = "\(code)|\(days)"
        if let (date, series) = cache[key], Date().timeIntervalSince(date) < 90 { return series }
        if let request = requests[key] { return await request.value }
        let request = Task {
            await MarketFeedActivity.track(.indexChart, hasData: { !$0.points.isEmpty }, sourceTime: { $0.points.last?.date }) {
                await Self.load(code: code, days: days)
            }
        }
        requests[key] = request
        let result = await request.value
        requests.removeValue(forKey: key)
        if !result.points.isEmpty { cache[key] = (Date(), result) }
        return result
    }

    static let yahooSymbols = [
        "gzN225": "^N225", "gzGSPTSE": "^GSPTSE", "gzMXX": "^MXX", "ukUKX": "^FTSE",
        "ftDAX30": "^GDAXI", "gzFCHI": "^FCHI", "ftE3X": "E3X.FGI", "ftFTSEMIB": "FTSEMIB.MI",
        "gzIBEX": "^IBEX", "gzAEX": "^AEX", "gzPSI20": "PSI20.LS", "gzKS11": "^KS11",
        "gzTWII": "^TWII", "gzENSEX": "^BSESN", "gzFTSTI": "^STI", "ftFBMKLCI": "^KLSE", "gzS51": "^AXJO"
    ]

    private static func load(code: String, days: Int) async -> Series {
        if let yahoo = yahooSymbols[code] {
            var url = URLComponents()
            url.scheme = "https"
            url.host = "query1.finance.yahoo.com"
            url.path = "/v8/finance/chart/\(yahoo)"
            url.queryItems = [URLQueryItem(name: "range", value: "5d"), URLQueryItem(name: "interval", value: "1m")]
            if let data = await request(url.url), let series = try? parseYahoo(data, symbol: yahoo, now: Date(), days: days) { return series }
            return Series(points: [], previousClose: nil, source: "Yahoo Finance")
        }

        guard let (market, symbol, vendor) = Self.tencentIndex(code) else {
            return Series(points: [], previousClose: nil, source: "")
        }

        let path = market == .us ? "dayus" : "day"
        var url = URLComponents(string: "https://proxy.finance.qq.com/ifzqgtimg/appstock/app/\(path)/query")!
        url.queryItems = [URLQueryItem(name: "code", value: vendor)]
        guard let data = await request(url.url),
              let points = try? TencentMinuteHistoryService.parseResponse(data, symbol: symbol, vendorCode: vendor, market: market)
        else { return Series(points: [], previousClose: nil, source: "腾讯行情") }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = MarketTradingStatus.timeZone(for: market)
        let recent = latestSessions(points.map { Point(date: $0.timestamp, price: $0.price) }, calendar: calendar, now: Date(), days: days)
        let previous = recent.last.flatMap { tencentPreviousClose(data, vendor: vendor, day: $0.date, calendar: calendar) }
        return Series(points: recent, previousClose: previous, source: "腾讯行情")
    }

    static func tencentIndex(_ code: String) -> (TradingMarket, String, String)? {
        if ["s_usDJI", "s_usIXIC", "s_usINX"].contains(code) {
            let symbol = String(code.dropFirst(4))
            return (.us, symbol, "us." + symbol)
        }
        if ["hkHSI", "hkHSTECH"].contains(code) { return (.hongKong, String(code.dropFirst(2)), code) }
        if code.range(of: #"^(sh|sz)[0-9]{6}$"#, options: .regularExpression) != nil {
            return (.chinaA, String(code.dropFirst(2)), code)
        }
        return nil
    }

    private static func request(_ url: URL?) async -> Data? {
        guard let url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 7.5)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 2_097_152 else { return nil }
        return data
    }

    static func parseYahoo(_ data: Data, symbol: String, now: Date, days: Int = 1) throws -> Series? {
        let root = try JSONDecoder().decode(YahooResponse.self, from: data)
        guard let chart = root.chart.result?.first, chart.meta.symbol == symbol, chart.meta.instrumentType == "INDEX",
              chart.meta.dataGranularity == "1m", let zone = TimeZone(identifier: chart.meta.exchangeTimezoneName),
              let times = chart.timestamp, let closes = chart.indicators.quote.first?.close else { return nil }
        let points = zip(times, closes).compactMap { stamp, price -> Point? in
            guard stamp > 0, let price, price.isFinite, price > 0 else { return nil }
            return Point(date: Date(timeIntervalSince1970: Double(stamp)), price: price)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let recent = latestSessions(points, calendar: calendar, now: now, days: days)
        let prior = recent.first.flatMap { first in
            points.filter { $0.date < first.date && !calendar.isDate($0.date, inSameDayAs: first.date) }
                .max(by: { $0.date < $1.date })?.price
        }
        return Series(points: recent, previousClose: prior, source: "Yahoo Finance")
    }

    static func latestSessions(_ points: [Point], calendar: Calendar, now: Date, days: Int) -> [Point] {
        let cutoff = now.addingTimeInterval((days > 1 ? -21 : -7) * 86_400)
        let valid = points.filter { (cutoff...now).contains($0.date) }
            .sorted { $0.date < $1.date }
        let dates = Set(valid.map { calendar.startOfDay(for: $0.date) }).sorted()
        let included = Set(dates.suffix(max(1, min(days, 5))))
        return valid.filter { included.contains(calendar.startOfDay(for: $0.date)) }
    }

    private static func tencentPreviousClose(_ data: Data, vendor: String, day: Date, calendar: Calendar) -> Double? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyyMMdd"
        let key = formatter.string(from: day)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let body = root["data"] as? [String: Any], let index = body[vendor] as? [String: Any],
              let rows = index["data"] as? [[String: Any]], let previous = rows.first(where: { $0["date"] as? String == key })?["prec"],
              let value = Double(String(describing: previous)), value.isFinite, value > 0 else { return nil }
        return value
    }

    private struct YahooResponse: Decodable {
        let chart: Chart
        struct Chart: Decodable { let result: [Result]? }
        struct Result: Decodable {
            let meta: Meta
            let timestamp: [Int64]?
            let indicators: Indicators
        }
        struct Meta: Decodable {
            let symbol: String
            let instrumentType: String
            let exchangeTimezoneName: String
            let dataGranularity: String
        }
        struct Indicators: Decodable { let quote: [Quote] }
        struct Quote: Decodable { let close: [Double?]? }
    }
}
