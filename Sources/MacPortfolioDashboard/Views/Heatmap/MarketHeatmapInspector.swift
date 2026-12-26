import Charts
import SwiftUI
import Translation

struct MarketHeatmapInspector: View {
    let selection: HeatmapDetail
    let store: MarketHeatmapStore
    let portfolio: PortfolioViewModel?
    let scopeSymbols: Set<String>
    let personal: Bool
    let smart: Bool
    let period: HeatmapPeriod
    let scheme: MarketColorScheme
    let weight: HeatmapWeight
    let canGoBack: Bool
    let back: () -> Void
    let close: () -> Void
    let zoom: ((String) -> Void)?
    let showStock: (String) -> Void
    let showMovement: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if canGoBack {
                    Button(action: back) {
                        Image(systemName: "chevron.left").frame(width: 22, height: 26)
                    }
                    .buttonStyle(.plain)
                    .help("返回上一级详情")
                    .accessibilityLabel("返回上一级详情")
                }
                switch selection {
                case .industry:
                    Image(systemName: "square.grid.2x2.fill").foregroundStyle(.cyan)
                case .stock(let symbol), .movement(let symbol):
                    HeatmapLogo(symbol: symbol).frame(width: 30, height: 30)
                }
                Text(title).font(.headline).lineLimit(2)
                Spacer(minLength: 4)
                Button(action: close) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("关闭详情（Esc）")
                .accessibilityLabel("关闭详情")
            }
            .padding(14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    switch selection {
                    case .stock(let symbol): stock(symbol)
                    case .industry(let code): industry(code)
                    case .movement(let symbol):
                        HeatmapFinvizContent(store: store, symbol: symbol, compact: false)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            .scrollContentBackground(.hidden)
            .id(selection)
        }
        .accessibilityIdentifier("marketHeatmap.inspector")
    }

    private var title: String {
        switch selection {
        case .stock(let symbol): return (store.catalog.stocks[symbol]?.name ?? portfolio?.holdings.first { $0.code == symbol }?.name ?? symbol) + " · " + symbol
        case .industry(let code): return store.catalog.industry(code)?.title ?? "行业行情"
        case .movement(let symbol): return symbol + " · 异动解读"
        }
    }

    private func stock(_ symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HeatmapQuoteSummary(store: store, symbol: symbol, smart: smart, period: period, scheme: scheme, holding: personal ? portfolio?.holdings.first { $0.code == symbol } : nil)
                .padding(12)
                .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                if TradingMarket.inferred(from: symbol) == .us { Button { showMovement(symbol) } label: {
                    Label("异动解读", systemImage: "bolt.horizontal.circle")
                } }
                if let url = TencentQuoteService.quotePageURL(for: symbol) {
                    Spacer(minLength: 6)
                    Link(destination: url) { Label("腾讯行情", systemImage: "arrow.up.right.square") }
                }
            }
            if let quote = store.regular[symbol] {
                HStack {
                    HeatmapMetric(label: "今开", value: heatmapPrice(quote.open))
                    HeatmapMetric(label: "最高", value: heatmapPrice(quote.high))
                    HeatmapMetric(label: "最低", value: heatmapPrice(quote.low))
                }
                HStack {
                    HeatmapMetric(label: "昨收", value: heatmapPrice(quote.previousClose))
                    HeatmapMetric(label: "成交额", value: heatmapAmount(quote.turnover))
                    HeatmapMetric(label: "成交量", value: heatmapAmount(quote.volume))
                }
                Divider()
                HeatmapOrderBook(quote: quote)
            }
            Divider()
            let cost = portfolio?.holdings.first { $0.code == symbol && $0.shares > 0 }?.cost
            HeatmapIntradayChart(symbol: symbol, cost: cost, paused: portfolio?.isQuoteFetchingPaused == true).id(symbol)
            if let portfolio, let quote = store.regular[symbol]?.quote {
                let watched = portfolio.trackedSecurities.first { $0.symbol == symbol }
                Button {
                    if watched == nil {
                        portfolio.addTrackedSecurity(from: quote)
                    } else {
                        portfolio.toggleTrackedSecurityFavorite(symbol)
                    }
                } label: {
                    Label(watched == nil ? "加入自选" : watched?.isFavorite == true ? "取消星标" : "星标自选",
                          systemImage: watched?.isFavorite == true ? "star.fill" : "star")
                }
            }
        }
    }

    @ViewBuilder
    private func industry(_ code: String) -> some View {
        if let group = store.catalog.industry(code) {
            let symbols = group.tickers.filter { scopeSymbols.contains($0) }
            HStack {
                HeatmapMetric(label: "样本涨跌", value: heatmapPercent(
                    heatmapIndustryReturn(symbols, store: store, period: period, smart: smart)))
                HeatmapMetric(label: "成分股", value: "\(symbols.count) 只")
            }
            if let zoom {
                Button { zoom(code) } label: {
                    Label("放大行业", systemImage: "arrow.up.left.and.arrow.down.right")
                }
            }
            Divider()
            Text(weight.rawValue).font(.caption).foregroundStyle(.secondary)
            ForEach(symbols.sorted {
                let lhs = store.weight($0, by: weight) ?? 0
                let rhs = store.weight($1, by: weight) ?? 0
                return lhs == rhs ? $0 < $1 : lhs > rhs
            }, id: \.self) { symbol in
                Button { showStock(symbol) } label: {
                    HStack(spacing: 8) {
                        HeatmapLogo(symbol: symbol).frame(width: 23, height: 23)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.catalog.stocks[symbol]?.name ?? portfolio?.holdings.first { $0.code == symbol }?.name ?? symbol).lineLimit(1)
                            Text(symbol).font(.caption2.monospaced()).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Text(heatmapPrice(store.mark(symbol, smartMode: smart)?.price))
                        Text(heatmapPercent(store.percent(symbol, period: period, smartMode: smart)))
                            .padding(3)
                            .background(
                                heatmapColor(store.percent(symbol, period: period, smartMode: smart), scheme: scheme),
                                in: RoundedRectangle(cornerRadius: 4)
                            )
                    }
                    .font(.caption).monospacedDigit()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct HeatmapQuoteSummary: View {
    let store: MarketHeatmapStore
    let symbol: String
    let smart: Bool
    let period: HeatmapPeriod
    let scheme: MarketColorScheme

    let holding: Holding?

    var body: some View {
        let mark = store.mark(symbol, smartMode: smart)
        let value = store.percent(symbol, period: period, smartMode: smart)
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                HeatmapMetric(label: "价格", value: heatmapPrice(mark?.price))
                HeatmapMetric(label: title(mark), value: heatmapPercent(value),
                              tint: value == nil ? .clear : heatmapColor(value, scheme: scheme))
            }
            HStack(spacing: 10) {
                HeatmapMetric(label: "涨跌额", value: heatmapPrice(mark?.change, signed: true))
                if let holding {
                    HeatmapMetric(label: "持仓市值", value: holding.currency.symbol + heatmapAmount(holding.marketValue))
                } else {
                    HeatmapMetric(label: "市值", value: heatmapAmount(store.regular[symbol]?.capitalization))
                }
            }
            if let mark {
                let detail = "\(mark.source) · \(mark.phaseTitle) · \(mark.basis.shortTitle)"
                Text("\(mark.phaseTitle) · \(mark.time.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(detail)
            }
            if period != .day, let history = store.periods[period]?[symbol] {
                Text(history.source).font(.caption2).foregroundStyle(.secondary)
                    .help(history.date.formatted())
            }
        }
    }

    private func title(_ mark: HeatmapMark?) -> String {
        if period != .day { return period.rawValue + "涨跌" }
        guard smart, let mark else { return "今日涨跌" }
        switch mark.phase {
        case .weekendPerp: return "周末涨跌"
        case .postmarket, .postmarketClose: return "盘后涨跌"
        case .premarket: return "盘前涨跌"
        case .overnight, .overnightClose: return "夜盘涨跌"
        default: return "盘中涨跌"
        }
    }
}

struct HeatmapMetric: View {
    let label: String
    let value: String
    var tint: Color = .clear
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.semibold)).monospacedDigit()
                .padding(.horizontal, tint == .clear ? 0 : 4)
                .background(tint, in: RoundedRectangle(cornerRadius: 3))
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct HeatmapFinvizContent: View {
    let store: MarketHeatmapStore
    let symbol: String
    let compact: Bool
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            switch store.news[symbol] {
            case .ready(let report): reportContent(report).id(report.id)
            case .empty: message("Finviz 暂无异动解读")
            case .failure: message("Finviz 查询失败")
            default: HStack { ProgressView().controlSize(.small); Text("正在查询 Finviz…") }.font(.caption)
            }
        }
        .task(id: symbol) { await store.readMovement(symbol) }
    }

    @ViewBuilder
    private func reportContent(_ report: FinvizMovement) -> some View {
        if #available(macOS 15.0, *) {
            displayReport(report)
                .translationTask(source: Locale.Language(identifier: "en"), target: Locale.Language(identifier: "zh-Hans")) { session in
                    guard store.translations[report.id] == nil else { return }
                    do {
                        let input = ([report.headline] + report.points).map { TranslationSession.Request(sourceText: $0) }
                        let translated = try await session.translations(from: input)
                        if !Task.isCancelled { store.translate(translated.map(\.targetText), for: report) }
                    } catch {
                        if !Task.isCancelled { store.translationFailed(report) }
                    }
                }
        } else {
            displayReport(report)
        }
    }

    @ViewBuilder
    private func displayReport(_ report: FinvizMovement) -> some View {
        let translated = store.translations[report.id]
        if compact {
            Text(translated?.headline ?? report.headline)
                .font(.caption).foregroundStyle(.secondary).lineLimit(4)
        } else {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    if translated != nil {
                        Text("机器翻译").font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Link(destination: report.source) { Label("Finviz 原页", systemImage: "arrow.up.right.square") }
                        .font(.caption)
                }
                Text(translated?.headline ?? report.headline).font(.headline)
                    .textSelection(.enabled)
                if let date = report.published {
                    Text("发布于 \(date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if let translated {
                    DisclosureGroup("英文原文 · \(report.points.count) 条") {
                        Text(report.headline).font(.callout.weight(.medium))
                        bullets(report.points)
                    }
                    bullets(translated.points)
                } else {
                    if store.failedTranslations.contains(report.id) {
                        Text("中文翻译暂不可用").font(.caption).foregroundStyle(.secondary)
                    }
                    bullets(report.points)
                }
                HStack {
                    Text("查询于 \(report.checked.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Button("刷新") { Task { await store.readMovement(symbol, refresh: true) } }
                }
            }
        }
    }

    private func bullets(_ points: [String]) -> some View {
        ForEach(Array(points.enumerated()), id: \.offset) { _, point in
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("•").foregroundStyle(.secondary)
                Text(point).textSelection(.enabled)
            }
            .font(.callout)
        }
    }

    private func message(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text).foregroundStyle(.secondary).font(.caption)
            if !compact {
                HStack {
                    Button("重试") { Task { await store.readMovement(symbol, refresh: true) } }
                    if let url = FinvizMovementService.source(for: symbol) {
                        Link(destination: url) { Label("Finviz 原页", systemImage: "arrow.up.right.square") }
                    }
                }
            }
        }
    }
}

