import AppKit
import SwiftUI

enum WatchlistShareMode: String, CaseIterable, Identifiable {
    case sinceAdded = "加入至今表现"
    case latest = "最新行情涨跌"

    var id: Self { self }
}

struct WatchlistShareSnapshot {
    struct Row: Identifiable {
        let symbol: String
        let name: String
        let held: Bool
        let elapsedDays: Int?
        let rate: Double?
        let reference: String?
        let current: String?

        var id: String { symbol }
    }

    let rows: [Row]
    let scope: String
    let mode: WatchlistShareMode
    let marketColors: MarketColorScheme

    @MainActor
    init(items: [TrackedSecurity], scope: String, mode: WatchlistShareMode, viewModel: PortfolioViewModel,
         regularSessionOnlySymbols: Set<String> = []) {
        self.scope = scope
        self.mode = mode
        marketColors = viewModel.marketColorScheme
        let heldSymbols = Set(viewModel.holdings.filter { $0.shares > 0 }.map(\.code))
        rows = items.map { item in
            let quote = viewModel.watchlistQuote(
                for: item.symbol, regularSessionOnly: regularSessionOnlySymbols.contains(item.symbol)
            )
            let basis = viewModel.watchlistBasis(for: item)
            let reference = viewModel.isWeekendReferenceQuote(quote, for: item.symbol)
            let rate: Double?
            switch mode {
            case .sinceAdded:
                rate = quote.flatMap { basis?.returnPercent(currentPrice: $0.price) }
            case .latest:
                if reference || quote?.sessionPhase == .weekendPerp {
                    rate = QuoteChangeMeasurementResolver.weekendChangePct(for: quote, isReference: reference)
                } else {
                    rate = quote.flatMap { $0.changeBasis == .unknown || $0.availability == .stale ? nil : $0.changePct }
                }
            }
            let held = heldSymbols.contains(item.symbol)
            return Row(symbol: item.symbol, name: quote?.name ?? item.name, held: held,
                       elapsedDays: viewModel.watchlistElapsedDays(since: held ? basis?.date : item.addedAt),
                       rate: rate.flatMap { $0.isFinite ? $0 : nil },
                       reference: viewModel.shareCardsShowAmounts ? basis.map { viewModel.displayNativeAmount($0.price, currency: item.market.currency) } : nil,
                       current: viewModel.shareCardsShowAmounts ? quote.map(viewModel.displayQuoteAmount) : nil)
        }
    }

    var average: Double? {
        let rates = rows.compactMap(\.rate)
        guard !rates.isEmpty else { return nil }
        let mean = rates.reduce(0, +) / Double(rates.count)
        return mean.isFinite ? mean : nil
    }

    @MainActor
    func pngData(colorScheme: ColorScheme) throws -> Data {
        let content = card(colorScheme: colorScheme).fixedSize(horizontal: false, vertical: true)
        let height = max(1, NSHostingView(rootView: content).fittingSize.height)
        let renderer = ImageRenderer(content: content)
        renderer.scale = min(2, sqrt(16_000_000 / (540 * height)), 16_000 / height)
        guard let image = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw HoldingProfitShareExporter.ExportError.renderingFailed
        }
        return data
    }

    @MainActor private func card(colorScheme: ColorScheme) -> some View {
        let palette = DashboardPalette(colorScheme: colorScheme)
        let columns = rows.count <= 6 ? 1 : 2
        let indices = Array(stride(from: 0, to: rows.count, by: columns))
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                if let image = HoldingShareBrandArtwork.image {
                    Image(decorative: image, scale: 1).resizable().scaledToFit().frame(width: 30, height: 30)
                }
                Text(mode == .sinceAdded ? "MyPicks Watchlist · 自选表现" : "MyPicks Watchlist · 自选涨跌")
                    .font(.system(size: 24, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
            Text("\(scope) · \(mode.rawValue) · \(rows.count) 只").font(.subheadline).foregroundStyle(.secondary)
            if let average {
                Text("\(rows.count == 1 ? "涨跌" : "平均涨跌") \(PortfolioStatusBarStyle.signedPercent(average))")
                    .font(.system(size: 27, weight: .semibold).monospacedDigit())
                    .foregroundStyle(tint(average))
            }
            VStack(spacing: 8) {
                ForEach(indices, id: \.self) { start in
                    HStack(spacing: 8) {
                        ForEach(rows[start..<min(start + columns, rows.count)]) { row in
                            shareRow(row, palette: palette).frame(maxWidth: .infinity)
                        }
                        if columns == 2 && start == rows.count - 1 {
                            Color.clear.frame(height: 1).frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            Text("浪理财").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 540, alignment: .leading)
        .background(palette.window)
        .environment(\.colorScheme, colorScheme)
    }

    private func shareRow(_ row: Row, palette: DashboardPalette) -> some View {
        HStack(spacing: 7) {
            HeatmapLogo(symbol: row.symbol).frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 4) {
                Text(row.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(row.held ? "\(row.symbol) · 已持仓" : row.symbol)
                    .font(.caption2).foregroundStyle(.secondary)
                if let reference = row.reference {
                    Text("\(row.held ? "成本" : "加入时价") \(reference)").font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 3)
            VStack(alignment: .trailing, spacing: 4) {
                Text(row.rate.map(PortfolioStatusBarStyle.signedPercent) ?? "—")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(tint(row.rate))
                if let days = row.elapsedDays {
                    Text("\(row.held ? "已开仓" : "已加入") \(days) 天").font(.caption2).foregroundStyle(.secondary)
                }
                if let current = row.current { Text(current).font(.caption2).foregroundStyle(.secondary) }
            }
        }
        .padding(9)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(palette.stroke) }
    }

    private func tint(_ rate: Double?) -> Color {
        guard let rate, rate != 0 else { return .secondary }
        return Color(nsColor: PortfolioStatusBarStyle.movementColor(rate, scheme: marketColors))
    }
}

struct WatchlistShareMenu: View {
    let items: [TrackedSecurity]
    let scope: String
    var viewModel: PortfolioViewModel
    var regularSessionOnlySymbols: Set<String> = []
    @Environment(\.colorScheme) private var colorScheme
    @State private var copied = false
    @State private var error: String?

    var body: some View {
        Menu {
            ForEach(WatchlistShareMode.allCases) { mode in
                Button(mode.rawValue) {
                    do {
                        let snapshot = WatchlistShareSnapshot(items: items, scope: scope, mode: mode,
                                                              viewModel: viewModel,
                                                              regularSessionOnlySymbols: regularSessionOnlySymbols)
                        try ShareClipboard.copyPNG(snapshot.pngData(colorScheme: colorScheme))
                        copied = true
                    } catch let failure {
                        error = failure.localizedDescription
                    }
                }
            }
        } label: {
            Image(systemName: "square.and.arrow.up")
        }
        .menuIndicator(.hidden)
        .disabled(items.isEmpty)
        .help("分享自选清单")
        .accessibilityLabel("分享自选清单")
        .popover(isPresented: $copied) { ShareCopyConfirmationPopover() }
        .alert("无法生成分享图", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好", role: .cancel) { error = nil }
        } message: { Text(error ?? "请重试") }
    }
}
