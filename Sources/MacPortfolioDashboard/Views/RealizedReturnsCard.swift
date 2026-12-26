import SwiftUI

struct RealizedReturnsCard: View {
    var viewModel: PortfolioViewModel
    @State private var showsDetails = false

    var body: some View {
        let performance = viewModel.realizedPerformance()
        let hasCalculatedSales = performance.saleCount > performance.unavailableCount

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Label {
                    Text("已实现收益")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                } icon: {
                    Image(systemName: "checkmark.seal")
                        .foregroundStyle(Color(red: 0.90, green: 0.73, blue: 0.48))
                }
                Spacer()
                Text(viewModel.currency.rawValue)
                    .font(.caption2.monospaced().weight(.medium))
                    .foregroundStyle(.secondary)
                Button {
                    showsDetails = true
                } label: {
                    HStack(spacing: 5) {
                        Text("明细")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8, weight: .semibold))
                    }
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("卖出明细")
                .disabled(performance.saleCount == 0)
            }

            if hasCalculatedSales {
                metrics(performance)
            } else {
                Text(performance.saleCount == 0 ? "暂无卖出" : "成本待核算")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if performance.flatCount > 0 || performance.unavailableCount > 0 {
                HStack(spacing: 12) {
                    if performance.flatCount > 0 {
                        Text("\(performance.flatCount) 笔持平")
                            .foregroundStyle(.secondary)
                    }
                    if performance.unavailableCount > 0 {
                        Label("\(performance.unavailableCount) 笔待核算", systemImage: "exclamationmark.circle")
                            .foregroundStyle(.orange)
                    }
                }
                .font(.caption2)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.white.opacity(0.09))
                .allowsHitTesting(false)
        }
        .sheet(isPresented: $showsDetails) {
            RealizedSaleDetailsView(viewModel: viewModel)
        }
    }

    private func metrics(_ performance: PortfolioRealizedPerformance) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                netMetric(performance)
                gainMetric(performance)
                lossMetric(performance)
            }
            VStack(spacing: 8) {
                netMetric(performance)
                HStack(spacing: 8) {
                    gainMetric(performance)
                    lossMetric(performance)
                }
            }
        }
    }

    private func netMetric(_ performance: PortfolioRealizedPerformance) -> some View {
        metric("累计净盈亏", amount: performance.netAmount, emphasized: true)
    }

    private func gainMetric(_ performance: PortfolioRealizedPerformance) -> some View {
        metric(
            "盈利", icon: "arrow.up.right", amount: performance.gainAmount,
            count: performance.profitableCount, tint: tint(1)
        )
    }

    private func lossMetric(_ performance: PortfolioRealizedPerformance) -> some View {
        metric(
            "亏损", icon: "arrow.down.right", amount: -performance.lossAmount,
            count: performance.losingCount, tint: tint(-1)
        )
    }

    private func metric(
        _ title: String, icon: String? = nil, amount: Double, count: Int? = nil,
        emphasized: Bool = false, tint: Color? = nil
    ) -> some View {
        let displayed = viewModel.valueFromBaseCurrency(amount, to: viewModel.currency)
        let text = displayed == 0 ? viewModel.displayRawAmount(0)
            : PortfolioStatusBarStyle.signedAmount(displayed, currency: viewModel.currency)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(tint ?? .secondary)
                }
                Text(title)
                    .foregroundStyle(.secondary)
                if let count {
                    Spacer(minLength: 4)
                    Text("\(count) 笔")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption2)
            .lineLimit(1)

            Text(text)
                .font(.system(size: emphasized ? 20 : 16, weight: .semibold).monospacedDigit())
                .foregroundStyle(amount == 0 ? .primary : self.tint(amount))
                .lineLimit(1)
                .minimumScaleFactor(0.64)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .frame(minWidth: emphasized ? 122 : 102, maxWidth: .infinity, alignment: .leading)
        .background(tint?.opacity(0.065) ?? .white.opacity(0.045), in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .combine)
    }

    private func tint(_ amount: Double) -> Color {
        Color(nsColor: PortfolioStatusBarStyle.movementColor(amount, scheme: viewModel.marketColorScheme))
    }
}
