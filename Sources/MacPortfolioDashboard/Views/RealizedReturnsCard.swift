import SwiftUI

struct RealizedReturnsCard: View {
    var viewModel: PortfolioViewModel
    @AppStorage("realizedReturnsBySymbol") private var groupBySymbol = true
    @State private var showsDetails = false

    private var countUnit: String { groupBySymbol ? "只" : "笔" }

    var body: some View {
        let performance = viewModel.realizedPerformance(bySymbol: groupBySymbol)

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
                if performance.saleCount > 0 {
                    Picker("统计方式", selection: $groupBySymbol) {
                        Text("按标的").tag(true)
                        Text("逐笔").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    if let snapshot = RealizedReturnShareSnapshot.summary(performance, countUnit: countUnit, viewModel: viewModel) {
                        RealizedReturnShareButton(snapshot: snapshot)
                    }
                }
            }

            if performance.calculatedSaleCount > 0 {
                summary(performance)
            } else if performance.saleCount > 0 {
                HStack {
                    Text("成本待核算").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    detailsButton(count: performance.saleCount)
                }
            } else {
                Text("暂无卖出")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if performance.flatCount > 0 || performance.unavailableCount > 0 {
                HStack(spacing: 12) {
                    if performance.flatCount > 0 {
                        Text("\(performance.flatCount) \(countUnit)持平")
                            .foregroundStyle(.secondary)
                    }
                    if performance.unavailableCount > 0 {
                        Label("\(performance.unavailableCount) \(countUnit)待核算", systemImage: "exclamationmark.circle")
                            .foregroundStyle(.orange)
                    }
                }
                .font(.caption2)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
        .sheet(isPresented: $showsDetails) {
            RealizedSaleDetailsView(viewModel: viewModel, prefersGroupedSales: groupBySymbol)
        }
    }

    private func summary(_ performance: PortfolioRealizedPerformance) -> some View {
        let displayFXAvailable = performance.amountCurrency == viewModel.currency
            || viewModel.confirmedUSDRate(for: viewModel.currency, at: Date()) != nil
        let amountsComplete = performance.unavailableCount == 0 && displayFXAvailable
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("累计净盈亏 · \(viewModel.currency.rawValue)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let winRate = performance.winRate {
                    let rounded = Int((winRate * 100).rounded())
                    let highlighted = rounded >= 50
                    Text("胜率 \(rounded)%")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(highlighted ? tint(1) : .secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background((highlighted ? tint(1) : Color.primary).opacity(0.12), in: Capsule())
                        .fixedSize()
                        .help("盈利\(countUnit)数除以盈利和亏损\(countUnit)数之和")
                }
            }
            HStack(spacing: 10) {
                amountText(amountsComplete ? performance.preciseNetAmount : nil, currency: performance.amountCurrency)
                    .font(.system(size: 27, weight: .semibold).monospacedDigit())
                Spacer(minLength: 0)
                detailsButton(count: performance.saleCount)
            }
            if amountsComplete, performance.netAmount > 0, let profitShare = performance.profitAmountShare {
                amountDistribution(profitShare: profitShare)
            }
            HStack(spacing: 8) {
                gainMetric(performance, complete: amountsComplete)
                lossMetric(performance, complete: amountsComplete)
            }
        }
    }

    private func detailsButton(count: Int) -> some View {
        Button {
            showsDetails = true
        } label: {
            HStack(spacing: 5) {
                Text("\(count) \(countUnit)明细")
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold))
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.08), in: Capsule())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("查看\(count)\(countUnit)卖出明细")
        .fixedSize()
    }

    private func amountDistribution(profitShare: Double) -> some View {
        GeometryReader { geometry in
            let gap: CGFloat = profitShare > 0 && profitShare < 1 ? min(3, geometry.size.width) : 0
            let usableWidth = geometry.size.width - gap
            HStack(spacing: gap) {
                if profitShare > 0 {
                    Capsule().fill(tint(1)).frame(width: usableWidth * CGFloat(profitShare))
                }
                if profitShare < 1 {
                    Capsule().fill(tint(-1)).frame(width: usableWidth * CGFloat(1 - profitShare))
                }
            }
        }
        .frame(height: 5)
        .padding(2)
        .background(Color.primary.opacity(0.08), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("盈亏金额占比")
        .accessibilityValue("盈利 \(percent(profitShare))，亏损 \(percent(1 - profitShare))")
        .help("按盈利和亏损金额的占比显示")
    }

    private func percent(_ ratio: Double) -> String {
        ratio.formatted(.percent.precision(.fractionLength(0...1)))
    }

    private func gainMetric(_ performance: PortfolioRealizedPerformance, complete: Bool) -> some View {
        metric(
            "盈利", amount: performance.preciseGainAmount,
            count: performance.profitableCount, tint: tint(1), complete: complete,
            currency: performance.amountCurrency
        )
    }

    private func lossMetric(_ performance: PortfolioRealizedPerformance, complete: Bool) -> some View {
        metric(
            "亏损", amount: -performance.preciseLossAmount,
            count: performance.losingCount, tint: tint(-1), complete: complete,
            currency: performance.amountCurrency
        )
    }

    private func metric(_ title: String, amount: Decimal, count: Int, tint: Color, complete: Bool,
                        currency: Currency) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Circle().fill(tint).frame(width: 6, height: 6)
                    .accessibilityHidden(true)
                Text("\(title) · \(count) \(countUnit)")
                    .foregroundStyle(.secondary)
            }
            .font(.caption2)
            .lineLimit(1)

            amountText(complete ? amount : nil, currency: currency)
                .font(.system(size: 16, weight: .semibold).monospacedDigit())
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    private func amountText(_ amount: Decimal?, currency: Currency) -> some View {
        guard let amount, PortfolioDecimal.double(amount).isFinite else {
            return Text("—")
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.64)
        }
        let text = viewModel.displayPreciseNativeAmount(amount, currency: currency, signed: true)
        let displayed = PortfolioDecimal.double(amount)
        return Text(text)
            .foregroundStyle(displayed == 0 ? .primary : tint(displayed))
            .lineLimit(1)
            .minimumScaleFactor(0.64)
    }

    private func tint(_ amount: Double) -> Color {
        Color(nsColor: PortfolioStatusBarStyle.movementColor(amount, scheme: viewModel.marketColorScheme))
    }
}
