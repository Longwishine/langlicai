import Foundation

struct HeatmapCatalog {
    struct Industry: Identifiable {
        let code: String
        let title: String
        let parentTitle: String?
        let tickers: [String]
        var id: String { code }
    }

    struct Security {
        let name: String
        let industryCode: String
    }

    private struct Listing {
        let symbol: String
        let name: String
        let group: String
        let sectorTitle: String
        let groupTitle: String
        let subindustry: String
        let subindustryTitle: String

        var sector: String { String(group.prefix(2)) }

        init?(_ fields: [String]) {
            guard fields.count == 7, !fields[0].isEmpty, !fields[1].isEmpty,
                  fields[2].count == 4, fields[5].count == 8,
                  fields[5].hasPrefix(fields[2]), fields[5].allSatisfy(\.isNumber) else { return nil }
            symbol = fields[0]
            name = fields[1]
            group = fields[2]
            sectorTitle = fields[3]
            groupTitle = fields[4]
            subindustry = fields[5]
            subindustryTitle = fields[6]
        }
    }

    let one: [Industry]
    let two: [Industry]
    let three: [Industry]
    let stocks: [String: Security]
    let orderedSymbols: [String]

    static let bundled: Self = {
        guard let url = PortfolioResources.bundle.url(forResource: "market-heatmap-universe", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let rows = try? JSONDecoder().decode([[String]].self, from: data) else {
            return Self(rows: [])
        }
        return Self(rows: rows)
    }()

    init(rows: [[String]]) {
        var seen = Set<String>()
        let listings = rows.compactMap(Listing.init).filter { seen.insert($0.symbol).inserted }
        one = Self.industries(listings, code: \.sector, title: \.sectorTitle) { _ in nil }
        two = Self.industries(listings, code: \.group, title: \.groupTitle) { $0.sectorTitle }
        three = Self.industries(listings, code: \.subindustry, title: \.subindustryTitle) { $0.groupTitle }
        stocks = Dictionary(uniqueKeysWithValues: listings.map {
            ($0.symbol, Security(name: $0.name, industryCode: $0.group))
        })
        orderedSymbols = listings.map(\.symbol)
    }

    private static func industries(
        _ listings: [Listing], code: KeyPath<Listing, String>, title: KeyPath<Listing, String>,
        parentTitle: (Listing) -> String?
    ) -> [Industry] {
        Dictionary(grouping: listings) { $0[keyPath: code] }.compactMap { code, members in
            guard let first = members.first else { return nil }
            return Industry(code: code, title: first[keyPath: title], parentTitle: parentTitle(first), tickers: members.map(\.symbol))
        }.sorted { $0.code < $1.code }
    }

    func children(of industry: Industry) -> [Industry] {
        switch industry.code.count {
        case 2: return two.filter { $0.code.hasPrefix(industry.code) }
        case 4: return three.filter { $0.code.hasPrefix(industry.code) }
        default: return []
        }
    }

    func path(to industry: Industry) -> [Industry] {
        [2, 4].filter { $0 < industry.code.count }
            .compactMap { self.industry(String(industry.code.prefix($0))) } + [industry]
    }

    func industry(_ code: String) -> Industry? {
        switch code.count {
        case 2: return one.first { $0.code == code }
        case 4: return two.first { $0.code == code }
        default: return three.first { $0.code == code }
        }
    }

    func symbols(in scope: HeatmapScope, holdings: [Holding] = []) -> Set<String> {
        switch scope {
        case .all: return Set(stocks.keys)
        case .holdings: return Set(holdings.filter { $0.shares.isFinite && $0.shares > 0 }.map(\.code))
        }
    }
}

enum HeatmapScope: String, CaseIterable, Identifiable {
    case all = "全部美股"
    case holdings = "我的持仓"
    var id: Self { self }
}

enum HeatmapGrouping: String, CaseIterable, Identifiable {
    case major = "一级行业"
    case minor = "二级行业"
    case flat = "不区分行业"
    var id: Self { self }
}

enum HeatmapWeight: String, CaseIterable, Identifiable {
    case capitalization = "按总市值"
    case turnover = "按成交额"
    var id: Self { self }
}

enum HeatmapPeriod: String, CaseIterable, Identifiable {
    case day = "1D"
    case fiveDays = "5D"
    case tenDays = "10D"
    case fiveMinutes = "5分钟"
    case week = "本周"
    case month = "本月"
    case year = "年初至今"
    var id: Self { self }
}

struct HeatmapQuote {
    struct Level {
        let price: Double
        let shares: Double
    }

