import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct HoldingsCollageSummary {
    let returnPct: Double?
    let amountText: String?
    let profitableCount: Int
    let losingCount: Int
    let flatCount: Int
    let missingCount: Int
    let scheme: MarketColorScheme
}

struct HoldingsProfitCollagePayload {
    let generatedAt: Date
    let customerName: String
    var scope: PortfolioReturnShareScope = .total
    let cards: [HoldingProfitSharePayload]
    var summary: HoldingsCollageSummary? = nil
    var prefersDarkAppearance = false
}

extension PortfolioViewModel {
    /// Capture one immutable share snapshot. Values come from the existing
    /// holding valuation path so the collage does not recalculate P&L.
    func holdingsProfitCollagePayload(
        scope: PortfolioReturnShareScope = .total,
        generatedAt: Date = Date()
    ) -> HoldingsProfitCollagePayload {
        let weekendShare = scope == .weekend || (scope == .daily && isWeekendPerpWindow)
        let effectiveScope: PortfolioReturnShareScope = weekendShare ? .weekend : scope
        let intraday = effectiveScope.usesSessionPerformance
        let positions = holdingsByPositionSize.filter { $0.shares.isFinite && $0.shares > 0 }
        var knownPnl = 0.0, knownBasis = 0.0
        var marketValues: [Double?] = []
        var profitable = 0, losing = 0, flat = 0, missingCount = 0
        let cards = positions.map { holding in
            let valuation = holdingShareValuation(
                for: holding, intraday: intraday && (!weekendShare || holding.market != .us), at: generatedAt
            )
            var quote = valuation.quote
            var latestPrice = valuation.latestPrice
            var referencePrice = valuation.referencePrice
            if weekendShare && holding.market == .us {
                quote = weekendPerpQuote(for: holding.code, at: generatedAt)
                    ?? weekendReferenceQuote(for: holding.code, at: generatedAt)
                    ?? quote
                latestPrice = quote.flatMap { $0.price.isFinite && $0.price > 0 ? $0.price : nil }
                referencePrice = weekendRegularSnapshot(for: holding.code, at: generatedAt)
                    .flatMap { $0.price.isFinite && $0.price > 0 ? $0.price : nil }
            }

            let hasPrice = quote != nil && latestPrice?.isFinite == true && (latestPrice ?? 0) > 0
            let basis = referencePrice.map { holding.shares * $0 }
            let marketValue = latestPrice.map { holding.shares * $0 }
            let pnl = marketValue.flatMap { value in basis.map { value - $0 } }
            let validPnl = pnl.flatMap { $0.isFinite ? $0 : nil }
            let validBasis = basis.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            let rate = validPnl.flatMap { value in validBasis.map { value / $0 * 100 } }
                .flatMap { $0.isFinite ? $0 : nil }
            let hasReturn = hasPrice && validPnl != nil && validBasis != nil && rate != nil
            let convertedPnl = validPnl.flatMap { accountDisplayValue($0, from: holding.currency, at: generatedAt) }
                .flatMap { $0.isFinite ? $0 : nil }
            let convertedBasis = validBasis.flatMap { accountDisplayValue($0, from: holding.currency, at: generatedAt) }
                .flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            let hasConvertedReturn = hasReturn && convertedPnl != nil && convertedBasis != nil

            if hasConvertedReturn, let convertedPnl, let convertedBasis {
                if convertedPnl > 0.000_001 { profitable += 1 }
                else if convertedPnl < -0.000_001 { losing += 1 }
                else { flat += 1 }
                knownPnl += convertedPnl
                knownBasis += convertedBasis
                let convertedMarketValue = marketValue.flatMap {
                    accountDisplayValue($0, from: holding.currency, at: generatedAt)
                }.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
                marketValues.append(convertedMarketValue)
            } else {
                missingCount += 1
                marketValues.append(nil)
            }

            let missing = !hasPrice ? "等待行情"
                : (!hasReturn ? (intraday ? (weekendShare ? "周末参考价待更新" : "参考价待更新") : "成本待补充") : nil)
            let name = holding.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return HoldingProfitSharePayload(
                symbol: holding.code, name: name.isEmpty || name == holding.code ? tokenDisplayName(for: holding.code) : name,
                unrealizedReturnPct: hasReturn ? (rate ?? .nan) : .nan,
                generatedAt: generatedAt,
                costText: shareCardsShowAmounts
                    ? (referencePrice.map { displayHoldingAmount($0, for: holding) } ?? "—")
                    : nil,
                currentPriceText: shareCardsShowAmounts
                    ? (hasPrice ? latestPrice.map { displayHoldingAmount($0, for: holding) } ?? "—" : "—")
                    : nil,
                scope: effectiveScope,
                subtitle: missing ?? quote.flatMap { collageQuoteNote($0, symbol: holding.code) },
                pnlAmountText: shareCardsShowAmounts
                    ? (hasReturn ? validPnl.map { PortfolioStatusBarStyle.signedAmount($0, currency: holding.currency) } : "—")
                    : nil,
                unavailableReason: missing
            )
        }

        let totalMarketValue = marketValues.compactMap { $0 }.reduce(0, +)
        let weightedCards = cards.enumerated().map { index, source -> HoldingProfitSharePayload in
            var card = source
            if let marketValue = marketValues[index], totalMarketValue.isFinite, totalMarketValue > 0 {
                card.marketValueWeight = marketValue / totalMarketValue * 100
            }
            return card
        }
        let summaryRate = knownBasis > 0 ? knownPnl / knownBasis * 100 : .nan
        let validSummary = knownBasis.isFinite && knownBasis > 0 && knownPnl.isFinite && summaryRate.isFinite
        return .init(generatedAt: generatedAt, customerName: customerName, scope: effectiveScope, cards: weightedCards, summary: .init(
            returnPct: validSummary ? summaryRate : nil,
            amountText: shareCardsShowAmounts && validSummary ? PortfolioStatusBarStyle.signedAmount(knownPnl, currency: currency) : nil,
            profitableCount: profitable, losingCount: losing, flatCount: flat, missingCount: missingCount, scheme: marketColorScheme
        ))
    }

