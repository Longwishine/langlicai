import Foundation
import CoreFoundation

struct TencentQuoteService {
    private let session: URLSession
    private static let quoteBatchSize = 60

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetch(symbols: [String]) async throws -> [Quote] {
        let codes = Array(Set(symbols.map(Self.tencentCode(for:)))).sorted()
        guard !codes.isEmpty else { return [] }

        let cacheBuster = "\(Int(Date().timeIntervalSince1970 * 1000))"
        let batches = stride(from: 0, to: codes.count, by: Self.quoteBatchSize).map { start in
            Array(codes[start..<min(start + Self.quoteBatchSize, codes.count)])
        }
        let batchResults = await withTaskGroup(of: [Quote].self, returning: [[Quote]].self) { group in
            for batch in batches {
                group.addTask {
                    (try? await self.fetchBatch(batch, cacheBuster: cacheBuster)) ?? []
                }
            }

            var results: [[Quote]] = []
            results.reserveCapacity(batches.count)
            for await result in group {
                results.append(result)
            }
            return results
        }

        var quoteMap: [String: Quote] = [:]
        for result in batchResults {
            for quote in result {
                quoteMap[quote.symbol] = quote
            }
        }
        guard !quoteMap.isEmpty else {
            throw URLError(.cannotParseResponse)
        }
        return quoteMap.values.sorted { $0.symbol < $1.symbol }
    }

    private func fetchBatch(_ codes: [String], cacheBuster: String) async throws -> [Quote] {
        let batch = codes.joined(separator: ",")
        guard let url = URL(string: "https://qt.gtimg.cn/q=\(batch)&_=\(cacheBuster)") else {
            return []
        }
        let data = try await fetchData(from: url)
        let text = Self.decodeTencentPayload(data)
        return text.split(separator: ";").compactMap { Self.parseLine(String($0)) }
    }

    func fetchUSDCNYRate() async throws -> Quote? {
        try await fetchExchangeRates(symbols: ["USDCNY"]).first
    }

    func fetchExchangeRates(symbols: [String]) async throws -> [Quote] {
        let codes = symbols.map { "wh" + $0.uppercased() }.joined(separator: ",")
        var components = URLComponents(string: "https://qt.gtimg.cn/")!
        components.queryItems = [
            URLQueryItem(name: "q", value: codes),
            URLQueryItem(name: "_", value: "\(Int(Date().timeIntervalSince1970 * 1000))")
        ]

        guard let url = components.url else { return [] }
        let data = try await fetchData(from: url)
        let text = Self.decodeTencentPayload(data)
        return text
            .split(separator: ";")
            .compactMap { Self.parseExchangeLine(String($0)) }
    }

    func fetchGlobalIndices(at date: Date = Date()) async -> [GlobalIndexQuote] {
        var components = URLComponents(string: "https://proxy.finance.qq.com/ifzqgtimg/appstock/app/rank/indexRankDetail2")!
        components.queryItems = [
            URLQueryItem(name: "_", value: "\(Int(Date().timeIntervalSince1970 * 1000))")
        ]

        let directCodes = GlobalIndexQuote.directQuoteCodes.joined(separator: ",")
        let directURL = URL(string: "https://qt.gtimg.cn/q=\(directCodes)&_=\(Int(Date().timeIntervalSince1970 * 1000))")
        guard let rankURL = components.url, let directURL else { return [] }

        async let rankData = try? fetchData(from: rankURL)
        async let directData = try? fetchData(from: directURL)
        let (rankPayload, directPayload) = await (rankData, directData)

        let decoded = rankPayload.flatMap { try? JSONDecoder().decode(GlobalIndexRankResponse.self, from: $0) }
        let directText = directPayload.map(Self.decodeTencentPayload)
        return Self.mergeGlobalIndexQuotes(
            rankResponse: decoded,
            directQuoteText: directText,
            at: date
        )
    }

