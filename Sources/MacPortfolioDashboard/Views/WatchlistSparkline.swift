import SwiftUI

struct WatchlistSparkline: View {
    let symbol: String
    let cost: Double?
    var referenceQuote: Quote? = nil
    let paused: Bool
    var height: CGFloat = 28
    @State private var prices: [Double] = []
    @State private var loadedSymbol: String?
    @State private var lastPointDate: Date?

    var body: some View {
        let visiblePrices = loadedSymbol == symbol ? prices : []
        let previousClose = loadedSymbol == symbol ? lastPointDate.flatMap {
            ChartMinuteHistoryService.previousClose(
                quote: referenceQuote, on: $0, market: TradingMarket.inferred(from: symbol)
            )
        } : nil
        MarketSparkline(
            prices: visiblePrices, reference: previousClose,
            color: .accentColor, height: height, costReference: cost
        )
            .task(id: paused ? nil : symbol) {
                guard !paused else { return }
                if loadedSymbol != symbol {
                    prices = []
                    lastPointDate = nil
                    loadedSymbol = symbol
                }
                while !Task.isCancelled {
                    let result = await ChartMinuteHistoryService.shared.fetch(symbol)
                    guard !Task.isCancelled else { return }
                    if result.points.count >= 2 {
                        prices = result.points.map(\.price)
                        lastPointDate = result.points.last?.timestamp
                    }
                    do { try await Task.sleep(for: .seconds(45)) } catch { return }
                }
            }
    }
}

struct MarketSparkline: View {
    let prices: [Double]
    let reference: Double?
    let color: Color
    var height: CGFloat = 28
    var costReference: Double? = nil

    var body: some View {
        Group {
            if prices.count < 2 {
                Canvas { context, size in
                    var baseline = Path()
                    baseline.move(to: CGPoint(x: 2, y: size.height / 2))
                    baseline.addLine(to: CGPoint(x: size.width - 2, y: size.height / 2))
                    context.stroke(
                        baseline,
                        with: .color(Color.secondary.opacity(0.28)),
                        style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                    )
                }
            } else {
                Canvas { context, size in
                    guard let minPrice = prices.min(), let maxPrice = prices.max(), minPrice > 0 else { return }
                    let closeReference = reference.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
                    let validCostReference = costReference.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
                    // Keep the intraday scale tied to the series and previous close. A
                    // historical cost basis can be far away and flatten the sparkline.
                    let references = [closeReference].compactMap { $0 }
                    let low = references.reduce(minPrice) { Swift.min($0, $1) }
                    let high = references.reduce(maxPrice) { Swift.max($0, $1) }
                    let range = max(high - low, low * 0.001)
                    let lower = low - range * 0.1
                    let upper = high + range * 0.1
                    func y(_ price: Double) -> CGFloat { size.height * CGFloat((upper - price) / (upper - lower)) }
                    let left = min(2, size.width * 0.04)
                    let right = max(left, size.width - min(3, size.width * 0.06))
                    func x(_ index: Int) -> CGFloat {
                        left + (right - left) * CGFloat(index) / CGFloat(max(prices.count - 1, 1))
                    }
                    if let closeReference, closeReference >= lower, closeReference <= upper {
                        let line = Path { path in
                            path.move(to: CGPoint(x: 0, y: y(closeReference)))
                            path.addLine(to: CGPoint(x: size.width, y: y(closeReference)))
                        }
                        context.stroke(line, with: .color(Color.secondary), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                    if let validCostReference, validCostReference >= lower, validCostReference <= upper {
                        let line = Path { path in
                            path.move(to: CGPoint(x: 0, y: y(validCostReference)))
                            path.addLine(to: CGPoint(x: size.width, y: y(validCostReference)))
                        }
                        context.stroke(line, with: .color(color.opacity(0.72)), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                    }
                    var line = Path()
                    var area = Path()
                    line.move(to: CGPoint(x: x(0), y: y(prices[0])))
                    area.move(to: CGPoint(x: x(0), y: y(prices[0])))
                    for index in prices.indices.dropFirst() {
                        line.addLine(to: CGPoint(x: x(index), y: y(prices[index])))
                        area.addLine(to: CGPoint(x: x(index), y: y(prices[index])))
                    }
                    area.addLine(to: CGPoint(x: right, y: size.height - 1))
                    area.addLine(to: CGPoint(x: left, y: size.height - 1))
                    area.closeSubpath()
                    context.fill(
                        area,
                        with: .linearGradient(
                            Gradient(colors: [color.opacity(0.15), color.opacity(0.015)]),
                            startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: size.height)
                        )
                    )
                    context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
                    context.fill(Path(ellipseIn: CGRect(x: x(prices.count - 1) - 1.8, y: y(prices[prices.count - 1]) - 1.8,
                                                        width: 3.6, height: 3.6)), with: .color(color))
                }
            }
        }
        .frame(height: height)
        .accessibilityLabel(prices.count < 2 ? "暂无分时行情" : "最近常规交易分时走势，参考昨收与持仓成本")
    }
}
