import Foundation

// Verified US listings. Sector labels are local application classifications.
enum USSecurityIdentity {
    static let anthropicSymbol = "ANT"
    static let anthropicName = "Anthropic"
    static let anthropicFullName = "Anthropic, PBC"
    static let anthropicSector = "人工智能/企业软件"
    static let anthropicAliases = ["Anthropic", "Anthropic PBC", "Anthropic, PBC", "Claude"]

    struct Listing {
        let symbol: String
        let name: String
        let fullName: String
        let sector: String
        let aliases: [String]
        let source: String
        var exchange: String = "NASDAQ"

        var primaryTicker: String { "\(exchange):\(symbol)" }
        var vendorSuffix: String { exchange == "NYSE" ? "N" : "OQ" }
    }

    static let tigerBrokers = Listing(
        symbol: "TIGR", name: "老虎证券", fullName: "UP Fintech Holding Limited", sector: "证券经纪",
        aliases: ["老虎证券", "老虎證券", "Tiger Brokers", "UP Fintech Holding Limited", "UP Fintech"],
        source: "UP Fintech 投资者关系；行业为本地映射"
    )

    static let sandisk = Listing(
        symbol: "SNDK", name: "闪迪", fullName: "Sandisk Corporation", sector: "存储设备",
        aliases: ["闪迪", "閃迪", "Sandisk", "Sandisk Corporation", "Sandisk Corp."],
        source: "Sandisk 投资者关系；行业为本地映射"
    )

    static let bankOfAmerica = Listing(
        symbol: "BAC", name: "美国银行", fullName: "Bank of America Corporation", sector: "银行",
        aliases: ["美国银行", "美國銀行", "美银", "美銀", "Bank of America", "Bank of America Corporation", "BofA"],
        source: "Bank of America 投资者关系；行业为本地映射", exchange: "NYSE"
    )

    static let searchListings = [tigerBrokers, sandisk, bankOfAmerica]

    static let listings = [
        Listing(symbol: anthropicSymbol, name: anthropicName, fullName: anthropicFullName,
                sector: anthropicSector, aliases: anthropicAliases, source: "Anthropic/Nasdaq 上市资料；行业为本地映射")
    ] + searchListings

    static func listing(for symbol: String) -> Listing? {
        listings.first { $0.symbol == symbol }
    }

    private static let tickerSymbols = Dictionary(uniqueKeysWithValues: listings.flatMap { listing in
        let symbol = listing.symbol
        return [symbol, listing.primaryTicker, "BOATS:\(symbol)", "US:\(symbol)", "US\(symbol)", "\(symbol).US", "\(symbol).\(listing.vendorSuffix)"].map { ($0, symbol) }
    })
    private static let aliasSymbols = Dictionary(uniqueKeysWithValues: listings.flatMap { listing in
        listing.aliases.map { ($0.uppercased(), listing.symbol) }
    })

    static func listedSymbol(for input: String) -> String? {
        let value = normalizedInput(input)
        return tickerSymbols[value] ?? aliasSymbols[value]
    }

    static func hasConflictingQualifier(_ input: String) -> Bool {
        let value = normalizedInput(input)
        let components = value.split { ":.-/".contains($0) }.map { $0.trimmingCharacters(in: .whitespaces) }
        return components.count > 1 && components.contains { listing(for: $0) != nil } && listedSymbol(for: value) == nil
    }

    private static func normalizedInput(_ input: String) -> String {
        let hasFullWidthASCII = input.unicodeScalars.contains { (0xFF01...0xFF5E).contains($0.value) || $0.value == 0x3000 }
        let halfWidth = hasFullWidthASCII ? (input.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? input) : input
        return halfWidth.split(whereSeparator: \.isWhitespace).joined(separator: " ").uppercased()
    }

    static func mentions(_ listing: Listing, in text: String) -> Bool {
        let text = normalizedInput(text)
        if listing.aliases.contains(where: text.localizedCaseInsensitiveContains) { return true }
        let symbol = NSRegularExpression.escapedPattern(for: listing.symbol)
        let exchange = NSRegularExpression.escapedPattern(for: listing.exchange)
        let suffix = NSRegularExpression.escapedPattern(for: listing.vendorSuffix)
        return text.range(of: #"(?<![A-Z0-9.:/-])(?:(?:\#(exchange)|BOATS|US):|US)?\#(symbol)(?:\.(?:US|\#(suffix)))?(?![A-Z0-9]|[.:/-][A-Z0-9])"#,
                          options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func lacksPreviousRegularClose(symbol: String, at date: Date) -> Bool {
        symbol == "ANT" && USMarketCalendar.tradingDayKey(for: date) == "2026-11-19"
    }

    static func meaningfulMetadata(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !["", "--", "—", "-", "null", "n/a"].contains(value.lowercased()) else { return nil }
        return value
    }

    static func fullName(symbol: String, incoming: String?, existing: String?) -> String? {
        listing(for: symbol)?.fullName ?? meaningfulMetadata(incoming) ?? meaningfulMetadata(existing)
    }

    static func primaryTicker(for symbol: String) -> String? {
        listing(for: symbol)?.primaryTicker
    }
}
