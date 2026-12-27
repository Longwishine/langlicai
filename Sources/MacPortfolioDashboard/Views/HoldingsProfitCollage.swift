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
}

extension PortfolioViewModel {
    /// Capture one immutable share snapshot. Values come from the existing
    /// holding valuation path so the collage does not recalculate P&L.
    func holdingsProfitCollagePayload(
        scope: PortfolioReturnShareScope = .total,
        generatedAt: Date = Date()
    ) -> HoldingsProfitCollagePayload {
        let positions = holdingsByPositionSize.filter { $0.shares.isFinite && $0.shares > 0 }
        let intraday = scope == .daily
        var knownPnl = 0.0, knownBasis = 0.0
        var profitable = 0, losing = 0, flat = 0, missingCount = 0
        let cards = positions.map { holding in
            let valuation = holdingShareValuation(for: holding, intraday: intraday, at: generatedAt)
            let quote = valuation.quote
            let hasPrice = quote != nil && valuation.latestPrice?.isFinite == true && (valuation.latestPrice ?? 0) > 0
            let pnl = valuation.pnl.flatMap { $0.isFinite ? $0 : nil }
            let basis = valuation.costBasis.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            let rate = valuation.returnPercent.flatMap { $0.isFinite ? $0 : nil }
            let hasReturn = hasPrice && pnl != nil && basis != nil && rate != nil
            let convertedSummary: (Double?, Double?) = if hasReturn, let pnl, let basis {
                (accountDisplayValue(pnl, from: holding.currency, at: generatedAt),
                 accountDisplayValue(basis, from: holding.currency, at: generatedAt))
            } else { (nil, nil) }
            if hasReturn, let pnl, let basis {
                if pnl > 0.000_001 { profitable += 1 }
                else if pnl < -0.000_001 { losing += 1 }
                else { flat += 1 }
            } else {
                missingCount += 1
            }
            if hasReturn, let summaryPnl = convertedSummary.0, let summaryBasis = convertedSummary.1 {
                knownPnl += summaryPnl
                knownBasis += summaryBasis
            } else if hasReturn {
                missingCount += 1
            }
            let missing = !hasPrice ? "等待现货行情" : (!hasReturn ? (intraday ? "参考价待更新" : "成本待补充") : nil)
            let name = holding.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return HoldingProfitSharePayload(
                symbol: holding.code, name: name.isEmpty || name == holding.code ? tokenDisplayName(for: holding.code) : name,
                unrealizedReturnPct: hasReturn ? (rate ?? .nan) : .nan,
                generatedAt: generatedAt,
                costText: valuation.referencePrice.map { displayHoldingAmount($0, for: holding) } ?? "—",
                currentPriceText: hasPrice ? valuation.latestPrice.map { displayHoldingAmount($0, for: holding) } ?? "—" : "—",
                scope: scope,
                subtitle: missing ?? quote.flatMap { collageQuoteNote($0, symbol: holding.code) },
                pnlAmountText: shareCardsShowAmounts ? (hasReturn ? pnl.map { PortfolioStatusBarStyle.signedAmount($0, currency: currency) } : "—") : nil,
                unavailableReason: missing
            )
        }
        let summaryRate = knownPnl / knownBasis * 100
        let validSummary = knownBasis.isFinite && knownBasis > 0 && knownPnl.isFinite && summaryRate.isFinite
        return .init(generatedAt: generatedAt, customerName: customerName, scope: scope, cards: cards, summary: .init(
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

struct HoldingsCollageLayout {
    let count: Int
    let columns: Int
    let rows: Int
    let cardHeight: CGFloat
    let scale: CGFloat
    let pixelWidth: Int
    let pixelHeight: Int
    let width: CGFloat
    let amountLineCount: Int
    static let cardWidth: CGFloat = 510
    static let amountWidth: CGFloat = 430
    static let amountFontSize: CGFloat = 26
    private static let columnSpacing: CGFloat = 540
    private static let margin: CGFloat = 74
    let headerHeight: CGFloat

    @MainActor init(cards: [HoldingProfitSharePayload]) throws {
        guard !cards.isEmpty else { throw HoldingsCollageError.empty }
        guard cards.allSatisfy({ $0.unrealizedReturnPct.isFinite || $0.unavailableReason != nil }) else { throw HoldingsCollageError.invalidCard }
        count = cards.count
        columns = min(2, count)
        rows = (count + columns - 1) / columns
        width = columns == 1 ? 680 : 1200
        headerHeight = columns == 1 ? 482 : 384
        amountLineCount = cards.compactMap { card in
            card.pnlAmountText.map { Self.amountLines($0).count }
        }.max() ?? 0
        cardHeight = amountLineCount == 0 ? 325 : 365 + CGFloat(amountLineCount - 1) * 34
        let height = headerHeight + CGFloat(rows) * cardHeight + 32
        // A single complete image, bounded at 32 MP (128 MB RGBA canvas).
        scale = min(2, sqrt(32_000_000 / (width * height)))
        guard Self.cardWidth * scale >= 360, height * scale <= 65_000 else { throw HoldingsCollageError.capacity }
        pixelWidth = Int(floor(width * scale))
        pixelHeight = Int(floor(height * scale))
    }

    @MainActor static func amountLines(_ amount: String) -> [String] {
        ShareAmountLayout.lines(amount, width: amountWidth, fontSize: amountFontSize)
    }

    var headerRect: CGRect {
        CGRect(x: Self.margin * scale, y: CGFloat(pixelHeight) - headerHeight * scale,
               width: (width - Self.margin * 2) * scale, height: headerHeight * scale)
    }

    func rowTop(_ row: Int) -> CGFloat {
        CGFloat(pixelHeight) - (headerHeight + CGFloat(row) * cardHeight) * scale
    }

    func rect(at index: Int) -> CGRect {
        let centered = columns == 1 || (count % columns == 1 && index == count - 1)
        let offset = centered ? 0 : (index % columns == 0 ? -Self.columnSpacing / 2 : Self.columnSpacing / 2)
        let x = width / 2 + offset - Self.cardWidth / 2
        return CGRect(x: x * scale, y: rowTop(index / columns + 1),
                      width: Self.cardWidth * scale, height: cardHeight * scale)
    }
}

enum HoldingsCollageError: LocalizedError {
    case empty, invalidCard, capacity, rendering
    var errorDescription: String? {
        switch self {
        case .empty: return "暂无可导出的持仓。"
        case .invalidCard: return "持仓收益数据无效，未复制不完整的拼图。"
        case .capacity: return "持仓拼图超出可辨认清晰度下的单图容量，原剪贴板内容已保留。"
        case .rendering: return "完整持仓拼图生成失败，原剪贴板内容已保留，请重试。"
        }
    }
}

/// The large canvas and PNG/TIFF encoders stay off the UI executor. Each
/// immutable SwiftUI tile is drawn immediately, then released before the next.
private actor HoldingsCollageCanvas {
    private let layout: HoldingsCollageLayout
    private var context: CGContext?
    private var drawnCount = 0
    init(layout: HoldingsCollageLayout) { self.layout = layout }
    func begin() throws {
        guard let context = CGContext(data: nil, width: layout.pixelWidth, height: layout.pixelHeight, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw HoldingsCollageError.rendering }
        let colors = [CGColor(red: 234.0 / 255, green: 236.0 / 255, blue: 253.0 / 255, alpha: 1),
                      CGColor(red: 247.0 / 255, green: 247.0 / 255, blue: 1, alpha: 1)]
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1]) else { throw HoldingsCollageError.rendering }
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: layout.pixelHeight), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.setFillColor(red: 214.0 / 255, green: 209.0 / 255, blue: 232.0 / 255, alpha: 1)
        for row in 0..<layout.rows {
            let thickness = (row == 0 ? 2 : 1) * layout.scale
            context.fill(CGRect(x: layout.headerRect.minX, y: floor(layout.rowTop(row)), width: layout.headerRect.width, height: thickness))
        }
        context.interpolationQuality = .high
        self.context = context
    }
    func draw(_ image: CGImage, rect: CGRect, isCard: Bool) throws {
        try Task.checkCancellation()
        guard let context else { throw HoldingsCollageError.rendering }
        context.draw(image, in: rect)
        if isCard { drawnCount += 1 }
    }
    func finish() throws -> ShareClipboard.PreparedImage {
        try Task.checkCancellation()
        guard drawnCount == layout.count, let image = context?.makeImage() else { throw HoldingsCollageError.rendering }
        context = nil
        let data = NSMutableData()
        guard let encoder = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw HoldingsCollageError.rendering }
        CGImageDestinationAddImage(encoder, image, nil)
        guard CGImageDestinationFinalize(encoder) else { throw HoldingsCollageError.rendering }
        return try ShareClipboard.preparePNG(data as Data)
    }
}

