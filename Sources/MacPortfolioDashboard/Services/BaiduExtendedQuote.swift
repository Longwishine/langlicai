import Foundation

/// Only outMarketInfo describes the extended trade. The minute series and update.time
/// can point at the last regular session even while the premarket is open.
enum BaiduExtendedQuote {
    static func parse(_ data: Data, symbol: String, now: Date, regular: Quote? = nil) -> Quote? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = root["ResultCode"], String(describing: code) == "0",
              let result = root["Result"] as? [String: Any], result["code"] == nil,
              let info = result["basicinfos"] as? [String: Any], info["exchange"] as? String == "US",
              (info["code"] as? String)?.uppercased() == symbol,
              let trade = result["outMarketInfo"] as? [String: Any],
              let stamp = trade["time"] as? String, let type = trade["type"],
              let price = number(trade["price"]), price > 0 else { return nil }

        let phase: QuoteSessionPhase
        let label: String
        let calendar = USMarketCalendar.calendar
        let day: Date
        switch (USMarketHours.session(at: now), String(describing: type)) {
        case (.premarket, "1"): phase = .premarket; label = "盘前"; day = now
        case (.postmarket, "2"): phase = .postmarket; label = "盘后"; day = now
        case (.overnight, "3"):
            guard let interval = USMarketCalendar.overnightInterval(containing: now) else { return nil }
            phase = .overnight; label = "夜盘"
            day = stamp.suffix(8).prefix(2) >= "20" ? interval.start : interval.end
        default: return nil
        }
        let year = calendar.component(.year, from: day)
        guard let time = TencentQuoteService.usTimestamp("\(year)-\(stamp)"), time <= now,
              calendar.isDate(time, inSameDayAs: day),
              USMarketHours.session(at: time) == USMarketHours.session(at: now) else { return nil }

        let close = USMarketCalendar.latestRegularClose(at: now)
        let reference = regular.flatMap { q -> Quote? in
            guard q.symbol == symbol, q.sourceTime <= now, q.sourceTime >= close,
                  [.regular, .regularClose, .premarket, .postmarket, .postmarketClose, .overnight, .overnightClose].contains(q.sessionPhase),
                  q.price.isFinite, q.price > 0 else { return nil }
            return q
        }
        // Prefer the application's unadjusted regular close over the vendor's adjusted ETF basis.
        let verifiedClose = reference.flatMap { $0.sessionPhase == .regular ? $0.price : $0.regularSessionPrice }
        let baseline = verifiedClose ?? number(trade["increase"]).map { price - $0 }
        guard let baseline, baseline.isFinite, baseline > 0, (price / baseline * 100).isFinite else { return nil }
        let change = price - baseline
        let name = (info["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Quote(symbol: symbol, name: regular?.name ?? (name.isEmpty ? symbol : name),
            price: price, change: change, changePct: change / baseline * 100,
            changeBasis: phase == .premarket ? .previousClose : .regularClose, sector: regular?.sector,
            source: "百度股市通" + label, sourceTime: time, sessionPhase: phase,
            regularSessionPrice: baseline, regularSessionChange: reference?.regularSessionChange,
            regularSessionChangePct: reference?.regularSessionChangePct,
            vendorSymbol: regular?.vendorSymbol ?? symbol, instrumentKind: regular?.instrumentKind ?? .unknown,
            availability: phase == .overnight && now.timeIntervalSince(time) > 900 ? .cached : .live,
            pricedThrough: time)
    }

    private static func number(_ raw: Any?) -> Double? {
        guard let raw, let value = Double(String(describing: raw)), value.isFinite else { return nil }
        return value
    }
}
