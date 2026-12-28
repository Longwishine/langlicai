import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MacPortfolioDashboard

@Suite("分享金额、完整 minibar 与透明 ANT", .serialized)
@MainActor struct SharePresentationTests {
    @Test("金额默认不显示，重启记住；日收益和总收益使用各自口径及账户币种")
    func persistenceAndAmounts() throws {
        let f = fixture(); defer { f.cleanup() }
        let model = f.model
        let ant = Holding(code: "ANT", name: "Anthropic", shares: 100, cost: 100, price: 87.66, priceChange: -2, priceChangePct: -2, sector: "软件", market: .hongKong, currency: .hkd)
        #expect(ant.currency == .usd && ant.market == .us)
        #expect(PortfolioStatusBarStyle.signedAmount(ant.pnl, currency: ant.currency) == "-$1,234.00")
        let holding = Holding(code: "MSFT", name: "微软", shares: 10, cost: 90, price: 100, priceChange: -2, priceChangePct: -1.96, sector: "软件")
        let now = Date()
        model.quoteRefreshNow = { now }
        model.holdings = [holding]
        model.quotes = [holding.code: Quote(symbol: holding.code, name: holding.name, price: 100, change: -2, changePct: -1.96, changeBasis: .previousClose, sector: nil, source: "TradingView测试", sourceTime: now, sessionPhase: .regular)]
        #expect(!model.shareCardsShowAmounts)
        #expect(model.portfolioReturnSharePayload(scope: .daily)?.pnlAmountText == nil)
        #expect(model.portfolioReturnSharePayload(scope: .total)?.pnlAmountText == nil)
        model.shareCardsShowAmounts = true
        for currency in Currency.allCases {
            model.currency = currency
            let daily = try #require(model.portfolioReturnSharePayload(scope: .daily))
            let total = try #require(model.portfolioReturnSharePayload(scope: .total))
            #expect(daily.pnlAmountText == PortfolioStatusBarStyle.signedAmount(model.valueFromBaseCurrency(-20, to: currency), currency: currency))
            #expect(total.pnlAmountText == PortfolioStatusBarStyle.signedAmount(model.valueFromBaseCurrency(model.totalPnl, to: currency), currency: currency))
            #expect(daily.unrealizedReturnPct == model.todayPnlPct)
            #expect(abs(total.unrealizedReturnPct - model.totalPnlPct) < 0.000001)
        }
        let reloaded = PortfolioViewModel(snapshot: model.snapshot, storageDirectory: f.directory, preferences: f.preferences)
        #expect(reloaded.shareCardsShowAmounts)
        model.shareCardsShowAmounts = false
        #expect(!f.preferences.bool(forKey: "shareCardsShowAmounts"))
    }

    @Test("周末分享沿用已核验的盘后报价与周末变动标题")
    func weekendShareShowsTheReferencePriceAndWeekendTitle() throws {
        let f = fixture(); defer { f.cleanup() }
        let model = f.model
        let fridayClose = try #require(ISO8601DateFormatter().date(from: "2026-12-05T01:00:00Z"))
        let now = fridayClose.addingTimeInterval(3600)
        model.quoteRefreshNow = { now }
        model.holdings = [Holding(code: "SPY", name: "SPDR S&P 500 ETF", shares: 10, cost: 90, price: 99,
                                  priceChange: -2, priceChangePct: -1.98, sector: "ETF", market: .us)]
        model.quotes = ["SPY": Quote(symbol: "SPY", name: "SPDR S&P 500 ETF", price: 100, change: 2,
                                     changePct: 2.04, changeBasis: .regularClose, sector: nil,
                                     source: "TradingView盘后收盘延迟数据", sourceTime: fridayClose,
                                     sessionPhase: .postmarketClose)]

        let card = try #require(model.portfolioReturnSharePayload(scope: .daily, generatedAt: now))
        #expect(card.scope == .weekend)
        #expect(card.name == "周末变动")
        #expect(card.subtitle == "相对周五常规收盘")
        let row = try #require(model.minibarSharePayload(generatedAt: now).rows.first)
        #expect(row.positionText.contains("周五盘后价"))
        #expect(row.priceText == "$100.00")
        #expect(row.changeValue == 2.04)
    }

