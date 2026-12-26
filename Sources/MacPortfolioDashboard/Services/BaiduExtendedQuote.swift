import Foundation

/// Only outMarketInfo describes the extended trade. The minute series and update.time
/// can point at the last regular session even while the premarket is open.
enum BaiduExtendedQuote {
    static func parse(_ data: Data, symbol: String, now: Date, regular: Quote? = nil) -> Quote? {
        guard let (result, info) = verifiedResult(data, symbol: symbol),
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

    static func regularMinutes(_ data: Data, symbol: String, now: Date) -> [TencentMinutePricePoint] {
        guard let (result, _) = verifiedResult(data, symbol: symbol),
              let rows = result["priceinfo"] as? [[String: Any]] else { return [] }
        let cutoff = now.addingTimeInterval(-7 * 86_400)
        var points: [Date: TencentMinutePricePoint] = [:]
        for row in rows {
            guard let seconds = number(row["time"]), let price = number(row["price"]), price > 0 else { continue }
            let stamp = Date(timeIntervalSince1970: seconds)
            guard stamp >= cutoff, stamp <= now else { continue }
            let regular = USMarketHours.session(at: stamp) == .regular ||
                (USMarketCalendar.isTradingDay(stamp) && USMarketCalendar.minutesSinceStartOfDay(stamp) == USMarketCalendar.regularCloseMinutes(on: stamp))
            guard regular else { continue }
            points[stamp] = TencentMinutePricePoint(symbol: symbol, market: .us, timestamp: stamp, price: price)
        }
        return points.values.sorted { $0.timestamp < $1.timestamp }
    }

    static func overnightTrade(_ data: Data, symbol: String, now: Date, regular: Quote?) -> Quote? {
        guard let window = USMarketCalendar.overnightInterval(containing: now),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              number(root["ResultCode"]) == 0, let result = root["Result"] as? [String: Any],
              result["period"] as? String == "overnight", result["currentSection"] as? String == "NIGHT",
              let sessions = result["sessionQuote"] as? [String: Any],
              let night = sessions["night"] as? [String: Any],
              number(night["type"]) == 3, night["tradeSection"] as? String == "NIGHT",
              let rows = result["detailInfos"] as? [[String: Any]] else { return nil }
        if let info = result["basicinfos"] as? [String: Any] {
            guard (info["code"] as? String)?.uppercased() == symbol, info["exchange"] as? String == "US" else { return nil }
        }
        let verified = rows.compactMap { row -> (Date, Double)? in
            guard let seconds = number(row["time"]), let price = number(row["price"]), price > 0,
                  let volume = number(row["volume"]), volume > 0 else { return nil }
            let stamp = Date(timeIntervalSince1970: seconds)
            guard stamp >= window.start, stamp < window.end, stamp <= now else { return nil }
            return (stamp, price)
        }
        guard let (time, price) = verified.max(by: { $0.0 < $1.0 }) else { return nil }
        let close = USMarketCalendar.latestRegularClose(at: now)
        let regularPrice = regular.flatMap { quote -> Double? in
            guard quote.symbol == symbol, quote.sourceTime >= close, quote.sourceTime <= now else { return nil }
            return quote.sessionPhase == .regular || quote.sessionPhase == .regularClose ? quote.price : quote.regularSessionPrice
        }
        let boardClose = sessions["regular"] as? [String: Any]
        let boardPrice: Double? = if let boardClose, boardClose["tradeSection"] as? String == "TRADE",
            let seconds = number(boardClose["timestamp"]), seconds >= close.timeIntervalSince1970,
            USMarketCalendar.calendar.isDate(Date(timeIntervalSince1970: seconds), inSameDayAs: close) {
            number(boardClose["price"])
        } else { nil }
        let basis = (regularPrice ?? boardPrice).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        return Quote(
            symbol: symbol, name: regular?.name ?? symbol, price: price,
            change: basis.map { price - $0 } ?? 0, changePct: basis.map { (price - $0) / $0 * 100 } ?? 0,
            changeBasis: basis == nil ? .unknown : .regularClose, sector: regular?.sector,
            source: "百度股市通夜盘", sourceTime: time, sessionPhase: .overnight,
            regularSessionPrice: basis, vendorSymbol: regular?.vendorSymbol ?? symbol,
            instrumentKind: regular?.instrumentKind ?? .stock,
            availability: now.timeIntervalSince(time) > 900 ? .cached : .live, pricedThrough: time
        )
    }

    private static func verifiedResult(_ data: Data, symbol: String) -> (result: [String: Any], info: [String: Any])? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = root["ResultCode"], String(describing: code) == "0",
              let result = root["Result"] as? [String: Any], result["code"] == nil,
              let info = result["basicinfos"] as? [String: Any], info["exchange"] as? String == "US",
              (info["code"] as? String)?.uppercased() == symbol else { return nil }
        return (result, info)
    }

    private static func number(_ raw: Any?) -> Double? {
        guard let raw, let value = Double(String(describing: raw)), value.isFinite else { return nil }
        return value
    }
}
