import AppKit
import CryptoKit
import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("美股成交量前100分享图标储备", .serialized)
@MainActor struct ShareLogoReserveTests {
    private struct Manifest: Decodable {
        struct Entry: Decodable {
            let symbol: String
            let name: String
            let rank: Int
            let volume: Int64
            let file: String
            let sha256: String
        }
        let entries: [Entry]
    }

    @Test("完整打包100只个股，生产分享路径逐一解码且原稿哈希一致")
    func bundledReserve() throws {
        let bundle = PortfolioResources.bundle
        let url = try #require(bundle.url(forResource: "us-volume-top100", withExtension: "json", subdirectory: "ShareLogos")
                              ?? bundle.url(forResource: "us-volume-top100", withExtension: "json"))
        let entries = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: url)).entries
        #expect(entries.count == 100 && Set(entries.map(\.symbol)).count == 100)
        #expect(entries.map(\.rank) == Array(1...100))
        #expect(entries.map(\.volume) == entries.map(\.volume).sorted(by: >))
        var previewImages: [(String, NSImage)] = []
        for entry in entries {
            let path = URL(fileURLWithPath: entry.file)
            let directory = path.deletingLastPathComponent().lastPathComponent
            let resource = try #require(bundle.url(forResource: path.deletingPathExtension().lastPathComponent,
                                                   withExtension: path.pathExtension, subdirectory: directory)
                                        ?? bundle.url(forResource: path.deletingPathExtension().lastPathComponent,
                                                      withExtension: path.pathExtension), "Missing \(entry.symbol)")
            let digest = SHA256.hash(data: try Data(contentsOf: resource)).map { String(format: "%02x", $0) }.joined()
            #expect(digest == entry.sha256, "Changed artwork for \(entry.symbol)")
            let artwork = try #require(HoldingShareLogoLibrary.artwork(for: entry.symbol), "No production artwork for \(entry.symbol)")
            let bitmap = try #require(artwork.image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            #expect(bitmap.pixelsWide > 16 && bitmap.pixelsHigh > 16, "Undersized artwork for \(entry.symbol)")
            previewImages.append(("\(entry.rank)  \(entry.symbol)", artwork.image))
        }
        // Some logos belong to stocks that Lite already includes in its token pool.
        // Reserve artwork availability must not exclude those canonical Lite entries.
        for symbol in ["BAC", "AUR"] {
            #expect(StockTokenCatalog.usRows.flatMap { $0 }.contains(symbol))
            #expect(StockTokenCatalog.mixedRows.flatMap { $0 }.contains(symbol))
        }
        for symbol in ["NIVF", "FCHL", "BFLR"] {
            #expect(!StockTokenCatalog.usRows.flatMap { $0 }.contains(symbol))
            #expect(!StockTokenCatalog.mixedRows.flatMap { $0 }.contains(symbol))
        }
        if let path = ProcessInfo.processInfo.environment["LANGLICAI_SECURITIES_PREVIEW_DIR"] {
            try preview(previewImages).write(to: URL(fileURLWithPath: path).appendingPathComponent("美股前100-logo审样.png"))
        }
    }

    private func preview(_ images: [(String, NSImage)]) throws -> Data {
        let image = NSImage(size: NSSize(width: 1600, height: 1800))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 1600, height: 1800).fill()
        for (index, entry) in images.enumerated() {
            let x = CGFloat(index % 10) * 160
            let y = CGFloat(9 - index / 10) * 180
            let size = entry.1.size
            let scale = min(120 / max(1, size.width), 116 / max(1, size.height))
            let width = size.width * scale
            let height = size.height * scale
            entry.1.draw(in: NSRect(x: x + (160 - width) / 2, y: y + 48 + (116 - height) / 2, width: width, height: height))
            (entry.0 as NSString).draw(at: NSPoint(x: x + 14, y: y + 22), withAttributes: [
                .font: NSFont.systemFont(ofSize: 16, weight: .medium), .foregroundColor: NSColor.black
            ])
        }
        image.unlockFocus()
        let bitmap = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
}
