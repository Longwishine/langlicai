import Foundation

struct TokenProfile: Hashable {
    let quoteSymbol: String?
    let name: String
    let sector: String
}

enum StockTokenCatalog {
    private static let fallbackUSRows: [[String]] = [
        ["NVDA", "TSM", "MU", "AMD", "AVGO", "INTC", "QCOM", "LRCX", "TXN", "MRVL", "KLAC", "AMAT", "ASML", "ADI"],
        ["CDNS", "SNPS", "ARM", "STM", "NXPI", "TER", "MPWR", "MCHP", "ALAB", "ON", "SWKS", "AAPL", "MSFT", "ANT", "AMZN"],
        ["GOOG", "TSLA", "SPACEX", "META", "WMT", "CSCO", "COST", "NFLX", "PLTR", "SNDK", "LIN", "PANW", "STX", "TMUS", "WDC"],
        ["PEP", "AMGN", "CRWD", "APP", "GILD", "ISRG", "SHOP", "HON", "BKNG", "VRTX", "FTNT", "SBUX", "ADBE", "MAR"]
    ]
    static let usBaselineRowCounts = fallbackUSRows.map(\.count)
    static let usRows: [[String]] = loadUSRows()

    static let shRows: [[String]] = [
        ["601318", "600104", "603259", "600030", "600900", "601766"],
        ["601899", "601668", "600196", "600309", "601012", "688981"],
        ["601398", "600031", "601919", "600519", "601888", "688008"],
        ["600887", "600690", "600036", "600760", "600584", "603986"]
    ]
    static let szRows: [[String]] = [
        ["000651", "002230", "000001", "300014", "300058", "002384"],
        ["000725", "000100", "000776", "000661", "002475", "300750"],
        ["002415", "002460", "002241", "300308", "000858"],
        ["000063", "300760", "000338", "000977", "002594"]
    ]
    static let hkRows: [[String]] = [
        ["HK00700", "HK01398", "HK02015", "HK01299", "HK00688", "HK03968"],
        ["HK09988", "HK00005", "HK09866", "HK02020", "HK02359", "HK01810"],
        ["HK03690", "HK01024", "HK09868", "HK00883", "HK00175", "HK02628"],
        ["HK02318", "HK00388", "HK02331", "HK01093", "HK01919", "HK01211"]
    ]

    static let aShareRows: [[String]] = shRows
    // Keep the wider Mac profile universe for search and AI recognition while
    // the visible market token stages use Lite's exact Shanghai/HK pool.
    static let chinaRows: [[String]] = balancedRows(shRows.flatMap { $0 } + szRows.flatMap { $0 } + hkRows.flatMap { $0 })
    static let mixedRows: [[String]] = balancedRows(usRows.flatMap { $0 } + chinaRows.flatMap { $0 })

    static func rows(for market: TradingMarket) -> [[String]] {
        switch market {
        case .chinaA:
            return aShareRows
        case .hongKong:
            return hkRows
        case .us:
            return usRows
        }
    }

    static func randomizedRows(for market: TradingMarket) -> [[String]] {
        balancedRows(rows(for: market).flatMap { $0 }.shuffled())
    }

