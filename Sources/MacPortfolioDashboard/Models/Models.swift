import Foundation
import SwiftUI

enum Currency: String, CaseIterable, Identifiable, Codable {
    case usd = "USD"
    case cny = "CNY"
    case hkd = "HKD"

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .usd: return "$"
        case .cny: return "¥"
        case .hkd: return "$"
        }
    }
}

enum TradingMarket: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case us
    case chinaA
    case hongKong

    var id: String { rawValue }

    var title: String {
        switch self {
        case .us: return "美股"
        case .chinaA: return "A股"
        case .hongKong: return "港股"
        }
    }

    var currency: Currency {
        switch self {
        case .us: return .usd
        case .chinaA: return .cny
        case .hongKong: return .hkd
        }
    }

    static func inferred(from symbol: String) -> TradingMarket {
        let normalized = normalizedSymbol(symbol)
        if normalized.hasPrefix("HK"), normalized.dropFirst(2).allSatisfy(\.isNumber) {
            return .hongKong
        }
        if normalized.count == 6, normalized.allSatisfy(\.isNumber) {
            return .chinaA
        }
        return .us
    }

    static func normalizedSymbol(_ symbol: String) -> String {
        let trimmed = symbol.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if let listed = USSecurityIdentity.listedSymbol(for: trimmed) { return listed }
        if trimmed.hasPrefix("HK") {
            let digits = String(trimmed.dropFirst(2)).filter(\.isNumber)
            guard !digits.isEmpty, digits.count <= 5 else { return trimmed }
            return "HK" + String(repeating: "0", count: max(0, 5 - digits.count)) + digits
        }
        if trimmed.allSatisfy(\.isNumber), !trimmed.isEmpty, trimmed.count < 6 {
            return "HK" + String(repeating: "0", count: 5 - trimmed.count) + trimmed
        }
        return trimmed
    }
}

enum RegularSessionHighlightMarket: String, CaseIterable, Identifiable, Sendable {
    case chinaA
    case us

    var id: String { rawValue }

    var title: String {
        switch self {
        case .chinaA: return "A股"
        case .us: return "美股"
        }
    }

    var market: TradingMarket {
        switch self {
        case .chinaA: return .chinaA
        case .us: return .us
        }
    }

    func contains(_ date: Date) -> Bool {
        MarketTradingStatus.phase(for: market, at: date) == .regular
    }

    static func portfolioDefault(for holdings: [Holding]) -> RegularSessionHighlightMarket {
        let activeMarkets = Set(holdings.filter { $0.marketValue > 0 }.map(\.market))
        return activeMarkets.contains(.chinaA) && !activeMarkets.contains(.us) ? .chinaA : .us
    }
}

struct Holding: Identifiable, Hashable {
    var id: String { code }
    let code: String
    let name: String
    let shares: Double
    let cost: Double
    var price: Double
    var priceChange: Double
    var priceChangePct: Double
    let sector: String
    let market: TradingMarket
    let currency: Currency

    init(
        code: String,
        name: String,
        shares: Double,
        cost: Double,
        price: Double,
        priceChange: Double,
        priceChangePct: Double,
        sector: String,
        market: TradingMarket? = nil,
        currency: Currency? = nil
    ) {
        let normalizedCode = TradingMarket.normalizedSymbol(code)
        let inferredMarket = TradingMarket.inferred(from: normalizedCode)
        let resolvedMarket = normalizedCode.isEmpty ? (market ?? inferredMarket) : inferredMarket
        self.code = normalizedCode
        self.name = name
        self.shares = shares
        self.cost = cost
        self.price = price
        self.priceChange = priceChange
        self.priceChangePct = priceChangePct
        self.sector = sector
        self.market = resolvedMarket
        self.currency = normalizedCode.isEmpty ? (currency ?? resolvedMarket.currency) : resolvedMarket.currency
    }

    var marketValue: Double { shares * price }
    var costBasis: Double { shares * cost }
    var pnl: Double { marketValue - costBasis }
    var pnlPct: Double { costBasis == 0 ? 0 : pnl / costBasis * 100 }
}

enum PortfolioTransactionKind: String, Codable, CaseIterable, Identifiable {
    case deposit
    case withdrawal
    case buy
    case sell

    var id: String { rawValue }

    var title: String {
        switch self {
        case .deposit: return "入金"
        case .withdrawal: return "出金"
        case .buy: return "买入"
        case .sell: return "卖出"
        }
    }
}

enum PortfolioDecimal {
    static let locale = Locale(identifier: "en_US_POSIX")

    static func parse(_ source: String) -> Decimal? {
        Decimal(string: source.trimmingCharacters(in: .whitespacesAndNewlines), locale: locale)
    }

    static func fromDouble(_ value: Double) -> Decimal? {
        guard value.isFinite else { return nil }
        return parse(String(value))
    }

    static func double(_ value: Decimal) -> Double {
        NSDecimalNumber(decimal: value).doubleValue
    }

    static func matchesDouble(_ value: Decimal, _ candidate: Double) -> Bool {
        guard isFinite(value), candidate.isFinite, let candidateDecimal = fromDouble(candidate) else { return false }
        let difference = abs(value - candidateDecimal)
        let relativeTolerance = abs(candidateDecimal) * Decimal(string: "0.000000000000001")!
        let tolerance = max(relativeTolerance, Decimal(string: "0.000000000000001")!)
        return difference <= tolerance
    }

    static func isFinite(_ value: Decimal) -> Bool {
        double(value).isFinite
    }

    static func tradeAmountMatches(shares: Decimal, price: Decimal, amount: Decimal) -> Bool {
        guard isFinite(shares), shares > .zero,
              isFinite(price), price > .zero,
              isFinite(amount), amount > .zero else { return false }
        let product = shares * price
        guard isFinite(product) else { return false }
        let tolerance = max(abs(product) * Decimal(string: "0.00000001")!, Decimal(string: "0.000001")!)
        return abs(product - amount) <= tolerance
    }

    static func plainString(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue
    }
}

struct PortfolioTransaction: Identifiable, Codable, Hashable {
    var id: UUID
    var sequence: Int64
    var kind: PortfolioTransactionKind
    var date: Date
    var symbol: String
    var name: String
    var shares: Double
    var price: Double
    var amount: Double
    var note: String
    var isVoided: Bool
    var market: TradingMarket
    var currency: Currency
    var marketVerified: Bool
    // Keep exact decimal values across local JSON replay and CSV/OneDrive round trips.
    var csvDecimals: CSVDecimals?

    struct CSVDecimals: Codable, Hashable {
        let shares: String
        let price: String
        let amount: String
    }

    init(
        id: UUID = UUID(),
        sequence: Int64 = 0,
        kind: PortfolioTransactionKind,
        date: Date = Date(),
        symbol: String = "",
        name: String = "",
        shares: Double = 0,
        price: Double = 0,
        amount: Double = 0,
        note: String = "",
        isVoided: Bool = false,
        market: TradingMarket? = nil,
        currency: Currency? = nil,
        marketVerified: Bool = true,
        csvDecimals: CSVDecimals? = nil
    ) {
        self.id = id
        self.sequence = sequence
        self.kind = kind
        self.date = date
        self.symbol = TradingMarket.normalizedSymbol(symbol)
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.shares = shares
        self.price = price
        self.amount = amount
        self.note = note
        self.isVoided = isVoided
        self.marketVerified = marketVerified
        self.csvDecimals = csvDecimals
        let inferredMarket = TradingMarket.inferred(from: self.symbol)
        let usesDeclaredMarket = self.symbol.isEmpty || kind == .deposit || kind == .withdrawal
        let resolvedMarket = usesDeclaredMarket ? (market ?? inferredMarket) : inferredMarket
        self.market = resolvedMarket
        self.currency = usesDeclaredMarket ? (currency ?? resolvedMarket.currency) : resolvedMarket.currency
    }

    var preciseShares: Decimal { PortfolioDecimal.parse(csvDecimals?.shares ?? "") ?? PortfolioDecimal.fromDouble(shares) ?? .zero }
    var precisePrice: Decimal { PortfolioDecimal.parse(csvDecimals?.price ?? "") ?? PortfolioDecimal.fromDouble(price) ?? .zero }
    var preciseAmount: Decimal {
        if let stored = PortfolioDecimal.parse(csvDecimals?.amount ?? "") { return stored }
        // Legacy JSON did not carry the decimal CSV fields and may contain a binary
        // Double product. Reconstruct only those older trade amounts from decimal inputs.
        if kind == .buy || kind == .sell {
            return preciseShares * precisePrice
        }
        return PortfolioDecimal.fromDouble(amount) ?? .zero
    }

