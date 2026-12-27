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
    @State private var selectedIndex: Int?
    @State private var loading = false
    @State private var unavailable = false
    @State private var retryToken = 0
    private let periods: [AssetTrendInterval] = [.fiveSeconds, .oneMinute, .fullDay, .fiveDays, .day, .week, .month]

    private struct Request: Equatable {
        let projection: PortfolioWeightedHistory.Projection?
        let period: AssetTrendInterval
        let paused: Bool
        let retryToken: Int
    }

    private var projection: PortfolioWeightedHistory.Projection? {
        viewModel.weightedTrendProjection
    }

    private var hasPositions: Bool {
        viewModel.holdings.contains { $0.shares > 0 }
    }

    var body: some View {
        let chartRows = displayedRows
        let request = Request(
            projection: projection,
            period: period,
            paused: viewModel.isQuoteFetchingPaused,
            retryToken: retryToken
        )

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
                            candles: chartRows,
                            interval: period,
                            chartStyle: period.usesCalendarWindow ? .candle : .line,
                            subtitle: period.title,
                            currency: viewModel.currency,
                            colorScheme: viewModel.marketColorScheme,
                            cost: projection?.costBasis,
                            showsAmounts: viewModel.shareCardsShowAmounts
                        )
                    ),
                    compact: true
                )
                .disabled(rows.isEmpty || projection == nil)
            }

            if rows.isEmpty || chartRows.isEmpty {
                emptyState
            } else {
                summary(chartRows)
                trendChart(chartRows)
            }

            Picker("组合走势图周期", selection: $period) {
                ForEach(periods) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .padding(16)
        .glassCard()
        .task(id: request) {
            await refresh(request.projection)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 9) {
            if loading {
                ProgressView("正在读取持仓行情").controlSize(.small)
            } else if !hasPositions {
                Text("暂无持仓")
            } else if viewModel.isQuoteFetchingPaused {
                Text("行情已暂停")
            } else if projection == nil {
                Text("汇率待更新")
            } else if unavailable {
                Text("组合走势暂不可用")
            } else {
                Text("暂无该周期的组合走势")
            }

            if hasPositions && projection != nil && !viewModel.isQuoteFetchingPaused && !loading {
                Button("重试") { retryToken += 1 }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, minHeight: 145)
    }

    private func summary(_ values: [AssetTrendCandle]) -> some View {
        let focusIndex = min(max(0, selectedIndex ?? (values.count - 1)), values.count - 1)
        let focus = values[focusIndex]
        let firstValue = values[0].close
        let amount = focus.close - firstValue
        let rate = firstValue > 0 ? amount / firstValue * 100 : nil

        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(viewModel.displayRawAmount(focus.close))
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .contentTransition(.numericText())
                Text(viewModel.currency.rawValue)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(sampleTimestamp(focus.start))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Text("区间变化")
                    .foregroundStyle(.secondary)
                Text(PortfolioStatusBarStyle.signedAmount(amount, currency: viewModel.currency))
                    .foregroundStyle(movement(amount))
                if let rate {
                    Text(viewModel.displayPercent(rate))
                        .foregroundStyle(movement(rate))
                }
                Spacer()
                if let cost = projection?.costBasis {
                    Text("成本 \(viewModel.displayRawAmount(cost))")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption.monospacedDigit().weight(.medium))
            .lineLimit(1)
        }
    }

    private var displayedRows: [AssetTrendCandle] {
        guard let displayRate = projection?.displayRate else { return [] }
        return rows.map { row in
            AssetTrendCandle(
                start: row.start,
                end: row.end,
                open: row.open * displayRate,
                high: row.high * displayRate,
                low: row.low * displayRate,
                close: row.close * displayRate,
                sampleCount: row.sampleCount
            )
        }
    }

    private func movement(_ value: Double) -> Color {
        guard value != 0 else { return .secondary }
        return (value > 0) == (viewModel.marketColorScheme == .american) ? .green : .red
    }

    private func trendChart(_ rows: [AssetTrendCandle]) -> some View {
        let segments = lineSegments(rows)
        return Chart {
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
                    LineMark(
                        x: .value("交易时间", index),
                        y: .value("持仓组合表现", row.close),
                        series: .value("交易时段", segments[index])
                    )
                    .foregroundStyle(Color.cyan)
                }
            }
            if let selectedIndex, rows.indices.contains(selectedIndex) {
                RuleMark(x: .value("选中时点", selectedIndex))
                    .foregroundStyle(Color.secondary.opacity(0.72))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            if let cost = projection?.costBasis, cost.isFinite {
                RuleMark(y: .value("持仓成本", cost))
                    .foregroundStyle(Color.orange.opacity(0.78))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .annotation(position: .top, alignment: .trailing) {
                        Text("成本")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.regularMaterial, in: Capsule())
                    }
            }
        }
        .chartXSelection(value: $selectedIndex)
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

    private func lineSegments(_ rows: [AssetTrendCandle]) -> [Int] {
        guard !rows.isEmpty else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = MarketTradingStatus.timeZone(for: projection?.input.primaryMarket ?? .us)
        var result = Array(repeating: 0, count: rows.count)
        for index in rows.indices.dropFirst() {
            let previous = rows[index - 1].start
            let current = rows[index].start
            let changedDay = !calendar.isDate(previous, inSameDayAs: current)
            let expected: Double
            if period == .fullDay {
                expected = 300
            } else if period == .fiveDays {
                expected = 60
            } else {
                expected = Double(period.componentValue ?? 60)
            }
            let gap = current.timeIntervalSince(previous) > max(10, expected * 1.5)
            result[index] = result[index - 1] + ((changedDay || gap) ? 1 : 0)
        }
        return result
    }

    private func axisText(_ date: Date) -> String {
        if period.usesCalendarWindow {
            var formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.timeZone = MarketTradingStatus.timeZone(for: projection?.input.primaryMarket ?? .us)
            formatter.dateFormat = "MM-dd"
            return formatter.string(from: date)
        }
        var formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = MarketTradingStatus.timeZone(for: projection?.input.primaryMarket ?? .us)
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }

    private func sampleTimestamp(_ date: Date) -> String {
        let market = projection?.input.primaryMarket ?? .us
        var formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = MarketTradingStatus.timeZone(for: market)
        formatter.dateFormat = period.usesCalendarWindow ? "yyyy-MM-dd" : "MM-dd HH:mm:ss"
        let stamp = formatter.string(from: date)
        return period.usesCalendarWindow ? stamp : "\(stamp) · \(MarketTradingStatus.timeZoneTitle(for: market))"
    }

    private func refresh(_ projection: PortfolioWeightedHistory.Projection?) async {
        let selection = period
        guard !viewModel.isQuoteFetchingPaused, hasPositions, let projection else {
            rows = []
            selectedIndex = nil
            unavailable = false
            loading = false
            return
        }
        unavailable = false
        loading = rows.isEmpty
        defer { if !Task.isCancelled { loading = false } }
        while !Task.isCancelled {
            do {
                let updates = try await PortfolioWeightedHistory.fetch(projection.input, period: selection)
                guard !Task.isCancelled else { return }
                let selectedDate = selectedIndex.flatMap { rows.indices.contains($0) ? rows[$0].start : nil }
                rows = updates
                if let selectedDate, !updates.isEmpty {
                    selectedIndex = updates.indices.min(by: {
                        abs(updates[$0].start.timeIntervalSince(selectedDate)) < abs(updates[$1].start.timeIntervalSince(selectedDate))
                    })
                } else if updates.isEmpty {
                    selectedIndex = nil
                }
                unavailable = updates.isEmpty
            } catch {
                guard !Task.isCancelled else { return }
                unavailable = rows.isEmpty
            }
            loading = false
            do { try await Task.sleep(for: .seconds(selection.usesCalendarWindow ? 180 : 60)) }
            catch { return }
        }
    }
}
