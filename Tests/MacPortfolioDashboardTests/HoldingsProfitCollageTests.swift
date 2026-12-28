import AppKit
import Foundation
import ImageIO
import Testing
@testable import MacPortfolioDashboard

@Suite("全部持仓未实现收益拼图", .serialized)
@MainActor struct HoldingsProfitCollageTests {
    private let date = Date()
    private func fixture() -> (PortfolioViewModel, () -> Void) {
        let id = "HoldingsCollage.\(UUID().uuidString)"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        let preferences = UserDefaults(suiteName: id)!
        preferences.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
        let snapshot = PortfolioSnapshot(cash: 0, holdings: [], historyDates: [], priceHistory: [:], indices: [], etfExposures: [], usdCnyRate: 7, dataDate: "2026-11-20")
        let model = PortfolioViewModel(snapshot: snapshot, storageDirectory: dir, preferences: preferences)
        model.quotes["USDCNY"] = Quote(symbol: "USDCNY", name: "美元人民币", price: 7, change: 0,
                                        changePct: 0, changeBasis: .previousClose, sector: nil,
                                        source: "腾讯行情", sourceTime: date, instrumentKind: .exchangeRate)
        model.quotes["USDHKD"] = Quote(symbol: "USDHKD", name: "美元港币", price: 7.8, change: 0,
                                        changePct: 0, changeBasis: .previousClose, sector: nil,
                                        source: "腾讯行情", sourceTime: date, instrumentKind: .exchangeRate)
        return (model, { try? FileManager.default.removeItem(at: dir); preferences.removePersistentDomain(forName: id) })
    }
    private func seed(_ model: PortfolioViewModel, count: Int) {
        let names = [
            ("MSFT", "微软"), ("ANT", "Anthropic"), ("512400", "南方中证申万有色金属交易型开放式指数证券投资基金"),
            ("NVDA", "英伟达"), ("GOOG", "谷歌-C"), ("HK00700", "腾讯控股"), ("FUTU", "富途控股"),
            ("QQQM", "纳斯达克100指数ETF-Invesco"), ("SMH", "半导体指数ETF-VanEck"), ("CRWV", "CoreWeave"), ("NIO", "蔚来")
        ]
        model.holdings = (0..<count).map { index in
            let sample = names[index % names.count]
            let symbol = index < names.count ? sample.0 : "QA\(index)"
            return Holding(code: symbol, name: sample.1 + (index < names.count ? "" : " \(index + 1)"), shares: Double(index + 1) * 5, cost: 100, price: index % 2 == 0 ? 112.34 : 87.66, priceChange: 0, priceChangePct: 0, sector: "测试行业")
        }
        model.quotes = Dictionary(uniqueKeysWithValues: model.holdings.map { h in
            (h.code, Quote(symbol: h.code, name: h.name, price: h.price, change: 0, changePct: 0, changeBasis: .unknown, sector: nil, source: "腾讯行情", sourceTime: date, sessionPhase: .regular))
        })
        model.customerName = "审样客户"
    }

    @Test("1/2/3/4/7持仓按市值权重冻结，组合长图尺寸有界", arguments: [1, 2, 3, 4, 7])
    func coverageAndLayout(count: Int) throws {
        let (model, cleanup) = fixture(); defer { cleanup() }
        seed(model, count: count)
        model.holdings.append(Holding(code: "ZERO", name: "已清仓", shares: 0, cost: 10, price: 20, priceChange: 0, priceChangePct: 0, sector: "测试"))
        let snapshot = model.holdingsProfitCollagePayload(generatedAt: date)
        #expect(snapshot.cards.map(\.symbol) == model.holdingsByPositionSize.filter { $0.shares > 0 }.map(\.code))
        #expect(snapshot.cards.count == count)
        #expect(snapshot.cards.allSatisfy { $0.generatedAt == date })
        let layout = try HoldingsCollageLayout(cards: snapshot.cards)
        #expect(layout.width == 1080 && layout.height <= HoldingsCollageLayout.maximumHeight)
        #expect(layout.pixelWidth > 0 && layout.pixelHeight > 0)
        #expect(abs(snapshot.cards.compactMap(\.marketValueWeight).reduce(0, +) - 100) < 0.001)
        #expect(snapshot.cards.first?.marketValueWeight ?? 0 >= snapshot.cards.last?.marketValueWeight ?? 0)
        model.holdings = []; model.quotes = [:]; model.customerName = "改名"
        #expect(snapshot.cards.count == count && snapshot.customerName == "审样客户")
    }

