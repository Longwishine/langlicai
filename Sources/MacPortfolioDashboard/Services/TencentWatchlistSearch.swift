import Foundation

enum TencentWatchlistSearch {
    struct Match: Identifiable {
        let symbol: String
        let name: String
        let market: TradingMarket
        let kind: SecurityInstrumentKind

        var id: String { symbol }
    }

    static func fetch(_ query: String) async throws -> [Match] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.count <= 48 else { return [] }
        var components = URLComponents(string: "https://smartbox.gtimg.cn/s3/")!
        components.queryItems = [URLQueryItem(name: "v", value: "2"), URLQueryItem(name: "q", value: query),
                                 URLQueryItem(name: "t", value: "all")]
        guard let url = components.url else { return [] }
        return try await MarketFeedActivity.track(.search, hasData: { !$0.isEmpty }) {
            let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 5))
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  data.count <= 64_000, let text = String(data: data, encoding: .utf8) else { throw URLError(.badServerResponse) }
            return parse(text)
        }
    }

    static func parse(_ response: String) -> [Match] {
        guard let start = response.firstIndex(of: "\""), let end = response.lastIndex(of: "\""), start < end else { return [] }
        let payload = response[response.index(after: start)..<end]
        var matches: [Match] = []
        var seen = Set<String>()
        for row in payload.split(separator: "^") {
            let fields = row.split(separator: "~", omittingEmptySubsequences: false)
            guard fields.count >= 5 else { continue }
            let type = fields[4].uppercased()
            guard !["ZS", "QZ", "NX", "QH"].contains(type) else { continue }
            let market: TradingMarket
            var raw = String(fields[1]).uppercased()
            switch fields[0].lowercased() {
            case "hk": market = .hongKong
            case "sh", "sz", "bj": market = .chinaA
            case "us":
                market = .us
                guard !raw.hasSuffix(".PS"), !raw.hasSuffix(".PK") else { continue }
                raw = raw.replacingOccurrences(of: #"\.(OQ|N|AM|XQ)$"#, with: "", options: .regularExpression)
            default: continue
            }
            guard let symbol = TencentQuoteService.lookupSymbol(from: raw, market: market), seen.insert(symbol).inserted else { continue }
            let encodedName = Data("\"\(fields[2])\"".utf8)
            let name = (try? JSONDecoder().decode(String.self, from: encodedName)) ?? String(fields[2])
            let kind: SecurityInstrumentKind = type.contains("ETF") ? .etf : (type.contains("LOF") || type == "FJ" ? .fund : .stock)
            matches.append(Match(symbol: symbol, name: name.isEmpty ? symbol : name, market: market, kind: kind))
        }
        return matches
    }
}
