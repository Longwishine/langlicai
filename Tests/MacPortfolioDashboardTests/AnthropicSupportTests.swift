import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MacPortfolioDashboard

@Suite("Anthropic ANT 股票完整接入", .serialized)
@MainActor struct AnthropicSupportTests {
    @Test("供应商占位值不能覆盖已核实身份")
    func placeholderIdentity() {
        for placeholder in ["--", "", "  ", "N/A", "—"] {
            #expect(USSecurityIdentity.fullName(symbol: "ANT", incoming: placeholder, existing: "--") == "Anthropic, PBC")
            #expect(USSecurityIdentity.fullName(symbol: "MSFT", incoming: placeholder, existing: "Microsoft Corporation") == "Microsoft Corporation")
        }
        #expect(USSecurityIdentity.fullName(symbol: "MISSING", incoming: "--", existing: nil) == nil)
    }

    @Test("股票别名、交易所、行情代码、股票池与资料同一身份，不与加密ANT串线")
    func identityAndPool() {
        for text in ["ANT", "ant", "Anthropic", "Anthropic, PBC", "Claude", "NASDAQ:ANT", "usANT", "ANT.OQ"] {
            #expect(TradingMarket.normalizedSymbol(text) == "ANT")
            #expect(TencentQuoteService.lookupSymbol(from: text, market: .us) == "ANT")
            #expect(TencentQuoteService.tencentCode(for: text) == "usANT")
        }
        for text in ["BINANCE:ANT", "ASX:ANT", "NYSE:ANT", "ANT/USDT"] {
            #expect(TencentQuoteService.lookupSymbol(from: text, market: .us) == nil)
            #expect(TradingMarket.normalizedSymbol(text) != "ANT")
        }
        #expect(StockTokenCatalog.usRows.flatMap { $0 }.filter { $0 == "ANT" }.count == 1)
        #expect(StockTokenCatalog.mixedRows.flatMap { $0 }.contains("ANT"))
        #expect(ResourceImageCache.image(named: "logo-ant", subdirectory: "Logos") != nil)
        #expect(HoldingShareLogoLibrary.artwork(for: "ANT")?.isVector == true)
    }

    @Test("ANT 轮播代币在浅深主题均为圆形白底黑标，分享图标保留透明")
    func whitePoolArtwork() throws {
        for scheme in [ColorScheme.light, .dark] {
            let art = AntPoolArtwork().frame(width: 68, height: 68).environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: art)
            renderer.scale = 2
            let bitmap = try #require(renderer.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            let edge = try #require(bitmap.colorAt(x: 9, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.deviceRGB))
            #expect(edge.alphaComponent > 0.99 && min(edge.redComponent, edge.greenComponent, edge.blueComponent) > 0.98)
            #expect(bitmap.colorAt(x: 0, y: 0)?.alphaComponent == 0)
            let hasBlackMark = stride(from: 30, to: 106, by: 2).contains { x in
                stride(from: 30, to: 106, by: 2).contains { y in
                    guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                    return pixel.alphaComponent > 0.99 && max(pixel.redComponent, pixel.greenComponent, pixel.blueComponent) < 0.08
                }
            }
            #expect(hasBlackMark)
        }

        let share = try #require(HoldingShareLogoLibrary.artwork(for: "ANT"))
        let shareBitmap = try #require(share.image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        #expect(shareBitmap.colorAt(x: 0, y: 0)?.alphaComponent == 0)

