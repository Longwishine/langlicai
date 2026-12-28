import AppKit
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
            #expect(summary.winRate == 2.0 / 3.0)
            #expect(summary.profitAmountShare == 57.0 / 107.0)
            let grouped = model.realizedPerformance(bySymbol: true)
            #expect(grouped.saleCount == 1 && grouped.profitableCount == 1)
            #expect(grouped.netAmount == 7 && grouped.winRate == 1)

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

            let noFX = model.realizedPerformance()
            #expect(noFX.unavailableCount == 2)
            #expect(noFX.saleCount == 3)
            model.shareCardsShowAmounts = true
            #expect(RealizedReturnShareSnapshot.summary(noFX, countUnit: "笔", viewModel: model) == nil)
            let fxTime = Date()
            model.applyExchangeRates([
                Quote(symbol: "USDCNY", name: "USD/CNY", price: 7, change: 0, changePct: 0,
                      changeBasis: .previousClose, sector: nil, source: "腾讯行情", sourceTime: fxTime),
                Quote(symbol: "USDHKD", name: "USD/HKD", price: 7.8, change: 0, changePct: 0,
                      changeBasis: .previousClose, sector: nil, source: "腾讯行情", sourceTime: fxTime)
            ])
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
            #expect(model.realizedGroupsByProfit().map(\.id.symbol) == ["AAPL", "600111", "HK00700"])
            #expect(model.realizedSalesByProfit(sales).map(\.symbol) == ["AAPL", "600111", "HK00700"])
            model.applyExchangeRates([
                Quote(symbol: "USDCNY", name: "USD/CNY", price: 3.5, change: 0, changePct: 0,
                      changeBasis: .previousClose, sector: nil, source: "腾讯行情", sourceTime: fxTime),
                Quote(symbol: "USDHKD", name: "USD/HKD", price: 7.8, change: 0, changePct: 0,
                      changeBasis: .previousClose, sector: nil, source: "腾讯行情", sourceTime: fxTime)
            ])
            #expect(abs(model.realizedPerformance().netAmount - 31.5) < 0.000_001)
            #expect(model.realizedSaleDetails == sales)
        }
    }

    @Test("显示币种与全部卖出币种相同时无需依赖外汇报价")
    func sameCurrencyRealizedSummaryDoesNotRequireFX() throws {
        try withModel { model in
            model.currency = .cny
            model.shareCardsShowAmounts = true
            #expect(model.addTransaction(kind: .buy, symbol: "600111", name: "北方稀土",
                                          shares: 1, price: 110, amount: 110, currency: .cny))
            #expect(model.addTransaction(kind: .sell, symbol: "600111", name: "北方稀土",
                                          shares: 1, price: 117, amount: 117, currency: .cny))

            let performance = model.realizedPerformance()
            #expect(performance.amountCurrency == .cny)
            #expect(performance.unavailableCount == 0)
            #expect(performance.saleCount == 1)
            #expect(performance.preciseNetAmount == 7)
            #expect(model.displayPreciseNativeAmount(performance.preciseNetAmount,
                                                     currency: performance.amountCurrency, signed: true) ==
                    model.displayPreciseNativeAmount(7, currency: .cny, signed: true))
            #expect(RealizedReturnShareSnapshot.summary(performance, countUnit: "笔", viewModel: model) != nil)
        }
    }

    @Test("十进制流水按 Lite 精度计算原币收益、汇率汇总和 CSV 金额")
    func decimalLedgerPrecisionAndFXHalfCent() throws {
        try withModel { model in
            try trade(model, .buy, "600111", shares: 0.02, price: 1.20)
            try trade(model, .sell, "600111", shares: 0.02, price: 3.00)
            let fxTime = Date()
            model.applyExchangeRates([
                Quote(symbol: "USDCNY", name: "USD/CNY", price: 7.2, change: 0, changePct: 0,
                      changeBasis: .previousClose, sector: nil, source: "腾讯行情", sourceTime: fxTime),
                Quote(symbol: "USDHKD", name: "USD/HKD", price: 7.8, change: 0, changePct: 0,
                      changeBasis: .previousClose, sector: nil, source: "腾讯行情", sourceTime: fxTime)
            ])

            let sale = try #require(model.realizedSaleDetails.first)
            #expect(sale.preciseProceeds == PortfolioDecimal.parse("0.06"))
            #expect(sale.preciseReleasedCost == PortfolioDecimal.parse("0.024"))
            #expect(sale.precisePnl == PortfolioDecimal.parse("0.036"))
            #expect(model.displayPreciseNativeAmount(try #require(sale.precisePnl), currency: .cny) == "¥0.04")
            let summary = model.realizedPerformance()
            #expect(summary.preciseNetAmount == PortfolioDecimal.parse("0.005"))
            #expect(try #require(model.displayPreciseAmount(summary.preciseNetAmount, signed: true)) == "+$0.01")

            let encoded = PortfolioLedgerCSV.encode(model.transactions)
            let decoded = try PortfolioLedgerCSV.decode(encoded)
            let decodedSale = try #require(decoded.first { $0.kind == .sell })
            #expect(decodedSale.preciseAmount == PortfolioDecimal.parse("0.06"))
            #expect(!PortfolioLedgerCSV.decimals(for: decodedSale).amount.contains("000000000000000"))
            let localRoundTrip = try JSONDecoder().decode(PortfolioTransaction.self, from: JSONEncoder().encode(decodedSale))
            #expect(localRoundTrip.preciseAmount == PortfolioDecimal.parse("0.06"))
        }
    }

    @Test("部分卖出使用十进制加权成本并按 HALF_UP 展示半分收益")
    func decimalPartialSaleHalfCent() throws {
        try withModel { model in
            try trade(model, .buy, "AAPL", shares: 3, price: 0.01)
            try trade(model, .sell, "AAPL", shares: 1, price: 0.015)
            let sale = try #require(model.realizedSaleDetails.first)
            #expect(sale.preciseAverageBuyPrice == PortfolioDecimal.parse("0.01"))
            #expect(sale.preciseReleasedCost == PortfolioDecimal.parse("0.01"))
            #expect(sale.precisePnl == PortfolioDecimal.parse("0.005"))
            #expect(model.displayPreciseNativeAmount(try #require(sale.precisePnl), currency: .usd, signed: true) == "+$0.01")
            #expect(model.holdings.first?.shares == 2)
        }
    }

    @Test("手工输入的十进制股数和价格跨 CSV 往返保留原精度")
    func manualDecimalInputRoundTrip() throws {
        try withModel { model in
            #expect(model.addTransaction(
                kind: .buy, symbol: "AAPL", name: "Apple", shares: 0.1, price: 0.2, amount: 0,
                preciseValues: PortfolioTransaction.CSVDecimals(shares: "0.1000", price: "0.20", amount: "")
            ))
            let transaction = try #require(model.transactions.first)
            #expect(transaction.preciseShares == PortfolioDecimal.parse("0.1000"))
            #expect(transaction.preciseAmount == PortfolioDecimal.parse("0.02000"))
            let decimals = PortfolioLedgerCSV.decimals(for: transaction)
            #expect(decimals.shares == "0.1000")
            #expect(decimals.price == "0.20")
            #expect(PortfolioDecimal.parse(decimals.amount) == PortfolioDecimal.parse("0.02000"))
            let reloaded = try #require(PortfolioLedgerCSV.decode(PortfolioLedgerCSV.encode([transaction])).first)
            #expect(reloaded.preciseAmount == PortfolioDecimal.parse("0.02000"))
        }
    }

    @Test("旧 JSON 交易按十进制股数和单价重建金额")
    func legacyJSONTradeAmountAvoidsBinaryResidue() throws {
        let transaction = PortfolioTransaction(
            kind: .buy, symbol: "AAPL", shares: 0.1, price: 0.2,
            amount: 0.020000000000000004
        )
        #expect(transaction.csvDecimals == nil)
        #expect(transaction.preciseAmount == PortfolioDecimal.parse("0.02"))
    }

    @Test("CSV 在兼容容差内保留 Lite 的精确流水金额")
    func csvPreservesAuthoritativeTradeAmountWithinCompatibilityTolerance() throws {
        let transaction = PortfolioTransaction(
            sequence: 1, kind: .buy, symbol: "AAPL", shares: 1, price: 1, amount: 1.0000005,
            csvDecimals: .init(shares: "1", price: "1", amount: "1.0000005")
        )
        let decoded = try #require(PortfolioLedgerCSV.decode(PortfolioLedgerCSV.encode([transaction])).first)
        #expect(decoded.preciseAmount == PortfolioDecimal.parse("1.0000005"))
    }

    @Test("录入精确数字与 Double 参数不一致时拒绝保存")
    func mismatchedExactInputIsRejected() throws {
        try withModel { model in
            #expect(!model.addTransaction(
                kind: .buy, symbol: "AAPL", name: "Apple", shares: 0.1, price: 0.2, amount: 0,
                preciseValues: PortfolioTransaction.CSVDecimals(shares: "0.2", price: "0.20", amount: "")
            ))
            #expect(model.transactions.allSatisfy { $0.symbol != "AAPL" })
        }
    }

    @Test("CSV 中超出 Decimal 范围的交易金额被拒绝")
    func csvRejectsDecimalOverflow() throws {
        let transaction = PortfolioTransaction(
            sequence: 1, kind: .buy, symbol: "AAPL", shares: 1e100, price: 1e100, amount: 1e200,
            csvDecimals: .init(shares: "1e100", price: "1e100", amount: "1e200")
        )
        #expect(throws: PortfolioLedgerCSV.Failure.self) {
            try PortfolioLedgerCSV.decode(PortfolioLedgerCSV.encode([transaction]))
        }
    }

    @Test("展示币种汇率缺失时保留收益笔数但不展示未确认换算金额")
    func missingDisplayCurrencyFXDoesNotInventAmount() throws {
        try withModel { model in
            try trade(model, .buy, "AAPL", shares: 1, price: 10)
            try trade(model, .sell, "AAPL", shares: 1, price: 12)
            model.currency = .cny

            let performance = model.realizedPerformance()
            #expect(performance.saleCount == 1)
            #expect(performance.unavailableCount == 1)
            #expect(model.displayPreciseAmount(performance.preciseNetAmount) == nil)
            #expect(RealizedReturnShareSnapshot.summary(performance, countUnit: "笔", viewModel: model) == nil)
            model.shareCardsShowAmounts = false
            #expect(RealizedReturnShareSnapshot.summary(performance, countUnit: "笔", viewModel: model) == nil)
        }
    }

    @Test("缺汇率时已实现明细先按盈亏分组，再按币种和原币金额兜底排序")
    func realizedDetailsUseLiteFallbackOrderWithoutFX() throws {
        try withModel { model in
            try trade(model, .buy, "600111", shares: 1, price: 100)
            try trade(model, .sell, "600111", shares: 1, price: 107)
            try trade(model, .buy, "HK00700", shares: 1, price: 100)
            try trade(model, .sell, "HK00700", shares: 1, price: 130)
            try trade(model, .buy, "AAPL", shares: 1, price: 100)
            try trade(model, .sell, "AAPL", shares: 1, price: 100)
            try trade(model, .buy, "MSFT", shares: 1, price: 100)
            try trade(model, .sell, "MSFT", shares: 1, price: 90)

            #expect(model.confirmedUSDRate(for: .cny, at: model.quoteRefreshNow()) == nil)
            #expect(model.confirmedUSDRate(for: .hkd, at: model.quoteRefreshNow()) == nil)
            #expect(model.realizedGroupsByProfit().map(\.id.symbol) == ["600111", "HK00700", "AAPL", "MSFT"])
            let unmatched = PortfolioRealizedSale(
                transaction: PortfolioTransaction(kind: .sell, symbol: "NVDA", shares: 1, price: 100, amount: 100, currency: .usd),
                releasedCost: nil,
                proceeds: 100
            )
            let sorted = model.realizedSalesByProfit(model.realizedSaleDetails + [unmatched])
            #expect(sorted.map(\.symbol) == ["600111", "HK00700", "AAPL", "MSFT", "NVDA"])
            #expect(sorted.last?.pnl == nil)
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
            #expect(summary.winRate == nil)
            #expect(summary.profitAmountShare == nil)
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

    @Test("胜率和盈亏占比区分持平、仅盈利和仅亏损")
    func outcomeRatios() {
        let flat = PortfolioRealizedPerformance(flatCount: 1, unavailableCount: 1)
        #expect(flat.winRate == nil)
        #expect(flat.profitAmountShare == nil)

        let profitable = PortfolioRealizedPerformance(gainAmount: 100, profitableCount: 1, unavailableCount: 1)
        #expect(profitable.winRate == 1)
        #expect(profitable.profitAmountShare == 1)

        let losing = PortfolioRealizedPerformance(lossAmount: 25, losingCount: 1)
        #expect(losing.winRate == 0)
        #expect(losing.profitAmountShare == 0)
    }

    @Test("收益汇总和交割单遵循分享金额设置，汇总能导出图片")
    func sharesRealizedReturns() throws {
        try withModel { model in
            #expect(RealizedReturnShareSnapshot.summary(model.realizedPerformance(), countUnit: "笔", viewModel: model) == nil)
            try trade(model, .buy, "AAPL", shares: 4, price: 100)
            try trade(model, .sell, "AAPL", shares: 2, price: 125)
            let performance = model.realizedPerformance()
            let sale = try #require(model.realizedSaleDetails.first)
            let privateSummary = try #require(RealizedReturnShareSnapshot.summary(performance, countUnit: "笔", viewModel: model))
            let privateSettlement = RealizedReturnShareSnapshot.settlement(sale, viewModel: model)
            #expect(privateSummary.metrics.map(\.title) == ["胜率", "盈利笔数", "亏损笔数"])
            #expect(privateSettlement.metrics.map(\.title) == ["已实现收益率"])

            model.shareCardsShowAmounts = true
            let summaryWithAmounts = try #require(RealizedReturnShareSnapshot.summary(performance, countUnit: "笔", viewModel: model))
            let settlementWithAmounts = RealizedReturnShareSnapshot.settlement(sale, viewModel: model)
            #expect(summaryWithAmounts.metrics.first { $0.title == "累计净盈亏" }?.value == model.displayPreciseNativeAmount(50, currency: .usd, signed: true))
            #expect(settlementWithAmounts.metrics.first { $0.title == "卖出金额" }?.value == model.displayNativeAmount(250, currency: .usd))
            let png = try summaryWithAmounts.pngData()
            let bitmap = try #require(NSBitmapImageRep(data: png))
            #expect(bitmap.pixelsWide == 1080)
            #expect(bitmap.pixelsHigh == 1920)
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
