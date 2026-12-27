import AppKit
import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("单只持仓收益分享图", .serialized)
@MainActor
struct HoldingProfitShareTests {
    @Test("多标的共用矢量、透明位图和股票凭证回退")
    func genericLogoSources() throws {
        for symbol in ["MSFT", "NVDA", "GOOG", "FUTU", "CRWV"] {
            let artwork = try #require(HoldingShareLogoLibrary.artwork(for: symbol))
            #expect(artwork.isVector)
            #expect(artwork.image.size.width > 0 && artwork.image.size.height > 0)
            let rendered = try #require(artwork.image.cgImage(forProposedRect: nil, context: nil, hints: nil))
            #expect(max(rendered.width, rendered.height) >= 512)
        }
        #expect(HoldingShareLogoLibrary.artwork(for: "NIO") != nil)
        for symbol in ["VOO", "VTI", "QQQ", "SPY", "TTD", "ZS", "RKLB", "GFS"] {
            #expect(HoldingShareLogoLibrary.artwork(for: symbol) != nil, "Missing Lite-compatible logo for \(symbol)")
        }
        #expect(HoldingShareLogoLibrary.resolvedSymbol(for: "SQ") == "XYZ")
        #expect(HoldingShareLogoLibrary.resolvedSymbol(for: "PARA") == "SKYD")
        #expect(HoldingShareLogoLibrary.artwork(for: "NO_LOGO_TEST") == nil)
    }

    @Test("位图只清理外部白底，保留内部白色图形")
    func rasterTransparencyPreservesEnclosedWhite() throws {
        var pixels = [UInt8](repeating: 255, count: 7 * 7 * 4)
        for y in 2...4 {
            for x in 2...4 where x != 3 || y != 3 {
                let p = (y * 7 + x) * 4
                pixels[p] = 0; pixels[p + 1] = 0; pixels[p + 2] = 0
            }
        }
        let provider = try #require(CGDataProvider(data: Data(pixels) as CFData))
        let cg = try #require(CGImage(width: 7, height: 7, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 28,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                     provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let prepared = try #require(HoldingShareLogoLibrary.transparentRaster(NSImage(cgImage: cg, size: NSSize(width: 7, height: 7))))
        let image = try #require(prepared.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let bitmap = NSBitmapImageRep(cgImage: image)
        #expect(bitmap.colorAt(x: 0, y: 0)?.alphaComponent == 0)
        #expect(bitmap.colorAt(x: 3, y: 3)?.alphaComponent == 1)
        #expect(bitmap.colorAt(x: 3, y: 3)?.redComponent == 1)
        #expect(bitmap.colorAt(x: 2, y: 2)?.alphaComponent == 1)
    }

    @Test("日收益分享图使用独立命名，品牌移至右下角")
    func dailyReturnCard() throws {
        let payload = HoldingProfitSharePayload(symbol: "今日收益", name: "今日收益", unrealizedReturnPct: -1.25, generatedAt: Date(), scope: .daily, subtitle: "相对昨收")
        let data = try HoldingProfitShareExporter.pngData(for: payload)
        let bitmap = try #require(NSBitmapImageRep(data: data))
        #expect(bitmap.pixelsWide == 1080 && bitmap.pixelsHigh == 1800)
        let headerColor = try #require(bitmap.colorAt(x: 82, y: 82)?.usingColorSpace(.deviceRGB))
        #expect(headerColor.redComponent + headerColor.greenComponent + headerColor.blueComponent > 2)
        let footerColor = try #require(bitmap.colorAt(x: 868, y: 1692)?.usingColorSpace(.deviceRGB))
        #expect(footerColor.redComponent + footerColor.greenComponent + footerColor.blueComponent < 2)
        #expect(HoldingProfitShareExporter.uniqueDestinationURL(for: payload, in: FileManager.default.temporaryDirectory).lastPathComponent.hasPrefix("今日收益-"))
    }