    @Test("按明细仓位降序跨币种比较，同仓位按代码排序")
    func crossCurrencyPositionOrder() {
        let (model, cleanup) = fixture(); defer { cleanup() }
        model.holdings = [
            Holding(code: "512400", name: "有色ETF", shares: 21, cost: 10, price: 50, priceChange: 0, priceChangePct: 0, sector: "ETF"),
            Holding(code: "MSFT", name: "微软", shares: 2, cost: 80, price: 100, priceChange: 0, priceChangePct: 0, sector: "软件"),
            Holding(code: "HK00700", name: "腾讯控股", shares: 7, cost: 20, price: 100, priceChange: 0, priceChangePct: 0, sector: "软件"),
            Holding(code: "ANT", name: "Anthropic", shares: 1, cost: 220, price: 200, priceChange: 0, priceChangePct: 0, sector: "软件")
        ]
        model.quotes = Dictionary(uniqueKeysWithValues: model.holdings.map { holding in
            (holding.code, Quote(symbol: holding.code, name: holding.name, price: holding.price, change: 0,
                                 changePct: 0, changeBasis: .unknown, sector: nil,
                                 source: "腾讯行情", sourceTime: date, sessionPhase: .regular))
        })
        model.applyExchangeRates([
            Quote(symbol: "USDCNY", name: "美元人民币", price: 7, change: 0, changePct: 0,
                  changeBasis: .previousClose, sector: nil, source: "测试", sourceTime: date, instrumentKind: .exchangeRate),
            Quote(symbol: "USDHKD", name: "美元港币", price: 7.8, change: 0, changePct: 0,
                  changeBasis: .previousClose, sector: nil, source: "测试", sourceTime: date, instrumentKind: .exchangeRate)
        ])
        let expected = ["ANT", "MSFT", "512400", "HK00700"]
        #expect(model.holdingsByPositionSize.map(\.code) == expected)
        let snapshot = model.holdingsProfitCollagePayload(generatedAt: date)
        #expect(snapshot.cards.map(\.symbol) == expected)
        let weights = Dictionary(uniqueKeysWithValues: snapshot.cards.compactMap { card in card.marketValueWeight.map { (card.symbol, $0) } })
        #expect(weights.count == 4)
        #expect(abs(weights.values.reduce(0, +) - 100) < 0.001)
        #expect((weights["ANT"] ?? 0) > (weights["512400"] ?? 0))
        #expect((weights["512400"] ?? 0) > (weights["HK00700"] ?? 0))
    }

    @Test("长持仓清单保留全量明细并将长图限制在2400像素设计高度")
    func longPortfolioHeightIsBounded() throws {
        let card = HoldingProfitSharePayload(symbol: "ANT", name: "Anthropic", unrealizedReturnPct: 12, generatedAt: date)
        let layout = try HoldingsCollageLayout(cards: Array(repeating: card, count: 500))
        #expect(layout.count == 500 && layout.height <= HoldingsCollageLayout.maximumHeight)
        #expect(layout.pixelWidth >= 1080 && layout.pixelHeight <= 4800)
    }

