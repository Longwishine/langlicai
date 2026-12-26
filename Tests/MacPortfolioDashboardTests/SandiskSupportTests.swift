import AppKit
import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("闪迪 SNDK 上市标的支持", .serialized)
@MainActor struct SandiskSupportTests {
    private let listing = USSecurityIdentity.sandisk

    @Test("闪迪别名解析到独立上市 SNDK，和 WDC 及非 Nasdaq 同名标的分开")
    func identity() throws {
        for input in ["SNDK", "NASDAQ:SNDK", "BOATS:SNDK", "SNDK.OQ", "usSNDK"] + listing.aliases {
            #expect(TradingMarket.normalizedSymbol(input) == "SNDK")
            #expect(TencentQuoteService.lookupSymbol(from: input, market: .us) == "SNDK")
            #expect(TencentQuoteService.tencentCode(for: input) == "usSNDK")
        }
        for input in ["NYSE:SNDK", "HKEX:SNDK", "CRYPTO:SNDK", "SNDK/USDT"] {
            #expect(TencentQuoteService.lookupSymbol(from: input, market: .us) == nil)
            #expect(!USSecurityIdentity.mentions(listing, in: input))
        }
        #expect(TencentQuoteService.lookupSymbol(from: "NASDAQ:WDC", market: .us) == "WDC")
        #expect(!USSecurityIdentity.mentions(listing, in: "Western Digital 西部数据 WDC"))
        #expect(StockTokenCatalog.usRows.flatMap { $0 }.filter { $0 == "SNDK" }.count == 1)
        #expect(StockTokenCatalog.mixedRows.flatMap { $0 }.filter { $0 == "SNDK" }.count == 1)

        let draft = try VoiceLedgerParser.parse("买入闪迪两股，每股八十美元", securities: [], defaultCurrency: .cny)
        #expect(draft.symbol == "SNDK" && draft.name == "闪迪" && draft.currency == .usd)
        let question = "Sandisk Corporation的最新公告，客户姓名测试，账号12345"
        let publicQuery = DeepSeekOnlineClient.publicQuery(messages: [["role": "user", "content": question]])
        #expect(publicQuery.contains("SNDK") && !publicQuery.contains("姓名测试") && !publicQuery.contains("12345"))
        #expect(DeepSeekOnlineClient.ResearchRun(newsSymbols: ["SNDK"]).query.contains("SNDK"))
        let references = EastmoneyLiveContextPlanner.makePlan(question: question, conversationContext: "", references: []).references
        #expect(references.map(\.code) == ["SNDK"])
        let news = MarketNewsItem(title: "閃迪公告季度業績", publishedAt: Date(), source: .cls,
                                  url: URL(string: "https://investor.sandisk.com")!, summary: nil)
        #expect(HoldingNewsKeywordWhitelist.matchingKeywords(for: news).contains("閃迪"))
    }

