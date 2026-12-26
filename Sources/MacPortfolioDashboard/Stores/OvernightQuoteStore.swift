import Foundation

// Last successful sales are facts, not a short-lived HTTP cache. Expiration may
// change their presentation/eligibility, but must never erase or replace them
// with a different market session's price.
struct OvernightQuoteStore {
    private let fileURL: URL

    init(directoryURL: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let directory = directoryURL ?? support.appendingPathComponent("MacPortfolioDashboard", isDirectory: true)
        fileURL = directory.appendingPathComponent("overnight-quotes-v1.json")
    }

    func load() -> [String: Quote] {
        guard let data = try? Data(contentsOf: fileURL),
              let records = try? JSONDecoder().decode([String: StoredSale].self, from: data) else { return [:] }
        return records.reduce(into: [:]) { result, entry in
            guard let quote = entry.value.quote, entry.key == quote.symbol, OvernightQuotePolicy.isValidSale(quote) else { return }
            result[entry.key] = quote
        }
    }

    private struct StoredSale: Decodable {
        let quote: Quote?
        init(from decoder: Decoder) throws { quote = try? Quote(from: decoder) }
    }

    func save(_ quotes: [String: Quote]) {
        let valid = quotes.filter { $0.key == $0.value.symbol && OvernightQuotePolicy.isValidSale($0.value) }
        guard let data = try? JSONEncoder().encode(valid) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}

enum OvernightQuotePolicy {
    static func isValidSale(_ quote: Quote) -> Bool {
        (quote.sessionPhase == .overnight || quote.sessionPhase == .overnightClose)
            && !EastmoneyExtendedQuote.isEstimatedSnapshot(quote)
            && quote.price.isFinite && quote.price > 0 && quote.change.isFinite && quote.changePct.isFinite
            && USMarketCalendar.overnightTradingDayKey(for: quote.sourceTime) != nil
    }

    static func recording(_ incoming: [Quote], into existing: [String: Quote]) -> [String: Quote] {
        var result = existing
        for quote in incoming where isValidSale(quote) {
            if let old = result[quote.symbol] {
                guard quote.sourceTime >= old.sourceTime else { continue }
                // An equal-timestamp response without a basis cannot undo a
                // previously verified basis for that same sale.
                if quote.sourceTime == old.sourceTime, quote.changeBasis == .unknown, old.changeBasis != .unknown { continue }
            }
            result[quote.symbol] = quote
        }
        return result
    }

    static func retained(_ quote: Quote, at date: Date, reason: String = "本轮未更新") -> Quote {
        let tradeDay = USMarketCalendar.overnightTradingDayKey(for: quote.sourceTime) ?? "未知"
        let currentDay = USMarketCalendar.overnightTradingDayKey(for: date)
            ?? USMarketCalendar.tradingDayKey(for: date)
        let phase = USMarketHours.session(at: date)
        let provider = quote.source.hasPrefix("百度股市通") ? "百度股市通" : (quote.source.hasPrefix("腾讯自选股") ? "腾讯自选股" : "TradingView")
        let sameSession = tradeDay == currentDay && (phase == .overnight || phase == .premarket)
        return Quote(
            symbol: quote.symbol, name: quote.name, price: quote.price,
            change: quote.change, changePct: quote.changePct, changeBasis: quote.changeBasis, sector: quote.sector,
            source: provider + "夜盘缓存（交易日 \(tradeDay)；\(reason)）", sourceTime: quote.sourceTime,
            sessionPhase: .overnight, regularSessionPrice: quote.regularSessionPrice,
            regularSessionChange: quote.regularSessionChange, regularSessionChangePct: quote.regularSessionChangePct,
            vendorSymbol: quote.vendorSymbol, instrumentKind: quote.instrumentKind,
            availability: sameSession ? .cached : .stale
        )
    }

    static func merging(_ incoming: [Quote], requestedSymbols: [String], cache: [String: Quote], at date: Date) -> [Quote] {
        var result = Dictionary(incoming.map { ($0.symbol, $0) }, uniquingKeysWith: { _, new in new })
        for symbol in requestedSymbols {
            guard let saved = cache[symbol] else { continue }
            let received = result[symbol]
            if let received, isValidSale(received), received.sourceTime >= saved.sourceTime,
               received.changeBasis != .unknown || saved.changeBasis == .unknown {
                continue
            }
            result[symbol] = retained(saved, at: date)
        }
        return result.values.sorted { $0.symbol < $1.symbol }
    }
}