    private func collageQuoteNote(_ quote: Quote, symbol: String) -> String? {
        switch quote.availability {
        case .stale: return "历史报价"
        case .cached: return "上次报价"
        case .live: break
        }
        switch quote.sessionPhase {
        case .regularClose: return "\(TradingMarket.inferred(from: symbol).title)收盘"
        case .overnightClose: return "夜盘收盘"
        case .postmarketClose: return "盘后收盘"
        case .manual: return "手动估值"
        default: return nil
        }
    }
}

enum HoldingsCollageError: LocalizedError {
    case empty, invalidCard, capacity, rendering
    var errorDescription: String? {
        switch self {
        case .empty: return "暂无可导出的持仓。"
        case .invalidCard: return "持仓收益数据无效，未复制不完整的组合卡。"
        case .capacity: return "组合卡超出可辨认清晰度的长图上限。"
        case .rendering: return "完整组合分享卡生成失败，原剪贴板内容已保留，请重试。"
        }
    }
}

@MainActor enum HoldingsProfitCollageExporter {
    static func render(_ payload: HoldingsProfitCollagePayload, progress: (Int, Int) -> Void = { _, _ in }) async throws -> ShareClipboard.PreparedImage {
        let layout = try HoldingsCollageLayout(cards: payload.cards)
        progress(0, payload.cards.count)
        await Task.yield()
        try Task.checkCancellation()
        let renderer = ImageRenderer(content: PortfolioCompositionShareCard(payload: payload, layout: layout)
            .fixedSize(horizontal: false, vertical: true))
        renderer.proposedSize = ProposedViewSize(width: layout.width, height: layout.height)
        renderer.scale = layout.scale
        guard let cg = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
            throw HoldingsCollageError.rendering
        }
        let prepared = try ShareClipboard.preparePNG(data)
        try Task.checkCancellation()
        progress(payload.cards.count, payload.cards.count)
        return prepared
    }

    static func copy(_ payload: HoldingsProfitCollagePayload, to pasteboard: NSPasteboard = .general,
                     progress: (Int, Int) -> Void = { _, _ in }) async throws {
        let prepared = try await render(payload, progress: progress)
        try Task.checkCancellation()
        try ShareClipboard.copyPrepared(prepared, to: pasteboard)
    }
}

struct HoldingsProfitCollageButton: View {
    let viewModel: PortfolioViewModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var isExporting = false
    @State private var completed = 0
    @State private var total = 0
    @State private var showsConfirmation = false
    @State private var showsScopeChooser = false
    @State private var errorMessage: String?

    private func export(scope: PortfolioReturnShareScope) {
        guard !isExporting else { return }
        var snapshot = viewModel.holdingsProfitCollagePayload(scope: scope)
        snapshot.prefersDarkAppearance = colorScheme == .dark
        isExporting = true; completed = 0; total = snapshot.cards.count
        Task { @MainActor in
            defer { isExporting = false }
            do {
                try await HoldingsProfitCollageExporter.copy(snapshot) { done, count in completed = done; total = count }
                showsConfirmation = true
            } catch { errorMessage = error.localizedDescription }
        }
    }

    var body: some View {
        Button {
            guard !isExporting else { return }
            showsScopeChooser = true
        } label: {
            HStack(spacing: 6) {
                if isExporting {
                    ProgressView().controlSize(.small)
                    Text("\(completed)/\(total)")
                } else {
                    Image(systemName: "square.and.arrow.up")
                }
            }
            .font(.caption.weight(.semibold))
            .frame(minWidth: 20, minHeight: 16)
            .contentShape(Rectangle())
        }
        .disabled(isExporting || !viewModel.holdings.contains { $0.shares.isFinite && $0.shares > 0 })
        .help("选择总收益或今日盘中收益并复制组合分享卡")
        .accessibilityLabel("分享持仓组合收益")
        .confirmationDialog("选择分享收益口径", isPresented: $showsScopeChooser, titleVisibility: .visible) {
            Button("总的未实现收益") { export(scope: .total) }
            Button("今日盘中未实现收益") { export(scope: .daily) }
            Button("取消", role: .cancel) { }
        }
        .popover(isPresented: $showsConfirmation) { ShareCopyConfirmationPopover() }
        .alert("无法生成组合分享卡", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "请重试") }
    }
}
