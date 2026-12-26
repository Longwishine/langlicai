import Foundation

struct PolymarketPerpMark: Equatable, Sendable {
    let price: Double
    let sourceTime: Date
    let vendorSymbol: String

    nonisolated func isFresh(at date: Date) -> Bool {
        let age = date.timeIntervalSince(sourceTime)
        return age >= -5 && age <= 60
    }
}

actor PolymarketPerpQuoteService {
    private static let catalogURL = URL(string: "https://api.perpetuals.polymarket.com/v1/info/instruments?category=equity")!
    private static let tickerURL = URL(string: "https://api.perpetuals.polymarket.com/v1/info/tickers")!
    private static let catalogLifetime: TimeInterval = 10 * 60

    private let session: URLSession
    private let clock: @Sendable () -> Date
    private var catalog: Catalog?

    init(session: URLSession = .shared, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.session = session
        self.clock = clock
    }

    func fetch(symbols: [String]) async throws -> [String: PolymarketPerpMark] {
        let requested = Set(symbols.map(TradingMarket.normalizedSymbol).filter { !$0.isEmpty })
        guard !requested.isEmpty else { return [:] }

        let instruments = try await currentCatalog()
        let catalogTime = clock()
        let selected = instruments.compactMapValues { instrument -> String? in
            guard instrument.isVisible(at: catalogTime), let symbol = instrument.stockSymbol,
                  requested.contains(symbol) else { return nil }
            return symbol
        }
        guard !selected.isEmpty else { return [:] }

        let tickers: [Ticker] = try await get(Self.tickerURL)
        let now = clock()
        var marks: [String: PolymarketPerpMark] = [:]
        for ticker in tickers {
            guard let symbol = selected[ticker.instrumentID],
                  ticker.symbol == instruments[ticker.instrumentID]?.symbol,
                  let mark = ticker.mark(at: now) else { continue }
            if marks[symbol].map({ $0.sourceTime >= mark.sourceTime }) == true { continue }
            marks[symbol] = mark
        }
        return marks
    }

    private func currentCatalog() async throws -> [Int: Instrument] {
        if let catalog, clock() < catalog.expiresAt { return catalog.instruments }

        let rows: [Instrument] = try await get(Self.catalogURL)
        let instruments = Dictionary(rows.lazy.filter(\.isStockPerpetual).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        catalog = Catalog(instruments: instruments, expiresAt: clock().addingTimeInterval(Self.catalogLifetime))
        return instruments
    }

    private func get<Value: Decodable>(_ url: URL) async throws -> Value {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(Value.self, from: data)
    }

    private struct Catalog {
        let instruments: [Int: Instrument]
        let expiresAt: Date
    }

    private struct Instrument: Decodable {
        let id: Int
        let symbol: String
        let displaySymbol: String?
        let instrumentType: String
        let category: String
        let closeOnly: Bool?
        let uiLiveTime: Int64?

        enum CodingKeys: String, CodingKey {
            case id = "instrument_id"
            case symbol, category
            case displaySymbol = "display_symbol"
            case instrumentType = "instrument_type"
            case closeOnly = "close_only"
            case uiLiveTime = "ui_live_time"
        }

        var isStockPerpetual: Bool {
            category == "equity" && instrumentType == "perpetual" && closeOnly != true
        }

        var stockSymbol: String? {
            // The displayed GOOGL contract tracks class A shares under the internal GOOG-USD identifier.
            let quotedSymbol = displaySymbol ?? symbol
            guard quotedSymbol.hasSuffix("-USD") else { return nil }
            let stockSymbol = String(quotedSymbol.dropLast("-USD".count))
            return stockSymbol.isEmpty ? nil : stockSymbol
        }

        func isVisible(at date: Date) -> Bool {
            guard let uiLiveTime else { return true }
            return Date(timeIntervalSince1970: Double(uiLiveTime) / 1_000) <= date
        }
    }

    private struct Ticker: Decodable {
        let instrumentID: Int
        let symbol: String
        let markPrice: String?
        let timestamp: Int64?

        enum CodingKeys: String, CodingKey {
            case instrumentID = "instrument_id"
            case symbol, timestamp
            case markPrice = "mark_price"
        }

        func mark(at now: Date) -> PolymarketPerpMark? {
            guard let markPrice, let price = Double(markPrice), price.isFinite, price > 0, let timestamp else { return nil }
            let sourceTime = Date(timeIntervalSince1970: Double(timestamp) / 1_000)
            let mark = PolymarketPerpMark(price: price, sourceTime: sourceTime, vendorSymbol: symbol)
            return mark.isFresh(at: now) ? mark : nil
        }
    }
}
