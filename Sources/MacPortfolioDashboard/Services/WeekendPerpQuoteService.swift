import Foundation

enum WeekendPerpProvider: String, CaseIterable, Hashable, Sendable {
    case tradeXYZ = "Trade.xyz"
    case binance = "Binance TradFi"
    case polymarket = "Polymarket"

    var quoteSource: String { "\(rawValue) PERP 标记价" }
}

struct WeekendPerpMark: Equatable, Sendable {
    let price: Double
    let sourceTime: Date
    let vendorSymbol: String
    let provider: WeekendPerpProvider

    init(price: Double, sourceTime: Date, vendorSymbol: String, provider: WeekendPerpProvider = .polymarket) {
        self.price = price
        self.sourceTime = sourceTime
        self.vendorSymbol = vendorSymbol
        self.provider = provider
    }

    nonisolated func isFresh(at date: Date) -> Bool {
        (-5...60).contains(date.timeIntervalSince(sourceTime))
    }

    func isUsable(baseline: Double, window: DateInterval, now: Date) -> Bool {
        baseline.isFinite && baseline > 0 && (0.65...1.45).contains(price / baseline)
            && sourceTime >= window.start && sourceTime < window.end && isFresh(at: now)
    }
}

actor WeekendPerpQuoteService {
    static let shared = WeekendPerpQuoteService()

    private let session: URLSession
    private let clock: @Sendable () -> Date
    private let polymarket: PolymarketPerpQuoteService
    private var snapshots: [WeekendPerpProvider: (time: Date, marks: [String: WeekendPerpMark])] = [:]
    private var inFlight: [WeekendPerpProvider: Task<[String: WeekendPerpMark], Error>] = [:]
    private var cooldown: [WeekendPerpProvider: Date] = [:]
    private var binanceCatalog: (time: Date, symbols: [String: String])?

    init(session: URLSession = .shared, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.session = session
        self.clock = clock
        self.polymarket = PolymarketPerpQuoteService(session: session, clock: clock)
    }

    func fetch(baselines: [String: Double], window: DateInterval) async -> [String: WeekendPerpMark] {
        guard clock() >= window.start else { return [:] }
        var missing = baselines.filter { $0.value.isFinite && $0.value > 0 }
        var selected: [String: WeekendPerpMark] = [:]
        for provider in WeekendPerpProvider.allCases {
            guard !missing.isEmpty, !Task.isCancelled, clock() < window.end else { break }
            let marks: [String: WeekendPerpMark]
            if provider == .polymarket {
                marks = (try? await MarketFeedActivity.track(
                    .polymarket, hasData: { !$0.isEmpty }, sourceTime: { $0.values.map(\.sourceTime).max() }
                ) { try await polymarket.fetch(symbols: missing.keys.sorted()) }) ?? [:]
            } else {
                marks = await snapshot(for: provider)
            }
            guard !Task.isCancelled else { return [:] }
            let now = clock()
            for (symbol, mark) in marks {
                guard let baseline = missing[symbol], mark.isUsable(baseline: baseline, window: window, now: now) else { continue }
                selected[symbol] = mark
                missing.removeValue(forKey: symbol)
            }
        }
        return selected
    }

    private func snapshot(for provider: WeekendPerpProvider) async -> [String: WeekendPerpMark] {
        let now = clock()
        if let until = cooldown[provider], now < until { return [:] }
        if let cached = snapshots[provider], abs(now.timeIntervalSince(cached.time)) < 10 { return cached.marks }
        if let task = inFlight[provider] { return (try? await task.value) ?? [:] }

        let task = Task { [self] in
            switch provider {
            case .tradeXYZ: return try await loadTradeXYZ()
            case .binance: return try await loadBinance()
            case .polymarket: return [:]
            }
        }
        inFlight[provider] = task
        defer { inFlight[provider] = nil }
        do {
            let marks = try await task.value
            snapshots[provider] = (clock(), marks)
            await MarketFeedActivity.shared.record(
                .weekend(provider), marks.isEmpty ? .empty : .data,
                checkedAt: now, sourceTime: marks.values.map(\.sourceTime).max()
            )
            return marks
        } catch let failure as HTTPFailure {
            await MarketFeedActivity.shared.record(.weekend(provider), .failed, checkedAt: now)
            switch failure.status {
            case 451: cooldown[provider] = clock().addingTimeInterval(300)
            case 403, 429: cooldown[provider] = clock().addingTimeInterval(60)
            default: break
            }
        } catch {
            if !Task.isCancelled { await MarketFeedActivity.shared.record(.weekend(provider), .failed, checkedAt: now) }
            return [:]
        }
        return [:]
    }

    private func loadTradeXYZ() async throws -> [String: WeekendPerpMark] {
        var request = URLRequest(url: Self.hyperliquidURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4.5)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"{"type":"metaAndAssetCtxs","dex":"xyz"}"#.utf8)
        let data = try await get(request)
        return try Self.decodeTradeXYZ(data, observedAt: clock())
    }

    private func loadBinance() async throws -> [String: WeekendPerpMark] {
        let catalog: [String: String]
        if let cached = binanceCatalog, abs(clock().timeIntervalSince(cached.time)) < 600 {
            catalog = cached.symbols
        } else {
            let request = URLRequest(url: Self.binanceCatalogURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
            let data = try await get(request)
            catalog = try Self.decodeBinanceCatalog(data)
            binanceCatalog = (clock(), catalog)
        }
        guard !catalog.isEmpty else { return [:] }
        let data = try await get(URLRequest(url: Self.binanceTickerURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4))
        return try Self.decodeBinanceMarks(data, catalog: catalog, now: clock())
    }

    private func get(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else { throw HTTPFailure(status: http.statusCode) }
        guard data.count <= 5_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
        return data
    }

    private struct HTTPFailure: Error { let status: Int }

    private static let hyperliquidURL = URL(string: "https://api.hyperliquid.xyz/info")!
    private static let binanceCatalogURL = URL(string: "https://fapi.binance.com/fapi/v1/exchangeInfo")!
    private static let binanceTickerURL = URL(string: "https://fapi.binance.com/fapi/v1/premiumIndex")!

    private static let nonEquityXYZ: Set<String> = [
        "CL", "GOLD", "SILVER", "COPPER", "PLATINUM", "PALLADIUM", "NATGAS", "URANIUM", "BRENTOIL",
        "WTI", "HO", "RB", "OIL", "GAS", "JPY", "EUR", "GBP", "AUD", "CAD", "CHF", "CNH", "DXY", "KRW", "USD",
        "XYZ100", "SP500", "US500", "USTECH", "JP225", "KR200", "NIFTY", "US2000", "VIX", "10Y", "US10Y", "US30Y",
        "BTC", "ETH", "SOL", "XRP", "HYPE", "QNT", "BOT", "CAR"
    ]

    static func canonicalSymbol(_ symbol: String) -> String {
        let cleaned = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch cleaned {
        case "BRKB", "BRK-B": return "BRK.B"
        case "BFB", "BF-B": return "BF.B"
        default: return cleaned
        }
    }

    static func decodeTradeXYZ(_ data: Data, observedAt: Date) throws -> [String: WeekendPerpMark] {
        let payload = try JSONDecoder().decode(TradeXYZPayload.self, from: data)
        var result: [String: WeekendPerpMark] = [:]
        for (instrument, context) in zip(payload.instruments, payload.contexts) {
            guard instrument.isDelisted != true, let name = instrument.name else { continue }
            let symbol = canonicalSymbol(String(name.split(separator: ":", maxSplits: 1).last ?? ""))
            guard !symbol.isEmpty, !nonEquityXYZ.contains(symbol), result[symbol] == nil,
                  let mid = context.midPx.flatMap({ Double($0) }), mid.isFinite, mid > 0,
                  let price = context.markPx.flatMap({ Double($0) }), price.isFinite, price > 0 else { continue }
            result[symbol] = WeekendPerpMark(price: price, sourceTime: observedAt, vendorSymbol: name, provider: .tradeXYZ)
        }
        return result
    }

    static func decodeBinanceCatalog(_ data: Data) throws -> [String: String] {
        let payload = try JSONDecoder().decode(BinanceCatalog.self, from: data)
        var catalog: [String: String] = [:]
        for instrument in payload.symbols {
            guard instrument.status == "TRADING", instrument.quoteAsset == "USDT", instrument.underlyingType == "EQUITY",
                  instrument.contractType == "TRADIFI_PERPETUAL" || instrument.contractType == "PERPETUAL",
                  let code = instrument.symbol, !code.isEmpty, let base = instrument.baseAsset, !base.isEmpty else { continue }
            catalog[code] = canonicalSymbol(base)
        }
        return catalog
    }

    static func decodeBinanceMarks(_ data: Data, catalog: [String: String], now: Date) throws -> [String: WeekendPerpMark] {
        let tickers = try JSONDecoder().decode([BinanceTicker].self, from: data)
        var result: [String: WeekendPerpMark] = [:]
        for ticker in tickers {
            guard let vendor = ticker.symbol, let symbol = catalog[vendor],
                  let price = ticker.markPrice.flatMap({ Double($0) }), price.isFinite, price > 0,
                  let milliseconds = ticker.time else { continue }
            let time = Date(timeIntervalSince1970: Double(milliseconds) / 1000)
            let mark = WeekendPerpMark(price: price, sourceTime: time, vendorSymbol: vendor, provider: .binance)
            guard mark.isFresh(at: now), result[symbol].map({ $0.sourceTime < time }) ?? true else { continue }
            result[symbol] = mark
        }
        return result
    }

    private struct TradeXYZPayload: Decodable {
        let instruments: [Instrument]
        let contexts: [Context]
        struct Meta: Decodable { let universe: [Instrument] }
        struct Instrument: Decodable {
            let name: String?
            let isDelisted: Bool?
        }
        struct Context: Decodable {
            let markPx: String?
            let midPx: String?
        }

        init(from decoder: Decoder) throws {
            var rows = try decoder.unkeyedContainer()
            instruments = try rows.decode(Meta.self).universe
            contexts = try rows.decode([Context].self)
        }
    }

    private struct BinanceCatalog: Decodable {
        let symbols: [Instrument]
        struct Instrument: Decodable {
            let symbol: String?
            let baseAsset: String?
            let quoteAsset: String?
            let status: String?
            let underlyingType: String?
            let contractType: String?
        }
    }

    private struct BinanceTicker: Decodable {
        let symbol: String?
        let markPrice: String?
        let time: Int64?
    }
}