    enum CodingKeys: String, CodingKey {
        case id, sequence, kind, date, timestamp, symbol, name, shares, price, amount, note, isVoided, market, currency
        case marketVerified, csvDecimals
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedSymbol = try container.decodeIfPresent(String.self, forKey: .symbol) ?? ""
        let normalizedSymbol = TradingMarket.normalizedSymbol(decodedSymbol)
        let inferredMarket = TradingMarket.inferred(from: normalizedSymbol)
        let decodedMarket = try container.decodeIfPresent(TradingMarket.self, forKey: .market) ?? inferredMarket
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.sequence = try container.decodeIfPresent(Int64.self, forKey: .sequence) ?? 0
        self.kind = try container.decode(PortfolioTransactionKind.self, forKey: .kind)
        if let timestamp = try container.decodeIfPresent(Double.self, forKey: .timestamp) {
            guard timestamp.isFinite else {
                throw DecodingError.dataCorruptedError(forKey: .timestamp, in: container, debugDescription: "Invalid transaction timestamp")
            }
            self.date = Date(timeIntervalSince1970: timestamp)
        } else {
            self.date = try container.decode(Date.self, forKey: .date)
        }
        self.symbol = normalizedSymbol
        self.name = (try container.decodeIfPresent(String.self, forKey: .name) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.shares = try container.decodeIfPresent(Double.self, forKey: .shares) ?? 0
        self.price = try container.decodeIfPresent(Double.self, forKey: .price) ?? 0
        self.amount = try container.decodeIfPresent(Double.self, forKey: .amount) ?? 0
        self.note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        self.isVoided = try container.decodeIfPresent(Bool.self, forKey: .isVoided) ?? false
        self.marketVerified = try container.decodeIfPresent(Bool.self, forKey: .marketVerified) ?? true
        self.csvDecimals = try container.decodeIfPresent(CSVDecimals.self, forKey: .csvDecimals)
        let usesDeclaredMarket = normalizedSymbol.isEmpty || kind == .deposit || kind == .withdrawal
        self.market = usesDeclaredMarket ? decodedMarket : inferredMarket
        self.currency = usesDeclaredMarket
            ? (try container.decodeIfPresent(Currency.self, forKey: .currency) ?? decodedMarket.currency)
            : inferredMarket.currency
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(sequence, forKey: .sequence)
        try container.encode(kind, forKey: .kind)
        // Retain the legacy ISO date for older readers, plus full precision for migration.
        try container.encode(date, forKey: .date)
        try container.encode(date.timeIntervalSince1970, forKey: .timestamp)
        try container.encode(symbol, forKey: .symbol)
        try container.encode(name, forKey: .name)
        try container.encode(shares, forKey: .shares)
        try container.encode(price, forKey: .price)
        try container.encode(amount, forKey: .amount)
        try container.encode(note, forKey: .note)
        try container.encode(isVoided, forKey: .isVoided)
        try container.encode(market, forKey: .market)
        try container.encode(currency, forKey: .currency)
        if !marketVerified { try container.encode(false, forKey: .marketVerified) }
        try container.encodeIfPresent(csvDecimals, forKey: .csvDecimals)
    }

}

struct PortfolioRealizedSale: Identifiable, Equatable {
    let id: UUID
    let date: Date
    let symbol: String
    let name: String
    let currency: Currency
    let soldShares: Double
    let salePrice: Double
    let preciseSalePrice: Decimal
    let averageBuyPrice: Double?
    let releasedCost: Double?
    let proceeds: Double?
    let preciseAverageBuyPrice: Decimal?
    let preciseReleasedCost: Decimal?
    let preciseProceeds: Decimal?

    var precisePnl: Decimal? {
        guard let preciseProceeds, let preciseReleasedCost else { return nil }
        return preciseProceeds - preciseReleasedCost
    }

    var preciseUnitSpread: Decimal? {
        guard let preciseAverageBuyPrice else { return nil }
        return preciseSalePrice - preciseAverageBuyPrice
    }

    var unitSpread: Double? { averageBuyPrice.map { salePrice - $0 } }

    var pnl: Double? {
        guard let precisePnl else { return nil }
        let result = PortfolioDecimal.double(precisePnl)
        return result.isFinite ? result : nil
    }

    init(
        transaction: PortfolioTransaction,
        positionName: String? = nil,
        soldShares: Double? = nil,
        averageBuyPrice: Double? = nil,
        releasedCost: Double? = nil,
        proceeds: Double? = nil,
        preciseAverageBuyPrice: Decimal? = nil,
        preciseReleasedCost: Decimal? = nil,
        preciseProceeds: Decimal? = nil
    ) {
        id = transaction.id
        date = transaction.date
        symbol = transaction.symbol
        name = transaction.name.isEmpty ? (positionName ?? transaction.symbol) : transaction.name
        currency = transaction.currency
        self.soldShares = soldShares ?? transaction.shares
        salePrice = transaction.price
        preciseSalePrice = transaction.precisePrice
        self.averageBuyPrice = averageBuyPrice.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.releasedCost = releasedCost.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.proceeds = proceeds ?? (transaction.amount.isFinite && transaction.amount > 0 ? transaction.amount : nil)
        self.preciseAverageBuyPrice = preciseAverageBuyPrice ?? averageBuyPrice.flatMap(PortfolioDecimal.fromDouble)
        self.preciseReleasedCost = preciseReleasedCost ?? releasedCost.flatMap(PortfolioDecimal.fromDouble)
        let resolvedProceeds = proceeds ?? (transaction.amount.isFinite && transaction.amount > 0 ? transaction.amount : nil)
        self.preciseProceeds = preciseProceeds ?? resolvedProceeds.flatMap(PortfolioDecimal.fromDouble)
    }
}

struct PortfolioRealizedSaleGroup: Identifiable {
    struct Key: Hashable {
        let symbol: String
        let currency: Currency
    }

    let id: Key
    let sales: [PortfolioRealizedSale]
    let name: String
    let soldShares: Double
    let proceeds: Double?
    let releasedCost: Double?
    let pnl: Double?
    let preciseProceeds: Decimal?
    let preciseReleasedCost: Decimal?
    let precisePnl: Decimal?

    private init(id: Key, sales: [PortfolioRealizedSale]) {
        self.id = id
        self.sales = sales
        name = sales.first { !$0.name.isEmpty && $0.name != id.symbol }?.name ?? id.symbol
        soldShares = sales.reduce(0) { $0 + $1.soldShares }
        proceeds = Self.total(sales, value: \.proceeds)
        releasedCost = Self.total(sales, value: \.releasedCost)
        preciseProceeds = Self.preciseTotal(sales, value: \.preciseProceeds)
        preciseReleasedCost = Self.preciseTotal(sales, value: \.preciseReleasedCost)
        precisePnl = Self.preciseTotal(sales, value: \.precisePnl)
        pnl = precisePnl.map(PortfolioDecimal.double)
    }

    static func group(_ sales: [PortfolioRealizedSale]) -> [Self] {
        Dictionary(grouping: sales) { Key(symbol: $0.symbol, currency: $0.currency) }
            .map { Self(id: $0.key, sales: $0.value) }
            .sorted {
                ($0.id.symbol, $0.id.currency.rawValue) < ($1.id.symbol, $1.id.currency.rawValue)
            }
    }

    private static func total(_ sales: [PortfolioRealizedSale], value: KeyPath<PortfolioRealizedSale, Double?>) -> Double? {
        var result = 0.0
        for sale in sales {
            guard let amount = sale[keyPath: value] else { return nil }
            result += amount
        }
        return result.isFinite ? result : nil
    }

    private static func preciseTotal(_ sales: [PortfolioRealizedSale], value: KeyPath<PortfolioRealizedSale, Decimal?>) -> Decimal? {
        var result = Decimal.zero
        for sale in sales {
            guard let amount = sale[keyPath: value] else { return nil }
            result += amount
        }
        return result
    }
}

struct PortfolioOverviewValuation {
    let hasLedger: Bool
    var cash: Double = 0
    var marketValue: Double = 0
    var costBasis: Double = 0
    var marketValuesBySymbol: [String: Double] = [:]
    var missingQuoteCount = 0
    var missingExchangeRate = false
    var includesManualPrice = false
    var includesHistoricalPrice = false

    var isComplete: Bool {
        hasLedger && missingQuoteCount == 0 && !missingExchangeRate
            && (marketValue + cash).isFinite && pnl.isFinite && (cash + costBasis).isFinite
    }

    var total: Double { marketValue + cash }
    var pnl: Double { marketValue - costBasis }
    var pnlPercent: Double? {
        let basis = cash + costBasis
        guard isComplete, basis > 0 else { return nil }
        let percent = pnl / basis * 100
        return percent.isFinite ? percent : nil
    }

    private var allocationBase: Double { max(0, cash) + marketValue }
    var cashWeight: Double? { allocationBase > 0 ? max(0, cash) / allocationBase * 100 : nil }
    var positionWeight: Double? { allocationBase > 0 ? marketValue / allocationBase * 100 : nil }

    func positionWeight(for symbol: String) -> Double? {
        guard isComplete, allocationBase > 0, let marketValue = marketValuesBySymbol[symbol] else { return nil }
        return marketValue / allocationBase * 100
    }
}

struct PortfolioHoldingShareValuation {
    let quote: Quote?
    let referencePrice: Double?
    let marketValue: Double?
    let costBasis: Double?
    let pnl: Double?

