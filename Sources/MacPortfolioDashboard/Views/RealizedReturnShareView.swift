import AppKit
import SwiftUI

struct RealizedReturnShareSnapshot {
    struct Metric {
        let title: String
        let value: String
    }

    let title: String
    let subtitle: String
    let metrics: [Metric]

    @MainActor
    static func summary(
        _ performance: PortfolioRealizedPerformance,
        countUnit: String,
        viewModel: PortfolioViewModel
    ) -> Self? {
        guard performance.calculatedSaleCount > 0 else { return nil }
        if viewModel.shareCardsShowAmounts {
            guard performance.unavailableCount == 0,
                  viewModel.currency == performance.amountCurrency
                    || viewModel.confirmedUSDRate(for: viewModel.currency, at: Date()) != nil else { return nil }
        }
        var metrics = [
            Metric(title: "胜率", value: (performance.winRate ?? 0).formatted(.percent.precision(.fractionLength(2)))),
            Metric(title: "盈利\(countUnit)数", value: performance.profitableCount.formatted()),
            Metric(title: "亏损\(countUnit)数", value: performance.losingCount.formatted())
        ]
        if performance.flatCount > 0 {
            metrics.append(Metric(title: "持平\(countUnit)数", value: performance.flatCount.formatted()))
        }
        if performance.unavailableCount > 0 {
            metrics.append(Metric(title: "待核算\(countUnit)数", value: performance.unavailableCount.formatted()))
        }
        if viewModel.shareCardsShowAmounts {
            let preciseNetAmount = viewModel.displayPreciseNativeAmount(performance.preciseNetAmount, currency: performance.amountCurrency, signed: true)
            let preciseGainAmount = viewModel.displayPreciseNativeAmount(performance.preciseGainAmount, currency: performance.amountCurrency, signed: true)
            let preciseLossAmount = viewModel.displayPreciseNativeAmount(-performance.preciseLossAmount, currency: performance.amountCurrency, signed: true)
            metrics += [
                Metric(title: "累计净盈亏", value: preciseNetAmount),
                Metric(title: "盈利金额", value: preciseGainAmount),
                Metric(title: "亏损金额", value: preciseLossAmount)
            ]
            metrics += viewModel.realizedGroupsByProfit().compactMap { group in
                group.precisePnl.map { pnl in
                    Metric(title: "\(group.id.symbol) · \(group.id.currency.rawValue)",
                           value: viewModel.displayPreciseNativeAmount(pnl, currency: group.id.currency))
                }
            }.prefix(4)
        }
        return Self(title: "已实现收益汇总", subtitle: "\(viewModel.currency.rawValue) · \(performance.saleCount) \(countUnit)", metrics: metrics)
    }

    @MainActor
    static func settlement(_ sale: PortfolioRealizedSale, viewModel: PortfolioViewModel) -> Self {
        var metrics: [Metric]
        if let pnl = sale.precisePnl, let cost = sale.preciseReleasedCost, cost > .zero {
            metrics = [Metric(title: "已实现收益率", value: viewModel.displayPrecisePercent(pnl / cost))]
        } else {
            metrics = [Metric(title: "已实现收益率", value: "待核算")]
        }
        if viewModel.shareCardsShowAmounts {
            let shares = sale.soldShares.formatted(.number.precision(.fractionLength(0...6)))
            metrics.append(Metric(title: "卖出股数", value: shares))
            let amounts: [(String, Decimal?)] = [
                ("买入均价", sale.preciseAverageBuyPrice), ("卖出价", sale.preciseSalePrice),
                ("卖出金额", sale.preciseProceeds), ("对应买入成本", sale.preciseReleasedCost),
                ("已实现盈亏", sale.precisePnl)
            ]
            metrics += amounts.map { title, amount in
                Metric(title: title, value: amount.map { viewModel.displayPreciseNativeAmount($0, currency: sale.currency) } ?? "—")
            }
        }
        let date = sale.date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).hour().minute())
        return Self(title: "\(sale.symbol) 交割单", subtitle: date, metrics: metrics)
    }

    @MainActor
    func pngData(colorScheme: ColorScheme = .dark) throws -> Data {
        let background = colorScheme == .dark
            ? Color(red: 0.06, green: 0.08, blue: 0.13)
            : Color(red: 0.96, green: 0.96, blue: 0.98)
        let content = VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 32, weight: .bold))
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            VStack(spacing: 8) {
                ForEach(metrics, id: \.title) { metric in
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text(metric.title).foregroundStyle(.secondary)
                        Spacer(minLength: 12)
                        Text(metric.value)
                            .font(.system(size: 18, weight: .semibold).monospacedDigit())
                            .multilineTextAlignment(.trailing)
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 10)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            Spacer(minLength: 14)
            Text("浪理财").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }
        .padding(28)
        .frame(width: 540, height: 960, alignment: .topLeading)
        .background(background)
        .environment(\.colorScheme, colorScheme)

        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard let image = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw HoldingProfitShareExporter.ExportError.renderingFailed
        }
        return data
    }
}

struct RealizedReturnShareButton: View {
    let snapshot: RealizedReturnShareSnapshot
    @Environment(\.colorScheme) private var colorScheme
    @State private var showsConfirmation = false
    @State private var errorMessage: String?

    var body: some View {
        Button {
            do {
                try ShareClipboard.copyPNG(snapshot.pngData(colorScheme: colorScheme))
                showsConfirmation = true
            } catch {
                errorMessage = error.localizedDescription
            }
        } label: {
            Image(systemName: "square.and.arrow.up")
                .font(.caption.weight(.semibold))
                .frame(width: 26, height: 24)
                .background(Color.primary.opacity(0.08), in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("分享\(snapshot.title)")
        .help("复制\(snapshot.title)图片到剪贴板")
        .popover(isPresented: $showsConfirmation, arrowEdge: .bottom) { ShareCopyConfirmationPopover() }
        .alert("无法生成分享图", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "请重试")
        }
    }
}