@MainActor enum HoldingsProfitCollageExporter {
    static func render(_ payload: HoldingsProfitCollagePayload, progress: (Int, Int) -> Void = { _, _ in }) async throws -> ShareClipboard.PreparedImage {
        let layout = try HoldingsCollageLayout(cards: payload.cards)
        let canvas = HoldingsCollageCanvas(layout: layout)
        try await canvas.begin()
        let header = ImageRenderer(content: HoldingsCollageHeader(payload: payload, layout: layout))
        header.scale = layout.scale
        guard let headerImage = header.cgImage else { throw HoldingsCollageError.rendering }
        try await canvas.draw(headerImage, rect: layout.headerRect, isCard: false)
        for (index, source) in payload.cards.enumerated() {
            try Task.checkCancellation()
            let tile: CGImage = try autoreleasepool {
                let renderer = ImageRenderer(content: HoldingsCollageTile(
                    card: source, layout: layout, scheme: payload.summary?.scheme ?? .american
                ))
                renderer.scale = layout.scale
                guard let image = renderer.cgImage else { throw HoldingsCollageError.rendering }
                return image
            }
            try await canvas.draw(tile, rect: layout.rect(at: index), isCard: true)
            progress(index + 1, payload.cards.count)
            await Task.yield()
        }
        return try await canvas.finish()
    }