    func fetchWeatherOnlyDynamicIndices() async -> [GlobalIndexQuote]? {
        var components = URLComponents(string: "https://proxy.finance.qq.com/ifzqgtimg/appstock/app/rank/indexRankDetail2")!
        components.queryItems = [URLQueryItem(name: "_", value: "\(Int(Date().timeIntervalSince1970 * 1000))")]
        guard let url = components.url,
              let data = try? await fetchData(from: url),
              let response = try? JSONDecoder().decode(GlobalIndexRankResponse.self, from: data) else { return nil }
        let knownCodes = Set(MarketIndexSelectionOption.weatherSelectable.map(\.id))
        var seen = knownCodes
        return ["america", "europe", "asia", "other", "common"].flatMap { category in
            (response.data[category] ?? []).compactMap { item in
                guard seen.insert(item.qtcode).inserted,
                      let quote = GlobalIndexQuote.fromWeatherOnlyRankItem(item, category: category),
                      quote.quoteCode != "ftXIN9" else { return nil }
                return quote
            }
        }
    }

    static func mergeGlobalIndexQuotes(
        rankResponse decoded: GlobalIndexRankResponse?,
        directQuoteText: String?,
        at date: Date
    ) -> [GlobalIndexQuote] {
        let categoryOrder = ["america", "europe", "asia", "other", "common"]
        var seen = Set<String>()
        var quotes: [GlobalIndexQuote] = []
        var marketStatesByQuoteCode: [String: String] = [:]
        for category in categoryOrder where decoded != nil {
            for item in decoded?.data[category] ?? [] {
                marketStatesByQuoteCode[item.qtcode] = item.state
                guard !seen.contains(item.qtcode) else { continue }
                if let quote = GlobalIndexQuote.from(rankItem: item, category: category) {
                    seen.insert(item.qtcode)
                    quotes.append(quote)
                }
            }
        }

        var quoteByCode = Dictionary(uniqueKeysWithValues: quotes.map { ($0.quoteCode, $0) })
        let directMarketStates = Dictionary(uniqueKeysWithValues: GlobalIndexQuote.directQuoteCodes.map { quoteCode in
            (
                quoteCode,
                Self.marketState(
                    forDirectGlobalIndexQuoteCode: quoteCode,
                    anchorStates: marketStatesByQuoteCode,
                    at: date
                )
            )
        })

        var freshDirectQuoteCodes = Set<String>()
        for line in directQuoteText?.split(separator: ";").map(String.init) ?? [] {
            guard let quoteCode = GlobalIndexQuote.directQuoteCode(in: line),
                  let marketState = directMarketStates[quoteCode],
                  let quote = GlobalIndexQuote.fromDirectQuoteLine(
                    line,
                    marketState: marketState,
                    allowsInvalidTimestamp: true
                  ) else {
                continue
            }

            if marketState.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "open" {
                if let providerTime = GlobalIndexQuote.directQuoteTimestamp(
                    in: line,
                    quoteCode: quoteCode
                ), Self.directGlobalIndexQuoteMatchesState(
                    quoteCode: quoteCode,
                    providerTime: providerTime,
                    marketState: marketState,
                    at: date
                ) {
                    quoteByCode[quote.quoteCode] = quote
                    freshDirectQuoteCodes.insert(quoteCode)
                } else if quoteByCode[quoteCode] == nil {
                    quoteByCode[quoteCode] = Self.markOpenDelayed(quote)
                } else if var fallback = quoteByCode[quoteCode] {
                    fallback.marketState = "open-delayed"
                    if GlobalIndexQuote.returnTimeTitle(from: fallback.updatedAt) == nil,
                       GlobalIndexQuote.returnTimeTitle(from: quote.updatedAt) != nil {
                        fallback.updatedAt = quote.updatedAt
                    }
                    quoteByCode[quoteCode] = fallback
                }
            } else {
                quoteByCode[quote.quoteCode] = quote
            }
        }

        // A rank-list quote without a fresh per-code timestamp is still useful to
        // display in the real-time market list, but it must not be counted as
        // real-time market weather until a fresh per-code timestamp arrives.
        for quoteCode in GlobalIndexQuote.directQuoteCodes
            where directMarketStates[quoteCode]?.lowercased() == "open"
                && !freshDirectQuoteCodes.contains(quoteCode) {
            if var fallback = quoteByCode[quoteCode] {
                fallback.marketState = "open-delayed"
                quoteByCode[quoteCode] = fallback
            }
        }

        return GlobalIndexQuote.ordered(Array(quoteByCode.values))
    }

