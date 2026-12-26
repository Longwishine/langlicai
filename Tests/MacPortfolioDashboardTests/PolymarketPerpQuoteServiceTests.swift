import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite(.serialized)
struct PolymarketPerpQuoteServiceTests {
    @Test("Perps uses the listed share class and a fresh mark, then reuses the catalog")
    func fetchesFreshStockMarks() async throws {
        PolymarketStubURLProtocol.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PolymarketStubURLProtocol.self]
        let service = PolymarketPerpQuoteService(session: URLSession(configuration: configuration)) {
            Date(timeIntervalSince1970: 1_796_453_339.383)
        }
        let symbols = [" googl ", "GOOG", "TSLA", "SNDK", "META", "COIN", "WMT", "BTC", "NVDA", "MSFT"]

        let first = try await service.fetch(symbols: symbols)
        let second = try await service.fetch(symbols: symbols)

        #expect(Set(first.keys) == ["GOOGL", "NVDA"])
        #expect(first["GOOGL"]?.price == 283.70)
        #expect(first["GOOGL"]?.vendorSymbol == "GOOG-USD")
        #expect(first["NVDA"]?.price == 134.50)
        #expect(first["NVDA"]?.sourceTime == Date(timeIntervalSince1970: 1_796_453_338.383))
        #expect(second == first)
        #expect(PolymarketStubURLProtocol.urls == [
            "https://api.perpetuals.polymarket.com/v1/info/instruments?category=equity",
            "https://api.perpetuals.polymarket.com/v1/info/tickers",
            "https://api.perpetuals.polymarket.com/v1/info/tickers",
        ])
    }

    @Test("周末按标的依次使用 Trade.xyz、Binance TradFi 和 Polymarket")
    func selectsThreeTiersWithoutAcceptingUnrelatedContracts() async throws {
        PolymarketStubURLProtocol.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PolymarketStubURLProtocol.self]
        let now = Date(timeIntervalSince1970: 1_796_453_339.383)
        let service = WeekendPerpQuoteService(session: URLSession(configuration: configuration)) { now }
        let window = DateInterval(start: now.addingTimeInterval(-300), end: now.addingTimeInterval(300))
        let marks = await service.fetch(baselines: ["AAPL": 100, "NVDA": 125, "GOOGL": 280, "CL": 100,
                                                   "BRK.B": 490, "MSFT": 450, "TSLA": 400], window: window)

        #expect(Set(marks.keys) == ["AAPL", "NVDA", "GOOGL", "BRK.B"])
        #expect(marks["AAPL"]?.provider == .tradeXYZ && marks["AAPL"]?.price == 104)
        #expect(marks["BRK.B"]?.vendorSymbol == "xyz:BRK-B")
        #expect(marks["NVDA"]?.provider == .binance && marks["NVDA"]?.price == 135)
        #expect(marks["GOOGL"]?.provider == .polymarket)
        #expect(PolymarketStubURLProtocol.urls == [
            "https://api.hyperliquid.xyz/info",
            "https://fapi.binance.com/fapi/v1/exchangeInfo",
            "https://fapi.binance.com/fapi/v1/premiumIndex",
            "https://api.perpetuals.polymarket.com/v1/info/instruments?category=equity",
            "https://api.perpetuals.polymarket.com/v1/info/tickers",
        ])
    }
}