    static func copy(_ payload: HoldingsProfitCollagePayload, to pasteboard: NSPasteboard = .general, progress: (Int, Int) -> Void = { _, _ in }) async throws {
        let prepared = try await render(payload, progress: progress)
        try Task.checkCancellation()
        try ShareClipboard.copyPrepared(prepared, to: pasteboard)
    }
}

private enum HoldingsCollageStyle {
    static let ink = Color(red: 0.14, green: 0.13, blue: 0.23)
    static let muted = Color(red: 0.36, green: 0.34, blue: 0.45)
    static let gain = Color(red: 0.08, green: 0.45, blue: 0.36)
    static let loss = Color(red: 0.64, green: 0.21, blue: 0.32)
    static let pending = Color(red: 0.47, green: 0.38, blue: 0.24)

    static func gainTint(_ scheme: MarketColorScheme) -> Color { scheme == .chinese ? loss : gain }
    static func lossTint(_ scheme: MarketColorScheme) -> Color { scheme == .chinese ? gain : loss }

    static func returnTint(_ pct: Double, scheme: MarketColorScheme) -> Color {
        if pct > 0 { return gainTint(scheme) }
        if pct < 0 { return lossTint(scheme) }
        return pct.isFinite ? muted : pending
    }
}

private struct HoldingsCollageHeader: View {
    let payload: HoldingsProfitCollagePayload
    let layout: HoldingsCollageLayout
    private var width: CGFloat { layout.headerRect.width / layout.scale }
    private var isSingleColumn: Bool { layout.columns == 1 }