    static func directGlobalIndexQuoteMatchesState(
        quoteCode: String,
        providerTime: Date,
        marketState: String,
        at date: Date
    ) -> Bool {
        guard marketState.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "open" else {
            return true
        }
        guard let market = GlobalIndexQuote.directFallbackMarkets[quoteCode] else {
            return false
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = MarketTradingStatus.timeZone(for: market)
        guard calendar.isDate(providerTime, inSameDayAs: date),
              MarketTradingStatus.phase(for: market, at: providerTime) == .regular else {
            return false
        }
        let age = date.timeIntervalSince(providerTime)
        return age >= -120 && age <= 5 * 60
    }

    private static func markOpenDelayed(_ quote: GlobalIndexQuote) -> GlobalIndexQuote {
        var delayed = quote
        delayed.marketState = "open-delayed"
        return delayed
    }

    static func marketState(
        forDirectGlobalIndexQuoteCode quoteCode: String,
        anchorStates: [String: String],
        at date: Date
    ) -> String {
        if let anchorCode = GlobalIndexQuote.directStateAnchorQuoteCodes[quoteCode],
           let anchorState = anchorStates[anchorCode]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
           ["open", "break", "close"].contains(anchorState) {
            return anchorState
        }

        guard let market = GlobalIndexQuote.directFallbackMarkets[quoteCode] else {
            return "close"
        }
        switch MarketTradingStatus.phase(for: market, at: date) {
        case .regular:
            return "open"
        case .middayBreak:
            return "break"
        case .overnight, .premarket, .postmarket, .closed:
            return "close"
        }
    }

    static func tencentCode(for symbol: String) -> String {
        let normalized = TradingMarket.normalizedSymbol(symbol)
        if normalized.hasPrefix("HK"), normalized.dropFirst(2).allSatisfy(\.isNumber) {
            return "hk" + normalized.dropFirst(2)
        }
        if normalized.count == 5, normalized.allSatisfy(\.isNumber) {
            return "hk" + normalized
        }
        if normalized.count == 6, normalized.allSatisfy(\.isNumber) {
            if normalized.hasPrefix("920") {
                return "bj" + normalized
            }
            // 上交所除 6 开头股票外，5 开头 ETF/基金和 9 开头 B 股也使用 sh 前缀。
            return (["5", "6", "9"].contains { normalized.hasPrefix($0) } ? "sh" : "sz") + normalized
        }

        switch normalized {
        case "DJI":
            return "usDJI"
        case "IXIC":
            return "usIXIC"
        case "SPX":
            return "usINX"
        default:
            return "us" + normalized
        }
    }

    static func lookupSymbol(from input: String, market: TradingMarket) -> String? {
        let halfWidth = input.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? input
        var value = halfWidth
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: " ", with: "")

        if market == .us, let listed = USSecurityIdentity.listedSymbol(for: input) { return listed }
        if USSecurityIdentity.hasConflictingQualifier(value) { return nil }
        if market == .us, let separator = value.firstIndex(of: ":") {
            let venue = String(value[..<separator])
            guard ["NASDAQ", "NYSE", "AMEX", "NYSEARCA", "BOATS", "US"].contains(venue) else { return nil }
        }
        if let venueSeparator = value.lastIndex(of: ":") {
            value = String(value[value.index(after: venueSeparator)...])
        }

        switch market {
        case .chinaA:
            for suffix in [".SH", ".SZ", ".BJ"] where value.hasSuffix(suffix) {
                value.removeLast(suffix.count)
            }
            for prefix in ["SH", "SZ", "BJ"] where value.hasPrefix(prefix) {
                value.removeFirst(prefix.count)
            }
            guard value.count == 6, value.allSatisfy(\.isNumber) else { return nil }
            return value

        case .hongKong:
            if value.hasSuffix(".HK") {
                value.removeLast(3)
            }
            if value.hasPrefix("HK") {
                value.removeFirst(2)
            }
            guard (1...5).contains(value.count), value.allSatisfy(\.isNumber) else { return nil }
            return "HK" + String(repeating: "0", count: 5 - value.count) + value

        case .us:
            for suffix in [".OQ", ".N", ".AM"] where value.hasSuffix(suffix) {
                value.removeLast(suffix.count)
                break
            }
            let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
            guard (1...15).contains(value.count),
                  value.unicodeScalars.allSatisfy({ allowed.contains($0) }),
                  value.unicodeScalars.contains(where: CharacterSet.letters.contains) else {
                return nil
            }
            return value
        }
    }

