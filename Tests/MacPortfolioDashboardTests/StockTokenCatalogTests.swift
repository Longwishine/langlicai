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
}
