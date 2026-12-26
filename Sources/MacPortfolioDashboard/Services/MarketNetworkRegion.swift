import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum MarketNetworkRegion: Equatable, Sendable {
    case country(String)
    case domesticSourcesOnly
    case unknown

    var prefersRegularQuotes: Bool { self == .country("CN") || self == .domesticSourcesOnly }

    static func parseTrace(_ text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix("loc=") {
            if let code = validCode(String(line.dropFirst(4))) { return code }
        }
        return nil
    }

    static func parseCountry(_ data: Data) -> String? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let country = root["country"] as? String else { return nil }
        return validCode(country)
    }

    static func detect(session: URLSession = .shared) async -> Self {
        for endpoint in ["https://www.cloudflare.com/cdn-cgi/trace", "https://1.1.1.1/cdn-cgi/trace"] {
            if let data = await request(endpoint, session: session),
               let text = String(data: data, encoding: .utf8), let country = parseTrace(text) {
                return .country(country)
            }
        }
        if let data = await request("https://api.country.is/", session: session),
           let country = parseCountry(data) {
            return .country(country)
        }
        if let data = await request("https://qt.gtimg.cn/q=sh000001", session: session),
           String(decoding: data, as: UTF8.self).contains("v_sh000001=") {
            return .domesticSourcesOnly
        }
        return .unknown
    }

    private static func validCode(_ raw: String) -> String? {
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.range(of: #"^[A-Z]{2}$"#, options: .regularExpression) != nil else { return nil }
        return code
    }

    private static func request(_ endpoint: String, session: URLSession) async -> Data? {
        guard !Task.isCancelled, let url = URL(string: endpoint) else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3.5)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 8_192 else { return nil }
        return data
    }
}

actor ColdStartMarketNetworkProbe {
    static let shared = ColdStartMarketNetworkProbe()
    private var hasRun = false

    func runOnce() async -> MarketNetworkRegion? {
        guard !hasRun else { return nil }
        hasRun = true
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 3.5
        configuration.timeoutIntervalForResource = 5
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let region = await MarketNetworkRegion.detect(session: session)
        if Task.isCancelled { hasRun = false; return nil }
        await MarketFeedActivity.shared.record(.region, region == .unknown ? .failed : .data)
        return region
    }
}
