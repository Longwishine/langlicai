import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("跨设备 CSV 流水")
struct LedgerCSVTests {
    @Test("全字段、三种币种、作废状态和 CSV 特殊字符完整往返")
    func roundTrip() throws {
        let time = Date(timeIntervalSince1970: 1_800_000_000.123456)
        let original = [
            PortfolioTransaction(sequence: 1, kind: .deposit, date: time, amount: 50000, note: "入金,含逗号\n第二行\r\n\"引号\"", currency: .cny),
            PortfolioTransaction(sequence: 2, kind: .buy, date: time, symbol: "512400", name: "有色ETF", shares: 100, price: 2.265, amount: 226.5),
            PortfolioTransaction(sequence: 3, kind: .deposit, date: time, amount: 1000, currency: .hkd),
            PortfolioTransaction(sequence: 4, kind: .withdrawal, date: time, amount: 100, isVoided: true, currency: .usd)
        ]
        let data = PortfolioLedgerCSV.encode(original)
        #expect(data.starts(with: [0xEF, 0xBB, 0xBF]))
        #expect(try PortfolioLedgerCSV.decode(data) == Array(original.reversed()))
    }

    @Test("重复导入去重，重排顺序后仍识别相同 ID")
    func repeatedMerge() throws {
        let source = [PortfolioTransaction(sequence: 1, kind: .deposit, amount: 1000)]
        let local = [PortfolioTransaction(sequence: 10, kind: .deposit, amount: 100)]
        let first = try PortfolioLedgerCSV.importPlan(source, existing: local, mode: .merge)
        #expect(first.addedCount == 1)
        #expect(first.transactions.first?.sequence == 11)
        let second = try PortfolioLedgerCSV.importPlan(source, existing: first.transactions, mode: .merge)
        #expect(second.addedCount == 0 && second.skippedCount == 1)
        #expect(second.transactions == first.transactions)
        var changed = source[0]; changed.note = "另一台设备修改了内容"
        #expect(throws: PortfolioLedgerCSV.Failure.self) {
            try PortfolioLedgerCSV.importPlan([changed], existing: first.transactions, mode: .merge)
        }
    }

    @Test("相同 ID 的 OneDrive 合并按十进制数值识别冲突")
    func preciseValuesParticipateInDuplicateConflictCheck() throws {
        let id = UUID()
        let local = PortfolioTransaction(
            id: id, sequence: 4, kind: .deposit, amount: 1,
            csvDecimals: .init(shares: "0", price: "0", amount: "1")
        )
        let sameValueDifferentScale = PortfolioTransaction(
            id: id, sequence: 9, kind: .deposit, amount: 1,
            csvDecimals: .init(shares: "0.0", price: "0.00", amount: "1.00")
        )
        let repeated = try PortfolioLedgerCSV.importPlan([sameValueDifferentScale], existing: [local], mode: .merge)
        #expect(repeated.skippedCount == 1)

        let changedValueSameDouble = PortfolioTransaction(
            id: id, sequence: 9, kind: .deposit, amount: 1,
            csvDecimals: .init(shares: "0", price: "0", amount: "1.0000000000000001")
        )
        #expect(throws: PortfolioLedgerCSV.Failure.self) {
            try PortfolioLedgerCSV.importPlan([changedValueSameDouble], existing: [local], mode: .merge)
        }
    }

    @Test("错误金额、重复 ID 和不完整 CSV 整体拒绝")
    func invalidFiles() throws {
        let transaction = PortfolioTransaction(
            sequence: 1, kind: .buy, symbol: "AAPL", shares: 2, price: 100, amount: 200,
            csvDecimals: .init(shares: "2", price: "100", amount: "1")
        )
        #expect(throws: PortfolioLedgerCSV.Failure.self) { try PortfolioLedgerCSV.decode(PortfolioLedgerCSV.encode([transaction])) }
        #expect(throws: PortfolioLedgerCSV.Failure.self) { try PortfolioLedgerCSV.decode(PortfolioLedgerCSV.encode([transaction, transaction])) }
        #expect(throws: PortfolioLedgerCSV.Failure.self) { try PortfolioLedgerCSV.decode(Data("id,amount\n1,2".utf8)) }
        let valid = PortfolioTransaction(sequence: 1, kind: .deposit, amount: 1)
        var csv = String(decoding: PortfolioLedgerCSV.encode([valid]), as: UTF8.self)
        csv = csv.trimmingCharacters(in: .newlines) + "\n\"unfinished"
        #expect(throws: PortfolioLedgerCSV.Failure.self) { try PortfolioLedgerCSV.decode(Data(csv.utf8)) }
    }

    @Test("完整恢复替换初始账本、备份原账本，失败不改现金和持仓")
    @MainActor func restoreAndAtomicFailure() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LedgerCSVTests-\(UUID())")
        let suite = "LedgerCSVTests-\(UUID())"
        let preferences = UserDefaults(suiteName: suite)!
        preferences.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
        defer { try? FileManager.default.removeItem(at: directory); preferences.removePersistentDomain(forName: suite) }
        let snapshot = PortfolioSnapshot(cash: 1000, holdings: [], historyDates: [], priceHistory: [:], indices: [], etfExposures: [], usdCnyRate: 7, dataDate: "2026-11-15")
        let model = PortfolioViewModel(snapshot: snapshot, storageDirectory: directory, preferences: preferences)
        model.isQuoteFetchingPaused = true
        let before = model.transactions
        let imported = [
            PortfolioTransaction(sequence: 1, kind: .deposit, amount: 20000),
            PortfolioTransaction(sequence: 2, kind: .buy, symbol: "AAPL", shares: 5, price: 1000, amount: 5000),
            PortfolioTransaction(sequence: 3, kind: .withdrawal, amount: 500)
        ]
        let result = try model.importLedgerCSV(try PortfolioLedgerCSV.decode(PortfolioLedgerCSV.encode(imported)), mode: .replace)
        let backup = try #require(result.backupURL)
        #expect(try PortfolioLedgerCSV.decode(Data(contentsOf: backup)) == before)
        #expect(model.cashBalance(for: .usd) == 14500)
        #expect(model.holdings.first?.shares == 5)
        let persisted = PortfolioLedgerStore(directoryURL: directory).load { [] }
        #expect(persisted == model.transactions)
        let reloaded = PortfolioViewModel(snapshot: snapshot, storageDirectory: directory, preferences: preferences)
        reloaded.isQuoteFetchingPaused = true
        let repeated = try reloaded.importLedgerCSV(imported, mode: .merge)
        #expect(repeated.plan.addedCount == 0 && repeated.plan.skippedCount == imported.count)
        #expect(repeated.backupURL == nil && reloaded.cashBalance(for: .usd) == 14500)
        let invalid = [PortfolioTransaction(sequence: 1, kind: .sell, symbol: "AAPL", shares: 6, price: 100, amount: 600)]
        #expect(throws: PortfolioLedgerCSV.Failure.self) { try model.importLedgerCSV(invalid, mode: .replace) }
        #expect(model.transactions == persisted)
        #expect(PortfolioLedgerStore(directoryURL: directory).load { [] } == persisted)
        #expect(model.cashBalance(for: .usd) == 14500)
    }
}