    @Test("宽松的顶部大字含收益率，紧凑只显示金额")
    func summaryMode() {
        #expect(PortfolioStatusBarStyle.summaryValue(amount: 10.25, percent: 0.16, currency: .usd, compact: false) == "+$10.25 (+0.16%)")
        #expect(PortfolioStatusBarStyle.summaryValue(amount: -10.25, percent: -0.16, currency: .usd, compact: true) == "-$10.25")
    }

    @Test("金额换行保留正负、币种和所有数字")
    func longAmount() {
        for amount in ["+$1,234,567.89", "-HK$999,999,999,999,999,999.99", "+¥999,999,999,999,999,999.99"] {
            let lines = ShareAmountLayout.lines(amount)
            #expect(lines.joined() == amount)
            for line in lines {
                #expect((line as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 64, weight: .semibold)]).width <= 920)
            }
        }
    }

    @Test("完整 minibar 冻结所有持仓和原币报价，金额开关不删去面板数据")
    func allRowsAndNativeCurrency() throws {
        let f = fixture(); defer { f.cleanup() }
        let model = f.model
        model.currency = .usd
        model.holdings = (0..<18).map { i in Holding(code: String(format: "%06d", 600000+i), name: "长名称测试标的\(i)", shares: Double(i+1), cost: 10, price: 12, priceChange: 2, priceChangePct: 20, sector: "测试") }
        model.quotes = Dictionary(uniqueKeysWithValues: model.holdings.map { h in (h.code, Quote(symbol: h.code, name: h.name, price: h.price, change: h.priceChange, changePct: h.priceChangePct, changeBasis: .previousClose, sector: nil, source: "腾讯行情", sourceTime: Date())) })
        let off = model.minibarSharePayload()
        model.shareCardsShowAmounts = true
        let on = model.minibarSharePayload()
        #expect(off.rows.count == 18 && on.rows.count == 18)
        #expect(off.rows.map(\.id) == model.statusBarHoldingsByContribution.map(\.code))
        #expect(off.rows.allSatisfy { $0.priceText == "¥12.00" })
        #expect(off.rows.map(\.contributionText) == on.rows.map(\.contributionText))
        #expect(off.rows.allSatisfy { $0.contributionText.contains("$") })
        model.holdings = []
        #expect(off.rows.count == 18) // immutable snapshot survives live changes
        let png = try PortfolioMinibarShareExporter.pngData(for: off)
        let bitmap = try #require(NSBitmapImageRep(data: png))
        #expect(bitmap.pixelsWide == 840 && bitmap.pixelsHigh > 2500)
        try save(png, name: "minibar-18-rows")
    }

