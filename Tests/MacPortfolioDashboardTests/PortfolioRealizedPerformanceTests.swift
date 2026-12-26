import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("已实现收益")
@MainActor
struct PortfolioRealizedPerformanceTests {
    @Test("部分卖出按移动加权成本结算，清仓再买入从新成本开始")
    func weightedAverageCostAndReopening() throws {
        try withModel { model in
            #expect(model.realizedPerformance().saleCount == 0)
            try trade(model, .buy, "AAPL", shares: 10, price: 100)
            try trade(model, .buy, "AAPL", shares: 10, price: 80)
            try trade(model, .sell, "AAPL", shares: 5, price: 100)
            try trade(model, .sell, "AAPL", shares: 5, price: 80)
            try trade(model, .sell, "AAPL", shares: 10, price: 90)
            #expect(model.holdings.isEmpty)
            try trade(model, .buy, "AAPL", shares: 10, price: 20)
            try trade(model, .sell, "AAPL", shares: 7, price: 21)
            #expect(model.holdings.first?.shares == 3)
            #expect(model.holdings.first?.cost == 20)

            #expect(model.addTransaction(kind: .deposit, symbol: "", name: "", shares: 0, price: 0, amount: 125))
            #expect(model.addTransaction(kind: .withdrawal, symbol: "", name: "", shares: 0, price: 0, amount: 75))
            #expect(model.updatePrice(for: "AAPL", text: "250"))
            let summary = model.realizedPerformance()
            #expect(summary.gainAmount == 57)
            #expect(summary.lossAmount == 50)
            #expect(summary.netAmount == 7)
            #expect(summary.profitableCount == 2)
            #expect(summary.losingCount == 1)
            #expect(summary.flatCount == 1)
            #expect(summary.unavailableCount == 0)
            #expect(summary.saleCount == 4)

            let sales = model.realizedSaleDetails
            let recordedSales = model.transactions.filter { $0.kind == .sell }
            #expect(sales.map(\.id) == recordedSales.map(\.id))
            #expect(sales.map(\.date) == recordedSales.map(\.date))
            #expect(sales.map(\.symbol) == Array(repeating: "AAPL", count: 4))
            #expect(sales.allSatisfy { !$0.name.isEmpty && $0.currency == .usd })
            #expect(sales.map(\.soldShares) == [7, 10, 5, 5])
            #expect(sales.map(\.averageBuyPrice) == [20, 90, 90, 90])
            #expect(sales.map(\.salePrice) == [21, 90, 80, 100])
            #expect(sales.map(\.unitSpread) == [1, 0, -10, 10])
            #expect(sales.map(\.releasedCost) == [140, 900, 450, 450])
            #expect(sales.map(\.proceeds) == [147, 900, 400, 500])
            #expect(sales.map(\.pnl) == [7, 0, -50, 50])
            let groups = PortfolioRealizedSaleGroup.group(sales)
            let apple = try #require(groups.first)
            #expect(groups.count == 1 && apple.id.symbol == "AAPL" && apple.id.currency == .usd)
            #expect(apple.sales == sales)
            #expect(apple.soldShares == 27)
            #expect(apple.proceeds == 1_947 && apple.releasedCost == 1_940)
            #expect(apple.pnl == summary.netAmount)
        }
    }

    @Test("作废和恢复流水即时调整已实现收益")
    func voidRestoreAndReload() throws {
        try withModel { model in
            try trade(model, .buy, "AAPL", shares: 5, price: 90)
            try trade(model, .buy, "AAPL", shares: 5, price: 110)
            try trade(model, .sell, "AAPL", shares: 5, price: 105)
            let buy = try #require(model.transactions.first { $0.kind == .buy && $0.price == 110 })
            let sale = try #require(model.transactions.first { $0.kind == .sell })
            #expect(model.realizedPerformance().netAmount == 25)
            #expect(model.realizedSaleDetails.first?.averageBuyPrice == 100)
            #expect(model.voidTransaction(buy))
            #expect(model.realizedPerformance().netAmount == 75)
            #expect(model.realizedSaleDetails.first?.averageBuyPrice == 90)
            #expect(model.voidTransaction(sale))
            #expect(model.realizedPerformance().saleCount == 0)
            #expect(model.realizedSaleDetails.isEmpty)
            #expect(PortfolioRealizedSaleGroup.group(model.realizedSaleDetails).isEmpty)
            #expect(model.restoreTransaction(buy))
            #expect(model.restoreTransaction(sale))
            #expect(model.realizedPerformance().netAmount == 25)
            try withModel(transactions: model.transactions) { reloaded in
                #expect(reloaded.realizedPerformance() == model.realizedPerformance())
                #expect(reloaded.realizedSaleDetails == model.realizedSaleDetails)
            }
        }
    }

