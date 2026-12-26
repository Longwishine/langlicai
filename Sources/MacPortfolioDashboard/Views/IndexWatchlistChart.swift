import Charts
import SwiftUI

struct IndexWatchlistSparkline: View {
    let code: String
    let color: Color
    let paused: Bool
    @State private var series: IndexMinuteHistoryService.Series?

    var body: some View {
        MarketSparkline(prices: series?.points.map(\.price) ?? [], reference: series?.previousClose, color: color)
            .task(id: paused ? nil : code) {
                guard !paused else { return }
                series = nil
                while !Task.isCancelled {
                    let result = await IndexMinuteHistoryService.shared.fetch(code: code)
                    guard !Task.isCancelled else { return }
                    series = result
                    do { try await Task.sleep(for: .seconds(90)) } catch { return }
                }
            }
    }
}

struct IndexWatchlistChart: View {
    let quote: GlobalIndexQuote
    let color: Color
    let paused: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var series: IndexMinuteHistoryService.Series?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(quote.name).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 8) {
                Text(quote.price.formatted(.number.precision(.fractionLength(2)))).font(.title2.monospacedDigit().weight(.bold))
                Text(PortfolioStatusBarStyle.signedPercent(quote.changePct)).font(.subheadline.monospacedDigit())
                    .foregroundStyle(color)
                Text(quote.stateTitle).font(.caption).foregroundStyle(.secondary)
            }
            if let series, !series.points.isEmpty {
                Chart {
                    ForEach(series.points, id: \.date) { point in
                        LineMark(x: .value("时间", point.date), y: .value("指数", point.price)).foregroundStyle(color)
                    }
                    if let previous = series.previousClose {
                        RuleMark(y: .value("昨收", previous))
                            .foregroundStyle(.secondary)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 165)
                Text(series.source).font(.caption2).foregroundStyle(.secondary)
            } else if paused || series != nil {
                Text(paused ? "行情已暂停" : "暂无分时数据").foregroundStyle(.secondary)
            } else {
                ProgressView("正在同步分时").controlSize(.small)
            }
        }
        .padding(20)
        .frame(width: 510, alignment: .leading)
        .task(id: paused ? nil : quote.quoteCode) {
            guard !paused else { return }
            let result = await IndexMinuteHistoryService.shared.fetch(code: quote.quoteCode)
            guard !Task.isCancelled else { return }
            series = result
        }
    }
}
