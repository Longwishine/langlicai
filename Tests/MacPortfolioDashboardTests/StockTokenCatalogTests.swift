import Testing
@testable import MacPortfolioDashboard

@Suite("股票代币池")
struct StockTokenCatalogTests {
    @Test("Lite 美股 token pool 完整加载并稳定分成四行")
    func loadsCompleteLiteUSPool() {
        let rows = StockTokenCatalog.rows(for: .us)
        let symbols = rows.flatMap { $0 }

        #expect(rows.count == 4)
        #expect(symbols.count == 597)
        #expect(Set(symbols).count == 597)
        #expect(symbols.first == "NVDA")
        #expect(symbols.contains("BNY"))
        #expect(symbols.contains("NI"))
    }

    @Test("Token stage shuffles each market pool without losing symbols")
    func randomizedStageRowsPreserveMarketPools() {
        for market in [TradingMarket.chinaA, .hongKong, .us] {
            let expected = Set(StockTokenCatalog.rows(for: market).flatMap { $0 })
            let actualRows = StockTokenCatalog.randomizedRows(for: market)
            let actual = actualRows.flatMap { $0 }

            #expect(actualRows.count == 4)
            #expect(actualRows.allSatisfy { !$0.isEmpty })
            #expect(actual.count == expected.count)
            #expect(Set(actual) == expected)
        }
    }
}