    var latestPrice: Double? { quote?.price }
    var returnPercent: Double? {
        guard let latestPrice, let referencePrice, referencePrice > 0 else { return nil }
        let percent = (latestPrice - referencePrice) / referencePrice * 100
        return percent.isFinite ? percent : nil
    }
}

struct PortfolioRealizedPerformance: Equatable {
    // Realized amount fields are normalized to this currency at calculation time.
    var amountCurrency: Currency = .usd
    var gainAmount: Double = 0
    var lossAmount: Double = 0
    var preciseGainAmount: Decimal = .zero
    var preciseLossAmount: Decimal = .zero
    var profitableCount: Int = 0
    var losingCount: Int = 0
    var flatCount: Int = 0
    var unavailableCount: Int = 0

    init(
        gainAmount: Double = 0,
        lossAmount: Double = 0,
        profitableCount: Int = 0,
        losingCount: Int = 0,
        flatCount: Int = 0,
        unavailableCount: Int = 0,
        preciseGainAmount: Decimal? = nil,
        preciseLossAmount: Decimal? = nil,
        amountCurrency: Currency = .usd
    ) {
        self.amountCurrency = amountCurrency
        self.preciseGainAmount = preciseGainAmount ?? PortfolioDecimal.fromDouble(gainAmount) ?? .zero
        self.preciseLossAmount = preciseLossAmount ?? PortfolioDecimal.fromDouble(lossAmount) ?? .zero
        self.gainAmount = PortfolioDecimal.double(self.preciseGainAmount)
        self.lossAmount = PortfolioDecimal.double(self.preciseLossAmount)
        self.profitableCount = profitableCount
        self.losingCount = losingCount
        self.flatCount = flatCount
        self.unavailableCount = unavailableCount
    }

    var netAmount: Double { gainAmount - lossAmount }
    var preciseNetAmount: Decimal { preciseGainAmount - preciseLossAmount }
    var calculatedSaleCount: Int { profitableCount + losingCount + flatCount }
    var saleCount: Int { calculatedSaleCount + unavailableCount }

    var winRate: Double? {
        let decided = profitableCount + losingCount
        guard decided > 0 else { return nil }
        return Double(profitableCount) / Double(decided)
    }

    var profitAmountShare: Double? {
        let total = gainAmount + lossAmount
        guard total.isFinite, total > 0 else { return nil }
        return gainAmount / total
    }

    mutating func recordSale(_ sale: PortfolioRealizedSale) {
        recordPreciseResult(sale.precisePnl)
    }

    mutating func recordResult(_ result: Double?) {
        recordPreciseResult(result.flatMap(PortfolioDecimal.fromDouble))
    }

    mutating func recordPreciseResult(_ result: Decimal?) {
        guard let result else {
            unavailableCount += 1
            return
        }

        if result == 0 {
            flatCount += 1
        } else if result > 0 {
            preciseGainAmount += result
            gainAmount = PortfolioDecimal.double(preciseGainAmount)
            profitableCount += 1
        } else {
            preciseLossAmount -= result
            lossAmount = PortfolioDecimal.double(preciseLossAmount)
            losingCount += 1
        }
    }
}

enum AssetTrendSampleSource: String, Codable, Hashable, Sendable {
    case liveFiveSecond
    case tencentMinuteBackfill

    var isSynthetic: Bool { self == .tencentMinuteBackfill }
}

struct AssetTrendSample: Identifiable, Codable, Hashable, Sendable {
    var id: Date { timestamp }
    let timestamp: Date
    let totalAssets: Double
    // Optional keeps every pre-2.1.11 trend file decodable. Missing provenance is
    // treated as a genuine foreground sample, so a migration can never downgrade
    // existing five-second data into replaceable synthetic data.
    let source: AssetTrendSampleSource?

    init(
        timestamp: Date,
        totalAssets: Double,
        source: AssetTrendSampleSource = .liveFiveSecond
    ) {
        self.timestamp = timestamp
        self.totalAssets = totalAssets
        self.source = source
    }

    var resolvedSource: AssetTrendSampleSource { source ?? .liveFiveSecond }
    var isSynthetic: Bool { resolvedSource.isSynthetic }
}

struct AssetTrendSessionScope: Hashable, Sendable {
    let markets: Set<TradingMarket>

    init(markets: Set<TradingMarket>) {
        self.markets = markets.isEmpty ? [.us] : markets
    }

    static let usOnly = AssetTrendSessionScope(markets: [.us])

    var isMultiMarket: Bool { markets.count > 1 }

    var includesUSExtendedHours: Bool { markets.contains(.us) }

    var title: String {
        if isMultiMarket { return "跨市场交易日 24 小时" }
        switch markets.first ?? .us {
        case .us: return "美股夜盘、盘前、盘中、盘后"
        case .chinaA: return "A股交易时段"
        case .hongKong: return "港股交易时段"
        }
    }

    var closedTitle: String {
        if isMultiMarket { return "当前不是组合市场交易日" }
        return "\((markets.first ?? .us).title)当前休市"
    }

    var calendar: Calendar {
        let market: TradingMarket
        if markets.contains(.chinaA) {
            market = .chinaA
        } else if markets.contains(.hongKong) {
            market = .hongKong
        } else {
            market = .us
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = MarketTradingStatus.timeZone(for: market)
        return calendar
    }

    func contains(_ date: Date) -> Bool {
        if isMultiMarket {
            return markets.contains { MarketTradingStatus.isTradingDay(for: $0, at: date)
                || ($0 == .us && USMarketHours.session(at: date) == .overnight) }
        }
        switch markets.first ?? .us {
        case .us:
            return USMarketHours.session(at: date) != .closed
        case .chinaA:
            return MarketTradingStatus.phase(for: .chinaA, at: date) == .regular
        case .hongKong:
            return MarketTradingStatus.phase(for: .hongKong, at: date) == .regular
        }
    }

    func isTradingDay(_ date: Date) -> Bool {
        markets.contains { MarketTradingStatus.isTradingDay(for: $0, at: date) }
    }
}

struct AssetTrendCandle: Identifiable, Hashable, Sendable {
    var id: Date { start }
    let start: Date
    let end: Date
    let open: Double
    let high: Double
    let low: Double
    let close: Double
    let sampleCount: Int
}

enum AssetTrendInterval: String, CaseIterable, Identifiable, Sendable {
    case fiveSeconds
    case oneMinute
    case fiveMinutes
    case thirtyMinutes
    case oneHour
    case fullDay
    case fiveDays
    case day
    case week
    case month

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fiveSeconds: return "5分钟"
        case .oneMinute: return "1小时"
        case .fiveMinutes: return "5小时"
        case .thirtyMinutes: return "30分钟"
        case .oneHour: return "1小时"
        case .fullDay: return "全天"
        case .fiveDays: return "5日"
        case .day: return "日K"
        case .week: return "周K"
        case .month: return "月K"
        }
    }

    var subtitle: String {
        switch self {
        case .fiveSeconds: return "每5秒快照，显示最近5分钟"
        case .oneMinute: return "每分钟K，显示最近1小时"
        case .fiveMinutes: return "每5分钟K，显示最近5小时"
        case .thirtyMinutes: return "30分钟K"
        case .oneHour: return "1小时K"
        case .fullDay: return "最近一个交易日分时"
        case .fiveDays: return "最近五个交易日分时"
        case .day: return "交易日K，跳过非交易日"
        case .week: return "按周一至周日聚合"
        case .month: return "自然月聚合"
        }
    }

    var chartWindowSubtitle: String {
        switch self {
        case .fiveSeconds: return "60根5秒快照"
        case .oneMinute: return "60根1分钟K"
        case .fiveMinutes: return "60根5分钟K"
        case .thirtyMinutes: return "60根30分钟K"
        case .oneHour: return "60根1小时K"
        case .fullDay: return "5 分钟采样"
        case .fiveDays: return "30 分钟采样"
        case .day: return "60个交易日槽，日K左对齐"
        case .week: return "60个交易周槽，周K左对齐"
        case .month: return "60个月槽，月K左对齐"
        }
    }

    var componentValue: Int? {
        switch self {
        case .fiveSeconds: return 5
        case .oneMinute: return 60
        case .fiveMinutes: return 300
        case .thirtyMinutes: return 1_800
        case .oneHour: return 3_600
        case .fullDay: return 300
        case .fiveDays: return 1_800
        case .day, .week, .month: return nil
        }
    }

    var displayLimit: Int {
        switch self {
        case .fiveSeconds: return 60
        case .oneMinute: return 60
        case .fiveMinutes: return 60
        case .thirtyMinutes: return 160
        case .oneHour: return 160
        case .fullDay: return 300
        case .fiveDays: return 480
        case .day: return 180
        case .week: return 120
        case .month: return 120
        }
    }

    var chartSlotDisplayDuration: TimeInterval {
        if let seconds = componentValue {
            return TimeInterval(seconds)
        }
        if self == .month { return 30 * 86_400 }
        if self == .week { return 7 * 86_400 }
        return 86_400
    }

