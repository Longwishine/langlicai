import AppKit
import Foundation
import SwiftUI

enum PortfolioReturnShareScope: Equatable {
    case holding, daily, weekend, total

    var usesSessionPerformance: Bool { self == .daily || self == .weekend }

    var metricTitle: String {
        switch self {
        case .holding: return "未实现收益率"
        case .daily: return "今日收益率"
        case .weekend: return "周末变动率"
        case .total: return "总收益率"
        }
    }
    var filePrefix: String? {
        switch self {
        case .holding: return nil
        case .daily: return "今日收益"
        case .weekend: return "周末变动"
        case .total: return "总收益"
        }
    }
}

struct HoldingProfitSharePayload {
    let symbol: String
    let name: String
    let unrealizedReturnPct: Double
    let generatedAt: Date
    var costText: String? = nil
    var currentPriceText: String? = nil
    var scope: PortfolioReturnShareScope = .holding
    var isPortfolioReturn: Bool { scope != .holding }
    var subtitle: String? = nil
    var pnlAmountText: String? = nil
    var unavailableReason: String? = nil
    var holdingDays: Int? = nil
    var sessionLabel: String? = nil
    var sessionIcon: MarketSessionIconKind? = nil
    var marketValueWeight: Double? = nil
    var prefersDarkAppearance = false
    var metricTitle: String {
        let title = scope == .holding && pnlAmountText != nil ? "未实现收益" : scope.metricTitle
        guard scope == .holding, let holdingDays else { return title }
        return "\(title) · 持仓中 \(holdingDays) 天"
    }
}

@MainActor
enum HoldingShareBrandArtwork {
    // Resolve the lazy AppKit image before SwiftUI lays out the two differently
    // sized instances. An immutable CGImage renders on the very first export.
    static let image: CGImage? = ResourceImageCache.image(named: "app-icon-preview", subdirectory: "Images")?
        .cgImage(forProposedRect: nil, context: nil, hints: nil)
}

@MainActor
enum HoldingProfitShareExporter {
    static let canvasWidth: CGFloat = 1080
    static let canvasHeight: CGFloat = 1920

    static func canvasHeight(for payload: HoldingProfitSharePayload) -> CGFloat {
        guard let amount = payload.pnlAmountText else { return canvasHeight }
        let extraLines = max(0, ShareAmountLayout.lines(amount).count - 1)
        return canvasHeight + CGFloat(extraLines) * 84
    }

    static func pngData(for payload: HoldingProfitSharePayload) throws -> Data {
        guard payload.unrealizedReturnPct.isFinite || payload.unavailableReason != nil else {
            throw ExportError.invalidReturn
        }
        let renderer = ImageRenderer(content: HoldingProfitShareCard(payload: payload))
        renderer.proposedSize = ProposedViewSize(width: canvasWidth, height: canvasHeight(for: payload))
        renderer.scale = 1
        guard let image = renderer.nsImage,
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let data = NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:]) else {
            throw ExportError.renderingFailed
        }
        return data
    }

    static func export(_ payload: HoldingProfitSharePayload, destinationDirectory: URL? = nil) throws -> URL {
        guard let directory = destinationDirectory ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first else {
            throw ExportError.destinationUnavailable
        }
        let destination = uniqueDestinationURL(for: payload, in: directory)
        try pngData(for: payload).write(to: destination, options: .atomic)
        return destination
    }

    static func uniqueDestinationURL(for payload: HoldingProfitSharePayload, in directory: URL) -> URL {
        let date = DateFormatter()
        date.locale = Locale(identifier: "zh_CN")
        date.timeZone = TimeZone(identifier: "Asia/Shanghai")
        date.dateFormat = "yyyyMMdd-HHmmss"
        let safeSymbol = payload.symbol.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." }
        let stem = payload.scope.filePrefix.map { "\($0)-\(date.string(from: payload.generatedAt))" } ?? "\(safeSymbol.isEmpty ? "持仓" : safeSymbol)-未实现收益-\(date.string(from: payload.generatedAt))"
        var candidate = directory.appendingPathComponent(stem).appendingPathExtension("png")
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(stem)-\(suffix)").appendingPathExtension("png")
            suffix += 1
        }
        return candidate
    }

    enum ExportError: LocalizedError {
        case invalidReturn, renderingFailed, destinationUnavailable
        var errorDescription: String? {
            switch self {
            case .invalidReturn: return "当前持仓尚无有效的未实现收益率。"
            case .renderingFailed: return "收益分享图生成失败，请重试。"
            case .destinationUnavailable: return "无法访问桌面保存目录。"
            }
        }
    }
}