struct HeatmapIntradayChart: View {
    let symbol: String
    var cost: Double? = nil
    var paused = false
    @State private var points: [TencentMinutePricePoint] = []
    @State private var source = ""
    @State private var finished = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("常规分时", systemImage: "chart.xyaxis.line")
                .font(.callout.weight(.semibold))
            if points.isEmpty {
                Text(finished ? "暂无分时数据" : "正在查询分时…").font(.caption).foregroundStyle(.secondary)
            } else {
                Chart {
                    ForEach(points, id: \.timestamp) { point in
                        LineMark(x: .value("时间", point.timestamp), y: .value("价格", point.price))
                            .foregroundStyle(.cyan)
                    }
                    if let cost, cost.isFinite, cost > 0 {
                        RuleMark(y: .value("成本", cost))
                            .foregroundStyle(.secondary)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .annotation(position: .trailing) { Text("成本").font(.caption2) }
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 100)
                Text(source).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .task(id: paused ? nil : symbol) {
            guard !paused else { finished = true; return }
            points = []
            finished = false
            let data = await ChartMinuteHistoryService.shared.fetch(symbol)
            guard !Task.isCancelled else { return }
            points = data.points
            source = data.source
            finished = true
        }
    }
}

func heatmapPrice(_ value: Double?, signed: Bool = false) -> String {
    guard let value, value.isFinite else { return "—" }
    return String(format: signed && value != 0 ? "%+.2f" : "%.2f", value)
}

func heatmapAmount(_ value: Double?) -> String {
    guard let value, value.isFinite else { return "—" }
    if value >= 1e12 { return String(format: "%.2f万亿", value / 1e12) }
    if value >= 1e8 { return String(format: "%.2f亿", value / 1e8) }
    if value >= 1e4 { return String(format: "%.2f万", value / 1e4) }
    return String(format: "%.0f", value)
}

private struct HeatmapOrderBook: View {
    let quote: HeatmapQuote
    @State private var depth = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("买卖盘口", systemImage: "list.bullet.rectangle")
                    .font(.callout.weight(.semibold))
                Spacer()
                Picker("档数", selection: $depth) {
                    ForEach([1, 3, 5], id: \.self) { Text("\($0)档").tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).controlSize(.small).fixedSize()
            }
            if quote.bids.isEmpty && quote.asks.isEmpty {
                Text("暂无盘口数据").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(0..<min(depth, max(quote.bids.count, quote.asks.count)), id: \.self) { index in
                    HStack {
                        let bid = quote.bids.indices.contains(index) ? quote.bids[index] : nil
                        let ask = quote.asks.indices.contains(index) ? quote.asks[index] : nil
                        HeatmapMetric(label: "买\(index + 1)", value: line(bid))
                        HeatmapMetric(label: "卖\(index + 1)", value: line(ask))
                    }
                }
                Text("腾讯行情 · \(quote.quote.sourceTime.formatted(date: .omitted, time: .shortened))")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func line(_ level: HeatmapQuote.Level?) -> String {
        guard let level else { return "—" }
        return heatmapPrice(level.price) + " × " + heatmapAmount(level.shares)
    }
}
