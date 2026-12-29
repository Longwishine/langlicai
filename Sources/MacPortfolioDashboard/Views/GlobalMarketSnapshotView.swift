#if os(macOS)
import AppKit
#else
import UIKit
#endif
import CoreImage.CIFilterBuiltins
import SwiftUI

struct GlobalMarketSnapshotPayload {
    let allQuotes: [GlobalIndexQuote]
    let displayedQuotes: [GlobalIndexQuote]
    let selectedRegion: String
    let weatherBasis: GlobalWeatherBasis
    let favoriteQuoteCodes: Set<String>
    let colorScheme: MarketColorScheme
    let lastRefresh: Date?
    let generatedAt: Date

    var scopeTitle: String {
        selectedRegion == "表现" ? "表现排序" : selectedRegion
    }

    var basisTitle: String {
        switch weatherBasis {
        case .realtime: return "实时交易中"
        case .tradingDay: return "最近交易日"
        }
    }
}

enum GlobalMarketSnapshotExportError: LocalizedError {
    case noQuotes
    case desktopUnavailable
    case renderingFailed
    case pngEncodingFailed
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .noQuotes:
            return "当前口径下没有可导出的指数。"
        case .desktopUnavailable:
            return "无法访问桌面目录。"
        case .renderingFailed:
            return "完整市场快照渲染失败。"
        case .pngEncodingFailed:
            return "市场快照无法编码为 PNG 图片。"
        case .writeFailed(let message):
            return "图片写入桌面失败：\(message)"
        }
    }
}

@MainActor
enum GlobalMarketSnapshotExporter {
    static let canvasWidth: CGFloat = 1_280
    static let columnCount = 4
    static let tileHeight: CGFloat = 178
    static let headerHeight = tileHeight
    static let renderScale: CGFloat = 1

    static func canvasHeight(for quoteCount: Int) -> CGFloat {
        let rowCount = gridRowCount(for: quoteCount)
        let gridHeight = CGFloat(rowCount) * tileHeight + CGFloat(max(0, rowCount - 1)) * 14
        return 807 + gridHeight
    }

    static func gridRowCount(for quoteCount: Int) -> Int {
        let safeQuoteCount = max(0, quoteCount)
        let quoteRowCount = max(
            1,
            Int(ceil(Double(safeQuoteCount) / Double(columnCount)))
        )
        let brandSharesLastQuoteRow = safeQuoteCount > 0
            && safeQuoteCount % columnCount == 1
        return quoteRowCount + (brandSharesLastQuoteRow ? 0 : 1)
    }

    static func formattedIndexValue(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.maximumFractionDigits = 2
        formatter.minimumFractionDigits = 2
        return formatter.string(from: NSNumber(value: value))
            ?? String(format: "%.2f", value)
    }

    static func export(
        _ payload: GlobalMarketSnapshotPayload,
        destinationDirectory: URL? = nil
    ) throws -> URL {
        guard !payload.displayedQuotes.isEmpty else {
            throw GlobalMarketSnapshotExportError.noQuotes
        }

        let directory: URL
        if let destinationDirectory {
            directory = destinationDirectory
        } else {
#if os(macOS)
            guard let desktop = FileManager.default.urls(
                for: .desktopDirectory,
                in: .userDomainMask
            ).first else {
                throw GlobalMarketSnapshotExportError.desktopUnavailable
            }
            directory = desktop
#else
            directory = FileManager.default.temporaryDirectory
#endif
        }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(
            atPath: directory.path,
            isDirectory: &isDirectory
        ), isDirectory.boolValue else {
            throw GlobalMarketSnapshotExportError.desktopUnavailable
        }

        let data = try pngData(for: payload)
        let destination = uniqueDestinationURL(for: payload, in: directory)
        do {
            try data.write(to: destination, options: .atomic)
        } catch {
            throw GlobalMarketSnapshotExportError.writeFailed(error.localizedDescription)
        }
        return destination
    }

    static func pngData(for payload: GlobalMarketSnapshotPayload) throws -> Data {
        guard !payload.displayedQuotes.isEmpty else {
            throw GlobalMarketSnapshotExportError.noQuotes
        }

        let height = canvasHeight(for: payload.displayedQuotes.count)
        let content = GlobalMarketSnapshotView(payload: payload)
            .frame(width: canvasWidth, height: height)
            .environment(\.colorScheme, .dark)

        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(width: canvasWidth, height: height)
        renderer.scale = renderScale

#if os(macOS)
        guard let image = renderer.nsImage,
              let cgImage = image.cgImage(
                forProposedRect: nil,
                context: nil,
                hints: nil
              ) else {
            throw GlobalMarketSnapshotExportError.renderingFailed
        }

        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        guard let data = bitmap.representation(
            using: .png,
            properties: [.compressionFactor: 1]
        ) else {
            throw GlobalMarketSnapshotExportError.pngEncodingFailed
        }
        return data
#else
        guard let image = renderer.uiImage else {
            throw GlobalMarketSnapshotExportError.renderingFailed
        }
        guard let data = image.pngData() else {
            throw GlobalMarketSnapshotExportError.pngEncodingFailed
        }
        return data
#endif
    }

    static func uniqueDestinationURL(
        for payload: GlobalMarketSnapshotPayload,
        in directory: URL
    ) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "M月d日全球市场快照(HH:mm)"
        let baseName = formatter.string(from: payload.generatedAt)
        var candidate = directory.appendingPathComponent(baseName).appendingPathExtension("png")
        var suffix = 2

        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory
                .appendingPathComponent("\(baseName)_\(suffix)")
                .appendingPathExtension("png")
            suffix += 1
        }
        return candidate
    }
}

private struct GlobalMarketSnapshotView: View {
    let payload: GlobalMarketSnapshotPayload
    private let regions = ["全部", "美洲", "欧洲", "亚洲", "大洋洲", "表现"]

    var body: some View {
        ZStack {
            PortfolioSnapshotBackground()

            VStack(spacing: 0) {
                header
                    .frame(height: GlobalMarketSnapshotExporter.headerHeight)

                Color.clear.frame(height: 22)
                scopeSelector
                    .frame(height: 32)

                Color.clear.frame(height: 19)
                SnapshotGlobalMap(
                    quotes: payload.displayedQuotes,
                    selectedRegion: payload.selectedRegion,
                    weatherBasis: payload.weatherBasis,
                    colorScheme: payload.colorScheme
                )
                .frame(height: 500)

                Color.clear.frame(height: 33)
                SnapshotQuoteGrid(
                    quotes: payload.displayedQuotes,
                    favoriteQuoteCodes: payload.favoriteQuoteCodes,
                    colorScheme: payload.colorScheme,
                    generatedAt: payload.generatedAt
                )
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 11)
        }
        .frame(
            width: GlobalMarketSnapshotExporter.canvasWidth,
            height: GlobalMarketSnapshotExporter.canvasHeight(
                for: payload.displayedQuotes.count
            )
        )
        .clipped()
    }

    private var header: some View {
        HStack(spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "globe.asia.australia")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.cyan)
                    .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 4) {
                    Text("MarketIndex Watchlist · 环球市场")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    Text(headerSubtitle)
                        .font(.system(size: 17, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.62))
                }
            }

            Spacer(minLength: 12)

            SnapshotWeatherPanel(
                title: "全球天气",
                weather: globalWeather,
                basisTitle: payload.weatherBasis.title,
                colorScheme: payload.colorScheme
            )
            .frame(width: 340, height: 126)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .snapshotCard()
    }

    private var scopeSelector: some View {
        HStack(spacing: 4) {
            ForEach(regions, id: \.self) { region in
                Text(region)
                    .font(.system(size: 17, weight: region == payload.selectedRegion ? .bold : .medium))
                    .foregroundStyle(
                        region == payload.selectedRegion
                            ? Color.white
                            : Color.white.opacity(0.58)
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        region == payload.selectedRegion
                            ? Color.white.opacity(0.18)
                            : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7)
                    )
            }
        }
        .padding(3)
        .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(.white.opacity(0.08), lineWidth: 1)
        )
    }

    private var globalWeather: MarketWeather {
        MarketWeatherScoring.global(
            changes: payload.weatherBasis
                .visibleQuotes(from: payload.allQuotes)
                .map(\.changePct),
            region: "全球"
        )
    }

    private var headerSubtitle: String {
        let countText = payload.weatherBasis == .realtime
            ? "\(payload.displayedQuotes.count) 个交易中指数"
            : "\(payload.displayedQuotes.count) 个全球指数"
        return "\(countText) · 最近成功 \(snapshotTime(payload.lastRefresh))"
    }
}

private struct SnapshotBrandLogo: View {
    var body: some View {
        Group {
            if let image = SnapshotBrandLogoLoader.image {
#if os(macOS)
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
#else
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
#endif
            } else {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.system(size: 27, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        LinearGradient(
                            colors: [.blue, .cyan],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(.white.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: .cyan.opacity(0.24), radius: 10, x: 0, y: 6)
    }
}

private enum SnapshotBrandLogoLoader {
#if os(macOS)
    static let image: NSImage? = {
        let appResourceBundleURL = Bundle.main.resourceURL?
            .appendingPathComponent("MacPortfolioDashboard_MacPortfolioDashboard.bundle")
        let appResourceBundle = appResourceBundleURL.flatMap { Bundle(url: $0) }
        let bundles = [appResourceBundle, PortfolioResources.bundle]

        for bundle in bundles.compactMap({ $0 }) {
            if let url = bundle.url(
                forResource: "app-icon-preview",
                withExtension: "png",
                subdirectory: "Images"
            ) ?? bundle.url(
                forResource: "app-icon-preview",
                withExtension: "png"
            ), let image = NSImage(contentsOf: url) {
                return image
            }
        }
        return nil
    }()
#else
    static let image = UIImage(named: "AppIconPreview")
#endif
}

private struct SnapshotBrandQRCode: View {
    var body: some View {
        Group {
            if let image = SnapshotBrandQRCodeGenerator.image {
#if os(macOS)
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
#else
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
#endif
            } else {
                Image(systemName: "qrcode")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.black)
            }
        }
        .padding(7)
        .background(.white, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(.white.opacity(0.8), lineWidth: 1)
        )
    }
}

private enum SnapshotBrandQRCodeGenerator {
    static let destination = "https://aboutus-longwishine.litepages.dev/"

#if os(macOS)
    static let image: NSImage? = {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(destination.utf8)
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else {
            return nil
        }

        let scale: CGFloat = 6
        let scaledImage = outputImage.transformed(
            by: CGAffineTransform(scaleX: scale, y: scale)
        )
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let cgImage = context.createCGImage(
            scaledImage,
            from: scaledImage.extent
        ) else {
            return nil
        }
        return NSImage(
            cgImage: cgImage,
            size: NSSize(width: cgImage.width, height: cgImage.height)
        )
    }()
#else
    static let image: UIImage? = {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(destination.utf8)
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else {
            return nil
        }

        let scale: CGFloat = 6
        let scaledImage = outputImage.transformed(
            by: CGAffineTransform(scaleX: scale, y: scale)
        )
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let cgImage = context.createCGImage(
            scaledImage,
            from: scaledImage.extent
        ) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }()
#endif
}

private struct SnapshotMeteoconView: View {
    let resourceName: String
    let fallbackSymbolName: String
    let size: CGFloat

    @ViewBuilder
    var body: some View {
#if os(macOS)
        ZStack {
            fallback

            if let image = SnapshotMeteoconImageLoader.image(named: resourceName) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size, height: size)
            }
        }
#else
        ZStack {
            fallback

            if let image = SnapshotMeteoconImageLoader.image(named: resourceName) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size, height: size)
            }
        }
#endif
    }

    private var fallback: some View {
        Image(systemName: fallbackSymbolName)
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(.white.opacity(0.72))
            .font(.system(size: size * 0.62, weight: .semibold))
            .frame(width: size, height: size)
    }
}

