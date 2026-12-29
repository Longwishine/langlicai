import Foundation

enum EastmoneyExtendedQuote {
    static func isEstimatedSnapshot(_ quote: Quote) -> Bool {
        quote.source.hasPrefix("东方财富") && quote.pricedThrough == nil
    }

    static func requestURLs(symbol: String, preferredVendor: String?) -> [URL] {
        let marketBySuffix = [".OQ": 105, ".N": 106, ".AM": 107]
        let vendor = preferredVendor?.uppercased() ?? ""
        let preferred = marketBySuffix.first { vendor.hasSuffix($0.key) }?.value
        let candidates = [preferred].compactMap { $0 } + [105, 106, 107].filter { $0 != preferred }
        let code = symbol.replacingOccurrences(of: ".", with: "_")
        return candidates.compactMap { market in
            var endpoint = URLComponents(string: "https://push2highdec.eastmoney.com/api/qt/stock/get")!
            endpoint.queryItems = [
                URLQueryItem(name: "secid", value: "\(market).\(code)"),
                URLQueryItem(name: "forcect", value: "1"),
                URLQueryItem(name: "fields", value: "f43,f57,f58,f59,f86,f107,f482,f486,f826,f833"),
                URLQueryItem(name: "ut", value: "f057cbcbce2a86e2866ab8877db1d059"),
                URLQueryItem(name: "fltt", value: "1"), URLQueryItem(name: "invt", value: "2"),
                URLQueryItem(name: "dect", value: "1")
            ]
            return endpoint.url
        }
    }

    static func parse(_ data: Data, symbol: String, market: Int, now: Date, regular: Quote?) -> Quote? {
        let code = symbol.replacingOccurrences(of: ".", with: "_")
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              integer(root["rc"]) == 0, let row = root["data"] as? [String: Any],
              let returned = row["f57"] as? String, returned.caseInsensitiveCompare(code) == .orderedSame,
              integer(row["f107"]) == market,
              let precision = integer(row["f59"]), (0...8).contains(precision) else { return nil }

        let phase: QuoteSessionPhase
        let field: String
        let label: String
        switch USMarketHours.session(at: now) {
        case .premarket:
            guard integer(row["f833"]) == 5 else { return nil }
            (phase, field, label) = (.premarket, "f482", "盘前")
        case .overnight:
            guard integer(row["f833"]) == 2 else { return nil }
            (phase, field, label) = (.overnight, "f826", "夜盘")
        case .postmarket:
            (phase, field, label) = (.postmarket, "f486", "盘后")
        case .regular, .closed:
            return nil
        }

        let scale = pow(10, Double(precision))
        guard let raw = integer(row[field]), raw > 0 else { return nil }
        let price = Double(raw) / scale
        let close = USMarketCalendar.latestRegularClose(at: now)
        let providerClose = integer(row["f86"]) == Int(close.timeIntervalSince1970)
            ? integer(row["f43"]).flatMap { $0 > 0 ? Double($0) / scale : nil } : nil
        let regularClose = regular.flatMap { quote -> Double? in
            guard quote.symbol == symbol, quote.sourceTime <= now, quote.sourceTime >= close else { return nil }
            return quote.sessionPhase == .regular || quote.sessionPhase == .regularClose ? quote.price : quote.regularSessionPrice
        }
        let basis = (regularClose ?? providerClose).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        if let basis, !(0.65...1.45).contains(price / basis) { return nil }
        let name = (row["f58"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        // This endpoint reports a snapshot. f86 is the regular close timestamp.
        return Quote(
            symbol: symbol, name: regular?.name ?? name ?? symbol,
            price: price, change: basis.map { price - $0 } ?? 0,
            changePct: basis.map { (price - $0) / $0 * 100 } ?? 0,
            changeBasis: basis == nil ? .unknown : phase == .premarket ? .previousClose : .regularClose,
            sector: regular?.sector, source: "东方财富\(label)快照", sourceTime: now, sessionPhase: phase,
            regularSessionPrice: basis, vendorSymbol: "\(market).\(code)",
            instrumentKind: regular?.instrumentKind ?? .stock, availability: .cached
        )
    }

    private static func integer(_ raw: Any?) -> Int? {
        raw.flatMap { Int(String(describing: $0)) }
    }
}