    var usesSessionWindow: Bool { self == .fullDay || self == .fiveDays }
    var usesCalendarWindow: Bool { self == .day || self == .week || self == .month }

    func chartWindowCandles(
        from sourceCandles: [AssetTrendCandle], endingAt end: Int, slotCount: Int,
        sessionScope: AssetTrendSessionScope = .usOnly
    ) -> [AssetTrendCandle] {
        guard end > 0, sourceCandles.indices.contains(end - 1), slotCount > 0 else { return [] }
        if usesSessionWindow {
            let maxDays = self == .fullDay ? 1 : 5
            let calendar = sessionScope.calendar
            var days = Set<Date>()
            var start = end
            for candle in sourceCandles[..<end].reversed() {
                let dayDate: Date
                if sessionScope.markets == Set([.us]), let overnight = USMarketCalendar.overnightInterval(containing: candle.start) {
                    dayDate = overnight.end
                } else {
                    dayDate = candle.start
                }
                days.insert(calendar.startOfDay(for: dayDate))
                if days.count > maxDays { break }
                start -= 1
            }
            return Array(sourceCandles[start..<end])
        }
        let start = max(0, end - slotCount)
        return Array(sourceCandles[start..<end])
    }

    func chartSlotStarts(
        from first: Date,
        endingAt end: Date,
        count: Int,
        sessionScope: AssetTrendSessionScope = .usOnly
    ) -> [Date] {
        guard count > 0 else { return [] }
        switch self {
        case .day:
            return Self.tradingDaySlotStarts(startingAt: first, count: count, sessionScope: sessionScope)
        case .week:
            let calendar = sessionScope.calendar
            let week = Self.weekStart(for: first, calendar: calendar)
            return (0..<count).compactMap { calendar.date(byAdding: .weekOfYear, value: $0, to: week) }
        case .month:
            return Self.monthSlotStarts(startingAt: first, count: count, calendar: sessionScope.calendar)
        case .fiveSeconds, .oneMinute, .fiveMinutes, .thirtyMinutes, .oneHour, .fullDay, .fiveDays:
            guard let seconds = componentValue else { return [end] }
            let duration = TimeInterval(seconds)
            return (0..<count).map { offset in
                end.addingTimeInterval(-duration * Double(count - 1 - offset))
            }
        }
    }

    static func weekStart(for date: Date, calendar: Calendar) -> Date {
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = calendar.timeZone
        return iso.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    private static func tradingDaySlotStarts(
        startingAt start: Date,
        count: Int,
        sessionScope: AssetTrendSessionScope
    ) -> [Date] {
        let calendar = sessionScope.calendar
        var result: [Date] = []
        var cursor = calendar.startOfDay(for: start)
        while result.count < count {
            if sessionScope.isTradingDay(cursor) {
                result.append(cursor)
            }
            cursor = calendar.date(byAdding: .day, value: 1, to: cursor) ?? cursor.addingTimeInterval(86_400)
        }
        return result
    }

    private static func monthSlotStarts(startingAt start: Date, count: Int, calendar: Calendar) -> [Date] {
        let components = calendar.dateComponents([.year, .month], from: start)
        let monthStart = calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: components.year, month: components.month, day: 1)) ?? start
        return (0..<count).compactMap { offset in
            calendar.date(byAdding: .month, value: offset, to: monthStart)
        }
    }
}

enum AssetTrendChartStyle: String, CaseIterable, Identifiable, Sendable {
    case line
    case candle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .line: return "折线"
        case .candle: return "K线"
        }
    }
}

struct MarketIndex: Identifiable, Hashable {
    var id: String { symbol }
    var name: String
    let symbol: String
    var price: Double
    var change: Double
    var changePct: Double
}

struct MarketIndexSelectionOption: Identifiable, Hashable {
    var id: String { quoteCode }
    let quoteCode: String
    let name: String
    let symbol: String
    let region: String
    let country: String
    let legacySymbol: String?

    var usesExistingUSSource: Bool { legacySymbol != nil }

    static let defaultSelection: Set<String> = ["s_usIXIC", "s_usDJI", "s_usINX"]

    static let all: [MarketIndexSelectionOption] = [
        .init(quoteCode: "s_usINX", name: "标普500", symbol: "SPX", region: "美洲", country: "美国", legacySymbol: "SPX"),
        .init(quoteCode: "s_usIXIC", name: "纳斯达克", symbol: "IXIC", region: "美洲", country: "美国", legacySymbol: "IXIC"),
        .init(quoteCode: "s_usDJI", name: "道琼斯工业", symbol: "DJI", region: "美洲", country: "美国", legacySymbol: "DJI"),
        .init(quoteCode: "sh000001", name: "上证指数", symbol: "000001", region: "亚洲", country: "中国", legacySymbol: nil),
        .init(quoteCode: "sh000300", name: "沪深300", symbol: "000300", region: "亚洲", country: "中国", legacySymbol: nil),
        .init(quoteCode: "sh000688", name: "科创50", symbol: "000688", region: "亚洲", country: "中国", legacySymbol: nil),
        .init(quoteCode: "sh000905", name: "中证500", symbol: "000905", region: "亚洲", country: "中国", legacySymbol: nil),
        .init(quoteCode: "sz399001", name: "深证成指", symbol: "399001", region: "亚洲", country: "中国", legacySymbol: nil),
        .init(quoteCode: "sz399006", name: "创业板指", symbol: "399006", region: "亚洲", country: "中国", legacySymbol: nil),
        .init(quoteCode: "hkHSI", name: "恒生指数", symbol: "HSI", region: "亚洲", country: "中国香港", legacySymbol: nil),
        .init(quoteCode: "hkHSTECH", name: "恒生科技指数", symbol: "HSTECH", region: "亚洲", country: "中国香港", legacySymbol: nil),
        .init(quoteCode: "gzN225", name: "日经225指数", symbol: "N225", region: "亚洲", country: "日本", legacySymbol: nil),
        .init(quoteCode: "ukUKX", name: "富时100", symbol: "UKX", region: "欧洲", country: "英国", legacySymbol: nil),
        .init(quoteCode: "ftDAX30", name: "德国DAX30", symbol: "DAX30", region: "欧洲", country: "德国", legacySymbol: nil),
        .init(quoteCode: "ftXIN9", name: "富时中国A50指数", symbol: "XIN9", region: "亚洲", country: "中国", legacySymbol: nil),
        .init(quoteCode: "gzKS11", name: "韩国首尔综合", symbol: "KS11", region: "亚洲", country: "韩国", legacySymbol: nil),
        .init(quoteCode: "gzTWII", name: "台湾加权指数", symbol: "TWII", region: "亚洲", country: "中国台湾", legacySymbol: nil),
        .init(quoteCode: "gzFCHI", name: "法国CAC40", symbol: "FCHI", region: "欧洲", country: "法国", legacySymbol: nil),
        .init(quoteCode: "gzGSPTSE", name: "加拿大S&P/TSX", symbol: "GSPTSE", region: "美洲", country: "加拿大", legacySymbol: nil),
        .init(quoteCode: "gzS51", name: "澳大利亚标普200", symbol: "S51", region: "大洋洲", country: "澳大利亚", legacySymbol: nil),
        .init(quoteCode: "gzFTSTI", name: "新加坡海峡时报", symbol: "FTSTI", region: "亚洲", country: "新加坡", legacySymbol: nil),
        .init(quoteCode: "gzENSEX", name: "印度SENSEX", symbol: "SENSEX", region: "亚洲", country: "印度", legacySymbol: nil),
        .init(quoteCode: "ftE3X", name: "富时Eurofirst300", symbol: "E3X", region: "欧洲", country: "欧洲", legacySymbol: nil),
        .init(quoteCode: "ftFTSEMIB", name: "富时意大利MIB", symbol: "FTSEMIB", region: "欧洲", country: "意大利", legacySymbol: nil),
        .init(quoteCode: "gzIBEX", name: "西班牙IBEX", symbol: "IBEX", region: "欧洲", country: "西班牙", legacySymbol: nil),
        .init(quoteCode: "gzAEX", name: "荷兰AEX", symbol: "AEX", region: "欧洲", country: "荷兰", legacySymbol: nil),
        .init(quoteCode: "ftFBMKLCI", name: "富时马来西亚KLCI", symbol: "FBMKLCI", region: "亚洲", country: "马来西亚", legacySymbol: nil),
        .init(quoteCode: "gzMXX", name: "墨西哥BOLSA", symbol: "MXX", region: "美洲", country: "墨西哥", legacySymbol: nil),
        .init(quoteCode: "gzPSI20", name: "葡萄牙PSI", symbol: "PSI20", region: "欧洲", country: "葡萄牙", legacySymbol: nil)
    ]

    static let weatherSelectable: [MarketIndexSelectionOption] = all.filter { $0.quoteCode != "ftXIN9" }
}