private enum SnapshotMeteoconImageLoader {
    private static func resourceBaseName(_ resourceName: String) -> String {
        "\(resourceName)-static"
    }

#if os(macOS)
    static func image(named resourceName: String) -> NSImage? {
        let baseName = resourceBaseName(resourceName)
        let appResourceBundleURL = Bundle.main.resourceURL?
            .appendingPathComponent("MacPortfolioDashboard_MacPortfolioDashboard.bundle")
        let appResourceBundle = appResourceBundleURL.flatMap { Bundle(url: $0) }
        let bundles = [appResourceBundle, PortfolioResources.bundle]

        for bundle in bundles.compactMap({ $0 }) {
            if let url = bundle.url(
                forResource: baseName,
                withExtension: "png",
                subdirectory: "Meteocons"
            ) ?? bundle.url(
                forResource: baseName,
                withExtension: "png"
            ), let image = NSImage(contentsOf: url) {
                return image
            }
        }
        return nil
    }
#else
    static func image(named resourceName: String) -> UIImage? {
        let baseName = resourceBaseName(resourceName)
        guard let url = Bundle.main.url(
            forResource: baseName,
            withExtension: "png",
            subdirectory: "WeatherAssets"
        ) ?? Bundle.main.url(
            forResource: baseName,
            withExtension: "png"
        ) else {
            return nil
        }
        return UIImage(contentsOfFile: url.path)
    }
#endif
}

private struct SnapshotAdvisorAvatar: View {
    let message: AnalysisMessage

    private var avatarIndex: Int {
        let namesCount = 10
        let seed = message.responseGroupID ?? message.id
        let hash = seed.uuidString.unicodeScalars.reduce(0) { partial, scalar in
            (partial &* 31 &+ Int(scalar.value)) % namesCount
        }
        return hash + 1
    }

    var body: some View {
        avatarImage
            .frame(width: 42, height: 42)
            .offset(
                x: correction.width * 42 / 120,
                y: correction.height * 42 / 120
            )
            .frame(width: 42, height: 42)
            .background(.cyan.opacity(0.08), in: Circle())
            .clipShape(Circle())
            .overlay(Circle().stroke(.cyan.opacity(0.24), lineWidth: 1))
    }

    private var correction: CGSize {
        switch avatarIndex {
        case 1: return CGSize(width: -10, height: -7.5)
        case 2: return CGSize(width: -5, height: -7.5)
        case 3: return CGSize(width: 0.5, height: -7.5)
        case 4: return CGSize(width: 5.5, height: -7.5)
        case 5: return CGSize(width: 10.5, height: -7.5)
        case 6: return CGSize(width: -0.5, height: -4)
        case 7: return CGSize(width: 0.5, height: -4)
        case 8: return CGSize(width: 1, height: -4)
        case 9: return CGSize(width: 2, height: -4)
        case 10: return CGSize(width: 3.5, height: -4)
        default: return .zero
        }
    }

    @ViewBuilder
    private var avatarImage: some View {
#if os(macOS)
        if let image = SnapshotAdvisorAvatarImageLoader.image(index: avatarIndex) {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
        } else {
            fallback
        }
#else
        if let image = SnapshotAdvisorAvatarImageLoader.image(index: avatarIndex) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
        } else {
            fallback
        }
#endif
    }

    private var fallback: some View {
        Image(systemName: "person.crop.circle.fill")
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(.cyan.opacity(0.82))
    }
}

private enum SnapshotAdvisorAvatarImageLoader {
#if os(macOS)
    static func image(index: Int) -> NSImage? {
        let resourceName = "advisor-\(max(1, min(10, index)))"
        let appResourceBundleURL = Bundle.main.resourceURL?
            .appendingPathComponent("MacPortfolioDashboard_MacPortfolioDashboard.bundle")
        let appResourceBundle = appResourceBundleURL.flatMap { Bundle(url: $0) }

        for bundle in [appResourceBundle, PortfolioResources.bundle].compactMap({ $0 }) {
            if let url = bundle.url(
                forResource: resourceName,
                withExtension: "png",
                subdirectory: "AdvisorAvatars"
            ) ?? bundle.url(
                forResource: resourceName,
                withExtension: "png"
            ), let image = NSImage(contentsOf: url) {
                return image
            }
        }
        return nil
    }
#else
    static func image(index: Int) -> UIImage? {
        let assetName = String(format: "AdvisorAvatar%02d", max(1, min(10, index)))
        return UIImage(named: assetName)
    }
#endif
}

private struct SnapshotBrandCapsule: View {
    let generatedAt: Date

    var body: some View {
        HStack(spacing: 16) {
            SnapshotBrandLogo()
                .frame(width: 78, height: 78)

            VStack(alignment: .leading, spacing: 7) {
                Text("分享自我的浪理财")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
                Text("你身边的专业理财师")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.cyan.opacity(0.88))
            }
            .frame(width: 170, alignment: .leading)

            VStack(alignment: .leading, spacing: 8) {
                Text("快照时间：\(snapshotBeijingDateTime(generatedAt))（北京时间）")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
                    .minimumScaleFactor(0.86)

                Text("本页面旨在向您传递可视化的盘面动向，不涉及理财建议")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.white.opacity(0.58))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 5) {
                SnapshotBrandQRCode()
                    .frame(width: 78, height: 78)
                Text("扫码了解浪理财")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.62))
            }
            .frame(width: 94)
        }
        .padding(.horizontal, 22)
        .frame(width: 780, height: 144)
        .background(
            .white.opacity(0.055),
            in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(.white.opacity(0.09), lineWidth: 1)
        )
        .frame(
            maxWidth: .infinity,
            maxHeight: GlobalMarketSnapshotExporter.tileHeight,
            alignment: .trailing
        )
    }
}

private struct SnapshotWeatherPanel: View {
    let title: String
    let weather: MarketWeather
    let basisTitle: String
    let colorScheme: MarketColorScheme

    var body: some View {
        let tint = snapshotWeatherTint(weather.tintName, scheme: colorScheme)
        HStack(spacing: 12) {
            VStack(alignment: .trailing, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.46))
                    Text(weather.sampleCount > 0 ? "\(weather.temperature)°" : "--°")
                        .font(.system(size: 36, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                    Text(weather.sampleCount > 0 ? weather.weather : "暂无样本")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(tint)
                }
                Text("\(basisTitle) · \(weather.title)")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.64))
                    .lineLimit(1)
            }

            SnapshotMeteoconView(
                resourceName: weather.animationName,
                fallbackSymbolName: weather.symbolName,
                size: 76
            )
        }
        .padding(.horizontal, 14)
        .background(.white.opacity(0.045), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.09), lineWidth: 1))
    }
}

private struct SnapshotGlobalMap: View {
    let quotes: [GlobalIndexQuote]
    let selectedRegion: String
    let weatherBasis: GlobalWeatherBasis
    let colorScheme: MarketColorScheme

    var body: some View {
        GeometryReader { proxy in
            let viewport = SnapshotMapViewport(region: selectedRegion)
            ZStack {
                SnapshotWorldMap(viewport: viewport)

                ForEach(quotes) { quote in
                    SnapshotMapMarker(
                        quote: quote,
                        showsLabel: selectedRegion.isSnapshotFocusedRegion,
                        colorScheme: colorScheme
                    )
                    .position(
                        markerPosition(
                            for: quote,
                            in: proxy.size,
                            viewport: viewport
                        )
                    )
                }

                if let weather = regionWeather {
                    SnapshotRegionWeatherCapsule(
                        region: selectedRegion == "全部" ? "全球" : selectedRegion,
                        weather: weather,
                        basisTitle: weatherBasis.title,
                        colorScheme: colorScheme
                    )
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }

            }
            .background(.black.opacity(0.26))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(.white.opacity(0.08), lineWidth: 1)
            )
        }
    }

    private var regionWeather: MarketWeather? {
        guard selectedRegion == "全部" || selectedRegion.isSnapshotFocusedRegion else {
            return nil
        }
        let basisQuotes = quotes.filter {
            weatherBasis.includes(marketState: $0.marketState)
        }
        let regionQuotes = selectedRegion == "全部"
            ? basisQuotes
            : basisQuotes.filter { $0.region == selectedRegion }
        return MarketWeatherScoring.global(
            changes: regionQuotes.map(\.changePct),
            region: selectedRegion == "全部" ? "全球" : selectedRegion
        )
    }

    private func markerPosition(
        for quote: GlobalIndexQuote,
        in size: CGSize,
        viewport: SnapshotMapViewport
    ) -> CGPoint {
        let base = viewport.point(
            latitude: quote.latitude,
            longitude: quote.longitude,
            size: size
        )
        let group = quotes.filter {
            abs($0.latitude - quote.latitude) < 0.02
                && abs($0.longitude - quote.longitude) < 0.02
        }
        guard group.count > 1,
              let index = group.firstIndex(where: { $0.id == quote.id }) else {
            return base
        }
        let angle = CGFloat(index) / CGFloat(group.count) * .pi * 2
        let radius = min(34, 14 + CGFloat(group.count) * 3)
        return CGPoint(
            x: base.x + cos(angle) * radius,
            y: base.y + sin(angle) * radius
        )
    }
}

private struct SnapshotWorldMap: View {
    let viewport: SnapshotMapViewport

    var body: some View {
        Canvas { context, size in
            drawGrid(in: &context, size: size)
            drawLand(in: &context, size: size)
            for points in WorldMapData.coastlines {
                context.stroke(
                    path(for: points, size: size),
                    with: .color(Color(white: 0.82).opacity(0.24)),
                    lineWidth: 0.75
                )
            }
        }
    }

    private func drawLand(in context: inout GraphicsContext, size: CGSize) {
        for points in WorldMapData.coastlines {
            context.fill(
                fillPath(for: points, size: size),
                with: .color(Color(white: 0.46).opacity(0.48))
            )
        }
        let dotSize = max(1.8, min(size.width, size.height) / 175)
        for coordinate in WorldMapData.landDots {
            guard let point = viewport.visiblePoint(
                latitude: coordinate.1,
                longitude: coordinate.0,
                size: size
            ) else {
                continue
            }
            let rect = CGRect(
                x: point.x - dotSize / 2,
                y: point.y - dotSize / 2,
                width: dotSize,
                height: dotSize
            )
            context.fill(
                Path(ellipseIn: rect),
                with: .color(Color(white: 0.58).opacity(0.56))
            )
        }
    }

    private func drawGrid(in context: inout GraphicsContext, size: CGSize) {
        var grid = Path()
        for longitude in stride(from: -150.0, through: 150.0, by: 30) {
            grid.move(to: viewport.point(latitude: -55, longitude: longitude, size: size))
            grid.addLine(to: viewport.point(latitude: 75, longitude: longitude, size: size))
        }
        for latitude in stride(from: -45.0, through: 60.0, by: 15) {
            grid.move(to: viewport.point(latitude: latitude, longitude: -175, size: size))
            grid.addLine(to: viewport.point(latitude: latitude, longitude: 175, size: size))
        }
        context.stroke(
            grid,
            with: .color(Color(white: 0.75).opacity(0.12)),
            lineWidth: 0.6
        )
    }

