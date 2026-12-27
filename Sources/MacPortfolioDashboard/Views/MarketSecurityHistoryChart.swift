import Charts
import SwiftUI

struct TickerDetailActions {
    let recordTrade: (String) -> Void
    let relatedNews: (String) -> Void
    let openHeatmap: (String) -> Void
}

struct WatchlistSecurityDetail: View {
    let item: TrackedSecurity
    let viewModel: PortfolioViewModel
    var actions: TickerDetailActions? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let quote = viewModel.displayQuote(for: item.symbol)
        let basis = viewModel.watchlistBasis(for: item)
        let measurement = QuoteChangeMeasurementResolver.resolve(
            quote: quote, market: item.market,
            isWeekendReference: viewModel.isWeekendReferenceQuote(quote, for: item.symbol)
        )
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 9) {
                HeatmapLogo(symbol: item.symbol).frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(quote?.name ?? item.name).font(.title3.bold())
                    Text(item.symbol).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 12) {
                Text(quote.map(viewModel.displayQuoteAmount) ?? "—")
                    .font(.title2.monospacedDigit().weight(.semibold))
                Text(measurement.badgeTitle).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let quote {
                    Text(quote.source + " · " + quote.sourceTime.formatted(.dateTime.month().day().hour().minute()))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            MarketSecurityHistoryChart(
                subject: .stock(item.symbol, vendor: quote?.vendorSymbol), color: .cyan,
                paused: viewModel.isQuoteFetchingPaused, cost: basis?.price, height: 205,
                colorScheme: viewModel.marketColorScheme
            )
            if let actions {
                HStack(spacing: 8) {
                    Button("记录交易") { dismiss(); actions.recordTrade(item.symbol) }
                    Button("相关资讯") { dismiss(); actions.relatedNews(item.symbol) }
                    Button("热力图") { dismiss(); actions.openHeatmap(item.symbol) }
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            WatchlistShareMenu(items: [item], scope: item.market.title, viewModel: viewModel)
        }
        .padding(20)
        .frame(width: 570, alignment: .leading)
    }
}

struct IndexHistoryDetail: View {
    let code: String
    let name: String
    let paused: Bool
    let colorScheme: MarketColorScheme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.title3.bold())
                    Text(code).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            MarketSecurityHistoryChart(
                subject: .index(code), color: .cyan, paused: paused,
                height: 250, colorScheme: colorScheme
            )
        }
        .padding(20)
        .frame(width: 620, alignment: .leading)
    }
}

struct MarketSecurityHistoryChart: View {
    let subject: MarketCandleHistoryService.Subject
    let color: Color
    let paused: Bool
    var cost: Double? = nil
    var height: CGFloat = 134
    var colorScheme: MarketColorScheme = .american

    @State private var period = MarketChartPeriod.today
    @State private var candles: [MarketCandleHistoryService.Candle] = []
    @State private var baseline: Double?
    @State private var source = ""
    @State private var adjusted = false
    @State private var finished = false
    @State private var selectedIndex: Int?