struct MarketIndexDisplayItem: Identifiable, Hashable {
    let id: String
    let name: String
    let symbol: String
    let region: String
    let country: String
    let price: Double?
    let changePct: Double?
    let source: String
    let stateTitle: String
    let isWeatherEligible: Bool
    let isIndexFutures: Bool

    var weatherStatusTitle: String {
        if isIndexFutures { return "股指期货 · 计入天气" }
        return isWeatherEligible ? "交易中 · 计入天气" : "\(stateTitle) · 不计入天气"
    }
}

enum MarketIndexWeatherEligibility {
    static func includes(globalMarketState: String, isIndexFutures: Bool) -> Bool {
        isIndexFutures || globalMarketState.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "open"
    }
}

enum GlobalWeatherBasis: String, CaseIterable, Identifiable {
    case realtime
    case tradingDay

    var id: String { rawValue }

    var title: String {
        switch self {
        case .realtime: return "实时"
        case .tradingDay: return "最近"
        }
    }

    var nextTitle: String {
        switch self {
        case .realtime: return GlobalWeatherBasis.tradingDay.title
        case .tradingDay: return GlobalWeatherBasis.realtime.title
        }
    }

    func includes(marketState: String) -> Bool {
        switch self {
        case .realtime:
            return marketState.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "open"
        case .tradingDay:
            return true
        }
    }

    func visibleQuotes(from quotes: [GlobalIndexQuote]) -> [GlobalIndexQuote] {
        switch self {
        case .realtime:
            return quotes.filter { quote in
                let state = quote.marketState
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                return includes(marketState: state)
                    || ["open-delayed", "delayed", "delay", "stale"].contains(state)
            }
        case .tradingDay:
            return quotes
        }
    }
}

struct ETFConstituent: Identifiable, Hashable, Codable {
    var id: String { ticker }
    let rank: Int
    let ticker: String
    let name: String
    let weight: Double
    let sector: String
}

struct ETFAllocation: Identifiable, Hashable, Codable {
    var id: String { name }
    let name: String
    let weight: Double
}

struct ETFExposure: Identifiable, Hashable, Codable {
    var id: String { code }
    let code: String
    let name: String
    let holdings: [ETFConstituent]
    let reportDate: String?
    let fetchedAt: Date?
    let stockAllocationPct: Double?
    let disclosedStockPct: Double?
    let assetAllocation: [ETFAllocation]
    let industryAllocation: [ETFAllocation]
    let source: String
    let sourceURL: String?

    init(
        code: String,
        name: String,
        holdings: [ETFConstituent],
        reportDate: String? = nil,
        fetchedAt: Date? = nil,
        stockAllocationPct: Double? = nil,
        disclosedStockPct: Double? = nil,
        assetAllocation: [ETFAllocation] = [],
        industryAllocation: [ETFAllocation] = [],
        source: String = "本地 ETF 资料",
        sourceURL: String? = nil
    ) {
        self.code = TradingMarket.normalizedSymbol(code)
        self.name = name
        self.holdings = holdings
        self.reportDate = reportDate
        self.fetchedAt = fetchedAt
        self.stockAllocationPct = stockAllocationPct
        self.disclosedStockPct = disclosedStockPct
        self.assetAllocation = assetAllocation
        self.industryAllocation = industryAllocation
        self.source = source
        self.sourceURL = sourceURL
    }

    private enum CodingKeys: String, CodingKey {
        case code, name, holdings, reportDate, fetchedAt, stockAllocationPct, disclosedStockPct
        case assetAllocation, industryAllocation, source, sourceURL
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = TradingMarket.normalizedSymbol(try container.decode(String.self, forKey: .code))
        name = try container.decode(String.self, forKey: .name)
        holdings = try container.decodeIfPresent([ETFConstituent].self, forKey: .holdings) ?? []
        reportDate = try container.decodeIfPresent(String.self, forKey: .reportDate)
        fetchedAt = try container.decodeIfPresent(Date.self, forKey: .fetchedAt)
        stockAllocationPct = try container.decodeIfPresent(Double.self, forKey: .stockAllocationPct)
        disclosedStockPct = try container.decodeIfPresent(Double.self, forKey: .disclosedStockPct)
        assetAllocation = try container.decodeIfPresent([ETFAllocation].self, forKey: .assetAllocation) ?? []
        industryAllocation = try container.decodeIfPresent([ETFAllocation].self, forKey: .industryAllocation) ?? []
        source = try container.decodeIfPresent(String.self, forKey: .source) ?? "本地 ETF 资料"
        sourceURL = try container.decodeIfPresent(String.self, forKey: .sourceURL)
    }
}

struct GlobalIndexQuote: Identifiable, Hashable, Codable {
    var id: String { quoteCode }
    let region: String
    let country: String
    let name: String
    let quoteCode: String
    let location: String
    let latitude: Double
    let longitude: Double
    var price: Double
    var change: Double
    var changePct: Double
    var updatedAt: String
    var source: String
    var marketState: String

    var isUp: Bool { changePct > 0 }
    var isDown: Bool { changePct < 0 }

    static func fromWeatherOnlyRankItem(_ item: GlobalIndexRankItem, category: String) -> GlobalIndexQuote? {
        let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !item.qtcode.isEmpty, item.qtcode != "ftXIN9", !name.isEmpty,
              let price = Double(item.zxj), price.isFinite, price > 0,
              let changePct = Double(item.zdf), changePct.isFinite, changePct > -100 else { return nil }
        let change = Double(item.zde ?? "").flatMap { $0.isFinite ? $0 : nil } ?? price * changePct / (100 + changePct)
        guard change.isFinite else { return nil }
        let region: String
        switch category {
        case "america": region = "美洲"
        case "europe": region = "欧洲"
        case "asia": region = "亚洲"
        case "other": region = "其他"
        default: region = "其他"
        }
        return GlobalIndexQuote(
            region: region, country: "地区未标注",
            name: name, quoteCode: item.qtcode,
            location: item.location.isEmpty ? "未知" : item.location,
            latitude: 0, longitude: 0, price: price, change: change, changePct: changePct,
            updatedAt: item.time.flatMap { $0.isEmpty ? nil : $0 } ?? "供应商未提供时刻",
            source: "腾讯环球指数", marketState: item.state
        )
    }

    var mapX: Double {
        min(max((longitude + 180) / 360, 0), 1)
    }

    var mapY: Double {
        let clampedLatitude = min(max(latitude, -85), 85) * .pi / 180
        let mercator = (1 - log(tan(clampedLatitude) + 1 / cos(clampedLatitude)) / .pi) / 2
        return min(max(mercator, 0), 1)
    }

