import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("东财行情市场路由与故障切换", .serialized)
struct EastmoneyQuoteTests {
    @Test("NYSE 正确识别交易所，USB 不截断为 B，保留行情时间")
    func resolvesNYSEAndPreservesTicker() async throws {
        let session = stub { request in
            let url = request.url!
            let items = URLComponents(string: url.absoluteString)?.queryItems ?? []
            if url.host == "searchapi.eastmoney.com" {
                #expect(items.first { $0.name == "input" }?.value == "USB")
                return Data(#"{"QuotationCodeTable":{"Data":[{"Code":"USB","MktNum":"106","QuoteID":"106.USB"}]}}"#.utf8)
            }
            #expect(url.absoluteString.contains("secids=105.USB,106.USB,107.USB"), "Unexpected request: \(url.absoluteString)")
            return Data(#"{"rc":0,"data":{"diff":[{"f2":50.25,"f12":"USB","f13":106,"f14":"美国合众银行","f18":50,"f4":0.25,"f3":0.5,"f124":1794557495}]}}"#.utf8)
        }
        let quote = try #require(await EastmoneyLiveContextService(session: session).fetchQuote(for: EastmoneySecurityReference(code: "USB", market: .us)))
        #expect(quote.price == 50.25 && quote.changePct == 0.5)
        #expect(quote.quoteTime == Date(timeIntervalSince1970: 1794557495))
    }

    @Test("主行情节点断开后使用另一官方节点")
    func alternateHost() async throws {
        let session = stub { request in
            let secids = URLComponents(string: request.url!.absoluteString)?.queryItems?.first { $0.name == "secids" }?.value
            #expect(secids == "1.512400")
            if request.url?.host == "push2.eastmoney.com" { throw URLError(.networkConnectionLost) }
            #expect(request.url?.host == "82.push2.eastmoney.com")
            return Data(#"{"rc":0,"data":{"f43":2.265,"f57":"512400","f58":"有色ETF"}}"#.utf8)
        }
        let quote = try #require(await EastmoneyLiveContextService(session: session).fetchQuote(for: EastmoneySecurityReference(code: "512400", market: .chinaA)))
        #expect(quote.price == 2.265)
    }

    @Test("单次请求覆盖美股交易所，不依赖额外建议接口")
    func marketFallbackWithoutSuggestion() async throws {
        let session = stub { request in
            let url = request.url!
            if url.host == "searchapi.eastmoney.com" { throw URLError(.timedOut) }
            let secid = URLComponents(string: url.absoluteString)?.queryItems?.first { $0.name == "secids" }?.value
            #expect(secid == "105.TSM,106.TSM,107.TSM")
            return Data(#"{"rc":0,"data":{"f43":300,"f57":"TSM","f58":"台积电"}}"#.utf8)
        }
        #expect(try await EastmoneyLiveContextService(session: session).fetchQuote(for: EastmoneySecurityReference(code: "TSM", market: .us))?.price == 300)
    }

    @Test("无报价和错证券响应明确失败，不伪造当前价格")
    func unavailableQuotes() async {
        for data in [#"{"rc":0,"data":{"f43":"-","f57":"512400"}}"#, #"{"rc":0,"data":{"f43":1,"f57":"600519"}}"#] {
            let service = EastmoneyLiveContextService(session: stub { _ in Data(data.utf8) }, allowsQuoteFallback: false)
            do {
                _ = try await service.fetchQuote(for: EastmoneySecurityReference(code: "512400", market: .chinaA))
                Issue.record("不可用行情不应成功返回")
            } catch { #expect(!error.localizedDescription.isEmpty) }
        }
    }

    @Test("东财断连自动补充腾讯报价并保留真实来源与时间")
    func tencentFallbackHasExplicitProvenance() async throws {
        let session = stub { request in
            guard request.url?.host == "qt.gtimg.cn" else { throw URLError(.networkConnectionLost) }
            var fields = Array(repeating: "", count: 90)
            fields[1] = "Microsoft"; fields[2] = "MSFT"; fields[3] = "200"; fields[4] = "198"
            fields[30] = "2026-11-13 16:00:00"; fields[31] = "2"; fields[32] = "1.01"
            return Data(("v_usMSFT=\"" + fields.joined(separator: "~") + "\";").utf8)
        }
        let quote = try #require(await EastmoneyLiveContextService(session: session).fetchQuote(for: EastmoneySecurityReference(code: "MSFT", market: .us)))
        #expect(quote.price == 200 && quote.sourceName == "腾讯备用行情")
        #expect(quote.url.contains("qt.gtimg.cn") && quote.fallbackReason != nil && quote.quoteTime != nil)
    }

    @Test("真实接口覆盖纳斯达克、NYSE、美股ETF、港股和A股ETF", .timeLimit(.minutes(2)))
    func liveQuotesAcrossMarkets() async throws {
        guard ProcessInfo.processInfo.environment["EASTMONEY_LIVE_INTEGRATION"] == "1" else { return }
        let service = EastmoneyLiveContextService()
        let codes = ["MSFT", "TSM", "SMH", "USB", "HK00700", "512400"]
        let references = codes.map { EastmoneySecurityReference(code: $0, market: TradingMarket.inferred(from: $0)) }
        let quotes = try await service.fetchQuotes(for: references)
        #expect(quotes.count == codes.count)
        for code in codes {
            let quote = try #require(quotes.first { $0.code == code })
            #expect(quote.code == code && quote.price.isFinite && quote.price > 0)
            #expect(quote.quoteTime != nil)
            print("Quote live: \(code) price=\(quote.price), source=\(quote.sourceName), quoteTime=\(String(describing: quote.quoteTime))")
        }
    }

    private func stub(_ handler: @escaping (URLRequest) throws -> Data) -> URLSession {
        let id = QuoteStubURLProtocol.register(handler)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [QuoteStubURLProtocol.self]
        configuration.httpAdditionalHeaders = ["X-Ledger-Quote-Test": id]
        return URLSession(configuration: configuration)
    }
}

private final class QuoteStubURLProtocol: URLProtocol {
    private static var handlers: [String: (URLRequest) throws -> Data] = [:]
    private static let lock = NSLock()
    static func register(_ handler: @escaping (URLRequest) throws -> Data) -> String {
        let id = UUID().uuidString
        lock.lock(); defer { lock.unlock() }
        handlers[id] = handler
        return id
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            Self.lock.lock()
            let handler = Self.handlers[request.value(forHTTPHeaderField: "X-Ledger-Quote-Test") ?? ""]
            Self.lock.unlock()
            guard let handler else { throw URLError(.badServerResponse) }
            let data = try handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type":"application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}