    private struct LoadKey: Equatable {
        let subject: MarketCandleHistoryService.Subject
        let period: MarketChartPeriod
        let paused: Bool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("价格走势", systemImage: "chart.xyaxis.line").font(.callout.weight(.semibold))
                Spacer(minLength: 6)
                Picker("周期", selection: $period) {
                    ForEach(MarketChartPeriod.options(market: subject.market), id: \.self) { item in
                        Text(item.title).tag(item)
                    }
                }
                .labelsHidden().fixedSize()
                .accessibilityLabel("走势图周期")
            }
            if candles.isEmpty {
                if finished || paused {
                    Text(paused ? "行情已暂停" : "暂无\(period.title)数据").font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: height / 2, alignment: .leading)
                } else {
                    ProgressView("正在查询\(period.title)").controlSize(.small)
                        .frame(maxWidth: .infinity, minHeight: height / 2, alignment: .leading)
                }
            } else {
                chart
                HStack {
                    Text(adjusted ? "\(source) · 前复权" : source)
                    Spacer()
                    if let index = selectedIndex, candles.indices.contains(index) {
                        Text(priceSummary(candles[index]))
                    }
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
        .task(id: LoadKey(subject: subject, period: period, paused: paused)) {
            selectedIndex = nil
            candles = []
            guard !paused else { return }
            finished = false
            let selection = period
            do { try await load(selection) }
            catch {
                guard !Task.isCancelled else { return }
                candles = []
            }
            if !Task.isCancelled { finished = true }
        }
    }

    private var chart: some View {
        Chart {
            ForEach(Array(candles.enumerated()), id: \.offset) { index, candle in
                if period.isLine {
                    LineMark(x: .value("时点", index), y: .value("价格", candle.close))
                        .foregroundStyle(color)
                } else {
                    let tint = candleColor(candle)
                    RuleMark(x: .value("时点", index), yStart: .value("最低", candle.low), yEnd: .value("最高", candle.high))
                        .foregroundStyle(tint)
                    BarMark(
                        x: .value("时点", index),
                        yStart: .value("开收下沿", min(candle.open, candle.close)),
                        yEnd: .value("开收上沿", max(candle.open, candle.close)),
                        width: .ratio(0.63)
                    )
                    .foregroundStyle(tint)
                }
            }
            if let baseline, baseline > 0 {
                RuleMark(y: .value(cost == nil ? "昨收" : "成本", baseline))
                    .foregroundStyle(Color.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .annotation(position: .top, alignment: .trailing) {
                        Text(cost == nil ? "昨收" : "成本").font(.caption2).foregroundStyle(.secondary)
                    }
            }
            if let selectedIndex, candles.indices.contains(selectedIndex) {
                RuleMark(x: .value("选中", selectedIndex))
                    .foregroundStyle(Color.secondary.opacity(0.55))
            }
        }
        .chartXSelection(value: $selectedIndex)
        .chartYAxis(.visible)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis {
            AxisMarks(values: Array(Set([0, candles.count / 2, candles.count - 1])).sorted()) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let index = value.as(Int.self), candles.indices.contains(index) {
                        Text(axisText(candles[index].date))
                            .font(.caption2)
                    }
                }
            }
        }
        .frame(height: height)
    }

    private func axisText(_ date: Date) -> String {
        if period == .today { return date.formatted(.dateTime.hour().minute()) }
        return date.formatted(.dateTime.month().day())
    }

    private func priceSummary(_ candle: MarketCandleHistoryService.Candle) -> String {
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(2))
        if period.isLine { return candle.close.formatted(format) }
        return "开 \(candle.open.formatted(format)) · 收 \(candle.close.formatted(format))"
    }

    private func candleColor(_ candle: MarketCandleHistoryService.Candle) -> Color {
        if candle.close == candle.open { return .secondary }
        let rises = candle.close > candle.open
        return (colorScheme == .american) == rises ? .green : .red
    }

    private func load(_ selection: MarketChartPeriod) async throws {
        if selection.isLine {
            let days = selection == .five ? 5 : 1
            switch subject {
            case .stock(let symbol, _):
                let series = await ChartMinuteHistoryService.shared.fetch(symbol, days: days)
                guard !Task.isCancelled else { return }
                candles = series.points.map { line(date: $0.timestamp, price: $0.price) }
                baseline = cost
                source = series.source
            case .index(let code):
                let series = await IndexMinuteHistoryService.shared.fetch(code: code, days: days)
                guard !Task.isCancelled else { return }
                candles = series.points.map { line(date: $0.date, price: $0.price) }
                baseline = selection == .today ? series.previousClose : nil
                source = series.source
            }
            adjusted = false
        } else {
            let series = try await MarketCandleHistoryService.shared.fetch(subject: subject, period: selection)
            guard !Task.isCancelled else { return }
            candles = series.candles
            baseline = cost
            source = series.source
            adjusted = series.adjusted
        }
    }

    private func line(date: Date, price: Double) -> MarketCandleHistoryService.Candle {
        MarketCandleHistoryService.Candle(date: date, open: price, high: price, low: price, close: price)
    }
}