    private func path(for points: [(Double, Double)], size: CGSize) -> Path {
        var path = Path()
        var isDrawing = false
        for coordinate in points {
            guard let point = viewport.visiblePoint(
                latitude: coordinate.1,
                longitude: coordinate.0,
                size: size
            ) else {
                isDrawing = false
                continue
            }
            if isDrawing {
                path.addLine(to: point)
            } else {
                path.move(to: point)
                isDrawing = true
            }
        }
        return path
    }

    private func fillPath(for points: [(Double, Double)], size: CGSize) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: viewport.point(latitude: first.1, longitude: first.0, size: size))
        for coordinate in points.dropFirst() {
            path.addLine(
                to: viewport.point(
                    latitude: coordinate.1,
                    longitude: coordinate.0,
                    size: size
                )
            )
        }
        path.closeSubpath()
        return path
    }
}

private struct SnapshotMapMarker: View {
    let quote: GlobalIndexQuote
    let showsLabel: Bool
    let colorScheme: MarketColorScheme

    var body: some View {
        let tint = snapshotMovementColor(quote, scheme: colorScheme)
        if showsLabel {
            VStack(spacing: 3) {
                Text(quote.name)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .frame(maxWidth: 108)
                Text(snapshotPercent(quote.changePct))
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundStyle(tint)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 7))
            .overlay(alignment: .bottom) {
                markerDot(tint: tint)
                    .offset(y: 13)
            }
        } else {
            markerDot(tint: tint)
        }
    }

    private func markerDot(tint: Color) -> some View {
        ZStack {
            if quote.marketState == "open" {
                Circle()
                    .fill(tint.opacity(0.14))
                    .frame(width: 42, height: 42)
                    .blur(radius: 6)
                Circle()
                    .fill(tint.opacity(0.28))
                    .frame(width: 26, height: 26)
                    .blur(radius: 2.5)
            }
            Circle()
                .fill(tint)
                .frame(width: showsLabel ? 9 : 12, height: showsLabel ? 9 : 12)
                .overlay(Circle().stroke(.white.opacity(0.75), lineWidth: 0.8))
                .shadow(color: tint.opacity(0.65), radius: 7)
        }
    }
}

private struct SnapshotRegionWeatherCapsule: View {
    let region: String
    let weather: MarketWeather
    let basisTitle: String
    let colorScheme: MarketColorScheme

    var body: some View {
        let tint = snapshotWeatherTint(weather.tintName, scheme: colorScheme)
        HStack(spacing: 8) {
            SnapshotMeteoconView(
                resourceName: weather.animationName,
                fallbackSymbolName: weather.symbolName,
                size: 28
            )
            Text(label)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.black.opacity(0.72), in: Capsule())
        .overlay(Capsule().stroke(tint.opacity(0.48), lineWidth: 1))
    }

    private var label: String {
        guard weather.sampleCount > 0 else {
            return "\(region)\(basisTitle)天气：暂无有效样本"
        }
        return "\(region)\(basisTitle)天气：\(weather.temperature)° · \(weather.weather)"
    }
}

private struct SnapshotQuoteGrid: View {
    let quotes: [GlobalIndexQuote]
    let favoriteQuoteCodes: Set<String>
    let colorScheme: MarketColorScheme
    let generatedAt: Date

    private var quoteRowCount: Int {
        max(
            1,
            Int(
                ceil(
                    Double(quotes.count)
                        / Double(GlobalMarketSnapshotExporter.columnCount)
                )
            )
        )
    }

    private var brandSharesLastQuoteRow: Bool {
        !quotes.isEmpty
            && quotes.count % GlobalMarketSnapshotExporter.columnCount == 1
    }

    var body: some View {
        Grid(horizontalSpacing: 14, verticalSpacing: 14) {
            ForEach(0..<quoteRowCount, id: \.self) { row in
                if brandSharesLastQuoteRow && row == quoteRowCount - 1 {
                    GridRow {
                        quoteTile(at: row * GlobalMarketSnapshotExporter.columnCount)

                        SnapshotBrandCapsule(generatedAt: generatedAt)
                            .gridCellColumns(3)
                    }
                } else {
                    GridRow {
                        quoteTile(at: row * GlobalMarketSnapshotExporter.columnCount)
                        quoteTile(at: row * GlobalMarketSnapshotExporter.columnCount + 1)
                        quoteTile(at: row * GlobalMarketSnapshotExporter.columnCount + 2)
                        quoteTile(at: row * GlobalMarketSnapshotExporter.columnCount + 3)
                    }
                }
            }

            if !brandSharesLastQuoteRow {
                GridRow {
                    Color.clear
                        .frame(maxWidth: .infinity)
                        .frame(height: GlobalMarketSnapshotExporter.tileHeight)

                    SnapshotBrandCapsule(generatedAt: generatedAt)
                        .gridCellColumns(3)
                }
            }
        }
    }

    @ViewBuilder
    private func quoteTile(at index: Int) -> some View {
        if quotes.indices.contains(index) {
            SnapshotIndexTile(
                quote: quotes[index],
                isFavorite: favoriteQuoteCodes.contains(quotes[index].quoteCode),
                colorScheme: colorScheme
            )
        } else {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: GlobalMarketSnapshotExporter.tileHeight)
        }
    }
}

private struct SnapshotIndexTile: View {
    let quote: GlobalIndexQuote
    let isFavorite: Bool
    let colorScheme: MarketColorScheme

    var body: some View {
        let tint = snapshotMovementColor(quote, scheme: colorScheme)
        ZStack(alignment: .bottomTrailing) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text(quote.name)
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.68)
                    Spacer(minLength: 4)
                    Text(quote.country)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.50))
                        .lineLimit(1)
                }

                Text(GlobalMarketSnapshotExporter.formattedIndexValue(quote.price))
                    .font(.system(size: 38, weight: .semibold, design: .monospaced))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.62)

                HStack(spacing: 8) {
                    Text(snapshotSigned(quote.change))
                        .font(.system(size: 18, weight: .regular, design: .monospaced))
                    Text(snapshotPercent(quote.changePct))
                        .font(.system(size: 18, weight: .medium, design: .monospaced))
                }
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)

                Spacer(minLength: 0)

                Text("\(snapshotDisplaySource(quote.source)) · \(quote.location) · \(quote.stateTitle)")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(.white.opacity(0.52))
                    .lineLimit(1)
                    .padding(.trailing, 22)
            }

            Image(systemName: isFavorite ? "star.fill" : "star")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(
                    isFavorite
                        ? Color(red: 0.26, green: 0.78, blue: 1.00)
                        : Color.white.opacity(0.30)
                )
                .padding(.bottom, 1)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .frame(
            minHeight: GlobalMarketSnapshotExporter.tileHeight,
            maxHeight: GlobalMarketSnapshotExporter.tileHeight
        )
        .snapshotCard()
    }
}

private struct SnapshotMapViewport {
    static let minLatitude = -55.0
    static let maxLatitude = 75.0

    let region: String

    private var focus: (longitude: Double, latitude: Double, zoom: CGFloat) {
        switch region {
        case "美洲": return (-82, 24, 1.8)
        case "欧洲": return (10, 48, 4.2)
        case "亚洲": return (105, 24, 2.25)
        case "大洋洲": return (138, -25, 3.3)
        default: return (12, 17, 1.08)
        }
    }

    private static let worldAspectRatio = CGFloat(360.0 / (maxLatitude - minLatitude))

    func point(latitude: Double, longitude: Double, size: CGSize) -> CGPoint {
        let clampedLatitude = min(max(latitude, Self.minLatitude), Self.maxLatitude)
        let mapSize = fixedAspectMapSize(for: size)
        let worldX = (longitude + 180) / 360
        let worldY = (Self.maxLatitude - clampedLatitude) / (Self.maxLatitude - Self.minLatitude)
        let centerX = (focus.longitude + 180) / 360
        let centerY = (Self.maxLatitude - focus.latitude) / (Self.maxLatitude - Self.minLatitude)
        return CGPoint(
            x: (worldX - centerX) * Double(mapSize.width) * Double(focus.zoom)
                + Double(size.width) / 2,
            y: (worldY - centerY) * Double(mapSize.height) * Double(focus.zoom)
                + Double(size.height) / 2
        )
    }

    func visiblePoint(latitude: Double, longitude: Double, size: CGSize) -> CGPoint? {
        guard latitude >= Self.minLatitude, latitude <= Self.maxLatitude else {
            return nil
        }
        return point(latitude: latitude, longitude: longitude, size: size)
    }

    private func fixedAspectMapSize(for size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return size }
        let widthFromHeight = size.height * Self.worldAspectRatio
        if widthFromHeight >= size.width {
            return CGSize(width: widthFromHeight, height: size.height)
        }
        return CGSize(width: size.width, height: size.width / Self.worldAspectRatio)
    }
}

private struct SnapshotSpaceBackground: View {
    var body: some View {
        LinearGradient(
            colors: [
                Color(red: 0.025, green: 0.025, blue: 0.055),
                Color(red: 0.045, green: 0.045, blue: 0.095),
                Color(red: 0.018, green: 0.018, blue: 0.040)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay(alignment: .topLeading) {
            Circle()
                .fill(.cyan.opacity(0.13))
                .frame(width: 330, height: 330)
                .blur(radius: 82)
                .offset(x: -120, y: -140)
        }
        .overlay(alignment: .topTrailing) {
            Circle()
                .fill(.purple.opacity(0.12))
                .frame(width: 310, height: 310)
                .blur(radius: 88)
                .offset(x: 110, y: -110)
        }
    }
}

private extension View {
    func snapshotCard() -> some View {
        background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(.white.opacity(0.09), lineWidth: 1)
            )
    }
}

private extension String {
    var isSnapshotFocusedRegion: Bool {
        self == "美洲" || self == "欧洲" || self == "亚洲" || self == "大洋洲"
    }
}

private func snapshotMovementColor(
    _ quote: GlobalIndexQuote,
    scheme: MarketColorScheme
) -> Color {
    let magnitude = abs(quote.changePct)
    if quote.changePct > 0 {
        if scheme == .chinese {
            if magnitude < 1 { return Color(red: 1.00, green: 0.48, blue: 0.48) }
            if magnitude < 2 { return .red }
            return Color(red: 0.74, green: 0.05, blue: 0.12)
        }
        if magnitude < 1 { return Color(red: 0.48, green: 0.90, blue: 0.64) }
        if magnitude < 2 { return .green }
        return Color(red: 0.00, green: 0.66, blue: 0.24)
    }
    if quote.changePct < 0 {
        if scheme == .chinese {
            if magnitude < 1 { return Color(red: 0.48, green: 0.90, blue: 0.64) }
            if magnitude < 2 { return .green }
            return Color(red: 0.00, green: 0.66, blue: 0.24)
        }
        if magnitude < 1 { return Color(red: 1.00, green: 0.48, blue: 0.48) }
        if magnitude < 2 { return .red }
        return Color(red: 0.74, green: 0.05, blue: 0.12)
    }
    return .white.opacity(0.62)
}

private func snapshotWeatherTint(
    _ tintName: String,
    scheme: MarketColorScheme
) -> Color {
    switch tintName {
    case "red":
        return scheme == .american ? .red : .green
    case "green":
        return scheme == .american ? .green : .red
    case "blue":
        return .cyan
    case "orange":
        return .orange
    default:
        return .gray
    }
}

private func snapshotDisplaySource(_ source: String) -> String {
    source.hasPrefix("腾讯") ? String(source.dropFirst(2)) : source
}

private func snapshotSigned(_ value: Double) -> String {
    "\(value >= 0 ? "+" : "")\(String(format: "%.2f", value))"
}

private func snapshotPercent(_ value: Double) -> String {
    "\(value >= 0 ? "+" : "")\(String(format: "%.2f", value))%"
}

private func snapshotBeijingDateTime(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
    formatter.dateFormat = "M月d日 HH:mm"
    return formatter.string(from: date)
}

private func snapshotTime(_ date: Date?) -> String {
    guard let date else { return "等待刷新" }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.dateFormat = "HH:mm:ss"
    return formatter.string(from: date)
}

struct PortfolioWeatherSnapshotPayload {
    let holdingsWeather: MarketWeather
    let marketWeather: MarketWeather
    let relativePerformance: WeatherRelativePerformance
    let colorScheme: MarketColorScheme
    let generatedAt: Date
}

enum PortfolioWeatherSnapshotExportError: LocalizedError {
    case noSamples
    case destinationUnavailable
    case renderingFailed
    case pngEncodingFailed
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .noSamples:
            return "当前没有足够的持仓与市场行情样本，暂时无法生成分享图。"
        case .destinationUnavailable:
            return "无法访问分享图保存目录。"
        case .renderingFailed:
            return "持仓天气分享图渲染失败。"
        case .pngEncodingFailed:
            return "持仓天气分享图无法编码为 PNG 图片。"
        case .writeFailed(let message):
            return "分享图写入失败：\(message)"
        }
    }
}