    @Test("金额打开的日、总、个股及大额正负样张和完整 minibar")
    func visualFixtures() throws {
        let date = ISO8601DateFormatter().date(from: "2026-11-19T16:00:00Z")!
        let cases: [(String, HoldingProfitSharePayload)] = [
            ("daily-on", .init(symbol: "今日收益", name: "今日收益", unrealizedReturnPct: -1.25, generatedAt: date, scope: .daily, subtitle: "相对常规收盘", pnlAmountText: "-¥12,345.67")),
            ("total-on", .init(symbol: "总收益", name: "总收益", unrealizedReturnPct: 23.45, generatedAt: date, scope: .total, subtitle: "账户浮动盈亏", pnlAmountText: "+$1,234,567.89")),
            ("holding-on", .init(symbol: "MSFT", name: "微软", unrealizedReturnPct: 12.34, generatedAt: date, costText: "$100.00", currentPriceText: "$112.34", pnlAmountText: "+$12,340.00")),
            ("holding-long-negative", .init(symbol: "ANT", name: "Anthropic", unrealizedReturnPct: -12.34, generatedAt: date, costText: "$100.00", currentPriceText: "$87.66", pnlAmountText: "-$999,999,999,999,999,999.99")),
            ("holding-long-positive", .init(symbol: "ANT", name: "Anthropic", unrealizedReturnPct: 123.45, generatedAt: date, costText: "$100.00", currentPriceText: "$223.45", pnlAmountText: "+$999,999,999,999,999,999.99"))
        ]
        #expect(cases[2].1.metricTitle == "未实现收益")
        var off = cases[2].1; off.pnlAmountText = nil
        #expect(off.metricTitle == "未实现收益率")
        for (name, payload) in cases {
            let data = try HoldingProfitShareExporter.pngData(for: payload)
            let bitmap = try #require(NSBitmapImageRep(data: data))
            #expect(bitmap.pixelsHigh == Int(HoldingProfitShareExporter.canvasHeight(for: payload)))
            try save(data, name: name)
        }
        let rows: [PortfolioMinibarShareRow] = [
            .init(id: "MSFT", name: "微软 Microsoft Corporation", positionText: "100 股 · 盘后", priceText: "$456.78", changeText: "+1.23%", changeValue: 1.23, contributionText: "+HK$123,456,789.00", contributionValue: 123456789),
            .init(id: "ANT", name: "Anthropic", positionText: "10 股 · 夜盘缓存", priceText: "$87.66", changeText: "-2.34%", changeValue: -2.34, contributionText: "-HK$1,234.00", contributionValue: -1234),
            .init(id: "512400", name: "南方中证申万有色金属交易型开放式指数证券投资基金", positionText: "123,456.789 股 · 盘中", priceText: "¥2.163", changeText: "-0.46%", changeValue: -0.46, contributionText: "-HK$999,999,999,999.99", contributionValue: -999999999999.99),
            .init(id: "NVDA", name: "英伟达", positionText: "10 股 · 等待行情", priceText: "—", changeText: "—", changeValue: nil, contributionText: "等待行情", contributionValue: nil)
        ]
        let breakdown = PortfolioContributionBreakdown(gains: [.init(id: "MSFT", amount: 123456789)], losses: [.init(id: "ANT", amount: 1234), .init(id: "512400", amount: 999999999999.99)], unchangedCount: 0, missingCount: 1, dispersion: 1.54)
        let payload = PortfolioMinibarSharePayload(generatedAt: date, currency: .hkd, scheme: .american, compact: false, title: "今日收益", basis: "相对常规收盘 · 含最后成功夜盘缓存", amount: -999876544444.99, percent: -3.25, breakdown: breakdown, gainAmount: 123456789, lossAmount: -1000000001233.99, rows: rows)
        try save(PortfolioMinibarShareExporter.pngData(for: payload), name: "minibar-stress")
        let normalRows: [PortfolioMinibarShareRow] = [
            .init(id: "MSFT", name: "微软", positionText: "100 股 · 盘后", priceText: "$456.78", changeText: "+1.23%", changeValue: 1.23, contributionText: "+HK$4,380.00", contributionValue: 4380),
            .init(id: "ANT", name: "Anthropic", positionText: "10 股 · 夜盘缓存", priceText: "$87.66", changeText: "-2.34%", changeValue: -2.34, contributionText: "-HK$164.00", contributionValue: -164),
            .init(id: "512400", name: "有色金属ETF", positionText: "1,000 股 · 盘中", priceText: "¥2.163", changeText: "-0.46%", changeValue: -0.46, contributionText: "-HK$11.14", contributionValue: -11.14),
            rows.last!
        ]
        let normal = PortfolioMinibarSharePayload(generatedAt: date, currency: .hkd, scheme: .american, compact: false, title: "今日收益", basis: "相对常规收盘", amount: 4204.86, percent: 1.25, breakdown: .init(gains: [.init(id: "MSFT", amount: 4380)], losses: [.init(id: "ANT", amount: 164), .init(id: "512400", amount: 11.14)], unchangedCount: 0, missingCount: 1, dispersion: 1.54), gainAmount: 4380, lossAmount: -175.14, rows: normalRows)
        try save(PortfolioMinibarShareExporter.pngData(for: normal), name: "minibar-full")
        let compact = PortfolioMinibarSharePayload(generatedAt: date, currency: .hkd, scheme: .american, compact: true, title: normal.title, basis: normal.basis, amount: normal.amount, percent: normal.percent, breakdown: normal.breakdown, gainAmount: normal.gainAmount, lossAmount: normal.lossAmount, rows: normal.rows)
        try save(PortfolioMinibarShareExporter.pngData(for: compact), name: "minibar-compact")
        let waiting = PortfolioMinibarSharePayload(generatedAt: date, currency: .usd, scheme: .chinese, compact: true, title: "今日收益", basis: "等待行情", amount: nil, percent: 0, breakdown: .init(gains: [], losses: [], unchangedCount: 0, missingCount: 1, dispersion: 0), gainAmount: 0, lossAmount: 0, rows: [rows.last!])
        try save(PortfolioMinibarShareExporter.pngData(for: waiting), name: "minibar-waiting")
    }

