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

    func fetch(code: String) async -> Series {
        if let (date, series) = cache[code], Date().timeIntervalSince(date) < (series.points.isEmpty ? 45 : 90) { return series }
        if let request = requests[code] { return await request.value }
        let request = Task {
            await MarketFeedActivity.track(.indexChart, hasData: { !$0.points.isEmpty }, sourceTime: { $0.points.last?.date }) {
                await Self.load(code: code)
            }
        }
        requests[code] = request
        let result = await request.value
        requests.removeValue(forKey: code)
        cache[code] = (Date(), result)
        return result
    }

    private static let yahooSymbols = [
        "gzN225": "^N225", "gzGSPTSE": "^GSPTSE", "gzMXX": "^MXX", "ukUKX": "^FTSE",
        "ftDAX30": "^GDAXI", "gzFCHI": "^FCHI", "ftE3X": "E3X.FGI", "ftFTSEMIB": "FTSEMIB.MI",
        "gzIBEX": "^IBEX", "gzAEX": "^AEX", "gzPSI20": "PSI20.LS", "gzKS11": "^KS11",
        "gzTWII": "^TWII", "gzENSEX": "^BSESN", "gzFTSTI": "^STI", "ftFBMKLCI": "^KLSE", "gzS51": "^AXJO"
    ]

    private static func load(code: String) async -> Series {
        if let yahoo = yahooSymbols[code] {
            var url = URLComponents()
            url.scheme = "https"
            url.host = "query1.finance.yahoo.com"
            url.path = "/v8/finance/chart/\(yahoo)"
            url.queryItems = [URLQueryItem(name: "range", value: "5d"), URLQueryItem(name: "interval", value: "1m")]
            if let data = await request(url.url), let series = try? parseYahoo(data, symbol: yahoo, now: Date()) { return series }
            return Series(points: [], previousClose: nil, source: "Yahoo Finance")
        }

        let market: TradingMarket
        let symbol: String
        let vendor: String
        if ["s_usDJI", "s_usIXIC", "s_usINX"].contains(code) {
            market = .us
            symbol = String(code.dropFirst(4))
            vendor = "us." + symbol
        } else if ["hkHSI", "hkHSTECH"].contains(code) {
            market = .hongKong
            symbol = String(code.dropFirst(2))
            vendor = code
        } else if code.range(of: #"^(sh|sz)[0-9]{6}$"#, options: .regularExpression) != nil {
            market = .chinaA
            symbol = String(code.dropFirst(2))
            vendor = code
        } else {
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
        let recent = latestDay(points.map { Point(date: $0.timestamp, price: $0.price) }, calendar: calendar, now: Date())
        let previous = recent.last.flatMap { tencentPreviousClose(data, vendor: vendor, day: $0.date, calendar: calendar) }
        return Series(points: recent, previousClose: previous, source: "腾讯行情")
    }

    private static func request(_ url: URL?) async -> Data? {
        guard let url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 7.5)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 2_097_152 else { return nil }
        return data
    }

    static func parseYahoo(_ data: Data, symbol: String, now: Date) throws -> Series? {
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
        let recent = latestDay(points, calendar: calendar, now: now)
        let prior = recent.first.flatMap { first in
            points.last { $0.date < first.date && !calendar.isDate($0.date, inSameDayAs: first.date) }?.price
        }
        return Series(points: recent, previousClose: prior, source: "Yahoo Finance")
    }

    private static func latestDay(_ points: [Point], calendar: Calendar, now: Date) -> [Point] {
        let valid = points.filter { $0.date <= now && now.timeIntervalSince($0.date) <= 7 * 86_400 }
            .sorted { $0.date < $1.date }
        guard let last = valid.last else { return [] }
        return valid.filter { calendar.isDate($0.date, inSameDayAs: last.date) }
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