struct HoldingProfitShareCard: View {
    let payload: HoldingProfitSharePayload
    private var isDark: Bool { payload.prefersDarkAppearance }
    private var ink: Color { isDark ? Color(red: 0.96, green: 0.96, blue: 0.94) : Color(red: 0.10, green: 0.09, blue: 0.08) }
    private var muted: Color { isDark ? Color(red: 0.65, green: 0.65, blue: 0.68) : Color(red: 0.42, green: 0.40, blue: 0.37) }
    private var warm: Color { isDark ? Color(red: 0.92, green: 0.72, blue: 0.55) : Color(red: 0.55, green: 0.38, blue: 0.22) }
    private var gain: Color { isDark ? Color(red: 0.54, green: 0.84, blue: 0.71) : Color(red: 0.07, green: 0.54, blue: 0.31) }
    private var loss: Color { isDark ? Color(red: 1.0, green: 0.58, blue: 0.54) : Color(red: 0.80, green: 0.23, blue: 0.21) }
    private var returnColor: Color {
        if payload.unavailableReason != nil { return muted }
        return payload.unrealizedReturnPct < 0 ? loss : gain
    }
    private var hasPrices: Bool { payload.costText != nil && payload.currentPriceText != nil }
    private var extraRows: Int { (payload.pnlAmountText == nil ? 0 : 1) + (hasPrices ? 1 : 0) }
    private var rateBaseline: CGFloat {
        switch extraRows {
        case 2: return 1365
        case 1: return 1475
        default: return 1585
        }
    }
    private var amountExtraHeight: CGFloat {
        guard let amount = payload.pnlAmountText else { return 0 }
        return CGFloat(max(0, ShareAmountLayout.lines(amount).count - 1)) * 84
    }
    private var amountLabel: String {
        switch payload.scope {
        case .holding: return "未实现盈亏"
        case .daily: return "今日盈亏"
        case .weekend: return "周末变动"
        case .total: return "账户浮动盈亏"
        }
    }
    private var cardTitle: String { payload.scope == .holding ? "我的持仓" : payload.scope.metricTitle }
    private var symbolTitle: String { payload.isPortfolioReturn ? payload.name : payload.symbol }
    private var detailTitle: String {
        if payload.isPortfolioReturn { return payload.subtitle ?? "浪理财" }
        return payload.subtitle ?? (payload.name.caseInsensitiveCompare(payload.symbol) == .orderedSame ? "" : payload.name)
    }