    private func fetchData(from url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    private static func decodeTencentPayload(_ data: Data) -> String {
        let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        return String(data: data, encoding: encoding) ?? String(data: data, encoding: .utf8) ?? ""
    }

    static func parseLine(_ line: String) -> Quote? {
        guard line.contains("=\"") else { return nil }
        let pieces = line.components(separatedBy: "\"")
        guard pieces.count >= 2 else { return nil }
        return parseFields(pieces[1].components(separatedBy: "~"))
    }

    static func usTimestamp(_ text: String) -> Date? {
        guard let date = usQuoteTimeFormatter.date(from: text), usQuoteTimeFormatter.string(from: date) == text else { return nil }
        return date
    }

    static func parseFields(_ fields: [String]) -> Quote? {
        guard fields.count > 32 else { return nil }

        let code = field(at: 2, in: fields)
        let symbol = normalizeSymbol(code)
        let apiName = field(at: 1, in: fields).isEmpty ? symbol : field(at: 1, in: fields)
        let listing = USSecurityIdentity.listing(for: symbol)
        let name = listing?.name ?? Self.canonicalTencentNames[symbol] ?? apiName
        guard let price = positiveNumber(field(at: 3, in: fields)) else { return nil }
        // IPO reference/issue prices with no executed volume are not trades.
        if symbol == "ANT", positiveNumber(field(at: 6, in: fields)) == nil { return nil }
        let previousClose = positiveNumber(field(at: 4, in: fields))
        let parsedChange = finiteNumber(field(at: 31, in: fields))
        let parsedChangePct = finiteNumber(field(at: 32, in: fields))
        guard let change = parsedChange ?? previousClose.map({ price - $0 }),
              let changePct = parsedChangePct ?? previousClose.map({ change * 100 / $0 }) else {
            return nil
        }
        let market = TradingMarket.inferred(from: symbol)
        let instrumentType: String
        switch market {
        case .chinaA:
            instrumentType = field(at: 61, in: fields)
        case .hongKong:
            instrumentType = field(at: 63, in: fields)
        case .us:
            instrumentType = field(at: 56, in: fields)
        }
        let longName = field(at: 46, in: fields)
        let instrumentKind: SecurityInstrumentKind = listing != nil ? .stock : inferInstrumentKind(
            symbol: symbol,
            name: name,
            longName: longName,
            instrumentType: instrumentType
        )
        guard let time = parseQuoteTime(field(at: 30, in: fields), market: market) else {
            return nil
        }
        let sector = inferSector(
            symbol: symbol,
            name: name,
            longName: longName,
            instrumentKind: instrumentKind
        )
        let isChinaFund = market == .chinaA && (instrumentKind == .etf || instrumentKind == .fund)
        let premiumDiscountPct = isChinaFund ? finiteNumber(field(at: 77, in: fields), range: -100...1_000) : nil
        let indicativeNAV = isChinaFund ? positiveNumber(field(at: 78, in: fields)) : nil
        let fundNAV = isChinaFund ? positiveNumber(field(at: 81, in: fields)) : nil

        guard !symbol.isEmpty else { return nil }
        return Quote(
            symbol: symbol,
            name: name,
            price: price,
            change: change,
            changePct: changePct,
            changeBasis: USSecurityIdentity.lacksPreviousRegularClose(symbol: symbol, at: time) ? .unknown : .previousClose,
            sector: sector,
            source: "腾讯行情",
            sourceTime: time,
            sessionPhase: .regular,
            regularSessionPrice: price,
            regularSessionChange: USSecurityIdentity.lacksPreviousRegularClose(symbol: symbol, at: time) ? nil : change,
            regularSessionChangePct: USSecurityIdentity.lacksPreviousRegularClose(symbol: symbol, at: time) ? nil : changePct,
            vendorSymbol: code,
            instrumentKind: instrumentKind,
            indicativeNAV: indicativeNAV,
            premiumDiscountPct: premiumDiscountPct,
            fundNAV: fundNAV
        )
    }

    static func quotePageURL(for symbol: String) -> URL? {
        URL(string: "https://gu.qq.com/\(tencentCode(for: symbol))")
    }

    private static let canonicalTencentNames: [String: String] = [
        "512400": "南方中证申万有色金属ETF"
    ]

    static func parseExchangeLine(_ line: String) -> Quote? {
        guard line.contains("=\"") else { return nil }
        let pieces = line.components(separatedBy: "\"")
        guard pieces.count >= 2 else { return nil }
        let fields = pieces[1].components(separatedBy: "~")
        guard fields.count > 20 else { return nil }

        let symbol = field(at: 2, in: fields).uppercased()
        let name = field(at: 1, in: fields).isEmpty ? symbol : field(at: 1, in: fields)
        guard let price = positiveNumber(field(at: 3, in: fields)) else { return nil }
        let previousClose = positiveNumber(field(at: 6, in: fields))
        let parsedChange = finiteNumber(field(at: 12, in: fields))
        let parsedChangePct = finiteNumber(field(at: 13, in: fields))
        guard let change = previousClose.map({ price - $0 }) ?? parsedChange,
              let changePct = previousClose.map({ change * 100 / $0 }) ?? parsedChangePct else {
            return nil
        }
        guard let time = parseCompactTime(field(at: 5, in: fields))
            ?? parseTradingDay(field(at: 21, in: fields)) else {
            return nil
        }

        guard ["USDCNY", "USDHKD", "HKDCNY"].contains(symbol) else { return nil }
        return Quote(
            symbol: symbol,
            name: name,
            price: price,
            change: change,
            changePct: changePct,
            changeBasis: .previousClose,
            sector: "外汇",
            source: "腾讯行情",
            sourceTime: time,
            sessionPhase: .continuous,
            vendorSymbol: symbol,
            instrumentKind: .exchangeRate
        )
    }

    private static func field(at index: Int, in fields: [String]) -> String {
        guard fields.indices.contains(index) else { return "" }
        return fields[index]
    }

    private static func positiveNumber(_ value: String) -> Double? {
        guard let number = Double(value), number.isFinite, number > 0 else { return nil }
        return number
    }

    private static func finiteNumber(_ value: String) -> Double? {
        guard let number = Double(value), number.isFinite else { return nil }
        return number
    }

    private static func finiteNumber(_ value: String, range: ClosedRange<Double>) -> Double? {
        guard let number = Double(value), number.isFinite, range.contains(number) else { return nil }
        return number
    }

    static func normalizeSymbol(_ code: String) -> String {
        let raw = code.uppercased()
        if (raw.hasPrefix("SH") || raw.hasPrefix("SZ")), raw.dropFirst(2).allSatisfy(\.isNumber) {
            return String(raw.dropFirst(2))
        }
        if raw.hasPrefix("HK") {
            return TradingMarket.normalizedSymbol(raw)
        }
        if raw.allSatisfy(\.isNumber), raw.count == 5 {
            return TradingMarket.normalizedSymbol(raw)
        }
        var normalized = raw
        for suffix in [".OQ", ".N", ".AM"] where normalized.hasSuffix(suffix) {
            normalized.removeLast(suffix.count)
            break
        }

        switch normalized {
        // Tencent's full US-index payload uses `.DJI`, `.IXIC` and `.INX`,
        // while its compact payload and our internal model omit the leading dot.
        // Normalize only the known index aliases so class-share dots (BRK.B) stay intact.
        case ".DJI", "DJI":
            return "DJI"
        case ".IXIC", "IXIC":
            return "IXIC"
        case ".INX", "INX", ".SPX", "SPX":
            return "SPX"
        default:
            return normalized
        }
    }

    private static func parseQuoteTime(_ value: String, market: TradingMarket) -> Date? {
        guard !value.isEmpty else { return nil }
        switch market {
        case .us:
            return usQuoteTimeFormatter.date(from: value)
        case .chinaA:
            return chinaQuoteTimeFormatter.date(from: value)
        case .hongKong:
            return hongKongQuoteTimeFormatter.date(from: value)
        }
    }

    private static func parseCompactTime(_ value: String) -> Date? {
        guard !value.isEmpty else { return nil }
        return chinaQuoteTimeFormatter.date(from: value)
    }

    private static func parseTradingDay(_ value: String) -> Date? {
        guard !value.isEmpty else { return nil }
        return tradingDayFormatter.date(from: value)
    }

    private static func inferInstrumentKind(symbol: String, name: String, longName: String, instrumentType: String) -> SecurityInstrumentKind {
        let type = instrumentType.uppercased()
        let haystack = "\(name) \(longName) \(type)".lowercased()
        if type.contains("ETF") || haystack.contains(" etf") || haystack.contains("交易型开放式") {
            return .etf
        }
        if type.contains("ZS") || ["DJI", "IXIC", "SPX"].contains(symbol) {
            return .index
        }
        if type.contains("BOND") || haystack.contains("债券") {
            return .bond
        }
        if type.contains("JJ") || type.contains("FUND") {
            return .fund
        }
        if type.contains("GP") || type.contains("股") {
            return .stock
        }
        return .unknown
    }

    private static func inferSector(symbol: String, name: String, longName: String, instrumentKind: SecurityInstrumentKind) -> String? {
        if let mapped = USSecurityIdentity.listing(for: symbol)?.sector ?? Self.knownSectors[symbol] {
            return mapped
        }
        let haystack = "\(name) \(longName)".lowercased()
        if instrumentKind == .etf || instrumentKind == .fund {
            return "ETF"
        }
        if haystack.contains("semiconductor") || haystack.contains("芯片") || haystack.contains("半导体") {
            return "半导体"
        }
        if haystack.contains("software") || haystack.contains("cloud") || haystack.contains("ai") {
            return "科技软件"
        }
        if haystack.contains("bank") || haystack.contains("financial") {
            return "金融"
        }
        if haystack.contains("pharma") || haystack.contains("medical") || haystack.contains("health") {
            return "医疗健康"
        }
        if haystack.contains("energy") || haystack.contains("oil") {
            return "能源"
        }
        return nil
    }

    private static let usQuoteTimeFormatter = makeDateFormatter(
        format: "yyyy-MM-dd HH:mm:ss",
        timeZoneID: "America/New_York"
    )
    private static let chinaQuoteTimeFormatter = makeDateFormatter(
        format: "yyyyMMddHHmmss",
        timeZoneID: "Asia/Shanghai"
    )
    private static let hongKongQuoteTimeFormatter = makeDateFormatter(
        format: "yyyy/MM/dd HH:mm:ss",
        timeZoneID: "Asia/Hong_Kong"
    )
    private static let tradingDayFormatter = makeDateFormatter(
        format: "yyyy-MM-dd",
        timeZoneID: "Asia/Shanghai"
    )

    private static func makeDateFormatter(format: String, timeZoneID: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: timeZoneID) ?? .current
        formatter.dateFormat = format
        return formatter
    }

