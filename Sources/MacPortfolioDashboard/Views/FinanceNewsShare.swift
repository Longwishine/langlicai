import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

@MainActor
enum FinanceNewsShare {
    static func pngData(
        item: FinanceFeedItem, title: String, symbols: [String], colorScheme: ColorScheme
    ) throws -> Data {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(item.url.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let qrOutput = filter.outputImage,
              let qrImage = CIContext(options: [.useSoftwareRenderer: true]).createCGImage(qrOutput, from: qrOutput.extent) else {
            throw ShareClipboard.CopyError.invalidImage
        }
        let renderer = ImageRenderer(content: card(
            item: item, title: title, symbols: Array(symbols.prefix(3)), colorScheme: colorScheme, qrImage: qrImage
        ))
        renderer.proposedSize = ProposedViewSize(width: 1080, height: nil)
        renderer.scale = 1
        guard let image = renderer.cgImage, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw ShareClipboard.CopyError.invalidImage
        }
        return png
    }

    private static func card(
        item: FinanceFeedItem, title: String, symbols: [String], colorScheme: ColorScheme, qrImage: CGImage
    ) -> some View {
        let dark = colorScheme == .dark
        let ink = dark ? Color.white : Color(red: 0.08, green: 0.1, blue: 0.14)
        let muted = ink.opacity(0.65)
        let background = dark ? Color(red: 0.05, green: 0.065, blue: 0.095) : Color(red: 0.96, green: 0.97, blue: 0.985)
        let time = DateFormatter()
        time.locale = Locale(identifier: "en_US_POSIX")
        time.timeZone = TimeZone(identifier: "Asia/Shanghai")
        time.dateFormat = "yyyy.MM.dd  HH:mm"
        return VStack(alignment: .leading, spacing: 36) {
            HStack(spacing: 18) {
                if let brand = HoldingShareBrandArtwork.image {
                    Image(decorative: brand, scale: 1).resizable().frame(width: 58, height: 58)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                Text("浪理财").font(.system(size: 32, weight: .bold))
                Text(channelTitle(for: item.kind))
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.cyan)
                Spacer()
                Text(item.outlet)
                    .font(.system(size: 23, weight: .semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 20).padding(.vertical, 10)
                    .background(ink.opacity(0.08), in: Capsule())
            }
            rule(ink)
            VStack(alignment: .leading, spacing: 27) {
                Text(time.string(from: item.publishedAt))
                    .font(.system(size: 24, design: .monospaced))
                    .foregroundStyle(muted)
                Text(title)
                    .font(.system(size: 52, weight: .bold))
                    .lineSpacing(12)
                    .lineLimit(7)
                    .fixedSize(horizontal: false, vertical: true)
                if let summary = item.summary, summary != item.title {
                    Text(summary)
                        .font(.system(size: 33))
                        .lineSpacing(10)
                        .lineLimit(10)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(muted)
                }
            }
            if !symbols.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    Text("关联标的").font(.system(size: 22, weight: .semibold)).foregroundStyle(muted)
                    HStack(spacing: 18) {
                        ForEach(symbols, id: \.self) { symbol in
                            Text(symbol)
                                .font(.system(size: 28, weight: .semibold, design: .monospaced))
                                .padding(.horizontal, 25).padding(.vertical, 16)
                                .background(ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
                        }
                    }
                }
            }
            rule(ink)
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("浪理财 Langlicai · 个人投资组合看板").font(.system(size: 24, weight: .semibold))
                    Text("资讯来自公开信源 · 内容仅供参考").font(.system(size: 22)).foregroundStyle(muted)
                }
                Spacer()
                Image(decorative: qrImage, scale: 1)
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
                    .frame(width: 116, height: 116)
                    .padding(14)
                    .background(.white, in: RoundedRectangle(cornerRadius: 11))
            }
        }
        .foregroundStyle(ink)
        .padding(72)
        .frame(width: 1080)
        .background(background)
    }

    private static func rule(_ ink: Color) -> some View {
        Rectangle().fill(ink.opacity(0.14)).frame(height: 1)
    }

    private static func channelTitle(for kind: FinanceFeedKind) -> String {
        switch kind {
        case .flash: "财经快讯"
        case .press: "外媒资讯"
        case .forum: "投资者讨论"
        }
    }
}