    @Test("隔离搜索、资料占位修复、美元记账与 SNDK/WDC 分享区分")
    func isolatedPortfolioAndShares() async throws {
        let date = ISO8601DateFormatter().date(from: "2026-11-25T15:00:00Z")!
        let tag = "SandiskTests.\(UUID().uuidString)"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(tag)
        let preferences = UserDefaults(suiteName: tag)!
        preferences.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
        defer { try? FileManager.default.removeItem(at: directory); preferences.removePersistentDomain(forName: tag) }
        SecurityProfileStore(directoryURL: directory).save(["SNDK": SecurityProfile(
            symbol: "SNDK", name: "--", sector: "--", source: "隔离资料样本", updatedAt: date,
            fullName: "--", vendorSymbol: "SNDK.OQ", metadataUpdatedAt: Date()
        )])
        let wdc = Holding(code: "WDC", name: "西部数据", shares: 1, cost: 60, price: 50,
                          priceChange: -10, priceChangePct: -16.6667, sector: "存储设备")
        let snapshot = PortfolioSnapshot(cash: 200, holdings: [wdc], historyDates: [], priceHistory: [:],
                                         indices: [], etfExposures: [], usdCnyRate: 7, dataDate: "2026-11-25")
        let model = PortfolioViewModel(snapshot: snapshot, storageDirectory: directory, preferences: preferences)
        #expect(model.tokenFullName(for: "SNDK") == "Sandisk Corporation")
        #expect(model.tokenSector(for: "SNDK") == "存储设备")
        #expect(model.securityProfiles["SNDK"]?.vendorSymbol == "NASDAQ:SNDK")
        let quote = Quote(symbol: "SNDK", name: "--", price: 90, change: 10, changePct: 12.5,
                          changeBasis: .previousClose, sector: "--", source: "腾讯行情",
                          sourceTime: date, sessionPhase: .regular, vendorSymbol: "SNDK.OQ", instrumentKind: .stock)
        model.quotes["WDC"] = Quote(symbol: "WDC", name: wdc.name, price: wdc.price, change: wdc.priceChange,
                                    changePct: wdc.priceChangePct, changeBasis: .previousClose, sector: wdc.sector,
                                    source: "腾讯行情", sourceTime: date, sessionPhase: .regular, vendorSymbol: "WDC.OQ", instrumentKind: .stock)
        model.quoteDataSourceMode = .tencentOnly
        model.quoteRefreshTencentFetcher = { symbols in
            #expect(symbols == ["SNDK"])
            return [quote]
        }
        let originalTransactions = model.transactions
        await model.searchTencentQuote(input: "Sandisk Corporation", market: .us)
        #expect(model.tencentSymbolSearchResult?.symbol == "SNDK")
        #expect(model.trackedSecurities.contains { $0.symbol == "SNDK" && $0.name == "闪迪" })
        #expect(model.tokenSector(for: "SNDK") == "存储设备" && model.transactions == originalTransactions)
        model.isQuoteFetchingPaused = true
        #expect(!model.addTransaction(kind: .buy, symbol: "NYSE:SNDK", name: "", shares: 2, price: 80, amount: 0, date: date))
        #expect(model.addTransaction(kind: .buy, symbol: "閃迪", name: "", shares: 2, price: 80, amount: 0, currency: .hkd, date: date))
        #expect(model.transactions.first?.symbol == "SNDK" && model.transactions.first?.currency == .usd)
        #expect(model.holdings.contains { $0.code == "SNDK" && $0.name == "闪迪" && $0.shares == 2 })
        #expect(model.holdings.contains { $0.code == "WDC" && $0.shares == 1 })

        model.currency = .cny
        model.shareCardsShowAmounts = true
        let payload = model.holdingsProfitCollagePayload(generatedAt: date)
        let card = try #require(payload.cards.first { $0.symbol == "SNDK" })
        #expect(card.currentPriceText == "$90.00" && card.costText == "$80.00" && card.pnlAmountText == "+$20.00")
        #expect(payload.cards.contains { $0.symbol == "WDC" })
        let artwork = try #require(HoldingShareLogoLibrary.artwork(for: "Sandisk Corporation"))
        #expect(artwork.isVector)
        let bitmap = try #require(artwork.image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        #expect(bitmap.colorAt(x: 0, y: 0)?.alphaComponent == 0)
        let single = try HoldingProfitShareExporter.pngData(for: card)
        let combined = try await HoldingsProfitCollageExporter.render(payload) { _, _ in }
        #expect(NSBitmapImageRep(data: single) != nil && NSBitmapImageRep(data: combined.png) != nil)
        if let path = ProcessInfo.processInfo.environment["LANGLICAI_SECURITIES_PREVIEW_DIR"] {
            let output = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try single.write(to: output.appendingPathComponent("SNDK-单股分享.png"))
            try combined.png.write(to: output.appendingPathComponent("SNDK-持仓拼图.png"))
        }
    }

    @Test("真实 SNDK 腾讯行情及资料、NASDAQ 盘前和 BOATS 历史成交", .enabled(if: ProcessInfo.processInfo.environment["LANGLICAI_SNDK_LIVE"] != nil))
    func publicProviders() async throws {
        let now = Date()
        let quotes = try await TencentQuoteService().fetch(symbols: [listing.symbol])
        let quote = try #require(quotes.first { $0.symbol == listing.symbol })
        #expect(quote.vendorSymbol == "SNDK.OQ" && quote.name == listing.name && quote.price > 0 && quote.instrumentKind == .stock)
        let metadata = try #require(await TencentMarketDataService().enrichment(for: quote).metadata)
        #expect(metadata.fullName?.caseInsensitiveCompare(listing.fullName) == .orderedSame)
        print("SNDK Tencent \(quote.vendorSymbol ?? "") \(quote.price) \(quote.sourceTime.ISO8601Format()) industry=\(metadata.sector ?? "")")

        let scanDate = try #require(USMarketCalendar.calendar.date(bySettingHour: 9, minute: 29, second: 0, of: now))
        let extended = try await TradingViewQuoteService().fetch(symbols: [listing.symbol], preferredSession: .premarket, at: scanDate)
        let pre = try #require(extended.first { $0.sessionPhase == .premarket })
        #expect(pre.vendorSymbol == listing.primaryTicker && pre.price > 0 && pre.changeBasis == .previousClose)
        print("SNDK TradingView \(pre.vendorSymbol ?? "") \(pre.sessionPhase.rawValue) \(pre.price) \(pre.sourceTime.ISO8601Format())")

        let snapshots = try await TradingViewOvernightService(session: .shared).fetch(tickers: ["BOATS:SNDK", listing.primaryTicker])
        let night = try #require(snapshots.first { $0.ticker == "BOATS:SNDK" })
        #expect(night.price > 0 && night.time <= now && (night.volume ?? 0) > 0)
        print("SNDK TradingView \(night.ticker) \(night.price) \(night.time.ISO8601Format()) volume=\(night.volume ?? 0)")
    }
}
