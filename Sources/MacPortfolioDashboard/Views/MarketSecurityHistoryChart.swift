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
    var regularSessionOnly = false
    var onRegularSessionOnlyChange: (Bool) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let quote = viewModel.watchlistQuote(for: item.symbol, regularSessionOnly: regularSessionOnly)
        let basis = viewModel.watchlistBasis(for: item)
        let measurement = QuoteChangeMeasurementResolver.resolve(
            quote: quote, market: item.market,
            mode: regularSessionOnly ? .regularSessionOnly : .selectedQuote,
            isWeekendReference: viewModel.isWeekendReferenceQuote(quote, for: item.symbol)
        )
        let selectedQuote = viewModel.displayQuote(for: item.symbol)
        let hasSelectableExtendedQuote = selectedQuote.map {
            [.premarket, .postmarket, .postmarketClose, .overnight, .overnightClose, .weekendPerp].contains($0.sessionPhase)
                || viewModel.isWeekendReferenceQuote($0, for: item.symbol)
        } ?? false
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 9) {
                HeatmapLogo(symbol: item.symbol).frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(quote?.name ?? item.name).font(.title3.bold())
                    Text(item.symbol).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                if item.market == .us && viewModel.quoteDataSourceMode == .automatic && hasSelectableExtendedQuote {
                    Button {
                        onRegularSessionOnlyChange(!regularSessionOnly)
                    } label: {
                        HStack(spacing: 5) {
                            MarketSessionGlyph(kind: regularSessionOnly ? .regular : (MarketSessionPresentation.forQuote(
                                market: item.market, phase: measurement.phase,
                                isWeekendReference: viewModel.isWeekendReferenceQuote(quote, for: item.symbol), at: Date()
                            )?.icon ?? .regular), size: 15)
                            Text(regularSessionOnly ? "常规时段" : measurement.badgeTitle)
                                .font(.caption.weight(.semibold))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(regularSessionOnly ? "切换到该自选的所选报价时段" : "仅该自选切换为常规交易时段")
                }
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
                colorScheme: viewModel.marketColorScheme, referenceQuote: viewModel.quote(for: item.symbol)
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
    var referenceQuote: Quote? = nil

    @State private var period = MarketChartPeriod.today
    @State private var candles: [MarketCandleHistoryService.Candle] = []
    @State private var baseline: Double?
    @State private var previousClose: Double?
    @State private var source = ""
    @State private var adjusted = false
    @State private var finished = false
    @State private var selectedX: Double?
    @State private var loadError = false

    private struct LoadKey: Equatable {
        let subject: MarketCandleHistoryService.Subject
        let period: MarketChartPeriod
        let paused: Bool
        let retryToken: Int
        let pausedRetryToken: Int
    }
    @State private var retryToken = 0
    @State private var pausedRetryToken = 0
    @State private var handledPausedRetryToken = 0
    @State private var loadedSubject: MarketCandleHistoryService.Subject?
    @State private var loadedPeriod: MarketChartPeriod?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 3) {
                ForEach(primaryPeriods, id: \.self) { item in
                    periodButton(item)
                }
                if extraPeriods.isEmpty == false {
                    Menu {
                        ForEach(extraPeriods, id: \.self) { item in
                            Button(item.title) { period = item }
                        }
                    } label: {
                        Text(extraPeriods.contains(period) ? period.title : "更多")
                            .font(.caption.weight(.medium))
                            .lineLimit(1).minimumScaleFactor(0.75)
                            .frame(maxWidth: .infinity, minHeight: 27)
                            .padding(.horizontal, 4)
                            .background(extraPeriods.contains(period) ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .menuStyle(.borderlessButton)
                    .accessibilityLabel("更多走势图周期")
                }
            }
            if candles.isEmpty {
                if finished || paused {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(paused ? "行情已暂停" : (loadError ? "暂时无法获取行情" : "暂无\(period.title)数据"))
                            .font(.caption).foregroundStyle(.secondary)
                        Button(paused ? "点按加载" : "重试") {
                            if paused { pausedRetryToken += 1 } else { retryToken += 1 }
                        }
                        .buttonStyle(.link).font(.caption)
                    }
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
                    let index = selectedIndex ?? (candles.count - 1)
                    Text(priceSummary(candles[index]) + " · " + timestamp(candles[index].date))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
        .task(id: LoadKey(subject: subject, period: period, paused: paused, retryToken: retryToken,
                          pausedRetryToken: pausedRetryToken)) {
            if loadedSubject != subject || loadedPeriod != period {
                candles = []
                baseline = nil
                previousClose = nil
                source = ""
                selectedX = nil
                loadedSubject = subject
                loadedPeriod = period
            }
            selectedX = nil
            finished = false
            let selection = period
            if paused {
                guard pausedRetryToken > handledPausedRetryToken else { return }
                handledPausedRetryToken = pausedRetryToken
                await refresh(selection)
                return
            }
            repeat {
                await refresh(selection)
                do { try await Task.sleep(for: .seconds(46)) } catch { return }
            } while !Task.isCancelled
        }
    }

    private var supportedPeriods: [MarketChartPeriod] {
        MarketChartPeriod.options(market: subject.market)
    }

    private var primaryPeriods: [MarketChartPeriod] { Array(supportedPeriods.prefix(5)) }
    private var extraPeriods: [MarketChartPeriod] { Array(supportedPeriods.dropFirst(5)) }

    private func periodButton(_ item: MarketChartPeriod) -> some View {
        Button { period = item } label: {
            Text(item.title)
                .font(.caption.weight(period == item ? .semibold : .regular))
                .lineLimit(1).minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, minHeight: 27)
                .padding(.horizontal, 3)
                .background(period == item ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(period == item ? .isSelected : [])
    }

    private var chart: some View {
        let xValues = coordinates(for: candles, period: period)
        return Chart {
            ForEach(Array(candles.enumerated()), id: \.offset) { index, candle in
                let x = period.isLine ? xValues[index] : Double(index)
                if period.isLine {
                    LineMark(x: .value("时点", x), y: .value("价格", candle.close), series: .value("交易日", sessionKey(candle.date)))
                        .foregroundStyle(color)
                        .interpolationMethod(.linear)
                    if candles.count == 1 {
                        PointMark(x: .value("时点", x), y: .value("价格", candle.close))
                            .foregroundStyle(color)
                    }
                } else {
                    let tint = candleColor(candle)
                    RuleMark(x: .value("时点", x), yStart: .value("最低", candle.low), yEnd: .value("最高", candle.high))
                        .foregroundStyle(tint)
                    BarMark(
                        x: .value("时点", x),
                        yStart: .value("开收下沿", min(candle.open, candle.close)),
                        yEnd: .value("开收上沿", max(candle.open, candle.close)),
                        width: .ratio(0.63)
                    )
                    .foregroundStyle(tint)
                }
            }
            if let previousClose, previousClose > 0 {
                RuleMark(y: .value("昨收", previousClose))
                    .foregroundStyle(Color.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .annotation(position: .top, alignment: .trailing) {
                        Text("昨收").font(.caption2).foregroundStyle(.secondary)
                    }
            }
            if let baseline, baseline > 0 {
                RuleMark(y: .value("成本", baseline))
                    .foregroundStyle(Color.orange.opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .annotation(position: .bottom, alignment: .trailing) {
                        Text("成本").font(.caption2).foregroundStyle(.orange)
                    }
            }
            if let selectedIndex {
                RuleMark(x: .value("选中", period.isLine ? xValues[selectedIndex] : Double(selectedIndex)))
                    .foregroundStyle(Color.secondary.opacity(0.55))
            }
        }
        .chartXSelection(value: $selectedX)
        .chartYAxis(.visible)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis {
            AxisMarks(values: axisCoordinates(for: xValues)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let coordinate = value.as(Double.self), let index = nearestIndex(to: coordinate, in: xValues) {
                        Text(axisText(candles[index].date))
                            .font(.caption2)
                    }
                }
            }
        }
        .frame(height: height)
    }

    private func axisText(_ date: Date) -> String {
        let format = DateFormatter()
        format.timeZone = chartTimeZone
        format.dateFormat = period.isLine ? (period == .today ? "HH:mm" : "M/d") : "M/d"
        return format.string(from: date)
    }

    private var chartTimeZone: TimeZone {
        switch subject {
        case .stock(let symbol, _): return MarketTradingStatus.timeZone(for: TradingMarket.inferred(from: symbol))
        case .index(let code):
            if let market = IndexMinuteHistoryService.tencentIndex(code)?.0 { return MarketTradingStatus.timeZone(for: market) }
            let identifier: String
            switch code {
            case "gzN225": identifier = "Asia/Tokyo"
            case "gzGSPTSE": identifier = "America/Toronto"
            case "gzMXX": identifier = "America/Mexico_City"
            case "ukUKX", "ftE3X": identifier = "Europe/London"
            case "ftDAX30": identifier = "Europe/Berlin"
            case "gzFCHI": identifier = "Europe/Paris"
            case "ftFTSEMIB": identifier = "Europe/Rome"
            case "gzIBEX": identifier = "Europe/Madrid"
            case "gzAEX": identifier = "Europe/Amsterdam"
            case "gzPSI20": identifier = "Europe/Lisbon"
            case "gzKS11": identifier = "Asia/Seoul"
            case "gzTWII": identifier = "Asia/Taipei"
            case "gzENSEX": identifier = "Asia/Kolkata"
            case "gzFTSTI": identifier = "Asia/Singapore"
            case "ftFBMKLCI": identifier = "Asia/Kuala_Lumpur"
            case "gzS51": identifier = "Australia/Sydney"
            default: identifier = "America/New_York"
            }
            return TimeZone(identifier: identifier) ?? .current
        }
    }

    private func coordinates(for candles: [MarketCandleHistoryService.Candle], period: MarketChartPeriod) -> [Double] {
        var result: [Double] = []
        var dayOffset = 0.0
        var priorDay: Int?
        var priorPosition = 0.0
        let calendar = Calendar(identifier: .gregorian)
        var localCalendar = calendar
        localCalendar.timeZone = chartTimeZone
        for (index, candle) in candles.enumerated() {
            if !period.isLine { result.append(Double(index)); continue }
            let parts = localCalendar.dateComponents([.year, .month, .day, .hour, .minute], from: candle.date)
            let day = (parts.year ?? 0) * 10_000 + (parts.month ?? 0) * 100 + (parts.day ?? 0)
            let newDay = period == .five && priorDay != nil && day != priorDay
            let minute = Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
            let position = minute - lunchOffset(minute)
            if newDay { dayOffset += priorPosition + 12 - position }
            result.append(dayOffset + position)
            priorPosition = position
            priorDay = day
        }
        return result
    }

    private func lunchOffset(_ minute: Double) -> Double {
        switch chartMarket {
        case .chinaA: return minute >= 13 * 60 ? 90 : 0
        case .hongKong: return minute >= 13 * 60 ? 60 : 0
        case .us: return 0
        }
    }

    private var chartMarket: TradingMarket {
        switch subject {
        case .stock(let symbol, _): return TradingMarket.inferred(from: symbol)
        case .index(let code): return IndexMinuteHistoryService.tencentIndex(code)?.0 ?? .us
        }
    }

    private var selectedIndex: Int? {
        guard let selectedX else { return nil }
        return nearestIndex(to: selectedX)
    }

    private func axisCoordinates(for values: [Double]) -> [Double] {
        guard !values.isEmpty else { return [] }
        return Array(Set([values[0], values[values.count / 2], values[values.count - 1]])).sorted()
    }

    private func nearestIndex(to x: Double, in values: [Double]? = nil) -> Int? {
        let coordinates = values ?? coordinates(for: candles, period: period)
        return coordinates.indices.min(by: { abs(coordinates[$0] - x) < abs(coordinates[$1] - x) })
    }

    private func timestamp(_ date: Date) -> String {
        let format = DateFormatter()
        format.timeZone = chartTimeZone
        format.dateFormat = "yyyy-MM-dd HH:mm z"
        return format.string(from: date)
    }

    private func sessionKey(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = chartTimeZone
        return period == .five ? String(calendar.ordinality(of: .day, in: .era, for: date) ?? 0) : "today"
    }

    @MainActor private func refresh(_ selection: MarketChartPeriod) async {
        let oldCandles = candles
        let oldBaseline = baseline
        let oldPreviousClose = previousClose
        let oldSource = source
        let oldAdjusted = adjusted
        do {
            try await load(selection)
            guard !Task.isCancelled else { return }
            if candles.isEmpty, !oldCandles.isEmpty {
                candles = oldCandles
                baseline = oldBaseline
                previousClose = oldPreviousClose
                source = oldSource
                adjusted = oldAdjusted
            }
            loadError = candles.isEmpty
        } catch {
            guard !Task.isCancelled else { return }
            candles = oldCandles
            baseline = oldBaseline
            previousClose = oldPreviousClose
            source = oldSource
            adjusted = oldAdjusted
            loadError = true
        }
        finished = true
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
                previousClose = candles.last.flatMap { ChartMinuteHistoryService.previousClose(quote: referenceQuote, on: $0.date, market: chartMarket) }
                source = series.source
            case .index(let code):
                let series = await IndexMinuteHistoryService.shared.fetch(code: code, days: days)
                guard !Task.isCancelled else { return }
                candles = series.points.map { line(date: $0.date, price: $0.price) }
                baseline = cost
                previousClose = selection == .today ? series.previousClose : nil
                source = series.source
            }
            adjusted = false
        } else {
            let series = try await MarketCandleHistoryService.shared.fetch(subject: subject, period: selection)
            guard !Task.isCancelled else { return }
            candles = series.candles
            baseline = cost
            previousClose = nil
            source = series.source
            adjusted = series.adjusted
        }
    }

    private func line(date: Date, price: Double) -> MarketCandleHistoryService.Candle {
        MarketCandleHistoryService.Candle(date: date, open: price, high: price, low: price, close: price)
    }
}
