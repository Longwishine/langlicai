import AppKit
import Foundation
import SwiftUI

@MainActor
enum HoldingShareLogoLibrary {
    struct Artwork {
        let image: NSImage
        let isVector: Bool
    }
    private static var cache: [String: Artwork] = [:]
    private static var missingSymbols: Set<String> = []
    private static var tokenArtworkCache: [String: NSImage] = [:]
    private static let aliases = [
        "NIO": "HK09866", "GOOGL": "GOOG",
        "BRKB": "BRK.B", "BRK-B": "BRK.B", "BRK.A": "BRK.B", "BRKA": "BRK.B", "BRK-A": "BRK.B",
        "BFB": "BF.B", "BF-B": "BF.B", "BF.A": "BF.B", "BFA": "BF.B", "BF-A": "BF.B",
        "HONA": "HON", "VYLR": "CTVA", "BK": "BNY", "MMC": "MRSH", "FI": "FISV",
        "SQ": "XYZ", "PARA": "SKYD", "PSTG": "P", "EQR": "VMRK", "FB": "META"
    ]
    private static let etfIssuers: [String: String] = {
        guard let url = resourceURL(name: "etf-issuers", ext: "json", directory: "Logos"),
              let data = try? Data(contentsOf: url),
              let map = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return map
    }()

    static func resolvedSymbol(for symbol: String) -> String {
        let normalized = TradingMarket.normalizedSymbol(symbol)
        return aliases[normalized] ?? normalized
    }

    static func artwork(for symbol: String) -> Artwork? {
        let normalized = TradingMarket.normalizedSymbol(symbol)
        if let cached = cache[normalized] { return cached }
        if missingSymbols.contains(normalized) { return nil }
        let candidates = [normalized, aliases[normalized]].compactMap { $0 }
        for candidate in candidates {
            for directory in ["ShareLogos", "Logos"] {
                for ext in ["svg", "pdf", "png", "jpg", "jpeg", "webp", "ico"] {
                    let symbolKey = candidate.lowercased()
                        .replacingOccurrences(of: ".", with: "_")
                        .replacingOccurrences(of: "-", with: "_")
                    guard let url = resourceURL(name: "\(directory == "ShareLogos" ? "share-logo" : "logo")-\(symbolKey)", ext: ext, directory: directory),
                          let source = NSImage(contentsOf: url) else { continue }
                    let vector = ext == "svg" || ext == "pdf"
                    if vector {
                        // Render vector representations at share-image resolution,
                        // rather than magnifying a website's tiny intrinsic size.
                        let factor = 1024 / max(1, max(source.size.width, source.size.height))
                        source.size = NSSize(width: source.size.width * factor, height: source.size.height * factor)
                    }
                    let raster = transparentRaster(source) ?? source
                    let image = shareReadyImage(raster) ?? raster
                    let artwork = Artwork(image: image, isVector: vector)
                    cache[normalized] = artwork
                    return artwork
                }
            }
        }
        if let issuer = etfIssuers[normalized] ?? aliases[normalized].flatMap({ etfIssuers[$0] }) {
            let key = "issuer_\(issuer)"
            for ext in ["png", "svg", "pdf"] {
                guard let url = resourceURL(name: "logo-\(key)", ext: ext, directory: "Logos"),
                      let source = NSImage(contentsOf: url) else { continue }
                let raster = transparentRaster(source) ?? source
                let image = shareReadyImage(raster) ?? raster
                let artwork = Artwork(image: image, isVector: ext == "svg" || ext == "pdf")
                cache[normalized] = artwork
                return artwork
            }
        }
        missingSymbols.insert(normalized)
        return nil
    }