@MainActor
enum PortfolioWeatherSnapshotExporter {
    static let canvasWidth: CGFloat = 1_080
    static let canvasHeight: CGFloat = 1_920
    static let renderScale: CGFloat = 1

    static var hasBundledBrandLogo: Bool {
        SnapshotBrandLogoLoader.image != nil
    }

    static var hasBrandQRCode: Bool {
        SnapshotBrandQRCodeGenerator.image != nil
    }

    static func hasBundledMeteocon(named resourceName: String) -> Bool {
        SnapshotMeteoconImageLoader.image(named: resourceName) != nil
    }

    static func export(
        _ payload: PortfolioWeatherSnapshotPayload,
        destinationDirectory: URL? = nil
    ) throws -> URL {
        guard payload.holdingsWeather.sampleCount > 0,
              payload.marketWeather.sampleCount > 0 else {
            throw PortfolioWeatherSnapshotExportError.noSamples
        }

        let directory: URL
        if let destinationDirectory {
            directory = destinationDirectory
        } else {
#if os(macOS)
            guard let desktop = FileManager.default.urls(
                for: .desktopDirectory,
                in: .userDomainMask
            ).first else {
                throw PortfolioWeatherSnapshotExportError.destinationUnavailable
            }
            directory = desktop
#else
            directory = FileManager.default.temporaryDirectory
#endif
        }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(
            atPath: directory.path,
            isDirectory: &isDirectory
        ), isDirectory.boolValue else {
            throw PortfolioWeatherSnapshotExportError.destinationUnavailable
        }

        let data = try pngData(for: payload)
        let destination = uniqueDestinationURL(for: payload, in: directory)
        do {
            try data.write(to: destination, options: .atomic)
        } catch {
            throw PortfolioWeatherSnapshotExportError.writeFailed(
                error.localizedDescription
            )
        }
        return destination
    }

    static func pngData(for payload: PortfolioWeatherSnapshotPayload) throws -> Data {
        guard payload.holdingsWeather.sampleCount > 0,
              payload.marketWeather.sampleCount > 0 else {
            throw PortfolioWeatherSnapshotExportError.noSamples
        }

        let content = PortfolioWeatherSnapshotView(payload: payload)
            .frame(width: canvasWidth, height: canvasHeight)
            .environment(\.colorScheme, .dark)

        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(
            width: canvasWidth,
            height: canvasHeight
        )
        renderer.scale = renderScale

#if os(macOS)
        guard let image = renderer.nsImage,
              let cgImage = image.cgImage(
                forProposedRect: nil,
                context: nil,
                hints: nil
              ) else {
            throw PortfolioWeatherSnapshotExportError.renderingFailed
        }

        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        guard let data = bitmap.representation(
            using: .png,
            properties: [.compressionFactor: 1]
        ) else {
            throw PortfolioWeatherSnapshotExportError.pngEncodingFailed
        }
        return data
#else
        guard let image = renderer.uiImage else {
            throw PortfolioWeatherSnapshotExportError.renderingFailed
        }
        guard let data = image.pngData() else {
            throw PortfolioWeatherSnapshotExportError.pngEncodingFailed
        }
        return data
#endif
    }

    static func uniqueDestinationURL(
        for payload: PortfolioWeatherSnapshotPayload,
        in directory: URL
    ) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "M月d日持仓天气快照(HH:mm)"
        let baseName = formatter.string(from: payload.generatedAt)
        var candidate = directory
            .appendingPathComponent(baseName)
            .appendingPathExtension("png")
        var suffix = 2

        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory
                .appendingPathComponent("\(baseName)_\(suffix)")
                .appendingPathExtension("png")
            suffix += 1
        }
        return candidate
    }
}

struct PortfolioWeatherSnapshotShareButton: View {
    let holdingsWeather: MarketWeather
    let marketWeather: MarketWeather
    let relativePerformance: WeatherRelativePerformance
    let colorScheme: MarketColorScheme

    @State private var isExporting = false
    @State private var exportError: String?
    @State private var hasCopied = false
#if os(macOS)
    @State private var showsCopyConfirmation = false
#else
    @State private var shareItem: PortfolioWeatherSnapshotShareItem?
#endif

    @ViewBuilder
    var body: some View {
#if os(macOS)
        shareButton
            .help(macHelpText)
            .popover(isPresented: $showsCopyConfirmation, arrowEdge: .bottom) { ShareCopyConfirmationPopover() }
            .alert(
                "无法生成分享图",
                isPresented: errorBinding
            ) {
                Button("好", role: .cancel) {
                    exportError = nil
                }
            } message: {
                Text(exportError ?? "请稍后重试。")
            }
#else
        shareButton
            .sheet(item: $shareItem) { item in
                PortfolioWeatherSnapshotActivityView(items: [item.url])
            }
            .alert(
                "无法生成分享图",
                isPresented: errorBinding
            ) {
                Button("好", role: .cancel) {
                    exportError = nil
                }
            } message: {
                Text(exportError ?? "请稍后重试。")
            }
#endif
    }

    private var shareButton: some View {
        Button(action: exportSnapshot) {
            HStack(spacing: 4) {
                if isExporting {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.cyan)
                } else {
                    Image(systemName: buttonIconName)
                        .font(.system(size: 9, weight: .semibold))
                }

                Text(buttonTitle)
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(.cyan.opacity(0.82))
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(.cyan.opacity(0.075), in: Capsule())
            .overlay(Capsule().stroke(.cyan.opacity(0.16), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isExporting)
        .accessibilityLabel(
            isExporting ? "正在生成分享图" : "分享持仓与市场天气快照"
        )
    }

    private var buttonTitle: String {
        if isExporting { return "生成中" }
#if os(macOS)
        return hasCopied ? "已复制" : "分享"
#else
        return "分享"
#endif
    }

    private var buttonIconName: String {
#if os(macOS)
        return hasCopied ? "checkmark" : "square.and.arrow.up"
#else
        return "square.and.arrow.up"
#endif
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { exportError != nil },
            set: { if !$0 { exportError = nil } }
        )
    }

#if os(macOS)
    private var macHelpText: String {
        return hasCopied ? "已复制图片，按 ⌘V 粘贴分享" : "复制持仓与市场天气分享图到剪贴板"
    }
#endif

    @MainActor
    private func exportSnapshot() {
        guard !isExporting else { return }

        let payload = PortfolioWeatherSnapshotPayload(
            holdingsWeather: holdingsWeather,
            marketWeather: marketWeather,
            relativePerformance: relativePerformance,
            colorScheme: colorScheme,
            generatedAt: Date()
        )

        isExporting = true
        exportError = nil
#if os(macOS)
        hasCopied = false
#endif

        Task { @MainActor in
            await Task.yield()
            defer { isExporting = false }
            do {
#if os(macOS)
                try ShareClipboard.copyPNG(PortfolioWeatherSnapshotExporter.pngData(for: payload))
                hasCopied = true
                showsCopyConfirmation = true
#else
                let url = try PortfolioWeatherSnapshotExporter.export(
                    payload,
                    destinationDirectory: FileManager.default.temporaryDirectory
                )
                shareItem = PortfolioWeatherSnapshotShareItem(url: url)
#endif
            } catch {
                exportError = error.localizedDescription
            }
        }
    }
}

#if !os(macOS)
private struct PortfolioWeatherSnapshotShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct PortfolioWeatherSnapshotActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(
            activityItems: items,
            applicationActivities: nil
        )
    }

    func updateUIViewController(
        _ uiViewController: UIActivityViewController,
        context: Context
    ) {}
}
#endif

private struct PortfolioWeatherSnapshotView: View {
    let payload: PortfolioWeatherSnapshotPayload

    var body: some View {
        ZStack {
            SnapshotSpaceBackground()

            VStack(spacing: 0) {
                header
                    .frame(height: 280)

                Color.clear.frame(height: 48)
                sectionTitle("我的持仓气温及天气")

                Color.clear.frame(height: 26)
                metricRow(
                    weather: payload.holdingsWeather,
                    returnTitle: "我的加权涨跌",
                    returnBasis: "按持仓当前市值加权"
                )
                .frame(height: 480)

                Color.clear.frame(height: 42)
                relativePerformanceCapsule
                    .frame(height: 82)

                Color.clear.frame(height: 42)
                sectionTitle("市场气温及天气")

                Color.clear.frame(height: 26)
                metricRow(
                    weather: payload.marketWeather,
                    returnTitle: "市场指数均值",
                    returnBasis: "当前指数样本等权"
                )
                .frame(height: 480)

                Spacer(minLength: 42)

                PortfolioWeatherSnapshotBrandFooter(
                    generatedAt: payload.generatedAt
                )
                .frame(height: 154)
            }
            .padding(.horizontal, 48)
            .padding(.top, 48)
            .padding(.bottom, 42)
        }
        .frame(
            width: PortfolioWeatherSnapshotExporter.canvasWidth,
            height: PortfolioWeatherSnapshotExporter.canvasHeight
        )
        .clipped()
    }

