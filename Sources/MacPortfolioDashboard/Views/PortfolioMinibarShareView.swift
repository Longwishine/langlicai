import AppKit
import SwiftUI

struct PortfolioMinibarShareRow: Identifiable {
    let id: String
    let name: String
    let positionText: String
    let priceText: String
    let changeText: String
    let changeValue: Double?
    let contributionText: String
    let contributionValue: Double?
}

struct PortfolioMinibarSharePayload {
    let generatedAt: Date
    let currency: Currency
    let scheme: MarketColorScheme
    let compact: Bool
    let title: String
    let basis: String
    let amount: Double?
    let percent: Double
    let breakdown: PortfolioContributionBreakdown
    let gainAmount: Double
    let lossAmount: Double
    let rows: [PortfolioMinibarShareRow]
}

extension PortfolioViewModel {
    func minibarSharePayload(generatedAt: Date = Date()) -> PortfolioMinibarSharePayload {
        let performance = sessionPerformance()
        let breakdown = statusBarContributionBreakdown(performance)
        return PortfolioMinibarSharePayload(
            generatedAt: generatedAt, currency: currency, scheme: marketColorScheme, compact: statusBarCompactMode,
            title: todayPnlTitle, basis: todayPnlBasisLabel,
            amount: performance.hasData ? valueFromBaseCurrency(performance.amount, to: currency) : nil,
            percent: performance.percent, breakdown: breakdown,
            gainAmount: valueFromBaseCurrency(breakdown.gainTotal, to: currency),
            lossAmount: valueFromBaseCurrency(-breakdown.lossTotal, to: currency),
            rows: sortedContributionRows(performance).map(minibarContributionRow)
        )
    }

    func minibarContributionRow(_ row: PortfolioSessionContribution) -> PortfolioMinibarShareRow {
        let contribution = row.amount.map { valueFromBaseCurrency($0, to: currency) }
        let holding = row.holding
        let quote = displayQuote(for: row.code)
        let isReference = isWeekendReferenceQuote(quote, for: row.code)
        let isWeekendQuote = isReference || quote?.sessionPhase == .weekendPerp
        let price = isWeekendQuote ? quote?.price : holding?.price
        let hasPrice = (isWeekendQuote || isLiveQuote(quote)) && price?.isFinite == true && (price ?? 0) > 0
        let change: Double?
        if isWeekendPerpWindow {
            change = holding != nil && hasPrice
                ? QuoteChangeMeasurementResolver.weekendChangePct(for: quote, isReference: isReference) : nil
        } else {
            change = hasPrice && row.amount != nil ? holding?.priceChangePct : nil
        }
        let validChange = change.flatMap { $0.isFinite ? $0 : nil }
        let positionText = holding.map { stock in
            let measurement = QuoteChangeMeasurementResolver.resolve(
                quote: quote, market: stock.market, isWeekendReference: isReference
            )
            return "\(stock.shares.formatted(.number.precision(.fractionLength(0...4)))) 股 · \(hasPrice ? measurement.badgeTitle : "等待行情")"
        } ?? "已清仓"
        return PortfolioMinibarShareRow(
            id: row.code, name: row.name, positionText: positionText,
            priceText: holding.flatMap { stock in hasPrice ? price.map { displayHoldingAmount($0, for: stock) } : nil } ?? "—",
            changeText: validChange.map(PortfolioStatusBarStyle.signedPercent) ?? "—",
            changeValue: validChange,
            contributionText: contribution.map { PortfolioStatusBarStyle.signedAmount($0, currency: currency) } ?? "等待行情",
            contributionValue: contribution
        )
    }
}

@MainActor enum PortfolioMinibarShareExporter {
    static func pngData(for payload: PortfolioMinibarSharePayload) throws -> Data {
        // No viewport or row limit: the ideal height grows with every holding.
        let renderer = ImageRenderer(content: PortfolioMinibarShareCard(payload: payload).fixedSize(horizontal: false, vertical: true))
        renderer.proposedSize = ProposedViewSize(width: 840, height: nil)
        renderer.scale = 1
        guard let cg = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
            throw HoldingProfitShareExporter.ExportError.renderingFailed
        }
        return data
    }
}

