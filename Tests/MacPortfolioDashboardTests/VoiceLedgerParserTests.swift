import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("语音记账草稿识别")
struct VoiceLedgerParserTests {
    private let securities = [
        VoiceLedgerSecurity(symbol: "NVDA", name: "英伟达"),
        VoiceLedgerSecurity(symbol: "AAPL", name: "苹果"),
        VoiceLedgerSecurity(symbol: "512400", name: "有色ETF"),
        VoiceLedgerSecurity(symbol: "HK00700", name: "腾讯控股", aliases: ["腾讯"])
    ]
    private func parse(_ text: String) throws -> VoiceLedgerDraft {
        try VoiceLedgerParser.parse(text, securities: securities, defaultCurrency: .usd)
    }

    @Test("识别买入卖出、中文数词、逐字母代码、港股和人民币 ETF")
    func trades() throws {
        let buy = try parse("买入英伟达五股，每股二百美元")
        #expect(buy.kind == .buy && buy.symbol == "NVDA" && buy.shares == "5" && buy.price == "200" && buy.currency == .usd)
        let sell = try parse("卖出 N V D A 2股，成交价 205.50 美元")
        #expect(sell.kind == .sell && sell.symbol == "NVDA" && sell.price == "205.5")
        let etf = try parse("买入五一二四零零 一百股，每股二点二六五元")
        #expect(etf.symbol == "512400" && etf.shares == "100" && etf.price == "2.265" && etf.currency == .cny)
        let hongKong = try parse("买入港股腾讯100股，每股300港币")
        #expect(hongKong.symbol == "HK00700" && hongKong.currency == .hkd)
        let englishName = try parse("买入Apple 3股，每股200美元")
        #expect(englishName.symbol == "AAPL")
        let aShare = try parse("买入A股600519 100股，每股1400元")
        #expect(aShare.symbol == "600519")
    }

    @Test("入金出金币种、万元、备注与原始识别缺失提示")
    func cash() throws {
        let deposit = try parse("入金人民币一万二千三百四十五元，备注工资")
        #expect(deposit.kind == .deposit && deposit.amount == "12345" && deposit.currency == .cny && deposit.note == "工资")
        let withdrawal = try parse("出金1,500.50美元")
        #expect(withdrawal.kind == .withdrawal && withdrawal.amount == "1500.5" && withdrawal.currency == .usd)
        #expect(try parse("转入1.5万港币").amount == "15000")
        #expect(try !parse("入金1000").warnings.isEmpty)
        let partial = try parse("买入英伟达")
        #expect(partial.price.isEmpty && partial.shares.isEmpty && partial.warnings.count == 2)
    }

    @Test("多笔、歧义、条件和负数不生成可误记的草稿")
    func ambiguity() {
        for text in ["买入苹果5股，卖出英伟达2股", "入金1000美元和2000美元", "买入苹果和英伟达5股每股200美元", "如果买入苹果5股每股200美元", "取消入金1000美元", "入金负1000美元", "买入苹果负5股每股200美元", "你好"] {
            #expect(throws: PortfolioLedgerCSV.Failure.self) { try parse(text) }
        }
    }

    @Test("总价推算有提示，昨天日期保留，可核对后确认")
    func totalsAndDates() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let draft = try VoiceLedgerParser.parse("昨天买入英伟达5股，合计1000美元", securities: securities, defaultCurrency: .usd, now: now)
        #expect(draft.price == "200" && !draft.warnings.isEmpty)
        #expect(Calendar.current.isDate(draft.date, inSameDayAs: now.addingTimeInterval(-86400)))
        #expect(throws: PortfolioLedgerCSV.Failure.self) { try parse("买入英伟达5股，每股200美元，合计500美元") }
        #expect(throws: PortfolioLedgerCSV.Failure.self) { try parse("2026年2月31日入金100美元") }
    }
}