        if let path = ProcessInfo.processInfo.environment["LANGLICAI_SECURITIES_PREVIEW_DIR"] {
            let output = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            let preview = HStack(spacing: 0) {
                AntPoolArtwork().frame(width: 68, height: 68).frame(width: 140, height: 116)
                    .background(Color(red: 0.92, green: 0.93, blue: 0.95)).environment(\.colorScheme, .light)
                AntPoolArtwork().frame(width: 68, height: 68).frame(width: 140, height: 116)
                    .background(Color(red: 0.08, green: 0.10, blue: 0.15)).environment(\.colorScheme, .dark)
            }
            let renderer = ImageRenderer(content: preview)
            renderer.scale = 2
            let rendered = try #require(renderer.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            try #require(rendered.representation(using: .png, properties: [:])).write(to: output.appendingPathComponent("ANT-代币池白底.png"))
        }
    }

    @Test("83美元零成交占位不成为行情；真实成交可显示，IPO首日不假造昨收")
    func rejectsIPOReferenceQuote() throws {
        #expect(TencentQuoteService.parseLine(tencentLine(volume: "0", open: "0", price: "83")) == nil)
        let actual = try #require(TencentQuoteService.parseLine(tencentLine(volume: "100", open: "84.5")))
        #expect(TencentQuoteService.parseLine(tencentLine(volume: "100", open: "83", price: "83"))?.price == 83)
        #expect(actual.symbol == "ANT")
        #expect(actual.price == 85)
        #expect(actual.changeBasis == .unknown)
        #expect(actual.sector == USSecurityIdentity.anthropicSector)
        #expect(actual.instrumentKind == .stock)
        #expect(QuoteChangeMeasurementResolver.resolve(quote: actual, market: .us).badgeTitle == "涨跌基准暂缺")
    }

    @Test("已有偏好与资料文件迁入ANT身份，搜索无成交时仅加入自选而不写持仓流水")
    func metadataAndSearchWithoutPrice() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AnthropicTests-\(UUID().uuidString)")
        let suite = "AnthropicTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
        defer { try? FileManager.default.removeItem(at: directory); UserDefaults.standard.removePersistentDomain(forName: suite) }
        SecurityProfileStore(directoryURL: directory).save([:])
        let snapshot = PortfolioSnapshot(cash: 0, holdings: [], historyDates: [], priceHistory: [:], indices: [], etfExposures: [], usdCnyRate: 7, dataDate: "2026-11-19")
        let model = PortfolioViewModel(snapshot: snapshot, storageDirectory: directory, preferences: defaults)
        #expect(model.tokenQuote(for: "ANT") == nil)
        #expect(model.tokenDisplayName(for: "ANT") == "Anthropic")
        #expect(model.tokenFullName(for: "ANT") == "Anthropic, PBC")
        #expect(model.tokenSector(for: "ANT") == "人工智能/企业软件")
        #expect(model.securityProfiles["ANT"]?.market == .us)
        #expect(model.securityProfiles["ANT"]?.vendorSymbol == "NASDAQ:ANT")
        model.quoteRefreshTencentFetcher = { _ in throw URLError(.cannotParseResponse) }
        model.quoteRefreshExtendedFetcher = { _, _ in [] }
        let before = model.transactions
        await model.searchTencentQuote(input: "Anthropic", market: .us)
        #expect(model.trackedSecurities.contains { $0.symbol == "ANT" })
        #expect(model.quotes["ANT"] == nil)
        #expect(model.transactions == before)
        #expect(model.holdings.isEmpty)
        #expect(model.tencentSymbolSearchMessage?.contains("未使用发行价") == true)
        let draft = try VoiceLedgerParser.parse("买入Anthropic十股，每股八十五美元", securities: [VoiceLedgerSecurity(symbol: "ANT", name: "Anthropic", aliases: USSecurityIdentity.anthropicAliases)], defaultCurrency: .usd)
        #expect(draft.symbol == "ANT")
        #expect(draft.shares == "10")
        #expect(draft.price == "85")
        model.quoteRefreshNow = { ISO8601DateFormatter().date(from: "2026-11-19T15:30:00Z")! }
        model.securityProfiles["ANT"]?.metadataUpdatedAt = Date()
        model.quoteRefreshExtendedFetcher = { symbols, preferred in
            #expect(symbols == ["ANT"])
            #expect(preferred == .regular)
            return [Quote(symbol: "ANT", name: "Anthropic", price: 85, change: 2, changePct: 2.4, changeBasis: .unknown, sector: "软件服务", source: "TradingView常规盘中延迟数据", sourceTime: ISO8601DateFormatter().date(from: "2026-11-19T15:30:00Z")!, sessionPhase: .regular, vendorSymbol: "NASDAQ:ANT", instrumentKind: .stock)]
        }
        await model.fetchTokenQuote(for: "ANT")
        #expect(model.tokenQuote(for: "ANT")?.price == 85)
        #expect(model.quotes["ANT"]?.vendorSymbol == "NASDAQ:ANT")
        #expect(model.displayQuoteChange(model.quotes["ANT"]) == "基准待补充")
        #expect(model.holdings.isEmpty)
        #expect(model.transactions == before)
    }

    @Test("无主市场基准时BOATS真实成交可估值；零成交占位不冒充夜盘")
    func nightIPOWithoutBaseline() throws {
        let date = ISO8601DateFormatter().date(from: "2026-11-20T03:00:00Z")!
        let placeholder = TradingViewSocketQuote(ticker: "BOATS:ANT", price: 83, time: date, change: 0, changePct: 0, volume: 0)
        #expect(TradingViewQuoteService.overnightQuote(for: "ANT", fallback: nil, snapshots: [placeholder], at: date) == nil)
        let traded = TradingViewSocketQuote(ticker: "BOATS:ANT", price: 86, time: date, change: 3, changePct: 3.6, volume: 100)
        let result = try #require(TradingViewQuoteService.overnightQuote(for: "ANT", fallback: nil, snapshots: [traded], at: date))
        #expect(result.price == 86)
        #expect(result.name == "Anthropic")
        #expect(result.changeBasis == .unknown)
        #expect(result.regularSessionPrice == nil)
    }

    private func tencentLine(volume: String, open: String, price: String = "85") -> String {
        var fields = Array(repeating: "", count: 82)
        fields[0]="200";fields[1]="Anthropic";fields[2]="ANT.OQ";fields[3]=price;fields[4]="83";fields[5]=open;fields[6]=volume
        fields[30]="2026-11-19 10:00:00";fields[31]="2";fields[32]="2.4096";fields[46]="Anthropic, PBC";fields[56]="GP"
        return "v_usANT=\"" + fields.joined(separator: "~") + "\""
    }
}