struct PortfolioMinibarShareCard: View {
    let payload: PortfolioMinibarSharePayload
    private let ink = Color(red: 0.075, green: 0.11, blue: 0.27)
    private var muted: Color { ink.opacity(0.57) }
    private var groupAmountHeight: CGFloat {
        let lineCount = [payload.gainAmount, payload.lossAmount].map {
            ShareAmountLayout.lines(PortfolioStatusBarStyle.signedAmount($0, currency: payload.currency), width: 368, fontSize: 36).count
        }.max() ?? 1
        return CGFloat(lineCount) * 45
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack {
                Label(payload.title, systemImage: "chart.line.uptrend.xyaxis").font(.system(size: 34, weight: .semibold))
                Spacer()
                Text(payload.currency.rawValue).font(.system(size: 26)).foregroundStyle(muted)
            }
            summary
            Divider().overlay(ink.opacity(0.12))
            if payload.amount != nil {
                VStack(alignment: .leading, spacing: 22) {
                    HStack {
                        Text("持仓分化")
                        Spacer()
                        Text(String(format: "σ %.2f%%", payload.breakdown.dispersion)).foregroundStyle(muted)
                    }.font(.system(size: 26, weight: .medium))
                    HStack(alignment: .top, spacing: 24) {
                        group(title: "盈利", slices: payload.breakdown.gains, amount: payload.gainAmount, empty: "暂无盈利")
                        group(title: "亏损", slices: payload.breakdown.losses, amount: payload.lossAmount, empty: "暂无亏损")
                    }
                    Text("上涨 \(payload.breakdown.gains.count) · 下跌 \(payload.breakdown.losses.count) · 持平 \(payload.breakdown.unchangedCount)" +
                         (payload.breakdown.missingCount > 0 ? " · 待更新 \(payload.breakdown.missingCount)" : ""))
                        .font(.system(size: 24)).foregroundStyle(muted)
                }
                Divider().overlay(ink.opacity(0.12))
            }
            HStack(spacing: 18) {
                Text("持仓 · \(payload.rows.count)").frame(width: 250, alignment: .leading)
                Text("现价 / 涨跌幅").frame(width: 210, alignment: .trailing)
                Text("贡献（\(payload.currency.rawValue)）").frame(width: 264, alignment: .trailing)
            }.font(.system(size: 22, weight: .medium)).foregroundStyle(muted)
            if payload.rows.isEmpty {
                Text("暂无持仓").font(.system(size: 28)).foregroundStyle(muted).padding(.vertical, 32)
            }
            VStack(spacing: 0) {
                ForEach(payload.rows) { row in
                    holdingRow(row).padding(.vertical, 22)
                    if row.id != payload.rows.last?.id { Divider().overlay(ink.opacity(0.08)) }
                }
            }
            Divider().overlay(ink.opacity(0.12))
            HStack(spacing: 16) {
                Text(payload.generatedAt.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).hour().minute().locale(Locale(identifier: "zh_CN"))))
                    .font(.system(size: 24, design: .monospaced)).foregroundStyle(muted)
                Spacer()
                if let brand = HoldingShareBrandArtwork.image {
                    Image(decorative: brand, scale: 1).resizable().frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 13))
                }
                Text("浪理财").font(.system(size: 30, weight: .semibold))
            }

        }
        .padding(40)
        .frame(width: 840, alignment: .leading)
        .foregroundStyle(ink)
        .background(LinearGradient(colors: [Color(red: 0.87, green: 0.89, blue: 1), Color(red: 0.72, green: 0.77, blue: 0.98)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .environment(\.colorScheme, .light)
    }

    @ViewBuilder private var summary: some View {
        if let amount = payload.amount {
            let amount = PortfolioStatusBarStyle.signedAmount(amount, currency: payload.currency)
            let percent = "(\(PortfolioStatusBarStyle.signedPercent(payload.percent)))"
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    Text(amount).font(.system(size: 64, weight: .semibold, design: .rounded).monospacedDigit())
                    if !payload.compact {
                        Text(percent).font(.system(size: 44, weight: .semibold, design: .rounded).monospacedDigit())
                    }
                }.fixedSize()
                VStack(alignment: .leading, spacing: 8) {
                    amountText(amount, size: 64, width: 760)
                    if !payload.compact {
                        Text(percent).font(.system(size: 44, weight: .semibold, design: .rounded).monospacedDigit())
                    }
                }
            }
            .foregroundStyle(color(payload.amount ?? 0))
        } else {
            Text("等待行情").font(.system(size: 64, weight: .semibold, design: .rounded))
        }
    }

    private func holdingRow(_ row: PortfolioMinibarShareRow) -> some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Circle().fill(portfolioContributionColor(row.id)).frame(width: 10, height: 10)
                    Text(row.id).font(.system(size: 31, weight: .semibold, design: .rounded))
                }
                Text(row.name).font(.system(size: 24)).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                Text(row.positionText).font(.system(size: 21)).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }.frame(width: 250, alignment: .leading)
            VStack(alignment: .trailing, spacing: 8) {
                amountText(row.priceText, size: 28, width: 210)
                Text(row.changeText).font(.system(size: 25, weight: .medium, design: .monospaced))
                    .foregroundStyle(row.changeValue.map(color) ?? muted)
            }.frame(width: 210, alignment: .trailing)
            amountText(row.contributionText, size: 30, width: 264)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(row.contributionValue.map(color) ?? muted)
                .frame(width: 264, alignment: .trailing)
        }
    }

    private func group(title: String, slices: [PortfolioContributionSlice], amount: Double, empty: String) -> some View {
        VStack(spacing: 12) {
            Text(title).font(.system(size: 25)).foregroundStyle(muted)
            amountText(PortfolioStatusBarStyle.signedAmount(amount, currency: payload.currency), size: 36, width: 368)
                .foregroundStyle(color(amount))
                .frame(height: groupAmountHeight, alignment: .top)
            ZStack {
                Circle().stroke(ink.opacity(0.08), lineWidth: 34)
                ForEach(Array(slices.enumerated()), id: \.element.id) { index, slice in
                    let total = slices.reduce(0) { $0 + $1.amount }
                    let start = slices.prefix(index).reduce(0) { $0 + $1.amount } / max(total, 0.000001)
                    Circle().trim(from: start, to: start + slice.amount / max(total, 0.000001))
                        .stroke(portfolioContributionColor(slice.id), style: StrokeStyle(lineWidth: 34, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                }
                VStack(spacing: 5) {
                    Text("\(slices.count)").font(.system(size: 44, weight: .semibold, design: .rounded))
                    Text("个标的").font(.system(size: 20)).foregroundStyle(muted)
                }
            }.frame(width: 200, height: 200).padding(18)
            if let first = slices.first {
                Text("\(first.id) · \(String(format: "%.1f", first.amount / slices.reduce(0) { $0 + $1.amount } * 100))%")
                    .font(.system(size: 23)).foregroundStyle(legendColor(first.id))
            } else { Text(empty).font(.system(size: 23)).foregroundStyle(muted) }
        }.frame(maxWidth: .infinity)
    }

    private func amountText(_ text: String, size: CGFloat, width: CGFloat) -> some View {
        Text(ShareAmountLayout.lines(text, width: width, fontSize: size).joined(separator: "\n"))
            .font(.system(size: size, weight: .semibold, design: .rounded).monospacedDigit())
            .fixedSize(horizontal: false, vertical: true)
    }

    private func legendColor(_ symbol: String) -> Color {
        let c = portfolioSymbolColorComponents(for: symbol)
        return Color(hue: c.hue, saturation: max(0.5, c.saturation), brightness: 0.57)
    }

    private func color(_ value: Double) -> Color {
        if value == 0 { return ink }
        let green = Color(red: 0.055, green: 0.42, blue: 0.23)
        let red = Color(red: 0.74, green: 0.12, blue: 0.19)
        return (value > 0) == (payload.scheme == .american) ? green : red
    }
}

struct PortfolioMinibarShareButton: View {
    var viewModel: PortfolioViewModel
    @State private var isExporting = false
    @State private var showsCopyConfirmation = false
    @State private var exportError: String?

    var body: some View {
        Button {
            guard !isExporting else { return }
            // Freeze every value and all rows together before yielding to render.
            let payload = viewModel.minibarSharePayload()
            isExporting = true
            Task { @MainActor in
                await Task.yield()
                defer { isExporting = false }
                do {
                    try ShareClipboard.copyPNG(PortfolioMinibarShareExporter.pngData(for: payload))
                    showsCopyConfirmation = true
                } catch { exportError = error.localizedDescription }
            }
        } label: {
            Image(systemName: isExporting ? "ellipsis" : "square.and.arrow.up")
                .font(.system(size: 13, weight: .semibold)).frame(width: 24, height: 24)
        }
        .buttonStyle(.plain).disabled(isExporting)
        .accessibilityLabel("分享 minibar 完整信息")
        .help("复制完整 minibar 分享图，包含全部持仓")
        .popover(isPresented: $showsCopyConfirmation) { ShareCopyConfirmationPopover() }
        .alert("无法生成分享图", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("好", role: .cancel) { exportError = nil }
        } message: { Text(exportError ?? "请重试") }
    }
}