    @Test("金额开关使用真实股数及标的原币，未知行情保留卡位与缺失状态")
    func nativeAmountsAndMissing() throws {
        let (model, cleanup) = fixture(); defer { cleanup() }
        seed(model, count: 1)
        model.currency = .hkd
        let ant = Holding(code: "ANT", name: "Anthropic", shares: 5, cost: 102, price: 97.17, priceChange: 14.17, priceChangePct: 17.07, sector: "软件")
        let etf = Holding(code: "512400", name: "有色金属ETF", shares: 1000, cost: 2.265, price: 2.163, priceChange: 0, priceChangePct: 0, sector: "ETF")
        model.holdings = [ant, etf, Holding(code: "MISSING", name: "等待更新", shares: 3, cost: 10, price: 999, priceChange: 0, priceChangePct: 0, sector: "测试")]
        model.quotes = Dictionary(uniqueKeysWithValues: [ant, etf].map { h in (h.code, Quote(symbol: h.code, name: h.name, price: h.price, change: 0, changePct: 0, changeBasis: .unknown, sector: nil, source: "腾讯行情", sourceTime: date, sessionPhase: .regular)) })
        let off = model.holdingsProfitCollagePayload(generatedAt: date)
        #expect(off.cards.filter { $0.symbol != "MISSING" }.allSatisfy {
            $0.pnlAmountText == nil && $0.costText == nil && $0.currentPriceText == nil && $0.metricTitle == "总收益率"
        })
        model.shareCardsShowAmounts = true
        let on = model.holdingsProfitCollagePayload(generatedAt: date)
        let antCard = try #require(on.cards.first { $0.symbol == "ANT" })
        let etfCard = try #require(on.cards.first { $0.symbol == "512400" })
        #expect(antCard.pnlAmountText == "-$24.15" && antCard.costText == "$102.00" && antCard.currentPriceText == "$97.17")
        #expect(abs(antCard.unrealizedReturnPct + 24.15 / 510 * 100) < 0.000001)
        #expect(etfCard.pnlAmountText == "-¥102.00")
        #expect(on.cards.filter { $0.symbol != "MISSING" }.allSatisfy { $0.metricTitle == "总收益率" })
        let missing = try #require(on.cards.first { $0.symbol == "MISSING" })
        #expect(missing.unavailableReason == "等待行情" && missing.pnlAmountText == "—" && missing.currentPriceText == "—")
        #expect(!missing.unrealizedReturnPct.isFinite)
        #expect(antCard.unavailableReason == nil) // unknown IPO daily basis does not erase real unrealized P&L
    }

    @Test("顶部概览只汇总导出持仓未实现收益，跨币种同快照换算且不含现金")
    func portfolioOverview() throws {
        let (model, cleanup) = fixture(); defer { cleanup() }
        let ant = Holding(code: "ANT", name: "Anthropic", shares: 5, cost: 102, price: 97.17, priceChange: 0, priceChangePct: 0, sector: "软件")
        let etf = Holding(code: "512400", name: "有色ETF", shares: 1000, cost: 2, price: 2.1, priceChange: 0, priceChangePct: 0, sector: "ETF")
        let zero = Holding(code: "ZERO", name: "已清仓", shares: 0, cost: 10, price: 999, priceChange: 0, priceChangePct: 0, sector: "测试")
        model.holdings = [ant, etf, zero]
        model.quotes = Dictionary(uniqueKeysWithValues: [ant, etf].map { h in (h.code, Quote(symbol: h.code, name: h.name, price: h.price, change: 0, changePct: 0, changeBasis: .unknown, sector: nil, source: "腾讯行情", sourceTime: date)) })
        model.applyExchangeRates([
            Quote(symbol: "USDCNY", name: "美元人民币", price: 7, change: 0, changePct: 0,
                  changeBasis: .previousClose, sector: nil, source: "测试", sourceTime: date, instrumentKind: .exchangeRate),
            Quote(symbol: "USDHKD", name: "美元港币", price: 7.8, change: 0, changePct: 0,
                  changeBasis: .previousClose, sector: nil, source: "测试", sourceTime: date, instrumentKind: .exchangeRate)
        ])
        model.cashBalances = [.usd: 999999, .cny: 888888]
        model.cashBalance = 777777
        model.shareCardsShowAmounts = true
        let expectedPnl = model.valueInBaseCurrency(ant.pnl, currency: .usd) + model.valueInBaseCurrency(etf.pnl, currency: .cny)
        let expectedCost = model.valueInBaseCurrency(ant.costBasis, currency: .usd) + model.valueInBaseCurrency(etf.costBasis, currency: .cny)
        for currency in Currency.allCases {
            model.currency = currency
            let summary = try #require(model.holdingsProfitCollagePayload(generatedAt: date).summary)
            #expect(summary.amountText == PortfolioStatusBarStyle.signedAmount(model.valueFromBaseCurrency(expectedPnl, to: currency), currency: currency))
            #expect(abs(try #require(summary.returnPct) - expectedPnl / expectedCost * 100) < 0.000001)
            #expect(summary.profitableCount == 1 && summary.losingCount == 1 && summary.flatCount == 0 && summary.missingCount == 0)
        }
        model.shareCardsShowAmounts = false
        let frozen = model.holdingsProfitCollagePayload(generatedAt: date)
        #expect(frozen.summary?.amountText == nil && frozen.summary?.returnPct != nil)
        model.quotes.removeValue(forKey: "ANT")
        let partial = try #require(model.holdingsProfitCollagePayload(generatedAt: date).summary)
        #expect(partial.missingCount == 1)
        #expect(abs(try #require(partial.returnPct) - 5) < 0.000001)
        model.quotes = [:]
        let absent = try #require(model.holdingsProfitCollagePayload(generatedAt: date).summary)
        #expect(absent.returnPct == nil && absent.amountText == nil && absent.missingCount == 2)
        #expect(frozen.summary?.missingCount == 0)
        model.holdings = [Holding(code: "ANT", name: "Anthropic", shares: 5, cost: 0, price: 97, priceChange: 0, priceChangePct: 0, sector: "软件")]
        model.quotes["ANT"] = Quote(symbol: "ANT", name: "Anthropic", price: 97, change: 0, changePct: 0, changeBasis: .unknown, sector: nil, source: "腾讯行情", sourceTime: date)
        let noCost = model.holdingsProfitCollagePayload(generatedAt: date)
        #expect(noCost.cards.first?.unavailableReason == "成本待补充")
        #expect(noCost.summary?.returnPct == nil && noCost.summary?.missingCount == 1)
    }

    @Test("盘中组合收益率按逐项昨收成本加权，权重按折算现市值")
    func intradaySummaryUsesWeightedCloseBasis() throws {
        let (model, cleanup) = fixture(); defer { cleanup() }
        model.currency = .usd
        model.quoteRefreshNow = { date }
        model.holdings = [
            Holding(code: "AAPL", name: "Apple", shares: 10, cost: 90, price: 110, priceChange: 0, priceChangePct: 0, sector: "科技"),
            Holding(code: "NVDA", name: "NVIDIA", shares: 1, cost: 180, price: 200, priceChange: 0, priceChangePct: 0, sector: "科技")
        ]
        model.quotes = [
            "AAPL": Quote(symbol: "AAPL", name: "Apple", price: 110, change: 10, changePct: 10,
                          changeBasis: .previousClose, sector: nil, source: "腾讯行情", sourceTime: date, sessionPhase: .regular),
            "NVDA": Quote(symbol: "NVDA", name: "NVIDIA", price: 200, change: 20, changePct: 11.11,
                          changeBasis: .previousClose, sector: nil, source: "腾讯行情", sourceTime: date, sessionPhase: .regular)
        ]
        let snapshot = model.holdingsProfitCollagePayload(scope: .daily, generatedAt: date)
        #expect(snapshot.scope == .daily)
        #expect(abs((snapshot.summary?.returnPct ?? 0) - 120.0 / 1180.0 * 100) < 0.000001)
        let weights = Dictionary(uniqueKeysWithValues: snapshot.cards.compactMap { card in card.marketValueWeight.map { (card.symbol, $0) } })
        #expect(abs((weights["AAPL"] ?? 0) - 1100.0 / 1300.0 * 100) < 0.001)
        #expect(abs((weights["NVDA"] ?? 0) - 200.0 / 1300.0 * 100) < 0.001)
    }

    @Test("缺汇率时持仓原币收益率仍可见，组合总额不假装完整")
    func nativeReturnSurvivesMissingSummaryFX() throws {
        let (model, cleanup) = fixture(); defer { cleanup() }
        model.currency = .cny
        model.quoteRefreshNow = { date }
        model.holdings = [Holding(code: "AAPL", name: "Apple", shares: 10, cost: 90, price: 110,
                                  priceChange: 0, priceChangePct: 0, sector: "科技")]
        model.quotes = ["AAPL": Quote(symbol: "AAPL", name: "Apple", price: 110, change: 0, changePct: 0,
                                       changeBasis: .unknown, sector: nil, source: "腾讯行情", sourceTime: date)]
        model.shareCardsShowAmounts = true

        let snapshot = model.holdingsProfitCollagePayload(generatedAt: date)
        let card = try #require(snapshot.cards.first)
        #expect(card.unavailableReason == nil)
        #expect(abs(card.unrealizedReturnPct - 22.2222222222) < 0.000001)
        #expect(card.pnlAmountText == "+$200.00")
        #expect(card.marketValueWeight == nil)
        #expect(snapshot.summary?.returnPct == nil && snapshot.summary?.amountText == nil)
        #expect(snapshot.summary?.missingCount == 1)
    }

    @Test("空集、非法卡片、渲染中取消不改变剪贴板，也不复制部分图")
    func failedExportPreservesClipboard() async throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("CollageFailure.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString("保留原始内容", forType: .string)
        let invalid = HoldingProfitSharePayload(symbol: "BAD", name: "无效", unrealizedReturnPct: .nan, generatedAt: date)
        for cards in [[], [invalid]] {
            do { try await HoldingsProfitCollageExporter.copy(.init(generatedAt: date, customerName: "测试", cards: cards), to: pasteboard); Issue.record("expected failure") } catch { }
            #expect(pasteboard.string(forType: .string) == "保留原始内容")
        }
        let (model, cleanup) = fixture(); defer { cleanup() }
        seed(model, count: 4)
        let snapshot = model.holdingsProfitCollagePayload(generatedAt: date)
        let task = Task { @MainActor in
            try await HoldingsProfitCollageExporter.copy(snapshot, to: pasteboard) { done, _ in
                if done == 0 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do { try await task.value; Issue.record("expected cancellation") } catch { #expect(error is CancellationError) }
        #expect(pasteboard.string(forType: .string) == "保留原始内容")
    }

    @Test("完整七持仓单击路径一次提交PNG与TIFF到剪贴板")
    func completeClipboardCommit() async throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("CollageSuccess.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString("旧文本", forType: .string)
        let (model, cleanup) = fixture(); defer { cleanup() }
        seed(model, count: 7)
        model.shareCardsShowAmounts = true
        let snapshot = model.holdingsProfitCollagePayload(generatedAt: date)
        let layout = try HoldingsCollageLayout(cards: snapshot.cards)
        var completed = 0
        try await HoldingsProfitCollageExporter.copy(snapshot, to: pasteboard) { done, _ in completed = done }
        let png = try #require(pasteboard.data(forType: .png))
        let bitmap = try #require(NSBitmapImageRep(data: png))
        #expect(completed == 7 && bitmap.pixelsWide == layout.pixelWidth && bitmap.pixelsHigh == layout.pixelHeight)
        #expect(pasteboard.data(forType: .tiff) != nil)
        #expect(pasteboard.canReadObject(forClasses: [NSImage.self], options: nil))
        #expect(pasteboard.pasteboardItems?.count == 1)
        #expect(pasteboard.string(forType: .string) == nil)
    }

    @Test("剪贴板提交失败恢复之前的所有内容类型")
    func clipboardCommitFailure() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("CollageCommit.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let original = NSPasteboardItem()
        original.setString("原文", forType: .string)
        original.setData(Data([1, 2, 3]), forType: NSPasteboard.PasteboardType("com.langlicai.fixture"))
        pasteboard.writeObjects([original])
        let png = try HoldingProfitShareExporter.pngData(for: .init(symbol: "ANT", name: "Anthropic", unrealizedReturnPct: -4.74, generatedAt: date))
        let image = try ShareClipboard.preparePNG(png)
        #expect(throws: ShareClipboard.CopyError.self) { try ShareClipboard.copyPrepared(image, to: pasteboard, writer: { _ in false }) }
        #expect(pasteboard.string(forType: .string) == "原文")
        #expect(pasteboard.data(forType: NSPasteboard.PasteboardType("com.langlicai.fixture")) == Data([1, 2, 3]))
    }

    @Test("1/2/3/4/7/11张及40张星轨组合卡实际渲染PNG和TIFF，完整尺寸与末尾可见", .enabled(if: ProcessInfo.processInfo.environment["LANGLICAI_COLLAGE_QA_DIR"]?.isEmpty == false))
    func renderPreviews() async throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LANGLICAI_COLLAGE_QA_DIR"]!)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let (model, cleanup) = fixture(); defer { cleanup() }
        var manifest: [[String: Any]] = []
        for count in [1, 2, 3, 4, 7, 11, 40] {
            seed(model, count: count)
            model.shareCardsShowAmounts = count != 3
            if count == 7 || count == 11 {
                model.quotes.removeValue(forKey: "FUTU")
            }
            var snapshot = model.holdingsProfitCollagePayload(generatedAt: date)
            snapshot.prefersDarkAppearance = count.isMultiple(of: 2)
            let layout = try HoldingsCollageLayout(cards: snapshot.cards)
            var progress: [Int] = []
            let start = ContinuousClock.now
            let image = try await HoldingsProfitCollageExporter.render(snapshot) { done, _ in progress.append(done) }
            #expect(progress == [0, count])
            let bitmap = try #require(NSBitmapImageRep(data: image.png))
            #expect(bitmap.pixelsWide == layout.pixelWidth && bitmap.pixelsHigh == layout.pixelHeight)
            let tiff = try #require(CGImageSourceCreateWithData(image.tiff as CFData, nil))
            let properties = try #require(CGImageSourceCopyPropertiesAtIndex(tiff, 0, nil) as? [CFString: Any])
            #expect((properties[kCGImagePropertyPixelHeight] as? Int) == layout.pixelHeight)
            let bottom = try #require(bitmap.colorAt(x: layout.pixelWidth / 2, y: layout.pixelHeight - 8))
            #expect(bottom.alphaComponent > 0.99) // footer/background remains present at the bottom edge
            let name = "collage-\(count)-\(model.shareCardsShowAmounts ? "amounts" : "rates").png"
            try image.png.write(to: folder.appendingPathComponent(name))
            manifest.append(["file": name, "count": count, "dark": snapshot.prefersDarkAppearance, "width": bitmap.pixelsWide, "height": bitmap.pixelsHigh, "duration": String(describing: start.duration(to: .now)), "symbols": snapshot.cards.map(\.symbol)])
        }
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("manifest.json"))
    }
}