    private var timestamp: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy/MM/dd HH:mm"
        return formatter.string(from: payload.generatedAt)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            masthead.padding(.top, 56)
            metrics.padding(.top, 127)
            if let summary = payload.summary {
                breadth(summary)
                    .frame(width: isSingleColumn ? width : width - 550)
                    .padding(.leading, isSingleColumn ? 0 : 550)
                    .padding(.top, isSingleColumn ? 392 : 243)
            }
        }
        .frame(width: width, height: layout.headerHeight, alignment: .topLeading)
        .foregroundStyle(HoldingsCollageStyle.ink)
        .environment(\.colorScheme, .light)
    }

    private var masthead: some View {
        HStack(spacing: 14) {
            if let logo = HoldingShareBrandArtwork.image {
                Image(decorative: logo, scale: 1)
                    .resizable().scaledToFit()
                    .frame(width: 42, height: 42)
                    .clipShape(.rect(cornerRadius: 10))
            }
            Text("浪理财").font(.system(size: 25, weight: .semibold))
            Spacer()
            Text(timestamp).font(.system(size: 20).monospacedDigit())
                .foregroundStyle(HoldingsCollageStyle.muted)
        }
        .frame(width: width, height: 42)
    }

    private var partialSummaryLabel: String {
        guard let missingCount = payload.summary?.missingCount, missingCount > 0 else { return "" }
        return " · 部分数据缺失：\(missingCount) 只未计入"
    }

    private var metrics: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("MyHoldings Watchlist · \(payload.scope == .daily ? "今日盘中收益" : "持仓组合未实现收益")\(partialSummaryLabel)")
                .font(.system(size: 36, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.60)
                .frame(height: 64)
            Text(payload.summary?.returnPct.map { PortfolioStatusBarStyle.signedPercent($0) } ?? "—")
                .font(.system(size: 108, weight: .semibold).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.32)
                .frame(height: 122, alignment: .center)
                .padding(.top, 4)
            if let amount = payload.summary?.amountText {
                Text(amount)
                    .font(.system(size: 36, weight: .semibold).monospacedDigit())
                    .lineLimit(2).minimumScaleFactor(0.33)
                    .frame(height: 61, alignment: .topLeading)
            }
        }
        .frame(width: isSingleColumn ? width : 518, alignment: .leading)
    }

    private func breadth(_ summary: HoldingsCollageSummary) -> some View {
        let items: [(Int, String, Color)] = [
            (summary.profitableCount, "盈利", HoldingsCollageStyle.gainTint(summary.scheme)),
            (summary.losingCount, "亏损", HoldingsCollageStyle.lossTint(summary.scheme)),
            (summary.flatCount, "持平", HoldingsCollageStyle.muted),
            (summary.missingCount, "未计入", HoldingsCollageStyle.pending)
        ]
        return VStack(spacing: 20) {
            GeometryReader { geometry in
                HStack(spacing: 0) {
                    ForEach(items.indices, id: \.self) { index in
                        let item = items[index]
                        item.2.frame(width: geometry.size.width * CGFloat(item.0) / CGFloat(payload.cards.count))
                    }
                }
                .background(HoldingsCollageStyle.muted.opacity(0.15))
                .clipShape(Capsule())
            }
            .frame(height: 14)

            HStack(spacing: 12) {
                ForEach(items.indices, id: \.self) { index in
                    let (value, title, tint) = items[index]
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(value, format: .number.grouping(.never))
                            .font(.system(size: 38, weight: .semibold).monospacedDigit())
                            .foregroundStyle(tint)
                            .minimumScaleFactor(0.55)
                        Text(title).font(.system(size: 21))
                            .foregroundStyle(HoldingsCollageStyle.muted)
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

private struct HoldingsCollageTile: View {
    let card: HoldingProfitSharePayload
    let layout: HoldingsCollageLayout
    let scheme: MarketColorScheme

    var body: some View {
        let artwork = HoldingShareLogoLibrary.artwork(for: card.symbol)
        VStack(spacing: 0) {
            Text(card.name)
                .font(.system(size: 32, weight: .semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.62)
                .frame(width: 453, height: 65)
            if artwork != nil {
                Text(card.symbol)
                    .font(.system(size: 19, weight: .medium, design: .monospaced)).tracking(1)
                    .lineLimit(1).minimumScaleFactor(0.65)
                    .foregroundStyle(HoldingsCollageStyle.muted)
                    .frame(width: 453, height: 24)
            } else {
                Spacer().frame(height: 24)
            }
            companyLogo(artwork).frame(height: 80).padding(.top, 7)
            Text(card.unavailableReason == nil ? PortfolioStatusBarStyle.signedPercent(card.unrealizedReturnPct) : "—")
                .font(.system(size: 43, weight: .semibold).monospacedDigit())
                .foregroundStyle(HoldingsCollageStyle.returnTint(card.unrealizedReturnPct, scheme: scheme))
                .lineLimit(1).minimumScaleFactor(0.42)
                .frame(width: 453, height: 54)
                .padding(.top, 10)

            if layout.amountLineCount > 0 {
                let amount = card.pnlAmountText.flatMap { card.unavailableReason == nil ? $0 : nil }
                Text(amount.map { HoldingsCollageLayout.amountLines($0).joined(separator: "\n") } ?? "")
                    .font(.system(size: HoldingsCollageLayout.amountFontSize, weight: .semibold).monospacedDigit())
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: HoldingsCollageLayout.amountWidth, height: 34 * CGFloat(layout.amountLineCount), alignment: .top)
            }

            HStack(spacing: 28) {
                price(card.scope == .daily ? "参考价" : "成本", card.costText)
                price("现价", card.currentPriceText)
            }
            .frame(width: 453, height: 28)
            .padding(.top, layout.amountLineCount > 0 ? 8 : 3)
            if let status = card.unavailableReason ?? card.subtitle {
                Text(status)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(card.unavailableReason != nil ? HoldingsCollageStyle.pending : HoldingsCollageStyle.muted)
                    .lineLimit(1).minimumScaleFactor(0.65)
                    .frame(width: 453, height: 24)
            }
        }
        .padding(.top, 22)
        .frame(width: HoldingsCollageLayout.cardWidth, height: layout.cardHeight, alignment: .top)
        .foregroundStyle(HoldingsCollageStyle.ink)
        .environment(\.colorScheme, .light)
    }

    @ViewBuilder private func companyLogo(_ artwork: HoldingShareLogoLibrary.Artwork?) -> some View {
        if let artwork {
            let size = artwork.image.size
            let ratio = size.width / max(size.height, 1)
            let bounds = ratio > 2.8 ? CGSize(width: 174, height: 54) :
                ratio > 1.65 ? CGSize(width: 134, height: 60) : CGSize(width: 80, height: 68)
            Image(nsImage: artwork.image)
                .resizable().interpolation(.high).scaledToFit()
                .frame(width: bounds.width, height: bounds.height)
        } else {
            HoldingShareFallbackLogo(symbol: card.symbol, showsOrnaments: false)
                .scaleEffect(0.37)
                .frame(width: 115, height: 78)
        }
    }

    private func price(_ title: String, _ value: String?) -> some View {
        (Text(title).foregroundColor(HoldingsCollageStyle.muted) + Text(" " + (value ?? "—")))
            .font(.system(size: 20).monospacedDigit())
            .lineLimit(1).minimumScaleFactor(0.56)
    }
}

struct HoldingsProfitCollageButton: View {
    let viewModel: PortfolioViewModel
    @State private var isExporting = false
    @State private var completed = 0
    @State private var total = 0
    @State private var showsConfirmation = false
    @State private var showsScopeChooser = false
    @State private var errorMessage: String?

    private func export(scope: PortfolioReturnShareScope) {
        guard !isExporting else { return }
        let snapshot = viewModel.holdingsProfitCollagePayload(scope: scope)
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
        .help("选择总收益或今日盘中收益并复制持仓拼图")
        .accessibilityLabel("分享持仓组合收益")
        .confirmationDialog("选择分享收益口径", isPresented: $showsScopeChooser, titleVisibility: .visible) {
            Button("总的未实现收益") { export(scope: .total) }
            Button("今日盘中未实现收益") { export(scope: .daily) }
            Button("取消", role: .cancel) { }
        }
        .popover(isPresented: $showsConfirmation) { ShareCopyConfirmationPopover() }
        .alert("无法生成持仓拼图", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "请重试") }
    }
}
