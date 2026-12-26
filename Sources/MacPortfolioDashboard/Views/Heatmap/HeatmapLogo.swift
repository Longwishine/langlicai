import AppKit
import ImageIO
import SwiftUI

/// Map-specific artwork. Keep login, sharing and portfolio logo resources independent.
@MainActor
enum HeatmapArtwork {
    struct Badge {
        let image: NSImage
        let scale: CGFloat
        let lightInk: Bool
        let needsContrast: Bool
    }

    private static var cache: [String: Badge] = [:]
    private static let artworkAliases = ["HONA": "HON", "VYLR": "CTVA"]

    static func badge(for symbol: String) -> Badge? {
        if let known = cache[symbol] { return known }
        guard let source = sourceImage(for: symbol), let badge = prepared(source) else { return nil }
        cache[symbol] = badge
        return badge
    }

    private static func sourceImage(for symbol: String) -> CGImage? {
        let bundle = PortfolioResources.bundle
        let artworkSymbol = Self.artworkAliases[symbol] ?? symbol
        let name = "heatmap-logo-" + artworkSymbol.lowercased()
        let url = bundle.url(forResource: name, withExtension: "png", subdirectory: "HeatmapLogos")
            ?? bundle.url(forResource: name, withExtension: "png")
        if let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 160
            ]
            if let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return thumbnail
            }
        }
        return HoldingShareLogoLibrary.artwork(for: artworkSymbol)?.image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    private static func prepared(_ image: CGImage) -> Badge? {
        let ratio = min(1, 160.0 / CGFloat(max(image.width, image.height)))
        let width = max(1, Int(CGFloat(image.width) * ratio))
        let height = max(1, Int(CGFloat(image.height) * ratio))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var x0 = width, y0 = height, x1 = -1, y1 = -1
        var visible = 0, light = 0
        for index in 0..<(width * height) {
            let p = index * 4
            let alpha = Int(bytes[p + 3])
            guard alpha >= 36 else { continue }
            let x = index % width, y = index / width
            x0 = min(x0, x); x1 = max(x1, x)
            y0 = min(y0, y); y1 = max(y1, y)
            visible += 1
            if Int(min(bytes[p], bytes[p + 1], bytes[p + 2])) * 255 > 218 * alpha { light += 1 }
        }
        guard visible > 0 else { return nil }
        let bounds = CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
        guard let cropped = context.makeImage()?.cropping(to: bounds) else { return nil }
        // Fit the visible outline inside a circle. A square mark needs more clearance than a round one.
        var radiusSquared: CGFloat = 0
        for y in y0...y1 {
            for x in x0...x1 where bytes[(y * width + x) * 4 + 3] >= 36 {
                let dx = CGFloat(x) + 0.5 - bounds.midX, dy = CGFloat(y) + 0.5 - bounds.midY
                radiusSquared = max(radiusSquared, dx * dx + dy * dy)
            }
        }
        let diameter = 2 * (sqrt(radiusSquared) + 0.71)
        let scale = 0.82 * max(bounds.width, bounds.height) / diameter
        let white = Double(light) / Double(visible)
        return Badge(image: NSImage(cgImage: cropped, size: bounds.size), scale: scale,
                     lightInk: white >= 0.96, needsContrast: white > 0.65 && white < 0.96)
    }
}

struct HeatmapLogo: View {
    let symbol: String
    var body: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            ZStack {
                Circle().fill(.white)
                if let badge = HeatmapArtwork.badge(for: symbol) {
                    if badge.needsContrast { Circle().fill(Color(white: 0.16)).scaleEffect(0.89) }
                    Image(nsImage: badge.image)
                        .renderingMode(badge.lightInk ? .template : .original)
                        .resizable().interpolation(.high).scaledToFit()
                        .foregroundStyle(Color(white: 0.14))
                        .frame(width: size * badge.scale, height: size * badge.scale)
                } else {
                    Text(String(symbol.prefix(2))).foregroundStyle(.black)
                        .font(.system(size: size * 0.36, weight: .bold, design: .monospaced))
                }
            }
            .frame(width: size, height: size)
        }
        .accessibilityHidden(true)
    }
}