    private var header: some View {
        VStack(spacing: 20) {
            HStack(spacing: 14) {
                SnapshotBrandLogo()
                    .frame(width: 68, height: 68)

                Text("浪理财")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.white)
            }

            VStack(spacing: 10) {
                Text("我的持仓天气快照")
                    .font(.system(size: 58, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: .white.opacity(0.14), radius: 10, y: 4)

                Text("持仓表现 vs 市场表现")
                    .font(.system(size: 25, weight: .semibold))
                    .foregroundStyle(.cyan.opacity(0.88))
                    .shadow(color: .cyan.opacity(0.22), radius: 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sectionTitle(_ title: String) -> some View {
        HStack(spacing: 18) {
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [.clear, .cyan.opacity(0.78)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 2)

            Text(title)
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(.cyan.opacity(0.92))
                .lineLimit(1)
                .shadow(color: .cyan.opacity(0.24), radius: 8)

            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [.cyan.opacity(0.78), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 2)
        }
        .frame(height: 42)
    }

    private func metricRow(
        weather: MarketWeather,
        returnTitle: String,
        returnBasis: String
    ) -> some View {
        HStack(spacing: 24) {
            PortfolioSnapshotWeatherMetricCard(
                weather: weather,
                colorScheme: payload.colorScheme
            )

            PortfolioSnapshotReturnMetricCard(
                title: returnTitle,
                value: weather.averageChangePct,
                basis: returnBasis,
                colorScheme: payload.colorScheme
            )
        }
    }

    private var relativePerformanceCapsule: some View {
        let appearance = PortfolioSnapshotRelativePerformanceAppearance(
            performance: payload.relativePerformance
        )
        return HStack(spacing: 13) {
            Image(systemName: appearance.iconName)
                .font(.system(size: 24, weight: .bold))
            Text(appearance.label)
                .font(.system(size: 28, weight: .bold, design: .rounded))
        }
        .foregroundStyle(appearance.tint)
        .padding(.horizontal, 32)
        .frame(height: 76)
        .background(
            LinearGradient(
                colors: [
                    appearance.tint.opacity(0.18),
                    Color(red: 0.12, green: 0.09, blue: 0.025).opacity(0.92),
                    appearance.tint.opacity(0.11)
                ],
                startPoint: .leading,
                endPoint: .trailing
            ),
            in: Capsule()
        )
        .overlay(Capsule().stroke(appearance.tint.opacity(0.58), lineWidth: 2))
        .overlay(Capsule().inset(by: 5).stroke(appearance.tint.opacity(0.16), lineWidth: 1))
        .shadow(color: appearance.tint.opacity(0.30), radius: 24)
    }
}

private struct PortfolioSnapshotWeatherMetricCard: View {
    let weather: MarketWeather
    let colorScheme: MarketColorScheme

    var body: some View {
        let tint = snapshotWeatherTint(weather.tintName, scheme: colorScheme)
        VStack(spacing: 22) {
            Spacer(minLength: 0)

            HStack(alignment: .center, spacing: 18) {
                SnapshotMeteoconView(
                    resourceName: weather.animationName,
                    fallbackSymbolName: weather.symbolName,
                    size: 178
                )
                .shadow(color: tint.opacity(0.24), radius: 24)

                VStack(alignment: .leading, spacing: 5) {
                    Text("\(weather.temperature)°")
                        .font(.system(size: 96, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .monospacedDigit()
                    Text(weather.weather)
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(tint)
                }
            }

            Spacer(minLength: 0)

            Text(weather.title)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 26)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RadialGradient(
                colors: [tint.opacity(0.19), .clear],
                center: .center,
                startRadius: 24,
                endRadius: 230
            )
        )
        .portfolioSnapshotMetricCard(tint: .cyan)
    }
}

private struct PortfolioSnapshotReturnMetricCard: View {
    let title: String
    let value: Double
    let basis: String
    let colorScheme: MarketColorScheme

    var body: some View {
        let tint = portfolioSnapshotMovementColor(value, scheme: colorScheme)
        VStack(spacing: 22) {
            Text(title)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white.opacity(0.72))

            Spacer(minLength: 0)

            Image(systemName: movementIconName)
                .font(.system(size: 58, weight: .bold))
                .foregroundStyle(tint.opacity(0.72))

            Text(snapshotPercent(value))
                .font(.system(size: 80, weight: .heavy, design: .rounded))
                .foregroundStyle(tint)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.72)

            Spacer(minLength: 0)

            Text(basis)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white.opacity(0.54))
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 26)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RadialGradient(
                colors: [tint.opacity(0.18), .clear],
                center: .center,
                startRadius: 30,
                endRadius: 240
            )
        )
        .portfolioSnapshotMetricCard(tint: .cyan)
    }

    private var movementIconName: String {
        if value > 0 { return "arrow.up.right" }
        if value < 0 { return "arrow.down.right" }
        return "equal"
    }
}

private struct PortfolioSnapshotRelativePerformanceAppearance {
    let performance: WeatherRelativePerformance

    var difference: Double {
        switch performance {
        case .ahead(let value), .behind(let value), .close(let value):
            return value
        }
    }

    var iconName: String {
        switch performance {
        case .ahead: return "trophy.fill"
        case .behind: return "arrow.down.right"
        case .close: return "equal"
        }
    }

    var label: String {
        let magnitude = String(format: "%.2f", abs(difference))
        switch performance {
        case .ahead:
            return "跑赢市场 +\(magnitude) 个百分点"
        case .behind:
            return "暂未跑赢 \(magnitude) 个百分点"
        case .close:
            return "与市场接近 · 相差 \(magnitude) 个百分点"
        }
    }

    var tint: Color {
        switch performance {
        case .ahead: return .yellow.opacity(0.90)
        case .behind: return .white.opacity(0.58)
        case .close: return .cyan.opacity(0.78)
        }
    }
}

private struct PortfolioWeatherSnapshotBrandFooter: View {
    let generatedAt: Date

    var body: some View {
        HStack(spacing: 16) {
            SnapshotBrandLogo()
                .frame(width: 78, height: 78)

            VStack(alignment: .leading, spacing: 7) {
                Text("分享自我的浪理财")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
                Text("你身边的专业理财师")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.cyan.opacity(0.88))
            }
            .frame(width: 194, alignment: .leading)

            VStack(alignment: .leading, spacing: 8) {
                Text("快照时间：\(snapshotBeijingDateTime(generatedAt))（北京时间）")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)

                Text("本页面旨在向您传递可视化的盘面动向，不涉及理财建议")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.white.opacity(0.58))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 5) {
                SnapshotBrandQRCode()
                    .frame(width: 78, height: 78)
                Text("扫码了解浪理财")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.62))
            }
            .frame(width: 94)
        }
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            .white.opacity(0.055),
            in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(.white.opacity(0.09), lineWidth: 1)
        )
        .shadow(color: .cyan.opacity(0.08), radius: 16)
    }
}

private struct PortfolioSnapshotBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.006, green: 0.026, blue: 0.062),
                    Color(red: 0.008, green: 0.044, blue: 0.092),
                    Color(red: 0.012, green: 0.022, blue: 0.058),
                    Color(red: 0.004, green: 0.010, blue: 0.028)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            GeometryReader { proxy in
                Path { path in
                    let horizontalStep = proxy.size.height / 16
                    let verticalStep = proxy.size.width / 12
                    for row in 0...16 {
                        let y = CGFloat(row) * horizontalStep
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: proxy.size.width, y: y))
                    }
                    for column in 0...12 {
                        let x = CGFloat(column) * verticalStep
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: proxy.size.height))
                    }
                }
                .stroke(.cyan.opacity(0.045), lineWidth: 1)

                Canvas { context, size in
                    for index in 0..<34 {
                        let x = CGFloat((index * 83 + 47) % 997) / 997 * size.width
                        let y = CGFloat((index * 137 + 61) % 1811) / 1811 * size.height
                        let diameter: CGFloat = index.isMultiple(of: 5) ? 3.2 : 1.8
                        context.fill(
                            Path(
                                ellipseIn: CGRect(
                                    x: x,
                                    y: y,
                                    width: diameter,
                                    height: diameter
                                )
                            ),
                            with: .color(.cyan.opacity(index.isMultiple(of: 5) ? 0.42 : 0.22))
                        )
                    }
                }
            }

            Circle()
                .fill(.cyan.opacity(0.12))
                .frame(width: 430, height: 430)
                .blur(radius: 108)
                .offset(x: -350, y: -680)

            Circle()
                .fill(.blue.opacity(0.13))
                .frame(width: 520, height: 520)
                .blur(radius: 125)
                .offset(x: 360, y: 480)
        }
    }
}

private extension View {
    func portfolioSnapshotMetricCard(tint: Color) -> some View {
        background(
            LinearGradient(
                colors: [
                    Color(red: 0.055, green: 0.12, blue: 0.20).opacity(0.92),
                    Color(red: 0.018, green: 0.045, blue: 0.085).opacity(0.96)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 28, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [
                            tint.opacity(0.72),
                            .blue.opacity(0.34),
                            tint.opacity(0.56)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 2
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 23, style: .continuous)
                .inset(by: 6)
                .stroke(.white.opacity(0.055), lineWidth: 1)
        )
        .shadow(color: tint.opacity(0.20), radius: 22)
    }
}

private func portfolioSnapshotMovementColor(
    _ value: Double,
    scheme: MarketColorScheme
) -> Color {
    if value > 0 {
        return scheme == .chinese ? .red : .green
    }
    if value < 0 {
        return scheme == .chinese ? .green : .red
    }
    return .white.opacity(0.62)
}

// MARK: - Advisor content exports

struct AssetTrendShareTick {
    let position: Double
    let timestamp: Date
}

struct AssetTrendSharePlotLayout {
    let normalizedPositions: [Double]
    let ticks: [AssetTrendShareTick]
    let segmentIDs: [Int]
    let timeZoneIdentifier: String
}

struct AdvisorContentSnapshotPayload {
    enum Kind {
        case conversation(messages: [AnalysisMessage], customerName: String)
        case newsGuide(guide: AINewsGuide?, corpusCount: Int)
        case newsImpact(score: NewsImpactScore?, colorScheme: MarketColorScheme)
        case assetTrend(
            candles: [AssetTrendCandle],
            interval: AssetTrendInterval,
            chartStyle: AssetTrendChartStyle,
            subtitle: String,
            currency: Currency,
            colorScheme: MarketColorScheme,
            cost: Double?,
            showsAmounts: Bool = true,
            layout: AssetTrendSharePlotLayout? = nil
        )
    }

    let kind: Kind
    let generatedAt: Date

    init(kind: Kind, generatedAt: Date = Date()) {
        self.kind = kind
        self.generatedAt = generatedAt
    }

    var title: String {
        switch kind {
        case .conversation: return "理财师对话"
        case .newsGuide: return "理财师新闻导读"
        case .newsImpact: return "消息面评分快照"
        case .assetTrend: return "总资产走势"
        }
    }

    var subtitle: String {
        switch kind {
        case .conversation: return "我的理财师 Bot · 今日对话"
        case .newsGuide: return "AI 理财师 · 持仓相关新闻摘要"
        case .newsImpact: return "持仓相关事件 · 48 小时本地证据池"
        case let .assetTrend(_, _, _, subtitle, currency, _, _, showsAmounts, _):
            return showsAmounts ? "\(currency.rawValue) · \(subtitle)" : subtitle
        }
    }

    var isAvailable: Bool {
        switch kind {
        case let .conversation(messages, _):
            return !messages.isEmpty
        case let .newsGuide(guide, _):
            return guide != nil
        case let .newsImpact(score, _):
            return score != nil
        case let .assetTrend(candles, _, _, _, _, _, _, _, _):
            return !candles.isEmpty
        }
    }

    func refreshed(at date: Date = Date()) -> Self {
        Self(kind: kind, generatedAt: date)
    }
}

enum AdvisorContentSnapshotExportError: LocalizedError, Equatable {
    case noContent
    case destinationUnavailable
    case renderingFailed
    case pngEncodingFailed
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .noContent:
            return "当前没有可导出的内容。"
        case .destinationUnavailable:
            return "无法访问分享图保存目录。"
        case .renderingFailed:
            return "分析内容分享图渲染失败。"
        case .pngEncodingFailed:
            return "分析内容分享图无法编码为 PNG 图片。"
        case let .writeFailed(message):
            return "分享图写入失败：\(message)"
        }
    }
}

@MainActor
enum AdvisorContentSnapshotExporter {
    static let canvasWidth: CGFloat = 1_080
    static let canvasHeight: CGFloat = 1_920
    static let renderScale: CGFloat = 1

