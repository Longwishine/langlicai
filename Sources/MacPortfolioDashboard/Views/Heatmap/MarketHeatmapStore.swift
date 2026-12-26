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

    func refreshRegular(symbols: [String]) async {
        let cutoff = Date().addingTimeInterval(10)
        let service = quotes
        let batches = stride(from: 0, to: symbols.count, by: 60).map {
            Array(symbols[$0..<min($0 + 60, symbols.count)])
        }
        var pending = ArraySlice(batches)
        var received = false
        var sourceTime: Date?
        await withTaskGroup(of: [String: HeatmapQuote].self) { group in
            for _ in 0..<3 {
                guard let batch = pending.popFirst() else { break }
                group.addTask { await service.regular(symbols: batch) }
            }
            for await batch in group {
                guard !Task.isCancelled else {
                    group.cancelAll()
                    break
                }
                let valid = batch.filter { $0.value.quote.sourceTime <= cutoff }
                if !valid.isEmpty {
                    received = true
                    sourceTime = max(sourceTime ?? .distantPast, valid.values.map(\.quote.sourceTime).max() ?? .distantPast)
                    regular.merge(valid) { old, new in new.quote.sourceTime >= old.quote.sourceTime ? new : old }
                    refreshedAt = Date()
                    regularUnavailable = false
                }
                if let next = pending.popFirst() {
                    group.addTask { await service.regular(symbols: next) }
                }
            }
        }
        guard !Task.isCancelled else { return }
        regularUnavailable = !received
        if !symbols.isEmpty {
            await MarketFeedActivity.shared.record(.map, received ? .data : .empty, sourceTime: sourceTime)
        }
    }

    func prioritizedSymbols(_ symbols: [String], overview: Bool, starred: Set<String>) -> [String] {
        let ranked = symbols.sorted { (regular[$0]?.capitalization ?? -1) > (regular[$1]?.capitalization ?? -1) }
        guard overview else { return ranked }

        var groupCounts: [String: Int] = [:]
        let representatives = ranked.filter { symbol in
            guard let code = catalog.stocks[symbol]?.industryCode, groupCounts[code, default: 0] < 2 else { return false }
            groupCounts[code, default: 0] += 1
            return true
        }
        var seen = Set<String>()
        return (ranked.filter(starred.contains) + representatives + ranked).filter { seen.insert($0).inserted }
    }

    func refreshSmart(for symbols: [String]) async {
        let us = symbols.filter { TradingMarket.inferred(from: $0) == .us }
        let marks = await quotes.smart(symbols: us, regular: regular, now: Date()) { [weak self] updates in
            await self?.mergeSmart(updates)
        }
        guard !Task.isCancelled else { return }
        smart = marks
        smartUpdatedAt = Date()
    }

    private func mergeSmart(_ updates: [String: HeatmapMark]) {
        guard !Task.isCancelled, !updates.isEmpty else { return }
        let current = Date()
        if let previous = smartUpdatedAt, USMarketHours.session(at: previous) != USMarketHours.session(at: current) ||
            USMarketCalendar.weekendPerpInterval(containing: previous) != USMarketCalendar.weekendPerpInterval(containing: current) {
            smart.removeAll()
        }
        smart.merge(updates) { _, mostRecent in mostRecent }
        smartUpdatedAt = current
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
        var received = false
        await withTaskGroup(of: (String, HeatmapHistory?).self) { group in
            for _ in 0..<5 {
                guard let symbol = pending.popFirst() else { break }
                group.addTask { (symbol, await service.performance(symbol: symbol, quote: current[symbol], period: period, now: now)) }
            }
            for await (symbol, value) in group {
                guard !Task.isCancelled, historyGeneration == generation else {
                    group.cancelAll()
                    break
                }
                if let value {
                    received = true
                    periods[period, default: [:]][symbol] = value
                }
                if let next = pending.popFirst() {
                    group.addTask { (next, await service.performance(symbol: next, quote: current[next], period: period, now: now)) }
                }
            }
        }
        if !symbols.isEmpty, !Task.isCancelled, historyGeneration == generation {
            await MarketFeedActivity.shared.record(period == .fiveMinutes ? .mapMinutes : .mapDaily, received ? .data : .empty)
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
            let report = try await MarketFeedActivity.track(
                .finviz, hasData: { $0 != nil }, sourceTime: { $0?.checked }
            ) { try await finviz.fetch(symbol) }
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