    @Test("用上一张真实快照生成修订样图", .enabled(if: ProcessInfo.processInfo.environment["LANGLICAI_SHARE_PREVIEW_SNAPSHOT"] != nil))
    func generateRevisedSnapshotPreview() throws {
        let path = try #require(ProcessInfo.processInfo.environment["LANGLICAI_SHARE_PREVIEW_SNAPSHOT"])
        let metadataURL = URL(fileURLWithPath: path)
        let metadata = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: metadataURL)) as? [String: Any])
        let ratio = try #require(metadata["unrealized_return_pct"] as? Double)
        let timestamp = try #require(metadata["generated_at"] as? String)
        let generatedAt = try #require(ISO8601DateFormatter().date(from: timestamp))
        let directory = metadataURL.deletingLastPathComponent()
        let payload = HoldingProfitSharePayload(symbol: "MSFT", name: "微软", unrealizedReturnPct: ratio, generatedAt: generatedAt)
        let destination = try HoldingProfitShareExporter.export(payload, destinationDirectory: directory)
        try Data(destination.path.utf8).write(to: directory.appendingPathComponent("revised-preview-path.txt"))
    }

    @Test("收益图实际渲染 PNG，支持本地公司 Logo 和缺图回退")
    func rendersReturnCards() throws {
        #expect(ResourceImageCache.image(named: "logo-msft", subdirectory: "Logos") != nil)
        for (symbol, value) in [("MSFT", 38.97), ("ANT", 0.0), ("NVDA", -6.33), ("NIO", 0.0), ("QQQM", 12.3), ("512400", -4.5), ("NO_LOGO_TEST", -6.33)] {
            let payload = HoldingProfitSharePayload(symbol: symbol, name: symbol == "MSFT" ? "微软" : symbol, unrealizedReturnPct: value, generatedAt: Date(), costText: "$100.00", currentPriceText: "$\(100 + value)")
            let data = try HoldingProfitShareExporter.pngData(for: payload)
            let bitmap = try #require(NSBitmapImageRep(data: data))
            #expect(bitmap.pixelsWide == 1080)
            #expect(bitmap.pixelsHigh == 1800)
            #expect(data.count > 20_000)
        }
    }

    @Test("同一标的连续导出不会覆盖，非有限收益率不导出")
    func exportValidationAndUniqueNames() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let payload = HoldingProfitSharePayload(symbol: "MSFT", name: "微软", unrealizedReturnPct: 10, generatedAt: Date())
        let first = try HoldingProfitShareExporter.export(payload, destinationDirectory: directory)
        let second = try HoldingProfitShareExporter.export(payload, destinationDirectory: directory)
        #expect(first != second)
        #expect(FileManager.default.fileExists(atPath: first.path))
        #expect(throws: HoldingProfitShareExporter.ExportError.self) {
            try HoldingProfitShareExporter.pngData(for: HoldingProfitSharePayload(symbol: "MSFT", name: "微软", unrealizedReturnPct: .nan, generatedAt: Date()))
        }
    }

    @Test("生成本机实际持仓审样", .enabled(if: ProcessInfo.processInfo.environment["LANGLICAI_SHARE_PREVIEW_DIR"] != nil))
    func generateActualHoldingPreview() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["LANGLICAI_SHARE_PREVIEW_DIR"])
        let output = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("HoldingPreview-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/MacPortfolioDashboard/portfolio-ledger.json")
        try FileManager.default.copyItem(at: source, to: directory.appendingPathComponent("portfolio-ledger.json"))
        let suite = "HoldingPreview.\(UUID().uuidString)"
        let preferences = try #require(UserDefaults(suiteName: suite))
        preferences.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
        let model = PortfolioViewModel(storageDirectory: directory, preferences: preferences)
        defer {
            _ = AssetTrendStore(directoryURL: directory).save(model.assetTrend)
            try? FileManager.default.removeItem(at: directory)
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        let appPreferences = UserDefaults(suiteName: "com.longwishine.MacPortfolioDashboard")
        if let code = appPreferences?.string(forKey: "displayCurrency"), let currency = Currency(rawValue: code) { model.currency = currency }
        if let rate = appPreferences?.double(forKey: "currentUsdCnyRate"), rate > 0 { model.currentUsdCnyRate = rate }
        let quotes = try await TencentQuoteService().fetch(symbols: model.holdings.map(\.code))
        model.quotes = Dictionary(uniqueKeysWithValues: quotes.map { ($0.symbol, $0) })
        model.holdings = model.holdings.map { holding in
            var updated = holding
            if let quote = model.quotes[holding.code] {
                updated.price = quote.price
                updated.priceChange = quote.change
                updated.priceChangePct = quote.changePct
            }
            return updated
        }
        let generatedAt = Date()
        var metadata: [[String: Any]] = []
        var previews: [URL] = []
        for holding in model.holdings {
            let quote = try #require(model.quotes[holding.code])
            let ratio = (quote.price - holding.cost) / holding.cost * 100
            let cost = model.displayHoldingAmount(holding.cost, for: holding)
            let price = model.displayHoldingAmount(quote.price, for: holding)
            let payload = HoldingProfitSharePayload(symbol: holding.code, name: holding.name, unrealizedReturnPct: ratio, generatedAt: generatedAt, costText: cost, currentPriceText: price)
            let destination = try HoldingProfitShareExporter.export(payload, destinationDirectory: output)
            previews.append(destination)
            metadata.append(["image": destination.lastPathComponent, "symbol": holding.code, "unrealized_return_pct": ratio, "cost_text": cost, "price_text": price, "vector_logo": HoldingShareLogoLibrary.artwork(for: holding.code)?.isVector ?? false, "quote_source": quote.source, "quote_source_time": ISO8601DateFormatter().string(from: quote.sourceTime), "generated_at": ISO8601DateFormatter().string(from: generatedAt)])
        }
        let daily = HoldingProfitSharePayload(symbol: "今日收益", name: "今日收益", unrealizedReturnPct: model.todayPnlPct, generatedAt: generatedAt, scope: .daily, subtitle: model.todayPnlBasisLabel)
        previews.append(try HoldingProfitShareExporter.export(daily, destinationDirectory: output))
        try JSONSerialization.data(withJSONObject: metadata, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("preview-metadata.json"))
        let rows = (previews.count + 2) / 3
        let context = try #require(CGContext(data: nil, width: 1080, height: rows * 600, bitsPerComponent: 8, bytesPerRow: 1080 * 4,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for (index, url) in previews.enumerated() {
            let image = try #require(NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
            context.draw(image, in: CGRect(x: (index % 3) * 360, y: (rows - index / 3 - 1) * 600, width: 360, height: 600))
        }
        let sheet = NSBitmapImageRep(cgImage: try #require(context.makeImage()))
        try #require(sheet.representation(using: .png, properties: [:])).write(to: output.appendingPathComponent("多标的与今日收益-验证总览.png"))
    }
}