    let quote: Quote
    let capitalization: Double?
    let turnover: Double?
    let volume: Double?
    let annualPercent: Double?
    let open: Double?
    let high: Double?
    let low: Double?
    let previousClose: Double?
    let bids: [Level]
    let asks: [Level]
}

struct HeatmapMark {
    let price: Double
    let percent: Double?
    let change: Double?
    let source: String
    let time: Date
    let phase: QuoteSessionPhase
    let availability: QuoteAvailability
    let basis: QuoteChangeBasis

    init(_ quote: Quote) {
        price = quote.price
        percent = quote.changeBasis == .unknown ? nil : quote.changePct
        change = quote.changeBasis == .unknown ? nil : quote.change
        source = quote.source
        time = quote.sourceTime
        phase = quote.sessionPhase
        availability = quote.availability
        basis = quote.changeBasis
    }

    init(price: Double, relativeTo baseline: Double?, quote: Quote?, time: Date, source: String, phase: QuoteSessionPhase) {
        self.price = price
        change = baseline.map { price - $0 }
        percent = baseline.map { (price / $0 - 1) * 100 }
        self.source = source
        self.time = time
        self.phase = phase
        availability = quote?.availability ?? .live
        basis = baseline == nil ? .unknown : .regularClose
    }

    var phaseTitle: String {
        switch phase {
        case .regular: "盘中"
        case .regularClose: "常规收盘"
        case .premarket: "盘前"
        case .postmarket: "盘后"
        case .postmarketClose: "盘后收盘"
        case .overnight: "夜盘"
        case .overnightClose: "夜盘收盘"
        case .weekendPerp: "周末 PERP"
        default: "最近报价"
        }
    }
}

struct HeatmapHistory {
    let percent: Double
    let date: Date
    let source: String
}

struct HeatmapRect: Identifiable {
    let id: String
    let frame: CGRect
}

enum HeatmapTreemap {
    private struct Tile {
        let id: String
        let area: CGFloat
    }

    static func layout(_ weights: [(id: String, value: Double?)], in bounds: CGRect) -> [HeatmapRect] {
        guard bounds.width > 0, bounds.height > 0, !weights.isEmpty else { return [] }
        let known = weights.compactMap { $0.value }.filter { $0.isFinite && $0 > 0 }
        let fallback: Double = known.min().map { $0 / 4 } ?? 1
        var sorted: [(id: String, value: Double)] = []
        for entry in weights {
            let value = entry.value ?? fallback
            sorted.append((entry.id, value.isFinite && value > 0 ? value : fallback))
        }
        sorted.sort { lhs, rhs in
            if lhs.value == rhs.value { return lhs.id < rhs.id }
            return lhs.value > rhs.value
        }
        let total: Double = sorted.reduce(0) { $0 + $1.value }
        let area = bounds.width * bounds.height
        let tiles = sorted.map { Tile(id: $0.id, area: area * CGFloat($0.value / total)) }
        var remaining = bounds
        var stripe: [Tile] = []
        var result: [HeatmapRect] = []
        for tile in tiles {
            let side = min(remaining.width, remaining.height)
            if !stripe.isEmpty, worst(stripe + [tile], side: side) > worst(stripe, side: side) {
                append(stripe, to: &result, remaining: &remaining)
                stripe.removeAll(keepingCapacity: true)
            }
            stripe.append(tile)
        }
        append(stripe, to: &result, remaining: &remaining)
        return result
    }

    private static func worst(_ row: [Tile], side: CGFloat) -> CGFloat {
        let areas = row.map(\.area)
        let total = areas.reduce(0, +)
        guard side > 0, total > 0, let small = areas.min(), let large = areas.max(), small > 0 else { return .infinity }
        let square = side * side
        return max(square * large / (total * total), total * total / (square * small))
    }