    private static func loadUSRows() -> [[String]] {
        guard let url = PortfolioResources.bundle.url(forResource: "token_pool_us", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let symbols = try? JSONDecoder().decode([String].self, from: data) else {
            return fallbackUSRows
        }
        var seen = Set<String>()
        let normalized = symbols.compactMap { raw -> String? in
            let symbol = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !symbol.isEmpty, seen.insert(symbol).inserted else { return nil }
            return symbol
        }
        guard normalized.count >= 40 else { return fallbackUSRows }
        return balancedRows(normalized)
    }
    static let chinaProfiles: [String: TokenProfile] = [
        "601318": TokenProfile(quoteSymbol: "601318", name: "中国平安", sector: "沪市股票"),
        "601899": TokenProfile(quoteSymbol: "601899", name: "紫金矿业", sector: "沪市股票"),
        "601398": TokenProfile(quoteSymbol: "601398", name: "工商银行", sector: "沪市股票"),
        "HK00700": TokenProfile(quoteSymbol: "HK00700", name: "腾讯控股", sector: "港股"),
        "HK09988": TokenProfile(quoteSymbol: "HK09988", name: "阿里巴巴", sector: "港股"),
        "HK03690": TokenProfile(quoteSymbol: "HK03690", name: "美团", sector: "港股"),
        "HK02318": TokenProfile(quoteSymbol: "HK02318", name: "中国平安", sector: "港股"),
        "HK01398": TokenProfile(quoteSymbol: "HK01398", name: "工商银行", sector: "港股"),
        "HK00005": TokenProfile(quoteSymbol: "HK00005", name: "汇丰控股", sector: "港股"),
        "HK01024": TokenProfile(quoteSymbol: "HK01024", name: "快手", sector: "港股"),
        "HK00388": TokenProfile(quoteSymbol: "HK00388", name: "香港交易所", sector: "港股"),
        "HK02015": TokenProfile(quoteSymbol: "HK02015", name: "理想汽车", sector: "港股"),
        "HK09866": TokenProfile(quoteSymbol: "HK09866", name: "蔚来", sector: "港股"),
        "HK09868": TokenProfile(quoteSymbol: "HK09868", name: "小鹏汽车", sector: "港股"),
        "HK02331": TokenProfile(quoteSymbol: "HK02331", name: "李宁", sector: "港股"),
        "000651": TokenProfile(quoteSymbol: "000651", name: "格力电器", sector: "深市股票"),
        "000725": TokenProfile(quoteSymbol: "000725", name: "京东方A", sector: "深市股票"),
        "002415": TokenProfile(quoteSymbol: "002415", name: "海康威视", sector: "深市股票"),
        "000063": TokenProfile(quoteSymbol: "000063", name: "中兴通讯", sector: "深市股票"),
        "002230": TokenProfile(quoteSymbol: "002230", name: "科大讯飞", sector: "深市股票"),
        "000100": TokenProfile(quoteSymbol: "000100", name: "TCL科技", sector: "深市股票"),
        "600887": TokenProfile(quoteSymbol: "600887", name: "伊利股份", sector: "沪市股票"),
        "600104": TokenProfile(quoteSymbol: "600104", name: "上汽集团", sector: "沪市股票"),
        "601668": TokenProfile(quoteSymbol: "601668", name: "中国建筑", sector: "沪市股票"),
        "600031": TokenProfile(quoteSymbol: "600031", name: "三一重工", sector: "沪市股票"),
        "HK01299": TokenProfile(quoteSymbol: "HK01299", name: "友邦保险", sector: "港股"),
        "HK02020": TokenProfile(quoteSymbol: "HK02020", name: "安踏体育", sector: "港股"),
        "HK00883": TokenProfile(quoteSymbol: "HK00883", name: "中国海洋石油", sector: "港股"),
        "HK01093": TokenProfile(quoteSymbol: "HK01093", name: "石药集团", sector: "港股"),
        "002460": TokenProfile(quoteSymbol: "002460", name: "赣锋锂业", sector: "深市股票"),
        "600690": TokenProfile(quoteSymbol: "600690", name: "海尔智家", sector: "沪市股票"),
        "HK00688": TokenProfile(quoteSymbol: "HK00688", name: "中国海外发展", sector: "港股"),
        "300760": TokenProfile(quoteSymbol: "300760", name: "迈瑞医疗", sector: "深市股票"),
        "603259": TokenProfile(quoteSymbol: "603259", name: "药明康德", sector: "沪市股票"),
        "000001": TokenProfile(quoteSymbol: "000001", name: "平安银行", sector: "深市股票"),
        "000776": TokenProfile(quoteSymbol: "000776", name: "广发证券", sector: "深市股票"),
        "002241": TokenProfile(quoteSymbol: "002241", name: "歌尔股份", sector: "深市股票"),
        "000338": TokenProfile(quoteSymbol: "000338", name: "潍柴动力", sector: "深市股票"),
        "HK02359": TokenProfile(quoteSymbol: "HK02359", name: "药明康德", sector: "港股"),
        "HK00016": TokenProfile(quoteSymbol: "HK00016", name: "新鸿基地产", sector: "港股"),
        "600196": TokenProfile(quoteSymbol: "600196", name: "复星医药", sector: "沪市股票"),
        "HK01919": TokenProfile(quoteSymbol: "HK01919", name: "中远海控", sector: "港股"),
        "601919": TokenProfile(quoteSymbol: "601919", name: "中远海控", sector: "沪市股票"),
        "600036": TokenProfile(quoteSymbol: "600036", name: "招商银行", sector: "沪市股票"),
        "HK03968": TokenProfile(quoteSymbol: "HK03968", name: "招商银行", sector: "港股"),
        "HK01810": TokenProfile(quoteSymbol: "HK01810", name: "小米集团", sector: "港股"),
        "300014": TokenProfile(quoteSymbol: "300014", name: "亿纬锂能", sector: "深市股票"),
        "000661": TokenProfile(quoteSymbol: "000661", name: "长春高新", sector: "深市股票"),
        "HK00175": TokenProfile(quoteSymbol: "HK00175", name: "吉利汽车", sector: "港股"),
        "HK09888": TokenProfile(quoteSymbol: "HK09888", name: "百度", sector: "港股"),
        "300308": TokenProfile(quoteSymbol: "300308", name: "中际旭创", sector: "深市股票"),
        "000977": TokenProfile(quoteSymbol: "000977", name: "浪潮信息", sector: "深市股票"),
        "300058": TokenProfile(quoteSymbol: "300058", name: "蓝色光标", sector: "深市股票"),
        "600030": TokenProfile(quoteSymbol: "600030", name: "中信证券", sector: "沪市股票"),
        "600309": TokenProfile(quoteSymbol: "600309", name: "万华化学", sector: "沪市股票"),
        "600519": TokenProfile(quoteSymbol: "600519", name: "贵州茅台", sector: "沪市股票"),
        "600760": TokenProfile(quoteSymbol: "600760", name: "中航沈飞", sector: "沪市股票"),
        "600900": TokenProfile(quoteSymbol: "600900", name: "长江电力", sector: "沪市股票"),
        "601012": TokenProfile(quoteSymbol: "601012", name: "隆基绿能", sector: "沪市股票"),
        "601888": TokenProfile(quoteSymbol: "601888", name: "中国中免", sector: "沪市股票"),
        "HK09999": TokenProfile(quoteSymbol: "HK09999", name: "网易", sector: "港股"),
        "002475": TokenProfile(quoteSymbol: "002475", name: "立讯精密", sector: "深市股票"),
        "000858": TokenProfile(quoteSymbol: "000858", name: "五粮液", sector: "深市股票"),
        "HK00939": TokenProfile(quoteSymbol: "HK00939", name: "建设银行", sector: "港股"),
        "HK02888": TokenProfile(quoteSymbol: "HK02888", name: "渣打银行", sector: "港股"),
        "HK01211": TokenProfile(quoteSymbol: "HK01211", name: "比亚迪股份", sector: "港股"),
        "002594": TokenProfile(quoteSymbol: "002594", name: "比亚迪", sector: "深市股票"),
        "HK00941": TokenProfile(quoteSymbol: "HK00941", name: "中国移动", sector: "港股"),
        "HK01288": TokenProfile(quoteSymbol: "HK01288", name: "农业银行", sector: "港股"),
        "HK02628": TokenProfile(quoteSymbol: "HK02628", name: "中国人寿", sector: "港股"),
        "HK00857": TokenProfile(quoteSymbol: "HK00857", name: "中国石油", sector: "港股"),
        "HK03988": TokenProfile(quoteSymbol: "HK03988", name: "中国银行", sector: "港股"),
        "600584": TokenProfile(quoteSymbol: "600584", name: "长电科技", sector: "沪市股票"),
        "HK02388": TokenProfile(quoteSymbol: "HK02388", name: "中银香港", sector: "港股"),
        "002384": TokenProfile(quoteSymbol: "002384", name: "东山精密", sector: "深市股票"),
        "HK09961": TokenProfile(quoteSymbol: "HK09961", name: "携程集团", sector: "港股"),
        "HK09618": TokenProfile(quoteSymbol: "HK09618", name: "京东集团", sector: "港股"),
        "601766": TokenProfile(quoteSymbol: "601766", name: "中国中车", sector: "沪市股票"),
        "HK02513": TokenProfile(quoteSymbol: "HK02513", name: "智谱", sector: "港股"),
        "HK00100": TokenProfile(quoteSymbol: "HK00100", name: "MiniMax", sector: "港股"),
        "HK00020": TokenProfile(quoteSymbol: "HK00020", name: "商汤", sector: "港股"),
        "300750": TokenProfile(quoteSymbol: "300750", name: "宁德时代", sector: "深市股票"),
        "HK03750": TokenProfile(quoteSymbol: "HK03750", name: "宁德时代", sector: "港股"),
        "HK03931": TokenProfile(quoteSymbol: "HK03931", name: "中创新航", sector: "港股"),
        "688981": TokenProfile(quoteSymbol: "688981", name: "中芯国际", sector: "沪市股票"),
        "HK00981": TokenProfile(quoteSymbol: "HK00981", name: "中芯国际", sector: "港股"),
        "688008": TokenProfile(quoteSymbol: "688008", name: "澜起科技", sector: "沪市股票"),
        "HK09660": TokenProfile(quoteSymbol: "HK09660", name: "地平线机器人", sector: "港股"),
        "603986": TokenProfile(quoteSymbol: "603986", name: "兆易创新", sector: "沪市股票"),
        "HK06082": TokenProfile(quoteSymbol: "HK06082", name: "壁仞科技", sector: "港股")
    ]

    private static func balancedRows(_ symbols: [String], rowCount: Int = 4) -> [[String]] {
        guard rowCount > 0 else { return [] }
        var rows = Array(repeating: [String](), count: rowCount)
        for (index, symbol) in symbols.enumerated() {
            rows[index % rowCount].append(symbol)
        }
        return rows
    }
}
