import Charts
import SwiftUI

struct IndexWatchlistSparkline: View {
    let code: String
    let color: Color
    let paused: Bool
    var height: CGFloat = 28
    @State private var series: IndexMinuteHistoryService.Series?
    @State private var loadedCode: String?

    var body: some View {
        let visibleSeries = loadedCode == code ? series : nil
        MarketSparkline(
            prices: visibleSeries?.points.map(\.price) ?? [],
            reference: visibleSeries?.previousClose,
            color: color,
            height: height
        )
            .task(id: paused ? nil : code) {
                guard !paused else { return }
                if loadedCode != code {
                    series = nil
                    loadedCode = code
                }
                while !Task.isCancelled {
                    let result = await IndexMinuteHistoryService.shared.fetch(code: code)
                    guard !Task.isCancelled else { return }
                    if !result.points.isEmpty { series = result }
                    do { try await Task.sleep(for: .seconds(46)) } catch { return }
                }
            }
    }
}

struct IndexWatchlistChart: View {
    let quote: GlobalIndexQuote
    let color: Color
    let paused: Bool
    let colorScheme: MarketColorScheme
    @Environment(\.dismiss) private var dismiss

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
            MarketSecurityHistoryChart(
                subject: .index(quote.quoteCode), color: color, paused: paused, height: 176,
                colorScheme: colorScheme
            )
        }
        .padding(20)
        .frame(width: 510, alignment: .leading)
    }
}
