import Foundation
import Testing
@testable import MacPortfolioDashboard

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
        let json = url.lastPathComponent == "instruments" ? Self.instruments : Self.tickers
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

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