    @Test("ANT 真透明资源和圆形池在浅深背景可见，分享资源独立")
    func antTransparency() throws {
        for name in ["logo-ant", "share-logo-ant"] {
            let image = try #require(ResourceImageCache.image(named: name, subdirectory: name == "logo-ant" ? "Logos" : "ShareLogos"))
            let cg = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
            let bitmap = NSBitmapImageRep(cgImage: cg)
            #expect(bitmap.hasAlpha)
            #expect(bitmap.colorAt(x: 0, y: 0)?.alphaComponent == 0)
            #expect(bitmap.colorAt(x: bitmap.pixelsWide/2, y: 2)?.alphaComponent == 0)
        }
        for scheme in [ColorScheme.light, .dark] {
            let content = HStack(spacing: 30) {
                AntPoolArtwork().frame(width: 128, height: 128)
                AntPoolArtwork().padding(11).frame(width: 68, height: 68).clipShape(Circle())
            }.padding(40).background(scheme == .light ? Color.white : Color.black)
                .environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: content); renderer.scale = 2
            let cg = try #require(renderer.cgImage)
            let png = try #require(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]))
            try save(png, name: scheme == .light ? "ant-light" : "ant-dark")
        }
    }

    private func save(_ data: Data, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["LANGLICAI_SHARE_QA_DIR"] else { return }
        let dir = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try data.write(to: dir.appendingPathComponent(name + ".png"))
    }
    private struct Fixture {
        let model: PortfolioViewModel; let directory: URL; let suite: String; let preferences: UserDefaults
        @MainActor func cleanup() {
            _ = AssetTrendStore(directoryURL: directory).save(model.assetTrend)
            try? FileManager.default.removeItem(at: directory)
            preferences.removePersistentDomain(forName: suite)
        }
    }
    private func fixture() -> Fixture {
        let suite = "SharePresentationTests.\(UUID().uuidString)"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let preferences = UserDefaults(suiteName: suite)!
        preferences.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
        preferences.set(7.0, forKey: "currentUsdCnyRate")
        preferences.set(7.8, forKey: "currentUsdHkdRate")
        let snapshot = PortfolioSnapshot(cash: 1000, holdings: [], historyDates: [], priceHistory: [:], indices: [], etfExposures: [], usdCnyRate: 7, dataDate: "2026-11-20")
        let model = PortfolioViewModel(snapshot: snapshot, storageDirectory: dir, preferences: preferences)
        let fxTime = Date()
        model.applyExchangeRates([
            Quote(symbol: "USDCNY", name: "美元人民币", price: 7, change: 0, changePct: 0,
                  changeBasis: .previousClose, sector: nil, source: "测试", sourceTime: fxTime, instrumentKind: .exchangeRate),
            Quote(symbol: "USDHKD", name: "美元港币", price: 7.8, change: 0, changePct: 0,
                  changeBasis: .previousClose, sector: nil, source: "测试", sourceTime: fxTime, instrumentKind: .exchangeRate)
        ])
        return Fixture(model: model, directory: dir, suite: suite, preferences: preferences)
    }
}