    @Test("跨市场收益使用原币结算，按当前汇率合并")
    func mixedCurrencies() throws {
        try withModel { model in
            #expect(model.addTransaction(kind: .deposit, symbol: "", name: "", shares: 0, price: 0, amount: 1_000, currency: .cny))
            #expect(model.addTransaction(kind: .deposit, symbol: "", name: "", shares: 0, price: 0, amount: 1_000, currency: .hkd))
            try trade(model, .buy, "AAPL", shares: 1, price: 10)
            try trade(model, .sell, "AAPL", shares: 1, price: 18)
            try trade(model, .buy, "600111", shares: 1, price: 110)
            try trade(model, .sell, "600111", shares: 1, price: 117)
            try trade(model, .buy, "HK00700", shares: 1, price: 100)
            try trade(model, .sell, "HK00700", shares: 1, price: 92.2)

            let summary = model.realizedPerformance()
            #expect(abs(summary.gainAmount - 9) < 0.000_001)
            #expect(abs(summary.lossAmount - 1) < 0.000_001)
            #expect(abs(summary.netAmount - 8) < 0.000_001)
            #expect(summary.saleCount == 3)
            model.currency = .cny
            #expect(model.displayAmount(summary.netAmount) == model.displayNativeAmount(56, currency: .cny))
            let sales = model.realizedSaleDetails
            #expect(sales.map(\.currency) == [.hkd, .cny, .usd])
            #expect(sales.first { $0.currency == .cny }?.pnl == 7)
            let groups = PortfolioRealizedSaleGroup.group(sales)
            #expect(groups.map(\.id.symbol) == ["600111", "AAPL", "HK00700"])
            #expect(groups.map(\.id.currency) == [.cny, .usd, .hkd])
            #expect(groups.map(\.pnl)[0] == 7)
            model.currentUsdCnyRate = 3.5
            #expect(abs(model.realizedPerformance().netAmount - 9) < 0.000_001)
            #expect(model.realizedSaleDetails == sales)
        }
    }

    @Test("旧流水中的无成本卖出保留待核笔数")
    func unmatchedLegacySale() throws {
        let unmatched = PortfolioTransaction(
            sequence: 1, kind: .sell, symbol: "AAPL", shares: 0.000_000_5, price: 10, amount: 0.000_005
        )
        try withModel(transactions: [unmatched]) { model in
            #expect(model.transactions.first?.id == unmatched.id)
            let summary = model.realizedPerformance()
            #expect(summary.saleCount == 1)
            #expect(summary.unavailableCount == 1)
            #expect(summary.netAmount == 0)
            let sale = try #require(model.realizedSaleDetails.first)
            #expect(sale.id == unmatched.id)
            #expect(sale.proceeds == unmatched.amount)
            #expect(sale.averageBuyPrice == nil && sale.releasedCost == nil)
            #expect(sale.pnl == nil)
            let matched = PortfolioRealizedSale(
                transaction: PortfolioTransaction(kind: .sell, symbol: "AAPL", shares: 1, price: 20, amount: 20),
                releasedCost: 10
            )
            let group = try #require(PortfolioRealizedSaleGroup.group([sale, matched]).first)
            #expect(group.sales.count == 2 && group.proceeds == 20 + unmatched.amount)
            #expect(group.releasedCost == nil && group.pnl == nil)
        }
    }

    private func withModel(
        transactions: [PortfolioTransaction]? = nil,
        _ test: (PortfolioViewModel) throws -> Void
    ) throws {
        let suite = "PortfolioRealizedPerformanceTests.\(UUID().uuidString)"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let preferences = try #require(UserDefaults(suiteName: suite))
        preferences.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
        defer {
            try? FileManager.default.removeItem(at: directory)
            preferences.removePersistentDomain(forName: suite)
        }
        if let transactions {
            try #require(PortfolioLedgerStore(directoryURL: directory).save(transactions))
        }
        let snapshot = PortfolioSnapshot(
            cash: 2_000, holdings: [], historyDates: [], priceHistory: [:],
            indices: [], etfExposures: [], usdCnyRate: 7, dataDate: "2026-11-20"
        )
        let model = PortfolioViewModel(snapshot: snapshot, storageDirectory: directory, preferences: preferences)
        model.isQuoteFetchingPaused = true
        model.currency = .usd
        try test(model)
    }

    private func trade(
        _ model: PortfolioViewModel,
        _ kind: PortfolioTransactionKind,
        _ symbol: String,
        shares: Double,
        price: Double
    ) throws {
        let date = Date(timeIntervalSince1970: 1_790_000_000 + Double(model.transactions.count))
        let saved = model.addTransaction(
            kind: kind, symbol: symbol, name: "", shares: shares, price: price, amount: 0, date: date
        )
        try #require(saved, Comment(rawValue: model.transactionErrorMessage ?? ""))
    }
}