    private static let knownSectors: [String: String] = [
        "NVDA": "半导体-GPU",
        "TSM": "晶圆代工",
        "MU": "存储",
        "AMD": "GPU/CPU",
        "AVGO": "无晶圆厂",
        "INTC": "IDM",
        "QCOM": "射频/移动",
        "TXN": "模拟",
        "LRCX": "半导体设备",
        "KLAC": "半导体设备",
        "AAPL": "消费电子",
        "MSFT": "企业云",
        "ANT": USSecurityIdentity.anthropicSector,
        "AMZN": "云计算/电商",
        "TSLA": "新能源汽车",
        "GOOGL": "广告/云计算",
        "GOOG": "广告/云计算",
        "SMH": "ETF",
        "QQQM": "ETF",
        "SPCX": "ETF"
    ]
}

#if !TIGER_QUOTE_BRIDGE
extension TencentQuoteService {
    /// Read the additional fields consumed by the market heatmap from the same
    /// Tencent spot response used by regular portfolio quotes.
    func fetchHeatmapQuotes(symbols: [String]) async -> [String: HeatmapQuote] {
        let codes = symbols.map(Self.tencentCode(for:))
        let batches = stride(from: 0, to: codes.count, by: Self.quoteBatchSize).map {
            codes[$0..<min($0 + Self.quoteBatchSize, codes.count)].joined(separator: ",")
        }
        return await withTaskGroup(of: [String: HeatmapQuote].self) { group in
            for batch in batches {
                group.addTask {
                    let nonce = Int(Date().timeIntervalSince1970 * 1000)
                    guard !Task.isCancelled,
                          let url = URL(string: "https://qt.gtimg.cn/q=\(batch)&_=\(nonce)"),
                          let data = try? await fetchData(from: url) else { return [:] }
                    var quotes: [String: HeatmapQuote] = [:]
                    for line in Self.decodeTencentPayload(data).split(separator: ";") {
                        if let item = Self.parseHeatmapQuote(String(line)) { quotes[item.quote.symbol] = item }
                    }
                    return quotes
                }
            }
            var quotes: [String: HeatmapQuote] = [:]
            for await batch in group { quotes.merge(batch) { _, newer in newer } }
            return quotes
        }
    }