    var body: some View {
        ZStack {
            if isDark {
                Color(red: 0.05, green: 0.055, blue: 0.063)
            } else {
                LinearGradient(
                    colors: [Color(red: 0.985, green: 0.976, blue: 0.955), Color(red: 0.955, green: 0.938, blue: 0.910), Color(red: 0.925, green: 0.905, blue: 0.872)],
                    startPoint: .top, endPoint: .bottom
                )
            }

            Circle()
                .fill(warm.opacity(isDark ? 0.10 : 0.18))
                .frame(width: 980, height: 980)
                .blur(radius: 110)
                .offset(y: 20)
            orbitArtwork
                .position(x: 540, y: 825)
            medallion
                .position(x: 540, y: 815)

            VStack(alignment: .leading, spacing: 0) {
                header
                Rectangle().fill(warm.opacity(isDark ? 0.22 : 0.30)).frame(height: 1.5).padding(.top, 44)
                HStack(alignment: .center) {
                    holdingTitleBadge
                    Spacer(minLength: 12)
                    if let sessionLabel = payload.sessionLabel { sessionBadge(sessionLabel) }
                }
                .padding(.top, 25)

                Text(symbolTitle)
                    .font(.system(size: payload.isPortfolioReturn ? 69 : 86, weight: .semibold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.42)
                    .frame(width: 920, height: 112, alignment: .leading)
                    .padding(.top, 18)
                if !detailTitle.isEmpty {
                    Text(detailTitle)
                        .font(.system(size: 31, weight: .medium))
                        .foregroundStyle(muted)
                        .lineLimit(1).minimumScaleFactor(0.55)
                        .frame(width: 920, height: 45, alignment: .leading)
                        .padding(.top, 2)
                }
                Spacer().frame(height: rateBaseline - 148 - (payload.sessionLabel == nil ? 421.5 : 433.5))

                Text(payload.metricTitle)
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(warm)
                    .frame(height: 38, alignment: .leading)
                if let unavailableReason = payload.unavailableReason {
                    Text(unavailableReason)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(muted)
                        .lineLimit(2).minimumScaleFactor(0.65)
                        .frame(width: 920, alignment: .leading)
                }
                returnTypography
                    .frame(width: 925, height: 155, alignment: .leading)

                if let amount = payload.pnlAmountText {
                    Rectangle().fill(warm.opacity(isDark ? 0.22 : 0.30)).frame(height: 1.5).padding(.top, 16)
                    HStack(alignment: .firstTextBaseline) {
                        Text(amountLabel).font(.system(size: 27, weight: .medium)).foregroundStyle(muted)
                        Spacer(minLength: 20)
                        Text(ShareAmountLayout.lines(amount).joined(separator: "\n"))
                            .font(.system(size: 46, weight: .semibold, design: .rounded).monospacedDigit())
                            .multilineTextAlignment(.trailing).lineSpacing(3)
                            .foregroundStyle(ink).lineLimit(nil).minimumScaleFactor(0.58)
                            .frame(maxWidth: 675, alignment: .trailing)
                    }
                    .frame(width: 920, height: 110 + amountExtraHeight, alignment: .center)
                }

                if hasPrices, let cost = payload.costText, let price = payload.currentPriceText {
                    Rectangle().fill(warm.opacity(isDark ? 0.22 : 0.30)).frame(height: 1.5).padding(.top, 10)
                    HStack(spacing: 0) {
                        priceDetail(title: "持仓均价", value: cost)
                        Rectangle().fill(warm.opacity(isDark ? 0.22 : 0.30)).frame(width: 1, height: 92).padding(.horizontal, 34)
                        priceDetail(title: "现价", value: price)
                    }
                    .frame(width: 920, height: 160, alignment: .leading)
                }
                Spacer(minLength: 0)
                Rectangle().fill(warm.opacity(isDark ? 0.22 : 0.30)).frame(height: 1.5)
                HStack {
                    holdingTitleBadge
                    Spacer()
                    Text("行情数据仅供参考").font(.system(size: 22, weight: .regular)).foregroundStyle(muted)
                }
                .frame(height: 86)
            }
            .padding(.horizontal, 80)
            .padding(.top, 72)
            .padding(.bottom, 38)
            .frame(width: HoldingProfitShareExporter.canvasWidth, height: HoldingProfitShareExporter.canvasHeight(for: payload), alignment: .topLeading)
        }
        .foregroundStyle(ink)
        .frame(width: HoldingProfitShareExporter.canvasWidth, height: HoldingProfitShareExporter.canvasHeight(for: payload))
        .clipped()
        .environment(\.colorScheme, isDark ? .dark : .light)
    }

    private var header: some View {
        HStack(alignment: .center) {
            brandSignature
            Spacer()
            Text(timestamp).font(.system(size: 26, weight: .medium, design: .monospaced)).foregroundStyle(muted)
        }
        .frame(height: 64)
    }

    private var holdingTitleBadge: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 11).fill(ink.opacity(isDark ? 0.10 : 0.07))
                Image(systemName: payload.scope == .holding ? "briefcase" : "chart.line.uptrend.xyaxis")
                    .font(.system(size: 19, weight: .medium))
            }
            .frame(width: 38, height: 38)
            Text(cardTitle).font(.system(size: 28, weight: .semibold))
        }
        .foregroundStyle(ink)
    }

    private func sessionBadge(_ label: String) -> some View {
        HStack(spacing: 9) {
            if let icon = payload.sessionIcon { MarketSessionGlyph(kind: icon, size: 25) }
            Text(label).font(.system(size: 25, weight: .semibold))
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(ink.opacity(isDark ? 0.10 : 0.07), in: RoundedRectangle(cornerRadius: 14))
    }

    private var orbitArtwork: some View {
        ZStack {
            ForEach(0..<15, id: \.self) { index in
                Ellipse()
                    .stroke(warm.opacity(index == 7 ? (isDark ? 0.62 : 0.55) : (isDark ? 0.13 : 0.10)), lineWidth: index == 7 ? 2.2 : 1.1)
                    .frame(width: 900 - CGFloat(index) * 13, height: 350 - CGFloat(index) * 5)
            }
            Ellipse().stroke(LinearGradient(colors: [warm.opacity(0.04), warm.opacity(isDark ? 0.72 : 0.66), warm.opacity(0.06)], startPoint: .leading, endPoint: .trailing), lineWidth: 2.6)
                .frame(width: 930, height: 368)
        }
        .rotationEffect(.degrees(-24))
        .frame(width: 940, height: 450)
    }

    private var medallion: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [warm.opacity(0.78), Color(red: 0.79, green: 0.68, blue: 0.53), warm.opacity(0.68)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Circle().stroke(Color.white.opacity(isDark ? 0.42 : 0.74), lineWidth: 2))
                .shadow(color: .black.opacity(isDark ? 0.35 : 0.13), radius: 20, y: 12)
                .frame(width: 522, height: 522)
            Circle().fill(RadialGradient(colors: [.white, Color(red: 0.98, green: 0.97, blue: 0.94), Color(red: 0.91, green: 0.89, blue: 0.85)], center: .topLeading, startRadius: 10, endRadius: 500))
                .overlay(Circle().stroke(warm.opacity(0.22), lineWidth: 1.2))
                .frame(width: 476, height: 476)
            companyLogo.frame(width: 322, height: 322)
                .clipShape(Circle())
        }
    }

    private var brandSignature: some View {
        HStack(spacing: 14) {
            if let brand = HoldingShareBrandArtwork.image {
                Image(decorative: brand, scale: 1).resizable().scaledToFit()
                    .frame(width: 58, height: 58)
                    .clipShape(RoundedRectangle(cornerRadius: 15))
            }
            Text("浪理财").font(.system(size: 30, weight: .semibold))
        }
    }

    @ViewBuilder private var companyLogo: some View {
        if payload.isPortfolioReturn,
           let brand = HoldingShareBrandArtwork.image {
            Image(decorative: brand, scale: 1).resizable().interpolation(.high).scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 70))
        } else if let artwork = HoldingShareLogoLibrary.artwork(for: payload.symbol) {
            Image(nsImage: artwork.image).resizable().interpolation(.high).scaledToFit()
        } else {
            HoldingShareFallbackLogo(symbol: payload.symbol)
        }
    }

    private func priceDetail(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.system(size: 25, weight: .medium)).foregroundStyle(muted)
            Text(value).font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.48)
        }
    }

    @ViewBuilder private var returnTypography: some View {
        if payload.unavailableReason != nil {
            Text("—").font(.system(size: 150, weight: .semibold, design: .rounded)).foregroundStyle(returnColor)
        } else {
            let parts = String(format: "%.2f", abs(payload.unrealizedReturnPct)).split(separator: ".")
            let integer = String(parts.first ?? "0")
            let fraction = parts.count > 1 ? String(parts[1]) : "00"
            (
                Text("\(payload.unrealizedReturnPct >= 0 ? "+" : "−")\(integer)")
                    .font(.system(size: 156, weight: .semibold, design: .rounded).monospacedDigit())
                + Text(".\(fraction)%")
                    .font(.system(size: 120, weight: .semibold, design: .rounded).monospacedDigit())
            )
            .foregroundStyle(returnColor)
            .tracking(-4)
            .accessibilityLabel(String(format: "%@%.2f%%", payload.unrealizedReturnPct >= 0 ? "+" : "", payload.unrealizedReturnPct))
        }
    }
    private var timestamp: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy/MM/dd HH:mm"
        return formatter.string(from: payload.generatedAt)
    }
}

