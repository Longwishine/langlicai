import Foundation

enum HoldingNewsKeywordWhitelist {
    static let chineseKeywords: [String] = [
        "纳斯达克", "纳指", "纳斯达克100", "道琼斯", "道指", "标普500", "标普", "三大股指", "三大指数", "美股三大指数",
        "景顺纳斯达克100ETF", "纳斯达克100ETF", "半导体ETF", "VanEck半导体ETF", "英伟达", "辉达", "Adobe", "奥多比", "超威半导体", "爱彼迎",
        "Alnylam", "阿尔尼拉姆", "谷歌", "亚马逊", "美国电力", "安进", "亚德诺", "苹果", "应用材料", "AppLovin",
        "Arm", "阿姆", "阿斯麦", "Autodesk", "欧特克", "自动数据处理", "Axon", "贝克休斯", "Booking", "博通",
        "楷登电子", "Charter", "查特通信", "Cintas", "辛塔斯", "思科", "可口可乐欧洲太平洋", "Cognizant", "高知特", "康卡斯特",
        "Constellation Energy", "星座能源", "Copart", "科帕特", "好市多", "CrowdStrike", "CSX", "Datadog", "DexCom", "德康医疗",
        "Diamondback Energy", "DoorDash", "艺电", "Exelon", "埃克西隆", "Fastenal", "快扣", "Ferrovial", "费罗维亚", "Fortinet",
        "飞塔", "GE医疗", "吉利德", "霍尼韦尔", "IDEXX", "英斯迈德", "英特尔", "Intuit", "财捷", "直觉外科",
        "Keurig Dr Pepper", "KLA", "科磊", "卡夫亨氏", "泛林", "林德", "Lumentum", "万豪", "迈威尔", "美客多",
        "Meta", "微芯科技", "美光", "微软", "MicroStrategy", "微策略", "亿滋", "Monolithic Power", "Monolithic Power Systems", "Monster Beverage",
        "怪兽饮料", "奈飞", "恩智浦", "O'Reilly", "奥莱利", "Old Dominion", "PACCAR", "帕卡", "Palantir", "帕兰提尔",
        "Palo Alto Networks", "派拓网络", "Paychex", "PayPal", "拼多多", "百事", "高通", "再生元", "Roper", "Ross Stores",
        "希捷", "Shopify", "星巴克", "新思科技", "T-Mobile", "Take-Two", "特斯拉", "德州仪器",
        "汤森路透", "Verisk", "福泰制药", "沃尔玛", "华纳兄弟探索", "西部数据", "Workday", "Xcel Energy", "Zscaler", "半导体",
        "软件", "云计算", "人工智能", "生物技术", "医疗保健", "消费电子", "电商", "公用事业", "工业", "通信服务",
        "能源", "网络安全", "半导体设备", "企业软件", "电动汽车", "流媒体", "餐饮", "零售", "游戏", "数据中心",
        "美国超微公司", "凌云半导体", "Lumentum", "Marvell", "迈威尔科技", "Mercado Libre", "拉美电商", "Microchip", "微芯", "Paychex",
        "贝宝", "PayPal", "Roper Technologies", "罗珀科技", "Shopify", "加拿大电商", "Take-Two", "游戏软件", "Vertex", "Vertex Pharmaceuticals",
        "汤森路透", "Thomson Reuters", "Verisk Analytics", "威瑞斯克", "Workday", "企业人力软件", "Xcel Energy", "埃克塞尔能源", "Zscaler", "零信任安全",
        "信息技术", "可选消费", "必需消费", "公用事业", "工业股", "电信服务", "网络安全", "企业服务", "医疗设备", "生物医药"
    ]