    private static func append(_ row: [Tile], to result: inout [HeatmapRect], remaining: inout CGRect) {
        guard !row.isEmpty, remaining.width > 0, remaining.height > 0 else { return }
        let vertical = remaining.width >= remaining.height
        let short = vertical ? remaining.height : remaining.width
        let length = min(row.reduce(0) { $0 + $1.area } / short,
                         vertical ? remaining.width : remaining.height)
        guard length > 0 else { return }
        var offset: CGFloat = 0
        for tile in row {
            let size = min(tile.area / length, max(0, short - offset))
            result.append(HeatmapRect(id: tile.id, frame: vertical
                ? CGRect(x: remaining.minX, y: remaining.minY + offset, width: length, height: size)
                : CGRect(x: remaining.minX + offset, y: remaining.minY, width: size, height: length)))
            offset += size
        }
        if vertical {
            remaining.origin.x += length
            remaining.size.width -= length
        } else {
            remaining.origin.y += length
            remaining.size.height -= length
        }
    }
}

enum HeatmapDetail: Hashable {
    case stock(String)
    case industry(String)
    case movement(String)

    var industryCode: String? {
        if case .industry(let code) = self { return code }
        return nil
    }

    var symbol: String? {
        switch self {
        case .stock(let symbol), .movement(let symbol): return symbol
        case .industry: return nil
        }
    }
}

/// Map picks replace the current selection. Only links inside the panel create history.
struct HeatmapSelection {
    private(set) var path: [HeatmapDetail] = []
    var current: HeatmapDetail? { path.last }
    var canGoBack: Bool { path.count > 1 }

    func highlights(_ item: HeatmapDetail) -> Bool {
        if let symbol = item.symbol { return symbol == current?.symbol }
        return item == current
    }

    mutating func pick(_ item: HeatmapDetail) {
        if highlights(item) { close() } else { open(item) }
    }

    mutating func open(_ item: HeatmapDetail) {
        if case .movement(let symbol) = item {
            path = [.stock(symbol), item]
        } else {
            path = [item]
        }
    }

    mutating func follow(_ item: HeatmapDetail) {
        guard current != item else { return }
        path.append(item)
    }

    mutating func back() { _ = path.popLast() }
    mutating func close() { path.removeAll() }
}

extension HeatmapTreemap {
    /// Assign a fallback once per security so the total of a sector always equals its members.
    static func weights(for symbols: Set<String>, metric: (String) -> Double?) -> [String: Double] {
        var values = [String: Double]()
        for symbol in symbols {
            if let value = metric(symbol), value.isFinite, value > 0 { values[symbol] = value }
        }
        let fallback = values.values.min().map { $0 / 4 } ?? 1
        for symbol in symbols where values[symbol] == nil { values[symbol] = fallback }
        return values
    }

    /// Subdivide each major sector in place so its industries remain contiguous.
    static func sectors(_ groups: [HeatmapCatalog.Industry], weights: [String: Double],
                        in bounds: CGRect) -> [HeatmapRect] {
        let totals = groups.map { group in
            (id: group.code, value: group.tickers.reduce(0.0) { $0 + (weights[$1] ?? 0) })
        }
        let families = Dictionary(grouping: totals) { String($0.id.prefix(2)) }
        if families.count == groups.count || families.count == 1 {
            return layout(totals.map { ($0.id, $0.value) }, in: bounds)
        }
        let parents = families.map { (key, children) in
            (key, children.reduce(0.0) { $0 + $1.value })
        }
        return layout(parents.map { ($0.0, $0.1) }, in: bounds).flatMap { parent in
            layout((families[parent.id] ?? []).map { ($0.id, $0.value) }, in: parent.frame)
        }
    }
}

extension HeatmapRect {
    /// Opening the inspector narrows the canvas without changing the treemap's row breaks.
    func projected(widthScale: CGFloat) -> Self {
        Self(id: id, frame: CGRect(x: frame.minX * widthScale, y: frame.minY,
                                   width: frame.width * widthScale, height: frame.height))
    }
}