private final class PolymarketStubURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var requestedURLs: [String] = []

    static var urls: [String] { lock.withLock { requestedURLs } }

    static func reset() { lock.withLock { requestedURLs.removeAll() } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        Self.lock.withLock { Self.requestedURLs.append(url.absoluteString) }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let json: String
        switch url.lastPathComponent {
        case "info": json = Self.tradeXYZ
        case "exchangeInfo": json = Self.binanceCatalog
        case "premiumIndex": json = Self.binanceTickers
        case "instruments": json = Self.instruments
        default: json = Self.tickers
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private static let tradeXYZ = """
    [{"universe":[{"name":"xyz:AAPL"},{"name":"xyz:NVDA"},{"name":"xyz:CL"},
      {"name":"xyz:BRK-B"},{"name":"xyz:MSFT"}]},
     [{"markPx":"104","midPx":"104"},{"markPx":"200","midPx":"200"},{"markPx":"101","midPx":"101"},
      {"markPx":"500","midPx":"500"},{"markPx":"450","midPx":null}]]
    """

    private static let binanceCatalog = """
    {"symbols":[
      {"symbol":"NVDAUSDT","baseAsset":"NVDA","status":"TRADING","quoteAsset":"USDT","underlyingType":"EQUITY","contractType":"TRADIFI_PERPETUAL"},
      {"symbol":"AAPLUSDT","baseAsset":"AAPL","status":"TRADING","quoteAsset":"USDT","underlyingType":"EQUITY","contractType":"TRADIFI_PERPETUAL"},
      {"symbol":"MSFTUSDT","baseAsset":"MSFT","status":"TRADING","quoteAsset":"USDT","underlyingType":"COIN","contractType":"PERPETUAL"},
      {"symbol":"TSLAUSDT","baseAsset":"TSLA","status":"TRADING","quoteAsset":"USDT","underlyingType":"EQUITY","contractType":"TRADIFI_PERPETUAL"}
    ]}
    """

    private static let binanceTickers = """
    [{"symbol":"NVDAUSDT","markPrice":"135","time":1796453338383},
     {"symbol":"AAPLUSDT","markPrice":"110","time":1796453338383},
     {"symbol":"MSFTUSDT","markPrice":"454","time":1796453338383},
     {"symbol":"TSLAUSDT","markPrice":"410","time":1796453278383}]
    """

    private static let instruments = """
    [
      {"instrument_id":17,"instrument_type":"perpetual","category":"equity","symbol":"GOOG-USD","display_symbol":"GOOGL-USD"},
      {"instrument_id":19,"instrument_type":"perpetual","category":"equity","symbol":"NVDA-USD"},
      {"instrument_id":21,"instrument_type":"perpetual","category":"equity","symbol":"TSLA-USD"},
      {"instrument_id":29,"instrument_type":"perpetual","category":"equity","symbol":"SNDK-USD"},
      {"instrument_id":20,"instrument_type":"perpetual","category":"equity","symbol":"META-USD","close_only":true},
      {"instrument_id":40,"instrument_type":"perpetual","category":"equity","symbol":"COIN-USD","ui_live_time":1796453439383},
      {"instrument_id":6,"instrument_type":"perpetual","category":"crypto","symbol":"BTC-USD"},
      {"instrument_id":16,"instrument_type":"perpetual","category":"equity","symbol":"MSFT-USD"}
    ]
    """

    private static let tickers = """
    [
      {"instrument_id":17,"symbol":"GOOG-USD","mark_price":"283.70","index_price":"284.20","timestamp":1796453338383},
      {"instrument_id":19,"symbol":"NVDA-USD","mark_price":"134.50","timestamp":1796453338383},
      {"instrument_id":19,"symbol":"NVDA-USD","mark_price":"134.30","timestamp":1796453337383},
      {"instrument_id":21,"symbol":"TSLA-USD","mark_price":"409.25","timestamp":1796453278383},
      {"instrument_id":29,"symbol":"SNDK-USD","mark_price":"101.64","timestamp":1796453345383},
      {"instrument_id":20,"symbol":"META-USD","mark_price":"622.45","timestamp":1796453338383},
      {"instrument_id":40,"symbol":"COIN-USD","mark_price":"88.92","timestamp":1796453338383},
      {"instrument_id":6,"symbol":"BTC-USD","mark_price":"60682","timestamp":1796453338383},
      {"instrument_id":16,"symbol":"MSFT-USD","mark_price":"0","timestamp":1796453338383}
    ]
    """
}
