import Foundation
import Testing
@testable import MacPortfolioDashboard

@MainActor
struct WeekendPerpRefreshTests {
    @Test("周末叠加实时合约，保留并恢复有效盘后报价")
    func quotesUseSeparateWeekendOverlay() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel()
        let ledgerURL = fixture.directory.appendingPathComponent("portfolio-ledger.json")
        let savedLedger = try Data(contentsOf: ledgerURL)
        let regularClose = Self.fridayClose.addingTimeInterval(-4 * 3600)
        let before = Self.fridayClose.addingTimeInterval(-1)
        let weekend = Self.fridayClose.addingTimeInterval(20)
        model.quoteRefreshNow = { before }
        var perpRequests = [[String]]()
        model.quoteRefreshPerpFetcher = { symbols in
            perpRequests.append(symbols)
            return [
                "AAPL": Self.mark("AAPL", 111, at: weekend),
                "TIGR": Self.mark("TIGR", 5, at: before),
                "MSFT": Self.mark("MSFT", 310, at: weekend)
            ]
        }
        model.quoteRefreshExtendedFetcher = { _, _ in [] }
        await model.fetchLatestQuotes()
        #expect(perpRequests.isEmpty)
        #expect(!model.isWeekendPerpWindow)

        model.quoteRefreshNow = { weekend }
        model.quoteRefreshExtendedFetcher = { _, _ in [
            Self.quote("AAPL", 105, at: Self.fridayClose, phase: .postmarketClose),
            Self.quote("QQQ", 250, at: Self.fridayClose, phase: .postmarketClose),
            Self.quote("TIGR", 4, at: regularClose, phase: .regularClose)
        ] }
        model.quoteRefreshTencentFetcher = { symbols in
            symbols.compactMap { symbol in
                let closingPrices = ["TIGR": 100.0, "QQQ": 245.0]
                guard let close = closingPrices[symbol] else { return nil }
                return Quote(symbol: symbol, name: symbol, price: close, change: -2, changePct: -2,
                             changeBasis: .previousClose, sector: "科技", source: "腾讯行情",
                             sourceTime: Self.fridayClose.addingTimeInterval(-4 * 3600 + 1), sessionPhase: .regular)
            }
        }
        let originalTrend = model.assetTrend
        await model.fetchLatestQuotes()
        #expect(perpRequests == [["AAPL", "QQQ", "TIGR"]])
        #expect(model.todayPnlTitle == "周末变动")
        #expect(model.quote(for: "AAPL")?.price == 105)
        #expect(model.displayQuote(for: "AAPL")?.price == 111)
        #expect(model.displayQuote(for: "AAPL")?.change == 7)
        #expect(model.displayQuote(for: "AAPL")?.sessionPhase == .weekendPerp)
        let apple = try #require(model.holdings.first { $0.code == "AAPL" })
        #expect(model.holdingShareValuation(for: apple, intraday: false, at: weekend).latestPrice == 105)
        #expect(model.displayQuote(for: "QQQ")?.price == 250)
        #expect(model.displayQuote(for: "QQQ")?.change == 5)
        #expect(model.weekendRegularSnapshot(for: "QQQ")?.price == 245)
        #expect(model.weekendRegularSnapshot(for: "QQQ")?.regularSessionChangePct == -2)
        #expect(model.weekendReferenceQuote(for: "TIGR") == nil)
        #expect(model.weekendPerpQuote(for: "TIGR") == nil)
        #expect(model.weekendPerpQuote(for: "MSFT") == nil)
        model.quotes["TIGR"] = Quote(symbol: "TIGR", name: "TIGR", price: 105, change: 0, changePct: 0,
                                     changeBasis: .unknown, sector: nil, source: "TradingView test",
                                     sourceTime: weekend, sessionPhase: .postmarketClose)
        model.quoteRefreshPerpFetcher = { _ in ["TIGR": Self.mark("TIGR", 110, at: weekend)] }
        await model.fetchLatestQuotes()
        #expect(model.displayQuote(for: "TIGR")?.change == 10)
        #expect(model.displayQuote(for: "TIGR")?.changePct == 10)
        #expect(model.weekendRegularSnapshot(for: "TIGR")?.regularSessionChangePct == -2)
        #expect(model.displayQuote(for: "TIGR")?.regularSessionChange == -2)
        #expect(model.sessionPerformance().rows.first { $0.code == "TIGR" }?.amount == 10)
        #expect(QuoteChangeMeasurementResolver.weekendChangePct(
            for: model.displayQuote(for: "TIGR"), isReference: false
        ) == 10)

        model.quoteRefreshNow = { weekend.addingTimeInterval(61) }
        model.quoteRefreshPerpFetcher = { _ in throw URLError(.timedOut) }
        await model.fetchLatestQuotes()
        #expect(model.weekendPerpQuote(for: "AAPL") == nil)
        #expect(model.displayQuote(for: "AAPL")?.price == 105)
        #expect(model.assetTrend == originalTrend)
        #expect(try Data(contentsOf: ledgerURL) == savedLedger)

        let reopened = fixture.makeModel()
        reopened.quoteRefreshNow = { weekend }
        #expect(reopened.quote(for: "AAPL")?.price == 105)
        #expect(reopened.displayQuote(for: "AAPL")?.price == 105)
        #expect(reopened.displayQuote(for: "QQQ")?.price == 250)
        reopened.quoteRefreshNow = { weekend.addingTimeInterval(7 * 86_400) }
        #expect(reopened.weekendReferenceQuote(for: "AAPL") == nil)
        let nextWeekend = weekend.addingTimeInterval(7 * 86_400)
        #expect(model.weekendRegularSnapshot(for: "TIGR", at: nextWeekend) == nil)
    }

    @Test("周末 OneDrive 持仓快照以现货估值，不采用永续报价")
    func backupValuationUsesSpotQuotes() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel()
        let weekend = Self.fridayClose.addingTimeInterval(20)
        model.quoteRefreshNow = { weekend }
        model.quoteRefreshExtendedFetcher = { _, _ in [
            Self.quote("AAPL", 105, at: Self.fridayClose, phase: .postmarketClose),
            Self.quote("QQQ", 250, at: Self.fridayClose, phase: .postmarketClose),
            Self.quote("TIGR", 100, at: Self.fridayClose, phase: .postmarketClose)
        ] }
        model.quoteRefreshPerpFetcher = { _ in ["AAPL": Self.mark("AAPL", 111, at: weekend)] }
        model.quoteRefreshExchangeRateFetcher = { _ in [
            Quote(symbol: "USDCNY", name: "USD/CNY", price: 7, change: 0, changePct: 0,
                  changeBasis: .unknown, sector: nil, source: "腾讯外汇", sourceTime: weekend),
            Quote(symbol: "USDHKD", name: "USD/HKD", price: 7.8, change: 0, changePct: 0,
                  changeBasis: .unknown, sector: nil, source: "腾讯外汇", sourceTime: weekend)
        ] }
        await model.fetchLatestQuotes()
        #expect(model.displayQuote(for: "AAPL")?.price == 111)
        let data = try model.portfolioAssetSnapshot(at: weekend)
        let document = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let valuation = try #require(document["referenceValuation"] as? [String: Any])
        #expect(valuation["amountMinor"] as? String == "339500")
    }

    @Test("夜盘开盘后舍弃迟到的周末合约报价")
    func dropsPerpResponseAtOvernightOpen() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel()
        let end = Self.fridayClose.addingTimeInterval(48 * 3600)
        let before = end.addingTimeInterval(-1)
        model.quoteRefreshNow = { before }
        model.quoteRefreshExtendedFetcher = { _, _ in [] }
        model.quoteRefreshPerpFetcher = { _ in
            model.quoteRefreshNow = { end }
            return ["AAPL": Self.mark("AAPL", 111, at: before)]
        }
        await model.fetchLatestQuotes()
        #expect(!model.isWeekendPerpWindow)
        #expect(model.todayPnlTitle != "周末变动")
        #expect(model.weekendPerpQuote(for: "AAPL") == nil)
        model.quoteRefreshNow = { before }
        #expect(model.weekendPerpQuote(for: "AAPL") == nil)
    }

    private static let fridayClose = ISO8601DateFormatter().date(from: "2026-12-05T01:00:00Z")!

    private static func mark(_ symbol: String, _ price: Double, at time: Date) -> WeekendPerpMark {
        WeekendPerpMark(price: price, sourceTime: time, vendorSymbol: "\(symbol)-USD")
    }

    private static func quote(_ symbol: String, _ price: Double, at time: Date, phase: QuoteSessionPhase) -> Quote {
        Quote(symbol: symbol, name: symbol, price: price, change: 1, changePct: 1, changeBasis: .regularClose,
              sector: "科技", source: "TradingView收盘数据", sourceTime: time, sessionPhase: phase, instrumentKind: .stock)
    }

    @MainActor private struct Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let suite = "WeekendPerpRefreshTests.\(UUID().uuidString)"
        let preferences: UserDefaults
        let snapshot = PortfolioSnapshot(cash: 0, holdings: [], historyDates: [], priceHistory: [:], indices: [],
                                         etfExposures: [], usdCnyRate: 7, dataDate: "2026-12-04")

        init() throws {
            preferences = try #require(UserDefaults(suiteName: suite))
            preferences.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
            let tradeDate = fridayClose.addingTimeInterval(-86_400)
            let symbols = ["AAPL", "QQQ", "TIGR"]
            let deposit = PortfolioTransaction(sequence: 1, kind: .deposit, date: tradeDate, amount: 300, currency: .usd)
            let trades = symbols.enumerated().map { index, symbol in
                PortfolioTransaction(sequence: Int64(index + 2), kind: .buy, date: tradeDate, symbol: symbol,
                                     name: symbol, shares: 1, price: 90, amount: 90, currency: .usd)
            }
            try #require(PortfolioLedgerStore(directoryURL: directory).save([deposit] + trades))
            SecurityProfileStore(directoryURL: directory).save(Dictionary(uniqueKeysWithValues: symbols.map { symbol in
                (symbol, SecurityProfile(symbol: symbol, name: symbol, sector: "科技", source: "腾讯行情",
                    updatedAt: tradeDate, market: .us, instrumentKind: .stock, metadataUpdatedAt: Date()))
            }))
        }

        func makeModel() -> PortfolioViewModel {
            let model = PortfolioViewModel(snapshot: snapshot, storageDirectory: directory, preferences: preferences,
                                           initialQuoteDate: fridayClose)
            model.quoteRefreshExchangeRateFetcher = { _ in [] }
            model.quoteRefreshTencentFetcher = { _ in [] }
            return model
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: directory)
            preferences.removePersistentDomain(forName: suite)
        }
    }
}
