import AppKit
import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("老虎证券 TIGR 完整接入", .serialized)
@MainActor struct TigerBrokersSupportTests {
    private let listing = USSecurityIdentity.tigerBrokers

    @Test("官方代码与公司别名贯通查询、新闻和语音记账")
    func identityAndDiscovery() throws {
        for input in ["tigr", "ＴＩＧＲ", "NASDAQ:TIGR", "BOATS:TIGR", "usTIGR", "TIGR.OQ", "TIGR.US"] + listing.aliases {
            #expect(TradingMarket.normalizedSymbol(input) == "TIGR")
            #expect(TencentQuoteService.lookupSymbol(from: input, market: .us) == "TIGR")
            #expect(TencentQuoteService.tencentCode(for: input) == "usTIGR")
        }
        for input in ["NYSE:TIGR", "HKEX:TIGR", "CRYPTO:TIGR", "TIGR.HK", "TIGR-USDT", "TIGR/USDT"] {
            #expect(TencentQuoteService.lookupSymbol(from: input, market: .us) == nil)
            #expect(TradingMarket.normalizedSymbol(input) != "TIGR")
            #expect(!USSecurityIdentity.mentions(listing, in: input))
        }
        #expect(TencentQuoteService.lookupSymbol(from: "TIGR", market: .hongKong) == nil)
        #expect(USSecurityIdentity.primaryTicker(for: "TIGR") == "NASDAQ:TIGR")
        #expect(StockTokenCatalog.rows(for: .us).flatMap { $0 }.filter { $0 == "TIGR" }.count == 1)
        #expect(StockTokenCatalog.mixedRows.flatMap { $0 }.filter { $0 == "TIGR" }.count == 1)

        for input in ["老虎证券", "Tiger Brokers", "UP Fintech Holding Limited", "NASDAQ:TIGR"] {
            let draft = try VoiceLedgerParser.parse("买入\(input)三股，每股四美元", securities: [], defaultCurrency: .hkd)
            #expect(draft.symbol == "TIGR" && draft.name == "老虎证券")
            #expect(draft.currency == .usd && draft.price == "4" && draft.shares == "3")
            let question = "请查\(input)最新公告"
            let query = DeepSeekOnlineClient.publicQuery(messages: [["role": "user", "content": question + "，客户测试名余额12345"]])
            #expect(query.contains("TIGR") && !query.contains("测试名") && !query.contains("12345"))
            let plan = EastmoneyLiveContextPlanner.makePlan(question: question, conversationContext: "", references: [])
            #expect(plan.references.map(\.code) == ["TIGR"] && plan.shouldFetch)
        }
        #expect(throws: PortfolioLedgerCSV.Failure.self) {
            try VoiceLedgerParser.parse("买入NYSE:TIGR三股，每股四美元", securities: [], defaultCurrency: .usd)
        }
        let timestamp = Date()
        let newsURL = try #require(URL(string: "https://ir.itigerup.com"))
        let news = MarketNewsItem(title: "Tiger Brokers 发布最新财报", publishedAt: timestamp, source: .cls, url: newsURL, summary: nil)
        #expect(HoldingNewsKeywordWhitelist.matchingKeywords(for: news).contains("Tiger Brokers"))
    }

    @Test("搜索实际使用选定行情路径，夜盘断流保留原成交及时间")
    func selectedSessionAndCache() async throws {
        let (model, directory, clean) = fixture()
        defer { clean() }
        let before = model.transactions
        #expect(model.tokenDisplayName(for: "TIGR") == "老虎证券")
        #expect(model.tokenFullName(for: "TIGR") == "UP Fintech Holding Limited")
        #expect(model.tokenSector(for: "TIGR") == "证券经纪")
        #expect(model.securityProfiles["TIGR"]?.vendorSymbol == "NASDAQ:TIGR")
        #expect(model.securityProfiles["TIGR"]?.aliases?.contains("测试已有别名") == true)

        let saleTime = instant("2026-11-25T03:00:00Z")
        let close = instant("2026-11-24T21:00:00Z")
        let oldSale = TradingViewSocketQuote(ticker: "BOATS:TIGR", price: 4.1, time: saleTime, change: nil, changePct: nil, volume: 42)
        let primary = TradingViewSocketQuote(ticker: "NASDAQ:TIGR", price: 4, time: close, change: 0.2, changePct: 5, volume: 42)
        let quote = try #require(TradingViewQuoteService.overnightQuote(for: "TIGR", fallback: nil, snapshots: [oldSale, primary], at: saleTime))
        #expect(quote.changeBasis == .regularClose && quote.regularSessionPrice == 4)
        #expect(quote.name == "老虎证券" && quote.sessionPhase == .overnight)
        model.quoteRefreshNow = { saleTime }
        model.quoteDataSourceMode = .tencentOnly
        let regular = regularQuote(time: close)
        model.quoteRefreshTencentFetcher = { symbols in
            #expect(symbols == ["TIGR"])
            return [regular]
        }
        model.quoteRefreshExtendedFetcher = { _, _ in
            Issue.record("盘中专用模式不应为 TIGR 读取延长时段")
            return []
        }
        await model.searchTencentQuote(input: "老虎證券", market: .us)
        #expect(model.tencentSymbolSearchResult?.vendorSymbol == "TIGR.OQ")
        #expect(model.trackedSecurities.filter { $0.symbol == "TIGR" }.count == 1)
        #expect(model.transactions == before && model.holdings.isEmpty)

        model.quoteDataSourceMode = .automatic
        model.quoteRefreshExtendedFetcher = { symbols, phase in
            #expect(symbols == ["TIGR"] && phase == .overnight)
            return [quote]
        }
        await model.searchTencentQuote(input: "NASDAQ:TIGR", market: .us)
        #expect(model.tokenQuote(for: "TIGR")?.vendorSymbol == "BOATS:TIGR")
        #expect(OvernightQuoteStore(directoryURL: directory).load()["TIGR"]?.sourceTime == saleTime)

        let postmarket = Quote(symbol: "TIGR", name: "老虎证券", price: 5, change: 1, changePct: 25, changeBasis: .regularClose,
                              sector: nil, source: "TradingView盘后", sourceTime: instant("2026-11-25T00:45:00Z"),
                              sessionPhase: .postmarket, vendorSymbol: "NASDAQ:TIGR", instrumentKind: .stock)
        model.quoteRefreshNow = { saleTime.addingTimeInterval(30 * 60) }
        model.quoteRefreshExtendedFetcher = { _, _ in [postmarket] }
        await model.searchTencentQuote(input: "UP Fintech Holding Limited", market: .us)
        #expect(model.tencentSymbolSearchResult?.sourceTime == saleTime)
        #expect(model.tencentSymbolSearchResult?.price == 4.1)
        #expect(model.tencentSymbolSearchResult?.availability == .cached)
        #expect(model.securityProfiles["TIGR"]?.vendorSymbol == "NASDAQ:TIGR")
        #expect(model.transactions == before)
    }

    @Test("真实腾讯盘中及公司资料、TradingView 盘前与历史 BOATS 成交", .enabled(if: ProcessInfo.processInfo.environment["LANGLICAI_TIGR_LIVE"] != nil))
    func publicProviders() async throws {
        let now = Date()
        let quotes = try await TencentQuoteService().fetch(symbols: [listing.symbol])
        let quote = try #require(quotes.first { $0.symbol == listing.symbol })
        #expect(quote.vendorSymbol == "TIGR.OQ" && quote.name == listing.name && quote.price > 0 && quote.instrumentKind == .stock)
        let enrichment = await TencentMarketDataService().enrichment(for: quote)
        let metadata = try #require(enrichment.metadata)
        #expect(metadata.fullName?.caseInsensitiveCompare(listing.fullName) == .orderedSame)
        print("TIGR Tencent \(quote.vendorSymbol ?? "") \(quote.price) \(quote.sourceTime.ISO8601Format()) industry=\(metadata.sector ?? "")")

        let scanDate = try #require(USMarketCalendar.calendar.date(bySettingHour: 9, minute: 29, second: 0, of: now))
        let premarket = try await TradingViewQuoteService().fetch(symbols: [listing.symbol], preferredSession: .premarket, at: scanDate)
        let pre = try #require(premarket.first { $0.sessionPhase == .premarket })
        #expect(pre.vendorSymbol == listing.primaryTicker && pre.price > 0 && pre.changeBasis == .previousClose)
        print("TIGR TradingView \(pre.vendorSymbol ?? "") \(pre.sessionPhase.rawValue) \(pre.price) \(pre.sourceTime.ISO8601Format())")
        let snapshots = try await TradingViewOvernightService(session: .shared).fetch(tickers: ["BOATS:TIGR", listing.primaryTicker])
        let night = try #require(snapshots.first { $0.ticker == "BOATS:TIGR" })
        #expect(night.price > 0 && night.time <= now && (night.volume ?? 0) > 0)
        print("TIGR TradingView \(night.ticker) \(night.price) \(night.time.ISO8601Format()) volume=\(night.volume ?? 0)")
    }

    @Test("隔离记账、原币收益、透明分享图标、个股分享与持仓拼图")
    func ledgerAndArtwork() async throws {
        let (model, _, clean) = fixture()
        defer { clean() }
        model.isQuoteFetchingPaused = true
        let date = instant("2026-11-25T15:00:00Z")
        #expect(!model.addTransaction(kind: .buy, symbol: "NYSE:TIGR", name: "", shares: 3, price: 4, amount: 0, date: date))
        #expect(model.addTransaction(kind: .buy, symbol: "Tiger Brokers", name: "", shares: 3, price: 4, amount: 0, currency: .hkd, date: date))
        let transaction = try #require(model.transactions.first)
        #expect(transaction.symbol == "TIGR" && transaction.currency == .usd && transaction.amount == 12)
        let holding = try #require(model.holdings.first)
        #expect(holding.code == "TIGR" && holding.name == "老虎证券" && holding.currency == .usd)
        #expect(model.newsFilterKeywords.contains("UP Fintech Holding Limited"))

        let pricedHolding = Holding(code: "TIGR", name: holding.name, shares: holding.shares,
                                    cost: 4, price: 4.5, priceChange: 0.5, priceChangePct: 12.5, sector: holding.sector)
        let futu = Holding(code: "FUTU", name: "富途控股", shares: 2, cost: 100, price: 90, priceChange: -10, priceChangePct: -10, sector: "资本市场")
        model.holdings = [pricedHolding, futu]
        model.quotes = ["TIGR": regularQuote(time: date, price: 4.5),
                        "FUTU": Quote(symbol: "FUTU", name: futu.name, price: 90, change: -10, changePct: -10,
                                      changeBasis: .previousClose, sector: futu.sector, source: "腾讯行情", sourceTime: date, sessionPhase: .regular)]
        model.currency = .cny
        model.shareCardsShowAmounts = true
        let collage = model.holdingsProfitCollagePayload(generatedAt: date)
        let card = try #require(collage.cards.first { $0.symbol == "TIGR" })
        #expect(card.currentPriceText == "$4.50" && card.costText == "$4.00" && card.pnlAmountText == "+$1.50")
        let art = try #require(HoldingShareLogoLibrary.artwork(for: "TIGR"))
        #expect(art.isVector)
        let alpha = try #require(art.image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        #expect(alpha.colorAt(x: 0, y: 0)?.alphaComponent == 0)
        #expect(alpha.colorAt(x: alpha.pixelsWide / 2, y: alpha.pixelsHigh / 2)?.alphaComponent == 1)
        let single = try HoldingProfitShareExporter.pngData(for: card)
        let combined = try await HoldingsProfitCollageExporter.render(collage) { _, _ in }
        #expect(NSBitmapImageRep(data: single) != nil && NSBitmapImageRep(data: combined.png) != nil)

        if let path = ProcessInfo.processInfo.environment["LANGLICAI_SECURITIES_PREVIEW_DIR"] {
            let output = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try single.write(to: output.appendingPathComponent("TIGR-单股分享.png"))
            try combined.png.write(to: output.appendingPathComponent("TIGR-持仓拼图.png"))
        }
    }

    private func fixture() -> (PortfolioViewModel, URL, () -> Void) {
        let tag = "TigerBrokersTests.\(UUID().uuidString)"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(tag)
        let preferences = UserDefaults(suiteName: tag)!
        preferences.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
        SecurityProfileStore(directoryURL: directory).save(["TIGR": SecurityProfile(
            symbol: "TIGR", name: "--", sector: "--", source: "旧测试", updatedAt: Date(),
            fullName: "--", aliases: ["测试已有别名"], vendorSymbol: "TIGR.OQ", metadataUpdatedAt: Date()
        )])
        let snapshot = PortfolioSnapshot(cash: 100, holdings: [], historyDates: [], priceHistory: [:], indices: [], etfExposures: [], usdCnyRate: 7, dataDate: "2026-11-25")
        let model = PortfolioViewModel(snapshot: snapshot, storageDirectory: directory, preferences: preferences)
        return (model, directory, { try? FileManager.default.removeItem(at: directory); preferences.removePersistentDomain(forName: tag) })
    }

    private func instant(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }

    private func regularQuote(time: Date, price: Double = 4) -> Quote {
        Quote(symbol: "TIGR", name: listing.name, price: price, change: 0.1, changePct: 2.5, changeBasis: .previousClose,
              sector: listing.sector, source: "腾讯行情", sourceTime: time, sessionPhase: .regular, vendorSymbol: "TIGR.OQ", instrumentKind: .stock)
    }
}
