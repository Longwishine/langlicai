import Foundation
import Observation

@MainActor
@Observable
final class MarketHeatmapStore {
    enum Movement {
        case loading
        case empty
        case failure
        case ready(FinvizMovement)
    }

    struct Translation {
        let headline: String
        let points: [String]
    }

    let catalog = HeatmapCatalog.bundled
    private let quotes = MarketHeatmapService()
    private let finviz = FinvizMovementService()

    private(set) var regular: [String: HeatmapQuote] = [:]
    private(set) var smart: [String: HeatmapMark] = [:]
    private(set) var periods: [HeatmapPeriod: [String: HeatmapHistory]] = [:]
    private(set) var news: [String: Movement] = [:]
    private(set) var translations: [String: Translation] = [:]
    private(set) var failedTranslations: Set<String> = []
    private(set) var refreshedAt: Date?
    private(set) var smartUpdatedAt: Date?
    private(set) var regularUnavailable = false
    private(set) var loadingHistory = false
    private var historyGeneration = UUID()

    var allSymbols: [String] { catalog.stocks.keys.sorted() }

    func refreshRegular(symbols: [String]) async {
        let now = Date()
        let incoming = await quotes.regular(symbols: symbols).filter { $0.value.quote.sourceTime <= now.addingTimeInterval(10) }
        guard !Task.isCancelled else { return }
        regularUnavailable = incoming.isEmpty
        if !incoming.isEmpty {
            regular.merge(incoming) { old, new in new.quote.sourceTime >= old.quote.sourceTime ? new : old }
            refreshedAt = Date()
        }
    }

    func refreshSmart(for symbols: [String]) async {
        let us = symbols.filter { TradingMarket.inferred(from: $0) == .us }
        let marks = await quotes.smart(symbols: us, regular: regular, now: Date())
        guard !Task.isCancelled else { return }
        smart = marks
        smartUpdatedAt = Date()
    }

    func refreshHistory(_ period: HeatmapPeriod, symbols: [String]) async {
        let generation = UUID()
        historyGeneration = generation
        loadingHistory = period != .day
        defer { if historyGeneration == generation { loadingHistory = false } }
        guard period != .day else { return }
        let service = quotes
        let current = regular
        let now = Date()
        var pending = ArraySlice(symbols)
        await withTaskGroup(of: (String, HeatmapHistory?).self) { group in
            for _ in 0..<8 {
                guard let symbol = pending.popFirst() else { break }
                group.addTask { (symbol, await service.performance(symbol: symbol, quote: current[symbol], period: period, now: now)) }
            }
            for await (symbol, value) in group {
                guard !Task.isCancelled, historyGeneration == generation else {
                    group.cancelAll()
                    break
                }
                if let value { periods[period, default: [:]][symbol] = value }
                if let next = pending.popFirst() {
                    group.addTask { (next, await service.performance(symbol: next, quote: current[next], period: period, now: now)) }
                }
            }
        }
    }

    func mark(_ symbol: String, smartMode: Bool) -> HeatmapMark? {
        if smartMode, let extended = smart[symbol], let refreshed = smartUpdatedAt,
           USMarketHours.session(at: refreshed) == USMarketHours.session(),
           USMarketCalendar.weekendPerpInterval(containing: refreshed) == USMarketCalendar.weekendPerpInterval(containing: Date()),
           extended.phase != .weekendPerp || Date().timeIntervalSince(extended.time) <= 60 {
            return extended
        }
        return regular[symbol].map { HeatmapMark($0.quote) }
    }

    func percent(_ symbol: String, period: HeatmapPeriod, smartMode: Bool) -> Double? {
        period == .day ? mark(symbol, smartMode: smartMode)?.percent : periods[period]?[symbol]?.percent
    }

    func weight(_ symbol: String, by metric: HeatmapWeight) -> Double? {
        switch metric {
        case .capitalization: return regular[symbol]?.capitalization
        case .turnover: return regular[symbol]?.turnover
        }
    }

    func readMovement(_ symbol: String, refresh: Bool = false) async {
        if !refresh, case .loading? = news[symbol] { return }
        if !refresh, case .ready(let report)? = news[symbol], Date().timeIntervalSince(report.checked) < 15 { return }
        news[symbol] = .loading
        do {
            let report = try await finviz.fetch(symbol)
            if let report { news[symbol] = .ready(report) }
            else { news[symbol] = .empty }
        } catch {
            news[symbol] = .failure
        }
    }

    func translate(_ values: [String], for report: FinvizMovement) {
        guard values.count == report.points.count + 1, let headline = values.first else {
            failedTranslations.insert(report.id)
            return
        }
        translations[report.id] = Translation(headline: headline, points: Array(values.dropFirst()))
    }

    func translationFailed(_ report: FinvizMovement) {
        failedTranslations.insert(report.id)
    }
}