    static func parseHeatmapQuote(_ line: String) -> HeatmapQuote? {
        guard let quote = parseLine(line),
              let payload = line.components(separatedBy: "\"").dropFirst().first else { return nil }
        let fields = payload.components(separatedBy: "~")
        if TradingMarket.inferred(from: quote.symbol) != .us {
            return HeatmapQuote(quote: quote, capitalization: nil, turnover: nil, volume: positiveNumber(field(at: 6, in: fields)),
                annualPercent: nil, open: positiveNumber(field(at: 5, in: fields)), high: positiveNumber(field(at: 33, in: fields)),
                low: positiveNumber(field(at: 34, in: fields)), previousClose: positiveNumber(field(at: 4, in: fields)),
                bids: [], asks: [])
        }
        guard field(at: 40, in: fields) != "D" else { return nil }
        let number: (Int) -> Double? = { positiveNumber(field(at: $0, in: fields)) }
        func levels(start: Int) -> [HeatmapQuote.Level] {
            stride(from: start, to: start + 10, by: 2).compactMap { index in
                guard let price = number(index), let size = number(index + 1) else { return nil }
                return HeatmapQuote.Level(price: price, shares: size)
            }
        }
        return HeatmapQuote(
            quote: quote,
            capitalization: number(45).map { $0 * 100_000_000 },
            turnover: number(37), volume: number(36),
            annualPercent: finiteNumber(field(at: 54, in: fields)),
            open: number(5), high: number(33), low: number(34), previousClose: number(4),
            bids: levels(start: 9), asks: levels(start: 19)
        )
    }
}
#endif
