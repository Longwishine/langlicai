// Compile alongside Services/TradingViewOvernightService.swift. This uses the
// production transport and writes only stdout; it never opens a portfolio store.
import Foundation

@main
struct TradingViewOvernightProbe {
    static func main() async throws {
        let requested = ["BOATS:NVDA", "BOATS:AAPL", "BOATS:TSLA", "BOATS:QQQ", "BOATS:SPY", "NASDAQ:NVDA", "NASDAQ:AAPL"]
        let snapshots = try await TradingViewOvernightService(session: .shared).fetch(tickers: requested)
        let formatter = ISO8601DateFormatter()
        let newYork = DateFormatter()
        newYork.timeZone = TimeZone(identifier: "America/New_York")
        newYork.dateFormat = "yyyy-MM-dd HH:mm:ss zzz"
        let rows: [[String: Any]] = snapshots.map { quote in
            var row: [String: Any] = ["ticker": quote.ticker, "price": quote.price,
                "sourceTimeUTC": formatter.string(from: quote.time), "sourceTimeNewYork": newYork.string(from: quote.time)]
            row["vendorChange"] = quote.change
            row["vendorChangePct"] = quote.changePct
            return row
        }
        let output: [String: Any] = ["capturedAtUTC": formatter.string(from: Date()),
            "transport": "Production TradingViewOvernightService / public symbol-page WebSocket",
            "requested": requested, "quotes": rows,
            "note": "Outside overnight hours, BOATS returns the last overnight sale. This does not verify live overnight price movement. Vendor changes must be rebased to the primary market regular close."]
        print(String(decoding: try JSONSerialization.data(withJSONObject: output, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
        guard snapshots.contains(where: { $0.ticker == "BOATS:NVDA" }), snapshots.contains(where: { $0.ticker == "BOATS:AAPL" }) else {
            throw URLError(.cannotParseResponse)
        }
    }
}