    /// Small raster variant for the many 54 pt overview tokens. Keeps the share
    /// artwork at full resolution while avoiding large textures in the animated stage.
    static func tokenArtwork(for symbol: String) -> NSImage? {
        let normalized = TradingMarket.normalizedSymbol(symbol)
        if let cached = tokenArtworkCache[normalized] { return cached }
        guard let source = artwork(for: normalized)?.image,
              let cgImage = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scale = min(1, 144.0 / Double(max(cgImage.width, cgImage.height)))
        let width = max(1, Int(Double(cgImage.width) * scale))
        let height = max(1, Int(Double(cgImage.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return source }
        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let reduced = context.makeImage() else { return source }
        let image = NSImage(cgImage: reduced, size: NSSize(width: width, height: height))
        tokenArtworkCache[normalized] = image
        return image
    }

    // The share medallion has a light face. White-only transparent brand variants
    // need dark ink there, while multicolor marks and enclosed white details keep
    // their original colors. Trim empty margins rather than scaling whitespace.
    static func shareReadyImage(_ source: NSImage) -> NSImage? {
        guard let original = source.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(data: nil, width: original.width, height: original.height,
                                      bitsPerComponent: 8, bytesPerRow: original.width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let width = original.width, height = original.height
        context.draw(original, in: CGRect(x: 0, y: 0, width: width, height: height))
        var visible = 0, light = 0
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let alpha = Int(data[offset + 3])
                guard alpha > 8 else { continue }
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
                guard alpha > 32 else { continue }
                visible += 1
                if (0..<3).allSatisfy({ Int(data[offset + $0]) * 255 >= 210 * alpha }) { light += 1 }
            }
        }
        guard visible > 0 else { return nil }
        if light * 100 >= visible * 95 {
            for index in 0..<(width * height) {
                let offset = index * 4
                let alpha = Int(data[offset + 3])
                data[offset] = UInt8(19 * alpha / 255)
                data[offset + 1] = UInt8(28 * alpha / 255)
                data[offset + 2] = UInt8(69 * alpha / 255)
            }
        }
        guard let rendered = context.makeImage() else { return nil }
        let padding = max(1, min(width, height) / 50)
        let crop = CGRect(x: max(0, minX - padding), y: max(0, minY - padding),
                          width: min(width, maxX + padding + 1) - max(0, minX - padding),
                          height: min(height, maxY + padding + 1) - max(0, minY - padding))
        let image = rendered.cropping(to: crop) ?? rendered
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    private static func resourceURL(name: String, ext: String, directory: String) -> URL? {
        let installed = Bundle.main.resourceURL?
            .appendingPathComponent("MacPortfolioDashboard_MacPortfolioDashboard.bundle")
        for bundle in [installed.flatMap { Bundle(url: $0) }, PortfolioResources.bundle].compactMap({ $0 }) {
            if let url = bundle.url(forResource: name, withExtension: ext, subdirectory: directory)
                ?? bundle.url(forResource: name, withExtension: ext) { return url }
        }
        return nil
    }

    // Remove only near-white pixels connected to an outside edge. Enclosed white
    // details inside a logo remain intact; transparent source assets stay clear.
    static func transparentRaster(_ source: NSImage) -> NSImage? {
        guard let cgImage = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scale = min(1.0, 1024.0 / Double(max(cgImage.width, cgImage.height)))
        let width = max(1, Int(Double(cgImage.width) * scale))
        let height = max(1, Int(Double(cgImage.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        let edgeIndices = Array(0..<width) + (0..<width).map { (height - 1) * width + $0 }
            + (0..<height).map { $0 * width } + (0..<height).map { $0 * width + width - 1 }
        let hasTransparentEdge = edgeIndices.contains { data[$0 * 4 + 3] < 250 }
        let whiteEdgeCount = edgeIndices.filter { index in
            let p = index * 4
            let alpha = Int(data[p + 3])
            return alpha > 0 && (0..<3).allSatisfy { Int(data[p + $0]) * 255 >= 240 * alpha }
        }.count
        // Already-transparent artwork may contain legitimate white strokes.
        // Only strip a predominantly white, opaque outside background.
        if hasTransparentEdge || whiteEdgeCount * 4 < edgeIndices.count * 3 {
            guard let output = context.makeImage() else { return nil }
            return NSImage(cgImage: output, size: NSSize(width: width, height: height))
        }
        var visited = [Bool](repeating: false, count: width * height)
        var queue: [Int] = []
        func enqueue(_ index: Int) {
            guard !visited[index] else { return }
            visited[index] = true
            let p = index * 4
            let alpha = Int(data[p + 3])
            let nearWhite = alpha > 0 && (0..<3).allSatisfy { Int(data[p + $0]) * 255 >= 240 * alpha }
            guard alpha == 0 || nearWhite else { return }
            queue.append(index)
        }
        for x in 0..<width { enqueue(x); enqueue((height - 1) * width + x) }
        for y in 0..<height { enqueue(y * width); enqueue(y * width + width - 1) }
        var cursor = 0
        while cursor < queue.count {
            let index = queue[cursor]
            cursor += 1
            let p = index * 4
            data[p] = 0; data[p + 1] = 0; data[p + 2] = 0; data[p + 3] = 0
            let x = index % width
            let y = index / width
            if x > 0 { enqueue(index - 1) }
            if x + 1 < width { enqueue(index + 1) }
            if y > 0 { enqueue(index - width) }
            if y + 1 < height { enqueue(index + width) }
        }
        guard let output = context.makeImage() else { return nil }
        return NSImage(cgImage: output, size: NSSize(width: width, height: height))
    }
}

struct HoldingShareFallbackLogo: View {
    let symbol: String
    var showsOrnaments = true
    private let ink = Color(red: 0.075, green: 0.11, blue: 0.27)

    var body: some View {
        ZStack {
            StockCertificateShape()
                .fill(ink.opacity(0.045))
            StockCertificateShape()
                .stroke(ink.opacity(0.60), lineWidth: 2)
            RoundedRectangle(cornerRadius: 8)
                .stroke(ink.opacity(0.18), lineWidth: 1)
                .padding(.horizontal, 24).padding(.vertical, 20)
            VStack(spacing: 18) {
                if showsOrnaments {
                    HStack(spacing: 10) {
                        Rectangle().frame(width: 34, height: 1)
                        Text("STOCK").font(.system(size: 10, weight: .medium, design: .serif)).tracking(4)
                        Rectangle().frame(width: 34, height: 1)
                    }
                    .foregroundStyle(ink.opacity(0.48))
                }
                Text(symbol.uppercased())
                    .font(.system(size: showsOrnaments ? 42 : 62, weight: .semibold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.35)
                    .frame(width: 236)
                    .foregroundStyle(ink)
                if showsOrnaments {
                    HStack(spacing: 5) {
                        ForEach(0..<3) { _ in
                            Circle().fill(ink.opacity(0.28)).frame(width: 3, height: 3)
                        }
                    }
                }
            }
        }
        .frame(width: 310, height: 210)
        .accessibilityLabel("\(symbol)股票凭证图标")
    }
}

private struct StockCertificateShape: Shape {
    func path(in rect: CGRect) -> Path {
        let radius: CGFloat = 13
        let notch: CGFloat = 13
        return Path { p in
            p.move(to: CGPoint(x: radius, y: 0))
            p.addLine(to: CGPoint(x: rect.width - radius, y: 0))
            p.addQuadCurve(to: CGPoint(x: rect.width, y: radius), control: CGPoint(x: rect.width, y: 0))
            p.addLine(to: CGPoint(x: rect.width, y: rect.midY - notch))
            p.addQuadCurve(to: CGPoint(x: rect.width, y: rect.midY + notch), control: CGPoint(x: rect.width - notch * 2, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.width, y: rect.height - radius))
            p.addQuadCurve(to: CGPoint(x: rect.width - radius, y: rect.height), control: CGPoint(x: rect.width, y: rect.height))
            p.addLine(to: CGPoint(x: radius, y: rect.height))
            p.addQuadCurve(to: CGPoint(x: 0, y: rect.height - radius), control: CGPoint(x: 0, y: rect.height))
            p.addLine(to: CGPoint(x: 0, y: rect.midY + notch))
            p.addQuadCurve(to: CGPoint(x: 0, y: rect.midY - notch), control: CGPoint(x: notch * 2, y: rect.midY))
            p.addLine(to: CGPoint(x: 0, y: radius))
            p.addQuadCurve(to: CGPoint(x: radius, y: 0), control: .zero)
            p.closeSubpath()
        }
    }
}