    static let englishKeywords: [String] = [
        "SMH", "QQQ", "QQQM", "Invesco QQQ", "Invesco NASDAQ 100 ETF", "VanEck Semiconductor ETF", "Nasdaq", "Nasdaq-100", "NASDAQ 100", "NDX",
        "IXIC", "Dow Jones", "DJIA", "DJI", "S&P 500", "SPX", "ADBE", "Adobe", "AMD", "Advanced Micro Devices",
        "ABNB", "Airbnb", "ALNY", "Alnylam Pharmaceuticals", "GOOGL", "GOOG", "Alphabet", "AMZN", "AEP", "American Electric Power",
        "AMGN", "Amgen", "ADI", "Analog Devices", "AAPL", "AMAT", "Applied Materials", "APP", "AppLovin", "ARM",
        "Arm Holdings", "ASML", "ASML Holding", "ADSK", "Autodesk", "ADP", "Automatic Data Processing", "AXON", "Axon Enterprise", "BKR",
        "Baker Hughes", "BKNG", "Booking Holdings", "AVGO", "Broadcom", "CDNS", "Cadence Design Systems", "CHTR", "Charter Communications", "CTAS",
        "Cintas", "CSCO", "Cisco", "CCEP", "CTSH", "Cognizant", "CMCSA", "Comcast", "CEG", "Constellation Energy",
        "CPRT", "Copart", "COST", "Costco", "CRWD", "CrowdStrike", "CSX", "DDOG", "Datadog", "DXCM",
        "DexCom", "FANG", "Diamondback Energy", "DASH", "DoorDash", "EA", "Electronic Arts", "EXC", "Exelon", "FAST",
        "Fastenal", "FER", "Ferrovial", "FTNT", "Fortinet", "GEHC", "GE HealthCare", "GILD", "Gilead Sciences", "HON",
        "Honeywell", "IDXX", "Idexx Laboratories", "INSM", "INTC", "Intel", "INTU", "Intuit", "ISRG", "Intuitive Surgical",
        "KDP", "Keurig Dr Pepper", "KLAC", "KHC", "Kraft Heinz", "LRCX", "Lam Research", "LIN", "LITE", "Lumentum",
        "MAR", "Marriott International", "MRVL", "Marvell Technology", "MELI", "Mercado Libre", "META", "MCHP", "Microchip Technology", "MU",
        "Anthropic", "Claude", "NASDAQ:ANT", "MSFT", "MSTR", "MicroStrategy", "MDLZ", "MPWR", "MNST", "Monster Beverage", "NFLX", "NVDA", "NVIDIA",
        "NXPI", "ORLY", "O'Reilly Automotive", "ODFL", "Old Dominion Freight Line", "PCAR", "Paccar", "PLTR", "PANW", "Palo Alto Networks",
        "PAYX", "Paychex", "PYPL", "PayPal", "PDD", "PDD Holdings", "PEP", "PepsiCo", "QCOM", "Qualcomm",
        "REGN", "Regeneron Pharmaceuticals", "ROP", "Roper Technologies", "ROST", "Ross Stores", "STX", "Seagate Technology",
        "SHOP", "Shopify", "SBUX", "Starbucks", "SNPS", "Synopsys", "TMUS", "TTWO", "Take-Two Interactive", "TSLA",
        "TXN", "Texas Instruments", "TRI", "Thomson Reuters", "VRSK", "Verisk Analytics", "VRTX", "Vertex Pharmaceuticals", "WMT", "Walmart",
        "WBD", "Warner Bros. Discovery", "WDC", "Western Digital", "WDAY", "Workday", "XEL", "Xcel Energy", "ZS", "Zscaler"
    ]

    static let allKeywords: [String] = chineseKeywords + englishKeywords
        + USSecurityIdentity.searchListings.flatMap { [$0.symbol] + $0.aliases }

    static func matches(_ item: MarketNewsItem, keywords: [String]? = nil) -> Bool {
        !matchingKeywords(for: item, keywords: keywords).isEmpty
    }

    static func matchingKeywords(for item: MarketNewsItem, keywords: [String]? = nil, limit: Int = 8) -> [String] {
        matchingKeywords(in: "\(item.title) \(item.summary ?? "")", keywords: keywords, limit: limit)
    }

    static func matchingKeywords(in searchable: String, keywords: [String]? = nil, limit: Int = 8) -> [String] {
        let searchableLower = searchable.localizedLowercase
        let asciiTokens = Set(
            searchable
                .split { character in
                    !character.isASCII || (!character.isLetter && !character.isNumber)
                }
                .map { String($0).localizedLowercase }
        )
        var seen: Set<String> = []
        let candidates = keywords ?? allKeywords
        let matches = candidates.filter { keyword in
            contains(keyword, inLowercased: searchableLower, asciiTokens: asciiTokens)
                && seen.insert(keyword.localizedLowercase).inserted
        }
        return Array(matches.sorted { $0.count > $1.count }.prefix(limit))
    }

    private static func contains(_ keyword: String, inLowercased searchable: String, asciiTokens: Set<String>) -> Bool {
        let normalizedKeyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalizedKeyword.count >= 2 else { return false }

        if isShortASCIITicker(normalizedKeyword) {
            return asciiTokens.contains(normalizedKeyword.localizedLowercase)
        }

        return searchable.contains(normalizedKeyword.localizedLowercase)
    }

    private static func isShortASCIITicker(_ keyword: String) -> Bool {
        guard (2...5).contains(keyword.count) else { return false }
        return keyword.unicodeScalars.allSatisfy { scalar in
            (65...90).contains(scalar.value) || (48...57).contains(scalar.value)
        }
    }
}