    var stateTitle: String {
        switch marketState.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "open": return "交易中"
        case "close": return "已休市"
        case "break": return "午间休市"
        case "open-delayed", "delayed", "delay", "stale":
            return Self.returnTimeTitle(from: updatedAt) ?? "--:--"
        default: return marketState.isEmpty ? "状态未知" : marketState
        }
    }

    static func returnTimeTitle(from value: String) -> String? {
        let components = value.split(whereSeparator: { $0 == " " || $0 == "T" })
        for component in components.reversed() {
            let fields = component.split(separator: ":", omittingEmptySubsequences: false)
            guard fields.count >= 2,
                  let hour = Int(fields[0]),
                  let minute = Int(fields[1]),
                  (0...23).contains(hour),
                  (0...59).contains(minute) else {
                continue
            }
            return String(format: "%02d:%02d", hour, minute)
        }
        return nil
    }

    static func mergedPreservingPrevious(
        _ latest: [GlobalIndexQuote],
        previous: [GlobalIndexQuote]
    ) -> [GlobalIndexQuote] {
        guard !latest.isEmpty else { return ordered(previous) }

        var previousByCode: [String: GlobalIndexQuote] = [:]
        previousByCode.reserveCapacity(previous.count)
        for quote in previous {
            previousByCode[quote.quoteCode] = quote
        }

        var merged: [String: GlobalIndexQuote] = [:]
        merged.reserveCapacity(latest.count + previous.count)
        for var quote in latest {
            let state = quote.marketState
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if ["open-delayed", "delayed", "delay", "stale"].contains(state),
               returnTimeTitle(from: quote.updatedAt) == nil,
               let previousQuote = previousByCode[quote.quoteCode],
               returnTimeTitle(from: previousQuote.updatedAt) != nil {
                quote.updatedAt = previousQuote.updatedAt
            }
            merged[quote.quoteCode] = quote
        }
        for previousQuote in previous where merged[previousQuote.quoteCode] == nil {
            var delayedQuote = previousQuote
            let previousState = previousQuote.marketState
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            delayedQuote.marketState = ["open", "open-delayed", "delayed", "delay", "stale"].contains(previousState)
                ? "open-delayed"
                : previousQuote.marketState
            merged[delayedQuote.quoteCode] = delayedQuote
        }
        return ordered(Array(merged.values))
    }

    static let directQuoteCodes = [
        "hkHSTECH",
        "sh000688",
        "sh000300",
        "sz399001",
        "sz399006",
        "sh000905"
    ]

    static let directStateAnchorQuoteCodes: [String: String] = [
        "hkHSTECH": "hkHSI",
        "sh000688": "sh000001",
        "sh000300": "sh000001",
        "sz399001": "sz399001",
        "sz399006": "sz399001",
        "sh000905": "sh000001"
    ]

    static let directFallbackMarkets: [String: TradingMarket] = [
        "hkHSTECH": .hongKong,
        "sh000688": .chinaA,
        "sh000300": .chinaA,
        "sz399001": .chinaA,
        "sz399006": .chinaA,
        "sh000905": .chinaA
    ]

    static func directQuoteCode(in line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let assignmentRange = trimmed.range(of: "=\"") else { return nil }
        let variable = String(trimmed[..<assignmentRange.lowerBound])
        guard variable.hasPrefix("v_") else { return nil }
        let quoteCode = String(variable.dropFirst(2))
        return directQuoteCodes.contains(quoteCode) ? quoteCode : nil
    }

    static func fromDirectQuoteLine(
        _ line: String,
        marketState: String,
        allowsInvalidTimestamp: Bool = false
    ) -> GlobalIndexQuote? {
        guard let quoteCode = directQuoteCode(in: line),
              let venue = venueCatalog[quoteCode] else {
            return nil
        }
        let pieces = line.components(separatedBy: "\"")
        guard pieces.count >= 2 else { return nil }
        let fields = pieces[1].components(separatedBy: "~")
        guard fields.count > 32 else { return nil }

        let expectedVendorSymbol = String(quoteCode.dropFirst(2))
        let vendorSymbol = fields[2].trimmingCharacters(in: .whitespacesAndNewlines)
        guard vendorSymbol.caseInsensitiveCompare(expectedVendorSymbol) == .orderedSame,
              let price = Double(fields[3]),
              price.isFinite,
              price > 0 else {
            return nil
        }

        let previousClose = Double(fields[4]).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let parsedChange = Double(fields[31]).flatMap { $0.isFinite ? $0 : nil }
        let parsedChangePct = Double(fields[32]).flatMap { $0.isFinite ? $0 : nil }
        guard let change = parsedChange ?? previousClose.map({ price - $0 }),
              let changePct = parsedChangePct ?? previousClose.map({ change * 100 / $0 }) else {
            return nil
        }

        let apiName = fields[1].trimmingCharacters(in: .whitespacesAndNewlines)
        let name = apiName.isEmpty
            ? MarketIndexSelectionOption.all.first(where: { $0.quoteCode == quoteCode })?.name ?? vendorSymbol
            : apiName
        let timestamp = fields[30].trimmingCharacters(in: .whitespacesAndNewlines)
        let providerTime = parseDirectQuoteTimestamp(timestamp, quoteCode: quoteCode)
        guard providerTime != nil || allowsInvalidTimestamp else {
            return nil
        }
        let updatedAt = providerTime.map {
            formattedDirectTimestamp($0, quoteCode: quoteCode)
        } ?? "供应商时刻无效"

        return GlobalIndexQuote(
            region: venue.region,
            country: venue.country,
            name: name,
            quoteCode: quoteCode,
            location: venue.city,
            latitude: venue.latitude,
            longitude: venue.longitude,
            price: price,
            change: change,
            changePct: changePct,
            updatedAt: updatedAt,
            source: "腾讯亚洲指数",
            marketState: marketState
        )
    }

    static func from(rankItem item: GlobalIndexRankItem, category: String) -> GlobalIndexQuote? {
        guard let venue = venueCatalog[item.qtcode] else { return nil }
        guard let price = Double(item.zxj),
              price.isFinite,
              price > 0,
              let changePct = Double(item.zdf),
              changePct.isFinite,
              changePct > -100 else {
            return nil
        }
        let parsedChange = Double(item.zde ?? "").flatMap { $0.isFinite ? $0 : nil }
        let change = parsedChange ?? price * changePct / (100 + changePct)
        guard change.isFinite else { return nil }
        let trimmedProviderTime = item.time?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let providerTime = trimmedProviderTime?.isEmpty == false ? trimmedProviderTime : nil
        return GlobalIndexQuote(
            region: venue.region,
            country: venue.country,
            name: item.name,
            quoteCode: item.qtcode,
            location: item.location.isEmpty ? venue.city : item.location,
            latitude: venue.latitude,
            longitude: venue.longitude,
            price: price,
            change: change,
            changePct: changePct,
            updatedAt: providerTime ?? "供应商未提供时刻",
            source: category == "common" ? "腾讯环球指数" : "腾讯\(categoryTitle(category))",
            marketState: item.state
        )
    }

    static func ordered(_ quotes: [GlobalIndexQuote]) -> [GlobalIndexQuote] {
        let importanceOrder = [
            "s_usINX", "s_usIXIC", "s_usDJI",
            "sh000001", "sh000300", "sh000688", "sh000905", "sz399001", "sz399006",
            "hkHSI", "hkHSTECH", "gzN225", "ukUKX", "ftDAX30",
            "ftXIN9", "gzKS11", "gzTWII", "gzFCHI",
            "gzGSPTSE", "gzS51", "gzFTSTI", "gzENSEX",
            "ftE3X", "ftFTSEMIB", "gzIBEX", "gzAEX", "ftFBMKLCI", "gzMXX", "gzPSI20"
        ]
        let normalizedQuotes = quotes.map { quote in
            var normalized = quote
            if directQuoteCodes.contains(normalized.quoteCode) {
                normalized.source = "腾讯亚洲指数"
            }
            return normalized
        }
        return normalizedQuotes.sorted {
            let lhsOrder = importanceOrder.firstIndex(of: $0.quoteCode) ?? Int.max
            let rhsOrder = importanceOrder.firstIndex(of: $1.quoteCode) ?? Int.max
            if lhsOrder != rhsOrder { return lhsOrder < rhsOrder }
            return $0.name < $1.name
        }
    }

    private static func categoryTitle(_ category: String) -> String {
        switch category {
        case "america": return "美洲指数"
        case "europe": return "欧洲指数"
        case "asia": return "亚洲指数"
        case "other": return "其他指数"
        default: return "环球指数"
        }
    }

    static func directQuoteTimestamp(in line: String, quoteCode: String) -> Date? {
        let pieces = line.components(separatedBy: "\"")
        guard pieces.count >= 2 else { return nil }
        let fields = pieces[1].components(separatedBy: "~")
        guard fields.indices.contains(30) else { return nil }
        return parseDirectQuoteTimestamp(
            fields[30].trimmingCharacters(in: .whitespacesAndNewlines),
            quoteCode: quoteCode
        )
    }

    private static func parseDirectQuoteTimestamp(_ value: String, quoteCode: String) -> Date? {
        guard !value.isEmpty else { return nil }
        guard let market = directFallbackMarkets[quoteCode] else { return nil }
        switch market {
        case .hongKong:
            guard value.count == 19,
                  value[value.index(value.startIndex, offsetBy: 4)] == "/",
                  value[value.index(value.startIndex, offsetBy: 7)] == "/",
                  value[value.index(value.startIndex, offsetBy: 10)] == " ",
                  value[value.index(value.startIndex, offsetBy: 13)] == ":",
                  value[value.index(value.startIndex, offsetBy: 16)] == ":" else {
                return nil
            }
        case .chinaA:
            guard value.count == 14, value.allSatisfy(\.isNumber) else { return nil }
        case .us:
            return nil
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = MarketTradingStatus.timeZone(for: market)
        formatter.dateFormat = market == .hongKong ? "yyyy/MM/dd HH:mm:ss" : "yyyyMMddHHmmss"
        formatter.isLenient = false
        guard let date = formatter.date(from: value) else { return nil }

        let year = formatter.calendar.component(.year, from: date)
        guard (1990...2100).contains(year) else { return nil }
        return date
    }

    private static func formattedDirectTimestamp(_ date: Date, quoteCode: String) -> String {
        let market = directFallbackMarkets[quoteCode] ?? .chinaA
        let output = DateFormatter()
        output.locale = Locale(identifier: "en_US_POSIX")
        output.calendar = Calendar(identifier: .gregorian)
        output.timeZone = MarketTradingStatus.timeZone(for: market)
        output.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return output.string(from: date)
    }

    private struct Venue {
        let region: String
        let country: String
        let city: String
        let latitude: Double
        let longitude: Double
    }

    private static let venueCatalog: [String: Venue] = [
        "s_usDJI": Venue(region: "美洲", country: "美国", city: "纽约", latitude: 40.7128, longitude: -74.0060),
        "s_usIXIC": Venue(region: "美洲", country: "美国", city: "纽约", latitude: 40.7128, longitude: -74.0060),
        "s_usINX": Venue(region: "美洲", country: "美国", city: "纽约", latitude: 40.7128, longitude: -74.0060),
        "gzGSPTSE": Venue(region: "美洲", country: "加拿大", city: "多伦多", latitude: 43.6532, longitude: -79.3832),
        "gzMXX": Venue(region: "美洲", country: "墨西哥", city: "墨西哥城", latitude: 19.4326, longitude: -99.1332),
        "ukUKX": Venue(region: "欧洲", country: "英国", city: "伦敦", latitude: 51.5074, longitude: -0.1278),
        "ftDAX30": Venue(region: "欧洲", country: "德国", city: "法兰克福", latitude: 50.1109, longitude: 8.6821),
        "gzFCHI": Venue(region: "欧洲", country: "法国", city: "巴黎", latitude: 48.8566, longitude: 2.3522),
        "ftE3X": Venue(region: "欧洲", country: "欧洲", city: "布鲁塞尔", latitude: 50.8503, longitude: 4.3517),
        "ftFTSEMIB": Venue(region: "欧洲", country: "意大利", city: "米兰", latitude: 45.4642, longitude: 9.1900),
        "gzIBEX": Venue(region: "欧洲", country: "西班牙", city: "马德里", latitude: 40.4168, longitude: -3.7038),
        "gzAEX": Venue(region: "欧洲", country: "荷兰", city: "阿姆斯特丹", latitude: 52.3676, longitude: 4.9041),
        "gzPSI20": Venue(region: "欧洲", country: "葡萄牙", city: "里斯本", latitude: 38.7223, longitude: -9.1393),
        "sh000001": Venue(region: "亚洲", country: "中国", city: "上海", latitude: 31.2304, longitude: 121.4737),
        "sh000300": Venue(region: "亚洲", country: "中国", city: "上海", latitude: 31.2304, longitude: 121.4737),
        "sh000688": Venue(region: "亚洲", country: "中国", city: "上海", latitude: 31.2304, longitude: 121.4737),
        "sh000905": Venue(region: "亚洲", country: "中国", city: "上海", latitude: 31.2304, longitude: 121.4737),
        "sz399001": Venue(region: "亚洲", country: "中国", city: "深圳", latitude: 22.5431, longitude: 114.0579),
        "sz399006": Venue(region: "亚洲", country: "中国", city: "深圳", latitude: 22.5431, longitude: 114.0579),
        "ftXIN9": Venue(region: "亚洲", country: "中国", city: "上海", latitude: 31.2304, longitude: 121.4737),
        "hkHSI": Venue(region: "亚洲", country: "中国香港", city: "香港", latitude: 22.3193, longitude: 114.1694),
        "hkHSTECH": Venue(region: "亚洲", country: "中国香港", city: "香港", latitude: 22.3193, longitude: 114.1694),
        "gzN225": Venue(region: "亚洲", country: "日本", city: "东京", latitude: 35.6762, longitude: 139.6503),
        "gzKS11": Venue(region: "亚洲", country: "韩国", city: "首尔", latitude: 37.5665, longitude: 126.9780),
        "gzTWII": Venue(region: "亚洲", country: "中国台湾", city: "台北", latitude: 25.0330, longitude: 121.5654),
        "gzENSEX": Venue(region: "亚洲", country: "印度", city: "孟买", latitude: 19.0760, longitude: 72.8777),
        "gzFTSTI": Venue(region: "亚洲", country: "新加坡", city: "新加坡", latitude: 1.3521, longitude: 103.8198),
        "ftFBMKLCI": Venue(region: "亚洲", country: "马来西亚", city: "吉隆坡", latitude: 3.1390, longitude: 101.6869),
        "gzS51": Venue(region: "大洋洲", country: "澳大利亚", city: "悉尼", latitude: -33.8688, longitude: 151.2093)
    ]
}

