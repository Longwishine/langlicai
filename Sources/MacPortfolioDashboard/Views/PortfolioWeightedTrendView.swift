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
    @State private var selectedX: Double?
    @State private var displayedKey: DisplayKey?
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

    private struct DisplayKey: Equatable {
        let period: AssetTrendInterval
        let input: PortfolioWeightedHistory.Input?
    }

    private var projection: PortfolioWeightedHistory.Projection? {
        viewModel.weightedTrendProjection
    }

    private var chartMarket: TradingMarket {
        guard let input = projection?.input else { return .us }
        return period.usesCalendarWindow ? input.calendarMarket : input.primaryMarket
    }

    private var hasPositions: Bool {
        viewModel.holdings.contains { $0.shares > 0 }
    }

    var body: some View {
        let currentKey = DisplayKey(period: period, input: projection?.input)
        let chartRows = displayedKey == currentKey ? displayedRows : []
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
                            cost: shareCostBasis(for: chartRows),
                            showsAmounts: viewModel.shareCardsShowAmounts,
                            layout: sharePlotLayout(for: chartRows)
                        )
                    ),
                    compact: true
                )
                .disabled(chartRows.isEmpty || projection == nil)
            }

            if chartRows.isEmpty {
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
            let nextKey = DisplayKey(period: request.period, input: request.projection?.input)
            if displayedKey != nextKey {
                displayedKey = nextKey
                rows = []
                selectedIndex = nil
                selectedX = nil
            }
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
                if values.count == 1 {
                    Text("等待更多数据点")
                        .foregroundStyle(.secondary)
                } else {
                    Text("区间变化")
                        .foregroundStyle(.secondary)
                    Text(PortfolioStatusBarStyle.signedAmount(amount, currency: viewModel.currency))
                        .foregroundStyle(movement(amount))
                    if let rate {
                        Text(viewModel.displayPercent(rate))
                            .foregroundStyle(movement(rate))
                    }
                }
                Spacer()
                if let cost = displayedCostBasis {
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
        let scaled = rows.map { row in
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
        guard period == .fiveSeconds || period == .oneMinute,
              let first = scaled.first?.start, let latest = scaled.last?.start else { return scaled }
        let span: TimeInterval = period == .fiveSeconds ? 300 : 3_600
        let start = latest.timeIntervalSince(first) >= span ? latest.addingTimeInterval(-span) : first
        return scaled.filter { $0.start >= start && $0.start <= latest }
    }

    private var displayedCostBasis: Double? {
        projection?.costBasis
    }

    private func movement(_ value: Double) -> Color {
        guard value != 0 else { return .secondary }
        return (value > 0) == (viewModel.marketColorScheme == .american) ? .green : .red
    }

    private func trendChart(_ rows: [AssetTrendCandle]) -> some View {
        let layout = plotLayout(for: rows)
        let segments = lineSegments(rows)
        let segmentCounts = Dictionary(grouping: segments, by: { $0 }).mapValues(\.count)
        return Chart {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if period.usesCalendarWindow {
                    let color = movement(row.close - row.open)
                    RuleMark(x: .value("交易期", layout.positions[index]), yStart: .value("低", row.low), yEnd: .value("高", row.high))
                        .foregroundStyle(color)
                    BarMark(
                        x: .value("交易期", layout.positions[index]), yStart: .value("低开收", min(row.open, row.close)),
                        yEnd: .value("高开收", max(row.open, row.close)), width: .ratio(0.64)
                    )
                    .foregroundStyle(color)
                } else if segmentCounts[segments[index], default: 0] == 1 {
                    PointMark(
                        x: .value("交易时间", layout.positions[index]),
                        y: .value("持仓组合表现", row.close)
                    )
                    .foregroundStyle(Color.cyan)
                    .symbolSize(54)
                } else {
                    LineMark(
                        x: .value("交易时间", layout.positions[index]),
                        y: .value("持仓组合表现", row.close),
                        series: .value("交易时段", segments[index])
                    )
                    .foregroundStyle(Color.cyan)
                }
            }
            if let selectedIndex, rows.indices.contains(selectedIndex) {
                RuleMark(x: .value("选中时点", layout.positions[selectedIndex]))
                    .foregroundStyle(Color.secondary.opacity(0.72))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            if let cost = displayedCostBasis, cost.isFinite,
               let low = rows.map(\.low).min(), let high = rows.map(\.high).max(), (low...high).contains(cost) {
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
        .chartXSelection(value: $selectedX)
        .onChange(of: selectedX) { _, value in
            guard let value,
                  let index = layout.positions.indices.min(by: {
                      abs(layout.positions[$0] - value) < abs(layout.positions[$1] - value)
                  }) else {
                selectedIndex = nil
                return
            }
            selectedIndex = index
        }
        .chartXScale(domain: layout.domain)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis {
            AxisMarks(values: layout.axisPositions) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let position = value.as(Double.self) {
                        if period == .fiveSeconds || period == .oneMinute || period == .fullDay {
                            Text(axisText(Date(timeIntervalSince1970: position))).font(.caption2)
                        } else if let index = layout.positions.indices.min(by: {
                           abs(layout.positions[$0] - position) < abs(layout.positions[$1] - position)
                       }) {
                            Text(axisText(rows[index].start)).font(.caption2)
                        }
                    }
                }
            }
        }
        .frame(height: 212)
    }

    private struct PlotLayout {
        let positions: [Double]
        let domain: ClosedRange<Double>
        let axisPositions: [Double]
    }

    private func plotLayout(for chartRows: [AssetTrendCandle]) -> PlotLayout {
        guard !chartRows.isEmpty else { return PlotLayout(positions: [], domain: 0...1, axisPositions: []) }
        if period.usesCalendarWindow {
            let positions = chartRows.indices.map(Double.init)
            let last = Double(max(0, chartRows.count - 1))
            return PlotLayout(positions: positions, domain: -0.5...max(0.5, last + 0.5), axisPositions: [0, last / 2, last])
        }

        let market = chartMarket
        let calendar = marketCalendar(market)
        if period == .fiveDays {
            let dayKeys = chartRows.map { calendar.startOfDay(for: $0.start) }
            let orderedDays = Array(Set(dayKeys)).sorted()
            let ordinals = Dictionary(uniqueKeysWithValues: orderedDays.enumerated().map { ($0.element, $0.offset) })
            let positions = chartRows.map { row -> Double in
                let day = calendar.startOfDay(for: row.start)
                let ordinal = Double(ordinals[day] ?? 0)
                let bounds = sessionBounds(for: day, market: market, calendar: calendar)
                let duration = max(1, bounds.upperBound.timeIntervalSince(bounds.lowerBound))
                let progress = min(1, max(0, row.start.timeIntervalSince(bounds.lowerBound) / duration))
                return ordinal * 1.08 + progress
            }
            let last = positions.last ?? 0
            return PlotLayout(
                positions: positions, domain: 0...max(1, last),
                axisPositions: [positions[0], positions[positions.count / 2], last]
            )
        }

        if period == .fullDay {
            let day = calendar.startOfDay(for: chartRows[chartRows.count - 1].start)
            let bounds = sessionBounds(for: day, market: market, calendar: calendar)
            let latest = chartRows[chartRows.count - 1].start
            let first = chartRows[0].start
            let lower = bounds.lowerBound <= latest ? bounds.lowerBound : first
            let upper = max(bounds.upperBound, latest)
            let domain = lower.timeIntervalSince1970...upper.timeIntervalSince1970
            let positions = chartRows.map { $0.start.timeIntervalSince1970 }
            return PlotLayout(
                positions: positions, domain: domain,
                axisPositions: [domain.lowerBound, (domain.lowerBound + domain.upperBound) / 2, domain.upperBound]
            )
        }

        let first = self.rows.first?.start ?? chartRows[0].start
        let latest = self.rows.last?.start ?? chartRows[chartRows.count - 1].start
        let span: TimeInterval = period == .fiveSeconds ? 300 : (period == .oneMinute ? 3_600 : Double(period.componentValue ?? 60) * 60)
        let isPopulated = latest.timeIntervalSince(first) >= span
        let start = isPopulated ? latest.addingTimeInterval(-span) : first
        let end = isPopulated ? latest : first.addingTimeInterval(span)
        let domain = start.timeIntervalSince1970...end.timeIntervalSince1970
        let positions = chartRows.map { $0.start.timeIntervalSince1970 }
        return PlotLayout(
            positions: positions, domain: domain,
            axisPositions: [domain.lowerBound, (domain.lowerBound + domain.upperBound) / 2, domain.upperBound]
        )
    }

    private func marketCalendar(_ market: TradingMarket) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = MarketTradingStatus.timeZone(for: market)
        return calendar
    }

    private func sessionBounds(for day: Date, market: TradingMarket, calendar: Calendar) -> ClosedRange<Date> {
        let open = calendar.date(bySettingHour: 9, minute: 30, second: 0, of: day) ?? day
        let closeMinutes = MarketTradingStatus.regularCloseMinutes(for: market, on: open)
        let close = calendar.date(
            bySettingHour: closeMinutes / 60, minute: closeMinutes % 60, second: 0, of: day
        ) ?? open.addingTimeInterval(6.5 * 60 * 60)
        return open...max(open, close)
    }

    private func sharePlotLayout(for rows: [AssetTrendCandle]) -> AssetTrendSharePlotLayout? {
        guard !rows.isEmpty else { return nil }
        let plot = plotLayout(for: rows)
        let span = max(plot.domain.upperBound - plot.domain.lowerBound, 0.000_001)
        let normalized = plot.positions.map { min(1, max(0, ($0 - plot.domain.lowerBound) / span)) }
        let usesTimestampX = period == .fiveSeconds || period == .oneMinute || period == .fullDay
        let candidateTicks = plot.axisPositions.map { position -> AssetTrendShareTick in
            let timestamp: Date
            if usesTimestampX {
                timestamp = Date(timeIntervalSince1970: position)
            } else {
                let index = plot.positions.indices.min(by: {
                    abs(plot.positions[$0] - position) < abs(plot.positions[$1] - position)
                }) ?? 0
                timestamp = rows[index].start
            }
            return AssetTrendShareTick(
                position: min(1, max(0, (position - plot.domain.lowerBound) / span)),
                timestamp: timestamp
            )
        }
        var ticks: [AssetTrendShareTick] = []
        for tick in candidateTicks where !ticks.contains(where: { abs($0.position - tick.position) < 0.000_001 }) {
            ticks.append(tick)
        }
        return AssetTrendSharePlotLayout(
            normalizedPositions: normalized,
            ticks: ticks,
            segmentIDs: lineSegments(rows),
            timeZoneIdentifier: MarketTradingStatus.timeZone(for: chartMarket).identifier
        )
    }

    private func shareCostBasis(for rows: [AssetTrendCandle]) -> Double? {
        guard let cost = displayedCostBasis, let low = rows.map(\.low).min(), let high = rows.map(\.high).max(),
              (low...high).contains(cost) else { return nil }
        return cost
    }

    private func lineSegments(_ rows: [AssetTrendCandle]) -> [Int] {
        guard !rows.isEmpty else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = MarketTradingStatus.timeZone(for: chartMarket)
        var result = Array(repeating: 0, count: rows.count)
        for index in rows.indices.dropFirst() {
            let previous = rows[index - 1].start
            let current = rows[index].start
            let changedDay = !calendar.isDate(previous, inSameDayAs: current)
            let gapThreshold: TimeInterval = period == .fiveSeconds ? 180 : 600
            let gap = current.timeIntervalSince(previous) > gapThreshold
            result[index] = result[index - 1] + ((changedDay || gap) ? 1 : 0)
        }
        return result
    }

    private func axisText(_ date: Date) -> String {
        if period.usesCalendarWindow || period == .fiveDays {
            var formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.timeZone = MarketTradingStatus.timeZone(for: chartMarket)
            formatter.dateFormat = "MM-dd"
            return formatter.string(from: date)
        }
        var formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = MarketTradingStatus.timeZone(for: chartMarket)
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }

    private func sampleTimestamp(_ date: Date) -> String {
        let market = chartMarket
        var formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = MarketTradingStatus.timeZone(for: market)
        formatter.dateFormat = period.usesCalendarWindow ? "yyyy-MM-dd" : "MM-dd HH:mm:ss"
        let stamp = formatter.string(from: date)
        return period.usesCalendarWindow ? stamp : "\(stamp) · \(MarketTradingStatus.timeZoneTitle(for: market))"
    }

    private func refresh(_ projection: PortfolioWeightedHistory.Projection?) async {
        let selection = period
        guard hasPositions, let projection else {
            rows = []
            selectedIndex = nil
            selectedX = nil
            unavailable = false
            loading = false
            return
        }
        guard !viewModel.isQuoteFetchingPaused else {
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
                if !updates.isEmpty {
                    let oldVisibleRows = displayedRows
                    let selectedDate = selectedIndex.flatMap { oldVisibleRows.indices.contains($0) ? oldVisibleRows[$0].start : nil }
                    rows = updates
                    let visibleRows = displayedRows
                    if let selectedDate {
                        selectedIndex = visibleRows.indices.min(by: {
                            abs(visibleRows[$0].start.timeIntervalSince(selectedDate)) < abs(visibleRows[$1].start.timeIntervalSince(selectedDate))
                        })
                    } else {
                        selectedIndex = nil
                    }
                    if let selectedIndex, visibleRows.indices.contains(selectedIndex) {
                        selectedX = plotLayout(for: visibleRows).positions[selectedIndex]
                    } else {
                        selectedX = nil
                    }
                }
                unavailable = rows.isEmpty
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
