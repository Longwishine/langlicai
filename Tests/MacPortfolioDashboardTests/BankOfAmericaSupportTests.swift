import AppKit
import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("美国银行 BAC 支持", .serialized)
@MainActor struct BankOfAmericaSupportTests {
    private let listing = USSecurityIdentity.bankOfAmerica

    @Test("NYSE 身份贯通搜索、新闻和语音，拒绝错误交易所与近似代码")
    func identityAndDiscovery() throws {
        for input in ["bac", "ＢＡＣ", "NYSE:BAC", "BOATS:BAC", "usBAC", "BAC.N", "BAC.US"] + listing.aliases {
            #expect(TradingMarket.normalizedSymbol(input) == "BAC")
            #expect(TencentQuoteService.lookupSymbol(from: input, market: .us) == "BAC")
            #expect(TencentQuoteService.tencentCode(for: input) == "usBAC")
            #expect(USSecurityIdentity.mentions(listing, in: input))
        }
        for input in ["NASDAQ:BAC", "BAC.OQ", "HKEX:BAC", "BAC.HK", "BAC/USDT", "BAC-USDT"] {
            #expect(TencentQuoteService.lookupSymbol(from: input, market: .us) == nil)
            #expect(!USSecurityIdentity.mentions(listing, in: input))
        }
        for input in ["BACON", "ABAC", "BAC.PA", "BACK"] {
            #expect(!USSecurityIdentity.mentions(listing, in: input))
        }
        #expect(TencentQuoteService.lookupSymbol(from: "BAC", market: .hongKong) == nil)
        #expect(listing.primaryTicker == "NYSE:BAC")
        #expect(StockTokenCatalog.usRows.flatMap { $0 }.filter { $0 == "BAC" }.count == 1)
        #expect(StockTokenCatalog.mixedRows.flatMap { $0 }.filter { $0 == "BAC" }.count == 1)
        for input in ["美国银行", "美銀", "Bank of America Corporation", "BofA", "NYSE:BAC"] {
            let draft = try VoiceLedgerParser.parse("买入\(input)两股，每股四十美元", securities: [], defaultCurrency: .cny)
            #expect(draft.symbol == "BAC" && draft.name == "美国银行" && draft.currency == .usd)
            let question = "\(input)的最新公告，客户测试名，余额12345"
            let query = DeepSeekOnlineClient.publicQuery(messages: [["role": "user", "content": question]])
            #expect(query.contains("BAC") && !query.contains("测试名") && !query.contains("12345"))
            let plan = EastmoneyLiveContextPlanner.makePlan(question: question, conversationContext: "", references: [])
            #expect(plan.references.map(\.code) == ["BAC"] && plan.shouldFetch)
        }
        #expect(throws: PortfolioLedgerCSV.Failure.self) {
            try VoiceLedgerParser.parse("买入NASDAQ:BAC两股，每股四十美元", securities: [], defaultCurrency: .usd)
        }
        let news = MarketNewsItem(title: "Bank of America 公布季度业绩", publishedAt: Date(), source: .cls,
                                 url: URL(string: "https://investor.bankofamerica.com")!, summary: nil)
        #expect(HoldingNewsKeywordWhitelist.matchingKeywords(for: news).contains("Bank of America"))
    }

    @Test("旧资料修复、选定报价路径、美元收益与透明分享图实际渲染")
    func portfolioAndArtwork() async throws {
        let (model, _, clean) = fixture()
        defer { clean() }
        #expect(model.tokenDisplayName(for: "BAC") == listing.name)
        #expect(model.tokenFullName(for: "BAC") == listing.fullName)
        #expect(model.tokenSector(for: "BAC") == "银行")
        #expect(model.securityProfiles["BAC"]?.vendorSymbol == "NYSE:BAC")
        #expect(model.securityProfiles["BAC"]?.aliases?.contains("原有别名") == true)
        let originalTransactions = model.transactions
        let date = instant("2026-11-25T15:00:00Z")
        model.quoteDataSourceMode = .tencentOnly
        model.quoteRefreshTencentFetcher = { symbols in
            #expect(symbols == ["BAC"])
            return [Quote(symbol: "BAC", name: "--", price: 50, change: -2, changePct: -100 / 26,
                          changeBasis: .previousClose, sector: nil, source: "腾讯行情", sourceTime: date,
                          sessionPhase: .regular, vendorSymbol: "BAC.N", instrumentKind: .stock)]
        }
        model.quoteRefreshExtendedFetcher = { _, _ in
            Issue.record("盘中专用设置不应被 BAC 接入改变")
            return []
        }
        await model.searchTencentQuote(input: "美国银行", market: .us)
        #expect(model.tencentSymbolSearchResult?.vendorSymbol == "BAC.N")
        #expect(model.trackedSecurities.filter { $0.symbol == "BAC" }.count == 1)
        #expect(model.transactions == originalTransactions && model.holdings.isEmpty)
        model.isQuoteFetchingPaused = true
        #expect(!model.addTransaction(kind: .buy, symbol: "NASDAQ:BAC", name: "", shares: 2, price: 40, amount: 0, date: date))
        #expect(model.addTransaction(kind: .buy, symbol: "美银", name: "", shares: 2, price: 40, amount: 0, currency: .hkd, date: date))
        #expect(model.transactions.first?.symbol == "BAC" && model.transactions.first?.currency == .usd)
        #expect(model.holdings.first?.name == listing.name && model.holdings.first?.sector == "银行")
        model.currency = .cny
        model.shareCardsShowAmounts = true
        let payload = model.holdingsProfitCollagePayload(generatedAt: date)
        let card = try #require(payload.cards.first { $0.symbol == "BAC" })
        #expect(card.currentPriceText == "$50.00" && card.costText == "$40.00" && card.pnlAmountText == "+$20.00")
        let artwork = try #require(HoldingShareLogoLibrary.artwork(for: "Bank of America"))
        #expect(artwork.isVector)
        let bitmap = try #require(artwork.image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        #expect(bitmap.colorAt(x: 0, y: 0)?.alphaComponent == 0)
        #expect(ResourceImageCache.image(named: "logo-bac", subdirectory: "Logos") != nil)
        let single = try HoldingProfitShareExporter.pngData(for: card)
        let collage = try await HoldingsProfitCollageExporter.render(payload) { _, _ in }
        #expect(NSBitmapImageRep(data: single) != nil && NSBitmapImageRep(data: collage.png) != nil)
        if let path = ProcessInfo.processInfo.environment["LANGLICAI_SECURITIES_PREVIEW_DIR"] {
            let output = URL(fileURLWithPath: path)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try single.write(to: output.appendingPathComponent("BAC-单股分享.png"))
            try collage.png.write(to: output.appendingPathComponent("BAC-持仓拼图.png"))
        }
    }

    @Test("NYSE 常规收盘作为 BOATS 夜盘基准，断流沿用上次成交")
    func overnightRetention() async throws {
        let (model, directory, clean) = fixture()
        defer { clean() }
        let close = instant("2026-11-24T21:00:00Z")
        let sale = instant("2026-11-25T03:00:00Z")
        let snapshots = [TradingViewSocketQuote(ticker: "BOATS:BAC", price: 51, time: sale, change: -5, changePct: -10, volume: 100),
                         TradingViewSocketQuote(ticker: "NYSE:BAC", price: 50, time: close, change: -2, changePct: -100 / 26, volume: 100)]
        let night = try #require(TradingViewQuoteService.overnightQuote(for: "BAC", fallback: nil, snapshots: snapshots, at: sale))
        #expect(night.price == 51 && night.change == 1 && night.changePct == 2 && night.regularSessionPrice == 50)
        #expect(night.changeBasis == .regularClose && night.name == listing.name && night.sector == "银行")
        model.quoteRefreshNow = { sale }
        model.quoteDataSourceMode = .automatic
        model.quoteRefreshTencentFetcher = { _ in [] }
        model.quoteRefreshExtendedFetcher = { symbols, phase in
            #expect(symbols == ["BAC"] && phase == .overnight)
            return [night]
        }
        await model.searchTencentQuote(input: "NYSE:BAC", market: .us)
        #expect(OvernightQuoteStore(directoryURL: directory).load()["BAC"]?.sourceTime == sale)
        model.quoteRefreshNow = { sale.addingTimeInterval(1800) }
        model.quoteRefreshExtendedFetcher = { _, _ in
            [Quote(symbol: "BAC", name: "美国银行", price: 49, change: -1, changePct: -2, changeBasis: .regularClose,
                   sector: "银行", source: "TradingView盘后", sourceTime: close.addingTimeInterval(3600),
                   sessionPhase: .postmarket, vendorSymbol: "NYSE:BAC", instrumentKind: .stock)]
        }
        await model.searchTencentQuote(input: "BofA", market: .us)
        #expect(model.tencentSymbolSearchResult?.price == 51 && model.tencentSymbolSearchResult?.sourceTime == sale)
        #expect(model.tencentSymbolSearchResult?.availability == .cached)
        #expect(model.securityProfiles["BAC"]?.vendorSymbol == "NYSE:BAC")
    }

    @Test("真实腾讯资料、NYSE 盘前与 BOATS 最近成交", .enabled(if: ProcessInfo.processInfo.environment["LANGLICAI_BAC_LIVE"] != nil))
    func publicProviders() async throws {
        let quote = try #require(try await TencentQuoteService().fetch(symbols: [listing.symbol]).first)
        #expect(quote.vendorSymbol == "BAC.N" && quote.name == listing.name && quote.price > 0 && quote.sector == "银行")
        let metadata = try #require(await TencentMarketDataService().enrichment(for: quote).metadata)
        #expect(metadata.fullName?.caseInsensitiveCompare(listing.fullName) == .orderedSame)
        print("BAC Tencent \(quote.vendorSymbol ?? "") \(quote.price) \(quote.sourceTime.ISO8601Format()) fullName=\(metadata.fullName ?? "")")
        // The provider may have no postmarket field during the current session.
        // Validate its latest published premarket on that quote's trading date.
        let premarketDate = try #require(USMarketCalendar.calendar.date(bySettingHour: 9, minute: 29, second: 0, of: quote.sourceTime))
        let extended = try await TradingViewQuoteService().fetch(symbols: [listing.symbol], preferredSession: .premarket, at: premarketDate)
        let pre = try #require(extended.first { $0.sessionPhase == .premarket })
        #expect(pre.vendorSymbol == listing.primaryTicker && pre.price > 0 && pre.changeBasis == .previousClose)
        print("BAC TradingView \(pre.vendorSymbol ?? "") \(pre.sessionPhase.rawValue) \(pre.price) \(pre.sourceTime.ISO8601Format())")
        let snapshots = try await TradingViewOvernightService(session: .shared).fetch(tickers: ["BOATS:BAC", listing.primaryTicker])
        let night = try #require(snapshots.first { $0.ticker == "BOATS:BAC" })
        #expect(night.price > 0 && night.time <= Date() && (night.volume ?? 0) > 0)
        print("BAC TradingView \(night.ticker) \(night.price) \(night.time.ISO8601Format()) volume=\(night.volume ?? 0)")
    }

    private func fixture() -> (PortfolioViewModel, URL, () -> Void) {
        let tag = "BACTests.\(UUID().uuidString)"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(tag)
        let preferences = UserDefaults(suiteName: tag)!
        preferences.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
        SecurityProfileStore(directoryURL: directory).save(["BAC": SecurityProfile(
            symbol: "BAC", name: "--", sector: "--", source: "隔离测试", updatedAt: Date(),
            fullName: "--", aliases: ["原有别名"], vendorSymbol: "NASDAQ:BAC", metadataUpdatedAt: Date()
        )])
        let snapshot = PortfolioSnapshot(cash: 200, holdings: [], historyDates: [], priceHistory: [:],
                                         indices: [], etfExposures: [], usdCnyRate: 7, dataDate: "2026-11-25")
        return (PortfolioViewModel(snapshot: snapshot, storageDirectory: directory, preferences: preferences), directory,
                { try? FileManager.default.removeItem(at: directory); preferences.removePersistentDomain(forName: tag) })
    }

    private func instant(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
}
