import Foundation

enum PortfolioAssetSnapshot {
    static let filename = "portfolio-holdings-v1.json"

    struct Position {
        let market: String
        let symbol: String
        let currency: String
        let quantity: Double
        let tencentQuoteCode: String?
    }

    struct Reference {
        let amountCNY: Decimal
        let oldestQuoteAt: Date?
        let fxAt: Date?
    }

    static func encode(
        positions: [Position], cash: [String: Double], reference: Reference?,
        capturedAt: Date, extendedQuotes: Bool
    ) throws -> Data {
        let date = ISO8601DateFormatter()
        date.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        let holdings: [[String: Any]] = try positions.sorted { $0.symbol < $1.symbol }.map { position in
            guard position.quantity > 0 else { throw SnapshotError.invalidBalance }
            return [
                "market": position.market, "symbol": position.symbol, "quoteCurrency": position.currency,
                "quantity": try decimalString(position.quantity),
                "tencentQuoteCode": position.tencentQuoteCode.map { $0 as Any } ?? NSNull()
            ]
        }
        let cashRows = try cash.sorted { $0.key < $1.key }.filter { $0.value != 0 }.map { entry in
            ["currency": entry.key, "amount": try decimalString(entry.value)]
        }
        let valuation: Any
        if let reference {
            var minor = reference.amountCNY * 100
            var rounded = Decimal()
            NSDecimalRound(&rounded, &minor, 0, .plain)
            guard !rounded.isNaN else { throw SnapshotError.invalidBalance }
            valuation = [
                "currency": "CNY", "amountMinor": NSDecimalNumber(decimal: rounded).stringValue,
                "oldestQuoteAt": reference.oldestQuoteAt.map { date.string(from: $0) as Any } ?? NSNull(),
                "fxAt": reference.fxAt.map { date.string(from: $0) as Any } ?? NSNull()
            ]
        } else {
            valuation = NSNull()
        }
        let document: [String: Any] = [
            "schemaVersion": 1, "kind": "stockAccountHoldings", "capturedAt": date.string(from: capturedAt),
            "quoteMode": extendedQuotes ? "extended" : "regular", "positions": holdings,
            "cash": cashRows, "referenceValuation": valuation
        ]
        return try JSONSerialization.data(withJSONObject: document, options: [.sortedKeys])
    }

    static func decimal(_ value: Double) -> Decimal? {
        guard value.isFinite, let result = Decimal(string: String(value), locale: Locale(identifier: "en_US_POSIX")),
              !result.isNaN else { return nil }
        return result
    }

    private static func decimalString(_ value: Double) throws -> String {
        guard let decimal = decimal(value) else { throw SnapshotError.invalidBalance }
        return NSDecimalNumber(decimal: decimal).stringValue
    }

    private enum SnapshotError: LocalizedError {
        case invalidBalance

        var errorDescription: String? { "持仓或现金数值无效，无法发布快照。" }
    }
}