    static var hasBundledBrandLogo: Bool {
        SnapshotBrandLogoLoader.image != nil
    }

    static var hasBrandQRCode: Bool {
        SnapshotBrandQRCodeGenerator.image != nil
    }

    static var hasBundledAdvisorAvatar: Bool {
        SnapshotAdvisorAvatarImageLoader.image(index: 1) != nil
    }

    static func export(
        _ payload: AdvisorContentSnapshotPayload,
        destinationDirectory: URL? = nil
    ) throws -> URL {
        guard payload.isAvailable else {
            throw AdvisorContentSnapshotExportError.noContent
        }

        let directory: URL
        if let destinationDirectory {
            directory = destinationDirectory
        } else {
#if os(macOS)
            guard let desktop = FileManager.default.urls(
                for: .desktopDirectory,
                in: .userDomainMask
            ).first else {
                throw AdvisorContentSnapshotExportError.destinationUnavailable
            }
            directory = desktop
#else
            directory = FileManager.default.temporaryDirectory
#endif
        }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(
            atPath: directory.path,
            isDirectory: &isDirectory
        ), isDirectory.boolValue else {
            throw AdvisorContentSnapshotExportError.destinationUnavailable
        }

        let data = try pngData(for: payload)
        let destination = uniqueDestinationURL(for: payload, in: directory)
        do {
            try data.write(to: destination, options: .atomic)
        } catch {
            throw AdvisorContentSnapshotExportError.writeFailed(error.localizedDescription)
        }
        return destination
    }

    static func pngData(for payload: AdvisorContentSnapshotPayload) throws -> Data {
        guard payload.isAvailable else {
            throw AdvisorContentSnapshotExportError.noContent
        }

        let content = AdvisorContentSnapshotView(payload: payload)
            .frame(width: canvasWidth, alignment: .top)
            .environment(\.colorScheme, .dark)

        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(width: canvasWidth, height: nil)
        renderer.scale = renderScale

#if os(macOS)
        guard let image = renderer.nsImage,
              let cgImage = image.cgImage(
                  forProposedRect: nil,
                  context: nil,
                  hints: nil
              ) else {
            throw AdvisorContentSnapshotExportError.renderingFailed
        }

        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        guard let data = bitmap.representation(
            using: .png,
            properties: [.compressionFactor: 1]
        ) else {
            throw AdvisorContentSnapshotExportError.pngEncodingFailed
        }
        return data
#else
        guard let image = renderer.uiImage,
              let data = image.pngData() else {
            throw AdvisorContentSnapshotExportError.pngEncodingFailed
        }
        return data
#endif
    }

    static func uniqueDestinationURL(
        for payload: AdvisorContentSnapshotPayload,
        in directory: URL
    ) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "M月d日\(payload.title)(HH:mm)"

        let baseName = formatter.string(from: payload.generatedAt)
        var candidate = directory
            .appendingPathComponent(baseName)
            .appendingPathExtension("png")
        var suffix = 2

        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory
                .appendingPathComponent("\(baseName)_\(suffix)")
                .appendingPathExtension("png")
            suffix += 1
        }
        return candidate
    }
}

private struct AdvisorContentSnapshotView: View {
    let payload: AdvisorContentSnapshotPayload

    var body: some View {
        ZStack {
            SnapshotSpaceBackground()

            VStack(alignment: .leading, spacing: 0) {
                snapshotHeader

                Color.clear.frame(height: 18)

                content

                Color.clear.frame(height: 18)

                SnapshotBrandCapsule(generatedAt: payload.generatedAt)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .padding(.horizontal, 36)
            .padding(.top, 36)
            .padding(.bottom, 36)
        }
        .frame(width: AdvisorContentSnapshotExporter.canvasWidth, alignment: .top)
    }

    private var snapshotHeader: some View {
        HStack(spacing: 14) {
            SnapshotBrandLogo()
                .frame(width: 72, height: 72)

            VStack(alignment: .leading, spacing: 4) {
                Text("浪理财")
                    .font(.system(size: 27, weight: .bold))
                    .foregroundStyle(.white)
                Text("你身边的专业理财师")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.cyan.opacity(0.88))
            }

            Spacer(minLength: 12)

            VStack(alignment: .trailing, spacing: 5) {
                Text(payload.title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white.opacity(0.90))
                Text(snapshotBeijingDateTime(payload.generatedAt) + "（北京时间）")
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.52))
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch payload.kind {
        case let .conversation(messages, customerName):
            conversationContent(messages: messages, customerName: customerName)
        case let .newsGuide(guide, corpusCount):
            newsGuideContent(guide: guide, corpusCount: corpusCount)
        case let .newsImpact(score, colorScheme):
            newsImpactContent(score: score, colorScheme: colorScheme)
        case let .assetTrend(candles, interval, chartStyle, subtitle, currency, colorScheme, cost, showsAmounts, layout):
            assetTrendContent(
                candles: candles,
                interval: interval,
                chartStyle: chartStyle,
                subtitle: subtitle,
                currency: currency,
                colorScheme: colorScheme,
                cost: cost,
                showsAmounts: showsAmounts,
                layout: layout
            )
        }
    }

