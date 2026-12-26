import Foundation

enum SearchQueryPlanner {
    static func queries(toolQuery: String, question: String, symbols: [String]) -> [String] {
        let trimmedQuery = toolQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let combined = "\(trimmedQuery) \(question)"

        if containsSP500(combined) {
            return [
                "S&P 500 index news today",
                "SPY ETF S&P 500 market news today",
                "标普500 指数 今日 市场 新闻"
            ]
        }

        guard isMarketSearch(combined) else {
            return [trimmedQuery.limited(to: 200)].filter { !$0.isEmpty }
        }

        if isPortfolioNewsSearch(combined), !symbols.isEmpty {
            let symbolQueries = symbols
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .prefix(8)
                .map { securityNewsQuery(for: $0) }

            let broadQuery = [trimmedQuery, "US stock market ETF holdings news today"]
                .filter { !$0.isEmpty }
                .joined(separator: " ")

            return unique((Array(symbolQueries) + [broadQuery]).map { $0.limited(to: 200) })
        }

        let marketQuery = [trimmedQuery, "stock market financial news"]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return [marketQuery.limited(to: 200)].filter { !$0.isEmpty }
    }

    private static func securityNewsQuery(for symbol: String) -> String {
        let uppercased = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch uppercased {
        case "SMH":
            return "VanEck Semiconductor ETF SMH news today"
        case "QQQM":
            return "Invesco NASDAQ 100 ETF QQQM news today"
        case "QQQ":
            return "Invesco QQQ ETF news today"
        case "NVDA":
            return "NVIDIA stock news today"
        case "TSM":
            return "Taiwan Semiconductor TSM stock news today"
        case "ASML":
            return "ASML stock news today"
        case "AVGO":
            return "Broadcom stock news today"
        case "AMD":
            return "AMD stock news today"
        case "ARM":
            return "Arm Holdings stock news today"
        default:
            return "\(uppercased) stock news today"
        }
    }

    private static func isPortfolioNewsSearch(_ text: String) -> Bool {
        let uppercased = text.uppercased()
        let keywords = ["组合", "持仓", "消息面", "PORTFOLIO", "HOLDING", "HOLDINGS"]
        return keywords.contains { uppercased.contains($0.uppercased()) }
    }

    private static func isMarketSearch(_ text: String) -> Bool {
        let uppercased = text.uppercased()
        let keywords = [
            "组合", "持仓", "股票", "基金", "ETF", "美股", "港股", "A股", "行情", "财报",
            "消息面", "估值", "收益", "回撤", "风险", "半导体", "科技股", "指数", "宏观",
            "利率", "通胀", "标普", "标普500", "NVDA", "SMH", "QQQM", "STOCK", "MARKET", "EARNINGS"
        ]
        return keywords.contains { uppercased.contains($0.uppercased()) }
    }

    private static func containsSP500(_ text: String) -> Bool {
        let uppercased = text.uppercased()
        return uppercased.contains("标普")
            || uppercased.contains("S&P")
            || uppercased.contains("SP500")
            || uppercased.contains("SPX")
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { value in
            seen.insert(value).inserted
        }
    }
}