struct HoldingProfitShareButton: View {
    let payload: HoldingProfitSharePayload
    @Environment(\.colorScheme) private var colorScheme
    var tint: Color = .cyan
    var usesTintedBackground = false
    @State private var isExporting = false
    @State private var hasCopied = false
    @State private var showsCopyConfirmation = false
    @State private var exportError: String?

    var body: some View {
        Button {
            guard !isExporting else { return }
            isExporting = true
            Task { @MainActor in
                await Task.yield()
                defer { isExporting = false }
                do {
                    var exportPayload = payload
                    exportPayload.prefersDarkAppearance = colorScheme == .dark
                    let data = try HoldingProfitShareExporter.pngData(for: HoldingProfitSharePayload(
                        symbol: exportPayload.symbol, name: exportPayload.name,
                        unrealizedReturnPct: exportPayload.unrealizedReturnPct, generatedAt: Date(),
                        costText: exportPayload.costText, currentPriceText: exportPayload.currentPriceText,
                        scope: exportPayload.scope, subtitle: exportPayload.subtitle, pnlAmountText: exportPayload.pnlAmountText,
                        unavailableReason: exportPayload.unavailableReason, holdingDays: exportPayload.holdingDays,
                        sessionLabel: exportPayload.sessionLabel, sessionIcon: exportPayload.sessionIcon,
                        prefersDarkAppearance: exportPayload.prefersDarkAppearance
                    ))
                    try ShareClipboard.copyPNG(data)
                    hasCopied = true
                    showsCopyConfirmation = true
                } catch { exportError = error.localizedDescription }
            }
        } label: {
            Image(systemName: isExporting ? "ellipsis" : (hasCopied ? "checkmark" : "square.and.arrow.up"))
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(tint.opacity(0.92))
                .frame(width: 18, height: 18)
                .background(tint.opacity(usesTintedBackground ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(tint.opacity(usesTintedBackground ? 0.30 : 0), lineWidth: 0.6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isExporting || !payload.unrealizedReturnPct.isFinite)
        .accessibilityLabel(payload.isPortfolioReturn ? "分享\(payload.metricTitle)" : "分享\(payload.name)\(payload.metricTitle)")
        .help(hasCopied ? "已复制图片，按 ⌘V 粘贴分享" : "复制\(payload.name)分享图到剪贴板")
        .popover(isPresented: $showsCopyConfirmation, arrowEdge: .bottom) { ShareCopyConfirmationPopover() }
        .alert("无法生成分享图", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("好", role: .cancel) { exportError = nil }
        } message: { Text(exportError ?? "请重试") }
    }
}