    private func sectionHeader(
        title: String,
        subtitle: String,
        titleColor: Color = Color.cyan.opacity(0.92)
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 27, weight: .bold))
                .foregroundStyle(titleColor)
            Text(subtitle)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.52))
        }
        .padding(.bottom, 13)
    }

    private func conversationContent(
        messages: [AnalysisMessage],
        customerName: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(title: "今日对话", subtitle: "\(customerName) 与理财师的当前会话")

            if messages.isEmpty {
                snapshotEmptyCard("今天还没有对话记录。")
            } else {
                ForEach(Array(messages.suffix(8))) { message in
                    conversationBubble(message)
                }
            }
        }
    }

    private func conversationBubble(_ message: AnalysisMessage) -> some View {
        let isUser = message.role == .user
        let text = advisorSnapshotPlainText(message.text)

        return HStack(alignment: .top, spacing: 10) {
            if !isUser {
                SnapshotAdvisorAvatar(message: message)
            } else {
                Spacer(minLength: 48)
            }

            VStack(alignment: isUser ? .trailing : .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Text(isUser ? "我" : "理财师")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(isUser ? .white.opacity(0.72) : .cyan.opacity(0.92))
                    Text(message.time.formatted(.dateTime.hour().minute()))
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.38))
                }

                Text(text)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white.opacity(0.86))
                    .lineSpacing(3)
                    .lineLimit(8)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            // Match the live analysis bubble proportions. A short user message
            // still keeps the full-width strip instead of collapsing to its text.
            .frame(width: isUser ? 735 : 840, alignment: isUser ? .trailing : .leading)
            .background(
                isUser ? Color.cyan.opacity(0.12) : Color.white.opacity(0.055),
                in: RoundedRectangle(cornerRadius: 15, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(isUser ? Color.cyan.opacity(0.26) : Color.white.opacity(0.10), lineWidth: 1)
            )
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
    }

    private func newsGuideContent(
        guide: AINewsGuide?,
        corpusCount: Int
    ) -> some View {
        let text = guide?.text ?? "暂无理财师新闻导读。生成新闻摘要后，这里会把第一段核心观点提炼成一条可快速阅读的判断。"
        let generatedAt = guide?.generatedAt ?? payload.generatedAt

        return VStack(alignment: .leading, spacing: 12) {
            sectionHeader(title: "理财师新闻导读", subtitle: "AI 理财师 · 语料覆盖 \(corpusCount) 条")

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    Rectangle()
                        .fill(Color(red: 0.68, green: 0.80, blue: 0.90).opacity(0.72))
                        .frame(width: 4, height: 64)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(advisorSnapshotDateText(generatedAt))
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.86))
                        Text(guide == nil ? "待生成" : "核心观点")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.48))
                    }
                    Spacer()
                }

                Text("“")
                    .font(.system(size: 36, weight: .bold, design: .serif))
                    .foregroundStyle(Color(red: 0.42, green: 0.58, blue: 0.72).opacity(0.48))
                    .frame(height: 24, alignment: .topLeading)

                Text(advisorSnapshotLimited(advisorSnapshotIndentedParagraphText(text), to: 2_700))
                    .font(.custom("STSongti-SC-Regular", size: 20))
                    .foregroundStyle(guide == nil ? .white.opacity(0.54) : .white.opacity(0.90))
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Image(systemName: "clock")
                    Text("对应摘要生成时间 \(advisorSnapshotDateText(generatedAt)) \(advisorSnapshotTimeText(generatedAt))")
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.56))
            }
            .padding(22)
            .advisorSnapshotCard(tint: .cyan)
        }
    }

    private func newsImpactContent(
        score: NewsImpactScore?,
        colorScheme: MarketColorScheme
    ) -> some View {
        guard let score else {
            return AnyView(
                VStack(alignment: .leading, spacing: 12) {
                    sectionHeader(
                        title: "消息面打分",
                        subtitle: "当前尚未生成正式评分",
                        titleColor: .white.opacity(0.92)
                    )
                    snapshotEmptyCard("点击页面上的刷新评分后，才能导出具体事件与 AI 简短分析。")
                }
            )
        }

        let tint = portfolioSnapshotMovementColor(Double(score.delta), scheme: colorScheme)
        let sortedEvidence = score.evidence.sorted { lhs, rhs in
            if lhs.publishedAt != rhs.publishedAt {
                return lhs.publishedAt > rhs.publishedAt
            }
            return lhs.title < rhs.title
        }
        let denseEvidence = sortedEvidence.count >= 8

        return AnyView(
            VStack(alignment: .leading, spacing: denseEvidence ? 8 : 12) {
                sectionHeader(
                    title: "消息面打分",
                    subtitle: "\(score.eventCount) 个独立事件 · \(score.algorithmVersion)",
                    titleColor: .white.opacity(0.92)
                )

                HStack(spacing: 18) {
                    AdvisorSnapshotScoreOrb(value: score.value, tint: tint)
                    VStack(alignment: .leading, spacing: 7) {
                        Text(score.directionTitle)
                            .font(.system(size: 27, weight: .bold))
                            .foregroundStyle(.white.opacity(0.92))
                        Text("相对基准 \(score.baseline) 分：\(score.delta >= 0 ? "+" : "")\(score.delta)")
                            .font(.system(size: 17, weight: .semibold, design: .monospaced))
                            .foregroundStyle(tint)
                        Text("模型置信 \(score.confidence) · 评分时间 \(score.generatedAt.formatted(.dateTime.month().day().hour().minute()))")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.52))
                    }
                    Spacer()
                }
                .padding(20)
                .advisorSnapshotCard(tint: tint)

                if sortedEvidence.isEmpty {
                    snapshotEmptyCard("当前没有可展开的独立事件。")
                } else {
                    ForEach(sortedEvidence) { evidence in
                        VStack(alignment: .leading, spacing: denseEvidence ? 4 : 8) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: evidence.direction.symbolName)
                                    .font(.system(size: denseEvidence ? 12 : 14, weight: .bold))
                                    .foregroundStyle(evidence.direction == .positive ? .green : .red)
                                Text(evidence.title)
                                    .font(.system(size: 19, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.90))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .layoutPriority(1)
                                Text(evidence.direction.title)
                                    .font(.system(size: denseEvidence ? 10 : 12, weight: .bold))
                                    .foregroundStyle(evidence.direction == .positive ? .green : .red)
                                    .fixedSize()
                            }

                            Text("AI 简短分析")
                                .font(.system(size: denseEvidence ? 13 : 14, weight: .bold))
                                .foregroundStyle(.cyan.opacity(0.84))
                            Text(
                                evidence.rationale.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? "暂无可回查的 AI 简短分析。"
                                    : advisorSnapshotLimited(
                                        advisorSnapshotPlainText(evidence.rationale),
                                        to: denseEvidence ? 360 : 480
                                    )
                            )
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(.white.opacity(0.76))
                                .lineSpacing(4)
                                .fixedSize(horizontal: false, vertical: true)

                            HStack(spacing: 7) {
                                Text(evidence.source.isEmpty ? "来源待确认" : evidence.source)
                                Text("·")
                                Text(evidence.transmission.title)
                                Text("·")
                                Text(evidence.horizon.title)
                            }
                            .font(.system(size: denseEvidence ? 12 : 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.40))
                            .lineLimit(1)
                        }
                        .padding(.horizontal, denseEvidence ? 14 : 16)
                        .padding(.vertical, denseEvidence ? 12 : 16)
                        .advisorSnapshotCard(tint: evidence.direction == .positive ? .green : .red)
                    }
                }

                Text("分数反映消息面对当前组合的相对影响，不代表未来收益，也不是买卖建议。")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.48))
                    .fixedSize(horizontal: false, vertical: true)
            }
        )
    }

    private func assetTrendContent(
        candles: [AssetTrendCandle],
        interval: AssetTrendInterval,
        chartStyle: AssetTrendChartStyle,
        subtitle: String,
        currency: Currency,
        colorScheme: MarketColorScheme,
        cost: Double?,
        showsAmounts: Bool,
        layout: AssetTrendSharePlotLayout?
    ) -> some View {
        let validCandles = candles.filter { candle in
            candle.open.isFinite && candle.high.isFinite
                && candle.low.isFinite && candle.close.isFinite
        }
        let compatibleLayout = layout.flatMap { $0.normalizedPositions.count == validCandles.count ? $0 : nil }
        let latest = validCandles.last?.close
        let first = validCandles.first?.close
        let peak = validCandles.map(\.high).max()
        let valley = validCandles.map(\.low).min()
        func relative(_ value: Double) -> Double? {
            guard let first, first != 0 else { return nil }
            let rate = (value - first) / abs(first) * 100
            return rate.isFinite ? rate : nil
        }
        func display(_ value: Double?) -> String {
            guard let value else { return "—" }
            return showsAmounts ? advisorSnapshotAssetAmount(value, currency: currency) :
                relative(value).map(advisorSnapshotPercent) ?? "—"
        }
        let periodChange = latest.flatMap(relative)
        let amplitude: Double? = if let peak, let valley, valley > 0 {
            (peak - valley) / valley * 100
        } else { nil }
        let plotted = showsAmounts ? validCandles : validCandles.compactMap { candle -> AssetTrendCandle? in
            guard let open = relative(candle.open), let high = relative(candle.high),
                  let low = relative(candle.low), let close = relative(candle.close) else { return nil }
            return AssetTrendCandle(
                start: candle.start, end: candle.end, open: open, high: high, low: low,
                close: close, sampleCount: candle.sampleCount
            )
        }

        return VStack(alignment: .leading, spacing: 16) {
            sectionHeader(
                title: "MyHoldings Watchlist · 持仓组合表现",
                subtitle: showsAmounts ? "\(currency.rawValue) · \(subtitle)" : subtitle,
                titleColor: .white
            )

            if plotted.isEmpty {
                snapshotEmptyCard("当前周期暂无可导出的有效趋势样本。")
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(display(latest))
                        .font(.system(size: 66, weight: .semibold, design: .monospaced))
                        .foregroundStyle(showsAmounts ? Color.white : portfolioSnapshotMovementColor(periodChange ?? 0, scheme: colorScheme))
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                    if showsAmounts {
                        if compatibleLayout != nil {
                            HStack(spacing: 12) {
                                if let first, let latest {
                                    Text(PortfolioStatusBarStyle.signedAmount(latest - first, currency: currency))
                                        .foregroundStyle(portfolioSnapshotMovementColor(latest - first, scheme: colorScheme))
                                }
                                Text(periodChange.map(advisorSnapshotPercent) ?? "—")
                                    .foregroundStyle(portfolioSnapshotMovementColor(periodChange ?? 0, scheme: colorScheme))
                            }
                            .font(.system(size: 21, weight: .medium, design: .monospaced))
                        } else {
                            Text(periodChange.map(advisorSnapshotPercent) ?? "—")
                                .font(.system(size: 21, weight: .medium, design: .monospaced))
                                .foregroundStyle(portfolioSnapshotMovementColor(periodChange ?? 0, scheme: colorScheme))
                        }
                    } else {
                        Text("相对区间起点涨跌")
                            .font(.system(size: 21, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.56))
                    }
                }

                Canvas(opaque: false, colorMode: .nonLinear, rendersAsynchronously: false) { context, size in
                    var renderingContext = context
                    drawAssetTrendChart(
                        context: &renderingContext,
                        size: size,
                        candles: plotted,
                        interval: interval,
                        chartStyle: chartStyle,
                        currency: currency,
                        colorScheme: colorScheme,
                        cost: showsAmounts ? cost : nil,
                        showsAmounts: showsAmounts,
                        layout: plotted.count == validCandles.count ? compatibleLayout : nil
                    )
                }
                .frame(height: 890)

                Rectangle().fill(.white.opacity(0.16)).frame(height: 1)
                HStack(spacing: 22) {
                    advisorTrendMetric(title: "期间高点", value: display(peak))
                    Rectangle().fill(.white.opacity(0.12)).frame(width: 1, height: 46)
                    advisorTrendMetric(title: "期间低点", value: display(valley))
                    Rectangle().fill(.white.opacity(0.12)).frame(width: 1, height: 46)
                    advisorTrendMetric(title: "区间振幅", value: amplitude.map(advisorSnapshotPercent) ?? "—")
                }
            }
        }
    }

    private func advisorTrendMetric(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.white.opacity(0.54))
            Text(value)
                .font(.system(size: 28, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.60)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func drawAssetTrendChart(
        context: inout GraphicsContext,
        size: CGSize,
        candles: [AssetTrendCandle],
        interval: AssetTrendInterval,
        chartStyle: AssetTrendChartStyle,
        currency: Currency,
        colorScheme: MarketColorScheme,
        cost: Double?,
        showsAmounts: Bool,
        layout: AssetTrendSharePlotLayout?
    ) {
        guard !candles.isEmpty else { return }

        let leading: CGFloat = 104
        let trailing: CGFloat = 18
        let top: CGFloat = 26
        let bottom: CGFloat = 46
        let plotFrame = CGRect(
            x: leading,
            y: top,
            width: max(1, size.width - leading - trailing),
            height: max(1, size.height - top - bottom)
        )
        let low = candles.map(\.low).min() ?? 0
        let high = candles.map(\.high).max() ?? low
        let rawSpan = max(high - low, abs(high) * 0.002, 0.01)
        let lower = low - rawSpan * 0.08
        let upper = high + rawSpan * 0.08
        let firstDate = candles.first?.start ?? Date()
        let lastDate = candles.last?.start ?? firstDate.addingTimeInterval(1)
        let dateSpan = max(lastDate.timeIntervalSince(firstDate), interval.chartSlotDisplayDuration, 1)
        let sessionSlots = interval.usesSessionWindow
            ? Dictionary(candles.enumerated().map { ($0.element.start, $0.offset) }, uniquingKeysWith: { first, _ in first }) : [:]

        func xPosition(_ date: Date, index: Int? = nil) -> CGFloat {
            if let layout, layout.normalizedPositions.count == candles.count,
               let index, layout.normalizedPositions.indices.contains(index) {
                return plotFrame.minX + CGFloat(layout.normalizedPositions[index]) * plotFrame.width
            }
            if let slot = sessionSlots[date] {
                return plotFrame.minX + CGFloat(slot) / CGFloat(max(1, candles.count - 1)) * plotFrame.width
            }
            return plotFrame.minX + CGFloat(date.timeIntervalSince(firstDate) / dateSpan) * plotFrame.width
        }

        func yPosition(_ value: Double) -> CGFloat {
            plotFrame.maxY - CGFloat((value - lower) / max(upper - lower, 0.01)) * plotFrame.height
        }

        for index in 0...4 {
            let ratio = CGFloat(index) / 4
            let value = upper - (upper - lower) * Double(ratio)
            let y = plotFrame.minY + ratio * plotFrame.height
            var grid = Path()
            grid.move(to: CGPoint(x: plotFrame.minX, y: y))
            grid.addLine(to: CGPoint(x: plotFrame.maxX, y: y))
            context.stroke(grid, with: .color(.white.opacity(0.08)), style: StrokeStyle(lineWidth: 0.7))
            context.draw(
                Text(showsAmounts ? advisorSnapshotAssetAmount(value, currency: currency) : advisorSnapshotPercent(value))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.54)),
                at: CGPoint(x: plotFrame.minX - 10, y: y),
                anchor: .trailing
            )
        }

        let ticks: [(position: Double, date: Date)]
        if let layout, !layout.ticks.isEmpty {
            ticks = layout.ticks.map { ($0.position, $0.timestamp) }
        } else {
            let xAxisDates = Set([firstDate, candles[candles.count / 2].start, lastDate]).sorted()
            ticks = xAxisDates.map { date in
                (Double((xPosition(date) - plotFrame.minX) / max(1, plotFrame.width)), date)
            }
        }
        for (index, tick) in ticks.enumerated() {
            let anchor: UnitPoint = index == 0 ? .leading : index == ticks.count - 1 ? .trailing : .center
            let x = min(max(plotFrame.minX + CGFloat(tick.position) * plotFrame.width, plotFrame.minX), plotFrame.maxX)
            var grid = Path()
            grid.move(to: CGPoint(x: x, y: plotFrame.minY))
            grid.addLine(to: CGPoint(x: x, y: plotFrame.maxY))
            context.stroke(grid, with: .color(.white.opacity(0.05)), style: StrokeStyle(lineWidth: 0.6))
            context.draw(
                Text(advisorSnapshotTrendDateText(
                    tick.date, interval: interval,
                    timeZoneIdentifier: layout?.timeZoneIdentifier,
                    usesCompressedSessions: layout != nil
                ))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.52)),
                at: CGPoint(x: x, y: plotFrame.maxY + 22),
                anchor: anchor
            )
        }

        if chartStyle == .line {
            let segmentIDs: [Int]
            if let layout, layout.segmentIDs.count == candles.count {
                segmentIDs = layout.segmentIDs
            } else {
                segmentIDs = Array(repeating: 0, count: candles.count)
            }
            var segments: [[Int]] = []
            for index in candles.indices {
                if index == 0 || segmentIDs[index - 1] != segmentIDs[index] {
                    segments.append([index])
                } else {
                    segments[segments.count - 1].append(index)
                }
            }
            for indices in segments {
                guard let firstIndex = indices.first, let lastIndex = indices.last else { continue }
                var line = Path()
                for (offset, index) in indices.enumerated() {
                    let candle = candles[index]
                    let point = CGPoint(x: xPosition(candle.start, index: index), y: yPosition(candle.close))
                    if offset == 0 { line.move(to: point) } else { line.addLine(to: point) }
                }
                var area = line
                area.addLine(to: CGPoint(x: xPosition(candles[lastIndex].start, index: lastIndex), y: plotFrame.maxY))
                area.addLine(to: CGPoint(x: xPosition(candles[firstIndex].start, index: firstIndex), y: plotFrame.maxY))
                area.closeSubpath()
                context.fill(area, with: .color(Color.cyan.opacity(0.11)))
                context.stroke(line, with: .color(.cyan), style: StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round))
                if indices.count == 1 {
                    let point = CGPoint(
                        x: xPosition(candles[firstIndex].start, index: firstIndex),
                        y: yPosition(candles[firstIndex].close)
                    )
                    context.fill(
                        Path(ellipseIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)),
                        with: .color(.cyan)
                    )
                }
            }
        } else {
            let candleWidth = max(3, min(14, plotFrame.width / CGFloat(max(candles.count, 1)) * 0.58))
            for (index, candle) in candles.enumerated() {
                let x = xPosition(candle.start, index: index)
                let tint = portfolioSnapshotMovementColor(candle.close - candle.open, scheme: colorScheme)
                var wick = Path()
                wick.move(to: CGPoint(x: x, y: yPosition(candle.high)))
                wick.addLine(to: CGPoint(x: x, y: yPosition(candle.low)))
                context.stroke(wick, with: .color(tint.opacity(0.92)), style: StrokeStyle(lineWidth: 1.35, lineCap: .round))
                let top = min(yPosition(candle.open), yPosition(candle.close))
                let bodyHeight = max(abs(yPosition(candle.open) - yPosition(candle.close)), 3)
                let body = CGRect(x: x - candleWidth / 2, y: top, width: candleWidth, height: bodyHeight)
                context.fill(Path(roundedRect: body, cornerRadius: 2), with: .color(tint.opacity(0.84)))
            }
        }

        if let cost, cost >= lower, cost <= upper {
            let y = yPosition(cost)
            var costLine = Path()
            costLine.move(to: CGPoint(x: plotFrame.minX, y: y))
            costLine.addLine(to: CGPoint(x: plotFrame.maxX, y: y))
            context.stroke(costLine, with: .color(Color.blue.opacity(0.80)), style: StrokeStyle(lineWidth: 1.2, dash: [6, 5]))
            context.draw(
                Text("成本线")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.blue.opacity(0.88)),
                at: CGPoint(x: plotFrame.maxX - 4, y: y - 10),
                anchor: .trailing
            )
        }

        if let latest = candles.last {
            let point = CGPoint(x: xPosition(latest.start, index: candles.count - 1), y: yPosition(latest.close))
            context.fill(
                Path(ellipseIn: CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10)),
                with: .color(.cyan.opacity(0.96))
            )
            context.stroke(
                Path(ellipseIn: CGRect(x: point.x - 10, y: point.y - 10, width: 20, height: 20)),
                with: .color(.cyan.opacity(0.22)),
                style: StrokeStyle(lineWidth: 2)
            )
        }
    }

    private func snapshotAvatar(symbol: String, tint: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(tint)
            .frame(width: 30, height: 30)
            .background(.white.opacity(0.07), in: Circle())
            .overlay(Circle().stroke(tint.opacity(0.30), lineWidth: 1))
    }

    private func snapshotEmptyCard(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(.white.opacity(0.58))
            .frame(maxWidth: .infinity, minHeight: 90, alignment: .center)
            .padding(18)
            .advisorSnapshotCard(tint: .white.opacity(0.28))
    }
}

