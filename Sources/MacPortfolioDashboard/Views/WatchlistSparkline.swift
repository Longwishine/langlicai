import SwiftUI

struct WatchlistSparkline: View {
    let symbol: String
    let cost: Double?
    let paused: Bool
    var height: CGFloat = 28
    @State private var prices: [Double] = []

    var body: some View {
        MarketSparkline(prices: prices, reference: cost, color: .accentColor, height: height)
            .task(id: paused ? nil : symbol) {
                guard !paused else { return }
                prices = []
                while !Task.isCancelled {
                    let result = await ChartMinuteHistoryService.shared.fetch(symbol)
                    guard !Task.isCancelled else { return }
                    prices = result.points.map(\.price)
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

    var body: some View {
        Group {
            if prices.count < 2 {
                Text("—").foregroundStyle(.secondary)
            } else {
                Canvas { context, size in
                    guard let minPrice = prices.min(), let maxPrice = prices.max(), minPrice > 0 else { return }
                    let range = max(maxPrice - minPrice, minPrice * 0.001)
                    let lower = minPrice - range * 0.1
                    let upper = minPrice + range * 1.1
                    func y(_ price: Double) -> CGFloat { size.height * CGFloat((upper - price) / (upper - lower)) }
                    if let reference, reference >= lower, reference <= upper {
                        let line = Path { path in
                            path.move(to: CGPoint(x: 0, y: y(reference)))
                            path.addLine(to: CGPoint(x: size.width, y: y(reference)))
                        }
                        context.stroke(line, with: .color(Color.secondary), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                    let line = Path { path in
                        path.move(to: CGPoint(x: 0, y: y(prices[0])))
                        for index in prices.indices.dropFirst() {
                            let x = size.width * CGFloat(index) / CGFloat(prices.count - 1)
                            path.addLine(to: CGPoint(x: x, y: y(prices[index])))
                        }
                    }
                    context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
                }
            }
        }
        .frame(height: height)
        .accessibilityLabel(prices.isEmpty ? "暂无分时行情" : "最近常规交易分时走势")
    }
}