struct GlobalIndexRankResponse: Decodable {
    let data: [String: [GlobalIndexRankItem]]
}

struct GlobalIndexRankItem: Decodable {
    let qtcode: String
    let name: String
    let location: String
    let zxj: String
    let zde: String?
    let zdf: String
    let state: String
    let time: String?
}

enum SecurityInstrumentKind: String, Codable, Hashable {
    case stock
    case etf
    case fund
    case index
    case bond
    case exchangeRate
    case unknown
}

struct Quote: Identifiable, Hashable, Codable {
    var id: String { symbol }
    let symbol: String
    let name: String
    let price: Double
    let change: Double
    let changePct: Double
    let changeBasis: QuoteChangeBasis
    let sector: String?
    let source: String
    let sourceTime: Date
    let pricedThrough: Date?
    let sessionPhase: QuoteSessionPhase
    let regularSessionPrice: Double?
    let regularSessionChange: Double?
    let regularSessionChangePct: Double?
    let vendorSymbol: String?
    let instrumentKind: SecurityInstrumentKind
    let indicativeNAV: Double?
    let premiumDiscountPct: Double?
    let fundNAV: Double?
    let availability: QuoteAvailability

    init(
        symbol: String,
        name: String,
        price: Double,
        change: Double,
        changePct: Double,
        changeBasis: QuoteChangeBasis,
        sector: String?,
        source: String,
        sourceTime: Date,
        sessionPhase: QuoteSessionPhase = .unknown,
        regularSessionPrice: Double? = nil,
        regularSessionChange: Double? = nil,
        regularSessionChangePct: Double? = nil,
        vendorSymbol: String? = nil,
        instrumentKind: SecurityInstrumentKind = .unknown,
        indicativeNAV: Double? = nil,
        premiumDiscountPct: Double? = nil,
        fundNAV: Double? = nil,
        availability: QuoteAvailability = .live,
        pricedThrough: Date? = nil
    ) {
        self.symbol = TradingMarket.normalizedSymbol(symbol)
        self.name = name
        self.price = price
        self.change = change
        self.changePct = changePct
        self.changeBasis = changeBasis
        self.sector = sector
        self.source = source
        self.sourceTime = sourceTime
        self.pricedThrough = pricedThrough
        self.sessionPhase = sessionPhase
        self.regularSessionPrice = regularSessionPrice
        self.regularSessionChange = regularSessionChange
        self.regularSessionChangePct = regularSessionChangePct
        self.vendorSymbol = vendorSymbol
        self.instrumentKind = instrumentKind
        self.indicativeNAV = indicativeNAV
        self.premiumDiscountPct = premiumDiscountPct
        self.fundNAV = fundNAV
        self.availability = availability
    }
}

enum QuoteAvailability: String, Codable, Hashable {
    case live
    case cached
    case stale
}

enum QuoteSessionPhase: String, Hashable, Codable {
    case weekendPerp
    case overnightClose
    case overnight
    case premarket
    case regular
    case postmarket
    case postmarketClose
    case regularClose
    case continuous
    case manual
    case unknown
}

enum QuoteChangeBasis: String, Hashable, Codable {
    case previousClose
    case regularClose
    case postmarketClose
    case manual
    case unknown

    var shortTitle: String {
        switch self {
        case .previousClose:
            return "相对昨收"
        case .regularClose:
            return "相对常规收盘"
        case .postmarketClose:
            return "相对盘后收盘"
        case .manual:
            return "手动估值"
        case .unknown:
            return "基准未知"
        }
    }
}

struct SecurityProfile: Codable, Hashable {
    var symbol: String
    var name: String
    var sector: String
    var source: String
    var updatedAt: Date
    var fullName: String? = nil
    var aliases: [String]? = nil
    var market: TradingMarket? = nil
    var vendorSymbol: String? = nil
    var instrumentKind: SecurityInstrumentKind? = nil
    var metadataUpdatedAt: Date? = nil
}

struct DataLog: Identifiable, Hashable {
    let id = UUID()
    let time: Date
    let source: String
    let summary: String
}

enum NewsSource: String, Codable, CaseIterable, Hashable {
    case ths = "同花顺"
    case jin10 = "金十"
    case wallstreetcn = "华尔街见闻"
    case cls = "财联社"
}

struct MarketNewsItem: Identifiable, Codable, Hashable {
    var id: String { source.rawValue + "|" + url.absoluteString + "|" + title }
    let title: String
    let publishedAt: Date
    let source: NewsSource
    let url: URL
    let summary: String?

    var corpusLine: String {
        let timestamp = Self.corpusFormatter.string(from: publishedAt)
        return "[\(timestamp)] \(source.rawValue)：\(title)"
    }

    private static let corpusFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()
}

struct NewsCorpusDigest: Codable, Hashable {
    let summary: String
    let sourceItemCount: Int
    let createdAt: Date
    let coveredItemIDs: [String]
    let sources: [WebSearchResult]

    init(summary: String, sourceItemCount: Int, createdAt: Date, coveredItemIDs: [String] = [], sources: [WebSearchResult] = []) {
        self.summary = summary
        self.sourceItemCount = sourceItemCount
        self.createdAt = createdAt
        self.coveredItemIDs = coveredItemIDs
        self.sources = sources
    }

    enum CodingKeys: String, CodingKey {
        case summary
        case sourceItemCount
        case createdAt
        case coveredItemIDs
        case sources
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.summary = try container.decode(String.self, forKey: .summary)
        self.sourceItemCount = try container.decode(Int.self, forKey: .sourceItemCount)
        self.createdAt = try container.decode(Date.self, forKey: .createdAt)
        self.coveredItemIDs = try container.decodeIfPresent([String].self, forKey: .coveredItemIDs) ?? []
        self.sources = try container.decodeIfPresent([WebSearchResult].self, forKey: .sources) ?? []
    }
}