private struct AdvisorSnapshotScoreOrb: View {
    let value: Int
    let tint: Color

    var body: some View {
        ZStack {
            Circle()
                .fill(.black.opacity(0.28))
            Circle()
                .stroke(tint.opacity(0.28), lineWidth: 10)
            Circle()
                .trim(from: 0, to: CGFloat(min(100, max(0, value))) / 100)
                .stroke(tint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: -4) {
                Text("\(value)")
                    .font(.system(size: 46, weight: .black, design: .rounded))
                Text("分")
                    .font(.system(size: 14, weight: .bold))
                    .tracking(2)
            }
            .foregroundStyle(.white)
        }
        .frame(width: 122, height: 122)
    }
}

private extension View {
    func advisorSnapshotCard(tint: Color) -> some View {
        background(
            LinearGradient(
                colors: [tint.opacity(0.10), Color.white.opacity(0.045)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(tint.opacity(0.24), lineWidth: 1)
        )
    }
}

struct AdvisorContentSnapshotShareButton: View {
    let payload: AdvisorContentSnapshotPayload
    var compact = false

    @State private var isExporting = false
    @State private var exportError: String?
    @State private var hasCopied = false
#if os(macOS)
    @State private var showsCopyConfirmation = false
#else
    @State private var shareItem: AdvisorContentSnapshotShareItem?
#endif

    var body: some View {
#if os(macOS)
        shareButton
            .help(hasCopied ? "已复制图片，按 ⌘V 粘贴分享" : "复制\(payload.title)图片到剪贴板")
            .popover(isPresented: $showsCopyConfirmation, arrowEdge: .bottom) { ShareCopyConfirmationPopover() }
            .alert(
                "无法生成分享图",
                isPresented: errorBinding
            ) {
                Button("好", role: .cancel) { exportError = nil }
            } message: {
                Text(exportError ?? "请稍后重试。")
            }
#else
        shareButton
            .sheet(item: $shareItem) { item in
                AdvisorContentSnapshotActivityView(items: [item.url])
            }
            .alert(
                "无法生成分享图",
                isPresented: errorBinding
            ) {
                Button("好", role: .cancel) { exportError = nil }
            } message: {
                Text(exportError ?? "请稍后重试。")
            }
#endif
    }

    private var shareButton: some View {
        Button(action: exportSnapshot) {
            if compact {
                Image(systemName: buttonIconName)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.cyan.opacity(payload.isAvailable ? 0.90 : 0.32))
                    .frame(width: 26, height: 26)
                    .background(.white.opacity(0.08), in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.12), lineWidth: 1))
            } else {
                HStack(spacing: 5) {
                    if isExporting {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(.cyan)
                    } else {
                        Image(systemName: buttonIconName)
                            .font(.system(size: 11, weight: .bold))
                    }
                    Text(isExporting ? "生成中" : (hasCopied ? "已复制" : "复制"))
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(.cyan.opacity(payload.isAvailable ? 0.88 : 0.32))
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(.cyan.opacity(0.075), in: Capsule())
                .overlay(Capsule().stroke(.cyan.opacity(0.18), lineWidth: 1))
            }
        }
        .buttonStyle(.plain)
        .disabled(isExporting || !payload.isAvailable)
        .accessibilityLabel("复制\(payload.title)图片")
    }

    private var buttonIconName: String {
#if os(macOS)
        return hasCopied ? "checkmark" : "square.and.arrow.up"
#else
        return "square.and.arrow.up"
#endif
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { exportError != nil },
            set: { if !$0 { exportError = nil } }
        )
    }

    @MainActor
    private func exportSnapshot() {
        guard !isExporting, payload.isAvailable else { return }
        let exportPayload = payload.refreshed()
        isExporting = true
        exportError = nil
#if os(macOS)
        hasCopied = false
#endif

        Task { @MainActor in
            await Task.yield()
            defer { isExporting = false }
            do {
#if os(macOS)
                try ShareClipboard.copyPNG(AdvisorContentSnapshotExporter.pngData(for: exportPayload))
                hasCopied = true
                showsCopyConfirmation = true
#else
                let url = try AdvisorContentSnapshotExporter.export(
                    exportPayload,
                    destinationDirectory: FileManager.default.temporaryDirectory
                )
                shareItem = AdvisorContentSnapshotShareItem(url: url)
#endif
            } catch {
                exportError = error.localizedDescription
            }
        }
    }
}

struct CashBalancesPopover: View {
    let viewModel: PortfolioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "banknote")
                    .foregroundStyle(.cyan)
                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.cash < 0 ? "融资余额" : "可用现金")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                    Text("按原币种展示，合计按当前汇率换算")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.54))
                }
                Spacer(minLength: 8)
            }

            ForEach(Currency.allCases) { currency in
                let nativeValue = viewModel.cashBalance(for: currency)
                HStack(spacing: 10) {
                    Text(currency.rawValue)
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(.cyan.opacity(0.90))
                        .frame(width: 42, alignment: .leading)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(nativeValue < 0 ? "融资" : currency.symbol)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white.opacity(0.48))
                        Text(viewModel.displayNativeAmount(nativeValue, currency: currency))
                            .font(.subheadline.monospacedDigit().weight(.bold))
                            .foregroundStyle(.white.opacity(0.90))
                    }

                    Spacer(minLength: 8)

                    Text("≈ \(viewModel.displayAmount(viewModel.valueInBaseCurrency(nativeValue, currency: currency)))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.48))
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            Divider().overlay(.white.opacity(0.10))

            HStack {
                Text("折合合计")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.58))
                Spacer()
                Text(viewModel.displayAmount(viewModel.cash))
                    .font(.headline.monospacedDigit().weight(.bold))
                    .foregroundStyle(.cyan)
            }

            Text("现金余额来自本地交易流水；不同币种分别记账，不将原币金额直接相加。")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.42))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 320)
        .background(.black.opacity(0.90), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(.cyan.opacity(0.18), lineWidth: 1)
        )
    }
}

#if !os(macOS)
private struct AdvisorContentSnapshotShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct AdvisorContentSnapshotActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
#endif

private func advisorSnapshotPlainText(_ source: String) -> String {
    source
        .replacingOccurrences(of: #"(?m)^#{1,6}\s*"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"(?m)^>\s*"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"\*\*(.*?)\*\*"#, with: "$1", options: .regularExpression)
        .replacingOccurrences(of: #"__(.*?)__"#, with: "$1", options: .regularExpression)
        .replacingOccurrences(of: #"`([^`]*)`"#, with: "$1", options: .regularExpression)
}

private func advisorSnapshotIndentedParagraphText(_ source: String) -> String {
    let plainText = advisorSnapshotPlainText(source)
    let indent = "\u{3000}\u{3000}"
    return plainText
        .components(separatedBy: .newlines)
        .map { line in
            let paragraph = line.trimmingCharacters(in: .whitespaces)
            return paragraph.isEmpty ? "" : indent + paragraph
        }
        .joined(separator: "\n")
}

private func advisorSnapshotDateText(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
    formatter.dateFormat = "yyyy年M月d日"
    return formatter.string(from: date)
}

private func advisorSnapshotTimeText(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: date)
}

private func advisorSnapshotAssetAmount(_ value: Double, currency: Currency) -> String {
    let formatter = NumberFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.numberStyle = .decimal
    formatter.minimumFractionDigits = 2
    formatter.maximumFractionDigits = 2
    formatter.usesGroupingSeparator = true
    let formatted = formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
    return "\(currency.symbol)\(formatted)"
}

private func advisorSnapshotPercent(_ value: Double) -> String {
    let sign = value > 0 ? "+" : ""
    return "\(sign)\(value.formatted(.number.precision(.fractionLength(2))))%"
}

private func advisorSnapshotTrendDateText(
    _ date: Date,
    interval: AssetTrendInterval,
    timeZoneIdentifier: String? = nil,
    usesCompressedSessions: Bool = false
) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.timeZone = TimeZone(identifier: timeZoneIdentifier ?? "Asia/Shanghai")
    formatter.dateFormat = interval.usesCalendarWindow || (usesCompressedSessions && interval == .fiveDays)
        ? "M月d日" : "M月d日 HH:mm"
    return formatter.string(from: date)
}

private func advisorSnapshotLimited(_ source: String, to limit: Int) -> String {
    guard source.count > limit else { return source }
    return String(source.prefix(limit)) + "…"
}
