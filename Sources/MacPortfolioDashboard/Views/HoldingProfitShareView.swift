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
    static let canvasHeight: CGFloat = 1800

    static func canvasHeight(for payload: HoldingProfitSharePayload) -> CGFloat {
        guard let amount = payload.pnlAmountText else { return canvasHeight }
        return canvasHeight + CGFloat(ShareAmountLayout.lines(amount).count) * 84 + 16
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
    private var ink: Color { isDark ? Color(red: 0.96, green: 0.96, blue: 0.94) : Color(red: 0.075, green: 0.11, blue: 0.27) }
    private var muted: Color { isDark ? Color(red: 0.65, green: 0.65, blue: 0.68) : ink.opacity(0.55) }
    private var warm: Color { isDark ? Color(red: 0.92, green: 0.72, blue: 0.55) : Color(red: 0.55, green: 0.38, blue: 0.22) }

    var body: some View {
        ZStack {
            if isDark {
                LinearGradient(
                    colors: [Color(red: 0.05, green: 0.055, blue: 0.065), Color(red: 0.10, green: 0.105, blue: 0.12)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                Circle()
                    .fill(warm.opacity(0.12))
                    .frame(width: 760, height: 760)
                    .blur(radius: 100)
                    .offset(x: -350, y: 430)
            } else {
                LinearGradient(
                    colors: [Color(red: 0.87, green: 0.89, blue: 1), Color(red: 0.72, green: 0.77, blue: 0.98)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                Circle()
                    .fill(.white.opacity(0.12))
                    .frame(width: 750, height: 750)
                    .blur(radius: 70)
                    .offset(x: -380, y: 470)
            }
            Circle()
                .stroke(warm.opacity(isDark ? 0.20 : 0.25), lineWidth: 1)
                .frame(width: 840, height: 840)
                .offset(x: 310, y: -330)

            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    brandSignature
                        .opacity(payload.scope.usesSessionPerformance ? 0 : 1)
                        .accessibilityHidden(payload.scope.usesSessionPerformance)
                    Spacer()
                    if !payload.isPortfolioReturn {
                        Text(payload.symbol).font(.system(size: 24, weight: .medium, design: .monospaced))
                            .padding(.horizontal, 22).padding(.vertical, 12)
                            .background(ink.opacity(0.055), in: Capsule())
                    }
                    if let sessionLabel = payload.sessionLabel {
                        HStack(spacing: 9) {
                            if let sessionIcon = payload.sessionIcon {
                                MarketSessionGlyph(kind: sessionIcon, size: 20)
                            }
                            Text(sessionLabel)
                                .font(.system(size: 22, weight: .semibold))
                        }
                        .foregroundStyle(ink)
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .background(ink.opacity(isDark ? 0.10 : 0.07), in: Capsule())
                    }
                }
                .padding(.horizontal, 68)
                .padding(.top, 68)

                Spacer().frame(height: 170)
                Text(payload.name)
                    .font(.system(size: 60, weight: .semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.55)
                    .multilineTextAlignment(.center)
                    .frame(width: 880, height: 146)
                Text(payload.subtitle ?? payload.symbol)
                    .font(.system(size: 26, weight: .medium, design: .monospaced))
                    .tracking(4)
                    .foregroundStyle(muted)
                    .padding(.top, 6)

                companyLogo
                    .frame(width: 310, height: 310)
                    .padding(24)
                    .background(isDark ? Color.white : .clear, in: Circle())
                    .padding(64)
                    .padding(.top, 78)

                Text(payload.metricTitle)
                    .font(.system(size: 32, weight: .medium))
                    .foregroundStyle(muted)
                    .padding(.top, 110)
                returnTypography
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .frame(width: 920)
                    .padding(.top, 20)

                if let amount = payload.pnlAmountText {
                    Text(ShareAmountLayout.lines(amount).joined(separator: "\n"))
                        .font(.system(size: 64, weight: .semibold, design: .rounded).monospacedDigit())
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 920)
                        .padding(.top, 16)
                }

                if let cost = payload.costText, let price = payload.currentPriceText {
                    HStack(alignment: .firstTextBaseline, spacing: 44) {
                        priceDetail(title: "成本", value: cost)
                        Text("/")
                            .font(.system(size: 24, weight: .light))
                        .foregroundStyle(muted.opacity(0.45))
                        priceDetail(title: "现价", value: price)
                    }
                    .padding(.top, 54)
                    .frame(maxWidth: 920)
                }

                Spacer(minLength: 80)
                HStack {
                    Text(timestamp)
                        .font(.system(size: 25, weight: .regular, design: .monospaced))
                    Spacer()
                    if payload.scope.usesSessionPerformance { brandSignature.foregroundStyle(ink) }
                }
                .foregroundStyle(muted)
                .padding(.horizontal, 68)
                .padding(.bottom, 64)
            }
        }
        .foregroundStyle(ink)
        .frame(width: HoldingProfitShareExporter.canvasWidth, height: HoldingProfitShareExporter.canvasHeight(for: payload))
        .clipped()
        .environment(\.colorScheme, isDark ? .dark : .light)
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
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).font(.system(size: 23, weight: .regular)).foregroundStyle(muted)
            Text(value).font(.system(size: 32, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(ink.opacity(0.86))
                .lineLimit(1).minimumScaleFactor(0.55)
        }
    }

    @ViewBuilder private var returnTypography: some View {
        if payload.unavailableReason != nil {
            Text("—").font(.system(size: 156, weight: .semibold, design: .rounded))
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