enum AnalysisMessageRole: String, Codable, Hashable {
    case user
    case assistant
}

struct AnalysisMessage: Identifiable, Codable, Hashable {
    var id: UUID
    let role: AnalysisMessageRole
    let text: String
    let usedSearch: Bool
    let sources: [WebSearchResult]
    let time: Date
    var hasAnimatedDisplay: Bool
    var responseGroupID: UUID?
    var responseGroupIndex: Int?
    var responseGroupCount: Int?

    init(
        id: UUID = UUID(),
        role: AnalysisMessageRole,
        text: String,
        usedSearch: Bool = false,
        sources: [WebSearchResult] = [],
        time: Date,
        hasAnimatedDisplay: Bool = true,
        responseGroupID: UUID? = nil,
        responseGroupIndex: Int? = nil,
        responseGroupCount: Int? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.usedSearch = usedSearch
        self.sources = sources
        self.time = time
        self.hasAnimatedDisplay = hasAnimatedDisplay
        self.responseGroupID = responseGroupID
        self.responseGroupIndex = responseGroupIndex
        self.responseGroupCount = responseGroupCount
    }

    enum CodingKeys: String, CodingKey {
        case id
        case role
        case text
        case usedSearch
        case sources
        case time
        case hasAnimatedDisplay
        case responseGroupID
        case responseGroupIndex
        case responseGroupCount
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.role = try container.decode(AnalysisMessageRole.self, forKey: .role)
        self.text = try container.decode(String.self, forKey: .text)
        self.usedSearch = try container.decodeIfPresent(Bool.self, forKey: .usedSearch) ?? false
        self.sources = try container.decodeIfPresent([WebSearchResult].self, forKey: .sources) ?? []
        self.time = try container.decode(Date.self, forKey: .time)
        self.hasAnimatedDisplay = try container.decodeIfPresent(Bool.self, forKey: .hasAnimatedDisplay) ?? true
        self.responseGroupID = try container.decodeIfPresent(UUID.self, forKey: .responseGroupID)
        self.responseGroupIndex = try container.decodeIfPresent(Int.self, forKey: .responseGroupIndex)
        self.responseGroupCount = try container.decodeIfPresent(Int.self, forKey: .responseGroupCount)
    }

    var isFirstResponseGroupBubble: Bool {
        responseGroupID == nil || responseGroupIndex == 0
    }
}

struct AnalysisHistoryGroup: Identifiable, Hashable {
    var id: String { dateKey }
    let dateKey: String
    let title: String
    let messages: [AnalysisMessage]
}

struct MarketWeather: Hashable {
    let temperature: Int
    let weather: String
    let symbolName: String
    let animationName: String
    let title: String
    let detail: String
    let tintName: String
    let averageChangePct: Double
    let worstChangePct: Double
    let positiveRatio: Double
    let dispersion: Double
    let sampleCount: Int
    let observations: [WeatherObservation]
    let classificationRule: String
    let calculationBasis: String

    var emoji: String {
        switch symbolName {
        case "cloud.heavyrain.fill": return "🌧️"
        case "cloud.bolt.rain.fill": return "⛈️"
        case "cloud.rain.fill": return "🌦️"
        case "cloud.fill": return "☁️"
        case "cloud.sun.fill": return "🌥️"
        case "sun.haze.fill": return "🌤️"
        case "sun.max.fill": return "☀️"
        case "sun.max.trianglebadge.exclamationmark.fill": return "🌡️"
        default: return "🌤️"
        }
    }
}

struct WeatherObservation: Identifiable, Hashable {
    var id: String { title }
    let title: String
    let value: String
    let detail: String
    let tintName: String
}

enum WeatherRelativePerformance: Equatable, Hashable {
    case ahead(Double)
    case behind(Double)
    case close(Double)
}

struct PortfolioSnapshot {
    let cash: Double
    let holdings: [Holding]
    let historyDates: [String]
    let priceHistory: [String: [Double]]
    let indices: [MarketIndex]
    let etfExposures: [ETFExposure]
    let usdCnyRate: Double
    let dataDate: String

    static let current = PortfolioSnapshot(
        cash: 28.39,
        holdings: [
            Holding(
                code: "SMH",
                name: "VanEck Semiconductor ETF",
                shares: 1,
                cost: 623.80,
                price: 569.69,
                priceChange: -57.80,
                priceChangePct: -9.21,
                sector: "半导体"
            ),
            Holding(
                code: "QQQM",
                name: "Invesco NASDAQ 100 ETF",
                shares: 2,
                cost: 306.90,
                price: 290.35,
                priceChange: -14.59,
                priceChangePct: -4.78,
                sector: "科技综合"
            ),
            Holding(
                code: "NVDA",
                name: "NVIDIA Corp",
                shares: 1,
                cost: 208.90,
                price: 205.10,
                priceChange: -13.56,
                priceChangePct: -6.20,
                sector: "半导体-GPU"
            )
        ],
        historyDates: ["06-01", "06-02", "06-03", "06-04", "06-05"],
        priceHistory: [
            "SMH": [607.81, 632.21, 637.90, 627.53, 569.69],
            "QQQM": [305.82, 307.23, 306.61, 304.94, 290.35],
            "NVDA": [224.36, 222.82, 214.75, 218.66, 205.10]
        ],
        indices: [
            MarketIndex(name: "纳斯达克", symbol: "IXIC", price: 25709.43, change: -1121.53, changePct: -4.18),
            MarketIndex(name: "道琼斯工业", symbol: "DJI", price: 50866.78, change: -695.15, changePct: -1.35),
            MarketIndex(name: "标普500", symbol: "SPX", price: 7383.74, change: -200.57, changePct: -2.64)
        ],
        etfExposures: [
            ETFExposure(
                code: "SMH",
                name: "VanEck Semiconductor ETF",
                holdings: [
                    ETFConstituent(rank: 1, ticker: "NVDA", name: "NVIDIA Corp", weight: 15.94, sector: "半导体-GPU"),
                    ETFConstituent(rank: 2, ticker: "TSM", name: "Taiwan Semiconductor", weight: 9.62, sector: "晶圆代工"),
                    ETFConstituent(rank: 3, ticker: "MU", name: "Micron Technology", weight: 8.17, sector: "存储"),
                    ETFConstituent(rank: 4, ticker: "AMD", name: "Advanced Micro Devices", weight: 7.41, sector: "GPU/CPU"),
                    ETFConstituent(rank: 5, ticker: "AVGO", name: "Broadcom Inc", weight: 7.30, sector: "无晶圆厂"),
                    ETFConstituent(rank: 6, ticker: "INTC", name: "Intel Corp", weight: 6.78, sector: "IDM"),
                    ETFConstituent(rank: 7, ticker: "QCOM", name: "Qualcomm Inc", weight: 4.58, sector: "射频/移动"),
                    ETFConstituent(rank: 8, ticker: "TXN", name: "Texas Instruments", weight: 4.39, sector: "模拟"),
                    ETFConstituent(rank: 9, ticker: "LRCX", name: "Lam Research Corp", weight: 4.31, sector: "半导体设备"),
                    ETFConstituent(rank: 10, ticker: "KLAC", name: "KLA Corp", weight: 3.94, sector: "半导体设备")
                ]
            ),
            ETFExposure(
                code: "QQQM",
                name: "Invesco NASDAQ 100 ETF",
                holdings: [
                    ETFConstituent(rank: 1, ticker: "NVDA", name: "NVIDIA Corp", weight: 8.50, sector: "半导体-GPU"),
                    ETFConstituent(rank: 2, ticker: "AAPL", name: "Apple Inc", weight: 7.27, sector: "消费电子"),
                    ETFConstituent(rank: 3, ticker: "MU", name: "Micron Technology", weight: 5.19, sector: "存储"),
                    ETFConstituent(rank: 4, ticker: "MSFT", name: "Microsoft Corp", weight: 5.15, sector: "企业云"),
                    ETFConstituent(rank: 5, ticker: "AMZN", name: "Amazon.com Inc", weight: 4.32, sector: "云计算/电商"),
                    ETFConstituent(rank: 6, ticker: "AMD", name: "Advanced Micro Devices", weight: 3.69, sector: "GPU/CPU"),
                    ETFConstituent(rank: 7, ticker: "AVGO", name: "Broadcom Inc", weight: 3.59, sector: "无晶圆厂"),
                    ETFConstituent(rank: 8, ticker: "TSLA", name: "Tesla Inc", weight: 3.32, sector: "新能源汽车"),
                    ETFConstituent(rank: 9, ticker: "GOOGL", name: "Alphabet Inc Class A", weight: 3.31, sector: "广告/云计算"),
                    ETFConstituent(rank: 10, ticker: "GOOG", name: "Alphabet Inc Class C", weight: 3.06, sector: "广告/云计算")
                ]
            )
        ],
        usdCnyRate: 6.7711,
        dataDate: "2026-06-05"
    )
}
