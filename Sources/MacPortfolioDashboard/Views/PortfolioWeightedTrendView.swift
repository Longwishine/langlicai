import Charts
import SwiftUI

@MainActor
struct PortfolioTrendSelector: View {
    enum Basis: String, CaseIterable {
        case current = "当前组合"
        case ledger = "历史资产"
    }

    @Binding var basis: Basis

    var body: some View {
        Picker("组合走势口径", selection: $basis) {
            ForEach(Basis.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 190)
        .accessibilityLabel("组合走势口径")
    }
}

@MainActor
struct PortfolioWeightedTrendView: View {
    var viewModel: PortfolioViewModel
    @Binding var basis: PortfolioTrendSelector.Basis
    @State private var period = AssetTrendInterval.fullDay
    @State private var rows: [AssetTrendCandle] = []
    @State private var loading = false
    @State private var unavailable = false
    private let periods: [AssetTrendInterval] = [.fiveSeconds, .oneMinute, .fullDay, .fiveDays, .day, .week, .month]

    private struct Request: Equatable {
        let input: PortfolioWeightedHistory.Input
        let period: AssetTrendInterval
        let paused: Bool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Label("持仓组合表现", systemImage: "chart.xyaxis.line")
                        .font(.headline.weight(.semibold))
                    Text("按当前仓位和汇率回看，含现金")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                PortfolioTrendSelector(basis: $basis)
                AdvisorContentSnapshotShareButton(
                    payload: AdvisorContentSnapshotPayload(
                        kind: .assetTrend(
                            candles: displayedRows, interval: period, chartStyle: period.usesCalendarWindow ? .candle : .line,
                            subtitle: period.title, currency: viewModel.currency, colorScheme: viewModel.marketColorScheme,
                            cost: nil, showsAmounts: viewModel.shareCardsShowAmounts
                        )
                    ),
                    compact: true
                )
            }
            Picker("组合走势图周期", selection: $period) {
                ForEach(periods) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if rows.isEmpty {
                emptyState
            } else {
                if let first = rows.first, let last = rows.last, first.close != 0 {
                    let change = (last.close - first.close) / abs(first.close) * 100
                    Text(viewModel.displayPercent(change))
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(movement(change))
                }
                trendChart(displayedRows)
            }
        }
        .padding(16)
        .glassCard()
        .task(id: Request(input: positions, period: period, paused: viewModel.isQuoteFetchingPaused)) {
            await refresh()
        }
    }

    private var emptyState: some View {
        VStack {
            if loading { ProgressView("正在读取持仓行情").controlSize(.small) }
            else if positions.positions.isEmpty { Text("暂无持仓") }
            else if viewModel.isQuoteFetchingPaused { Text("行情已暂停") }
            else if unavailable { Text("部分持仓行情不可用") }
            else { Text("暂无该周期的组合走势") }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, minHeight: 145)
    }

    private var positions: PortfolioWeightedHistory.Input {
        let holdings = viewModel.holdings.filter { $0.shares > 0 }.map { holding -> PortfolioWeightedHistory.Position in
            let quoteVendor = viewModel.displayQuote(for: holding.code)?.vendorSymbol
            let vendor = quoteVendor.flatMap { value in
                ["OQ", "N", "AM"].contains { value == "\(holding.code).\($0)" } ? value : nil
            }
            return PortfolioWeightedHistory.Position(
                symbol: holding.code, market: holding.market,
                vendor: vendor,
                dollarShares: viewModel.valueInBaseCurrency(holding.shares, currency: holding.currency)
            )
        }
        return PortfolioWeightedHistory.Input(positions: holdings, cash: viewModel.totalCashInBaseCurrency)
    }

    private var displayedRows: [AssetTrendCandle] {
        rows.map { row in
            AssetTrendCandle(
                start: row.start, end: row.end,
                open: viewModel.valueFromBaseCurrency(row.open, to: viewModel.currency),
                high: viewModel.valueFromBaseCurrency(row.high, to: viewModel.currency),
                low: viewModel.valueFromBaseCurrency(row.low, to: viewModel.currency),
                close: viewModel.valueFromBaseCurrency(row.close, to: viewModel.currency), sampleCount: row.sampleCount
            )
        }
    }

    private func movement(_ value: Double) -> Color {
        guard value != 0 else { return .secondary }
        return (value > 0) == (viewModel.marketColorScheme == .american) ? .green : .red
    }

    private func trendChart(_ rows: [AssetTrendCandle]) -> some View {
        Chart {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if period.usesCalendarWindow {
                    let color = movement(row.close - row.open)
                    RuleMark(x: .value("交易期", index), yStart: .value("低", row.low), yEnd: .value("高", row.high))
                        .foregroundStyle(color)
                    BarMark(
                        x: .value("交易期", index), yStart: .value("低开收", min(row.open, row.close)),
                        yEnd: .value("高开收", max(row.open, row.close)), width: .ratio(0.64)
                    )
                    .foregroundStyle(color)
                } else {
                    LineMark(x: .value("交易时间", index), y: .value("持仓组合表现", row.close))
                        .foregroundStyle(Color.cyan)
                }
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis {
            let last = max(0, rows.count - 1)
            AxisMarks(values: Array(Set([0, last / 2, last])).sorted()) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let index = value.as(Int.self), rows.indices.contains(index) {
                        Text(axisText(rows[index].start)).font(.caption2)
                    }
                }
            }
        }
        .frame(height: 212)
    }

    private func axisText(_ date: Date) -> String {
        period.usesCalendarWindow || period == .fiveDays
            ? date.formatted(.dateTime.month().day()) : date.formatted(.dateTime.hour().minute())
    }

    private func refresh() async {
        let input = positions
        let selection = period
        guard !viewModel.isQuoteFetchingPaused, !input.positions.isEmpty else { rows = []; return }
        rows = []
        unavailable = false
        loading = true
        defer { if !Task.isCancelled { loading = false } }
        while !Task.isCancelled {
            do {
                let updates = try await PortfolioWeightedHistory.fetch(input, period: selection)
                guard !Task.isCancelled else { return }
                if !updates.isEmpty { rows = updates }
                unavailable = updates.isEmpty
            } catch {
                guard !Task.isCancelled else { return }
                unavailable = true
            }
            loading = false
            do { try await Task.sleep(for: .seconds(selection.usesCalendarWindow ? 180 : 60)) }
            catch { return }
        }
    }
}
