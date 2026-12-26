import Foundation

struct VoiceLedgerSecurity {
    let symbol: String
    let name: String
    var aliases: [String] = []
}

struct VoiceLedgerDraft {
    var kind: PortfolioTransactionKind
    var symbol = ""
    var name = ""
    var shares = ""
    var price = ""
    var amount = ""
    var currency: Currency
    var date: Date
    var note = ""
    var warnings: [String] = []
}

enum VoiceLedgerParser {
    private static let number = "[0-9零〇一二两三四五六七八九十百千万亿壹贰叁肆伍陆柒捌玖拾佰仟]+(?:[.点][0-9零〇一二两三四五六七八九]+)?(?:万|亿)?"
    private static let actions: [(PortfolioTransactionKind, String)] = [
        (.buy, "买入|买进|买了|购买|加仓|建仓"), (.sell, "卖出|卖了|卖掉|减仓|清仓"),
        (.deposit, "入金|入账|存入|转入|充值|存款|入款"), (.withdrawal, "出金|出账|取出|转出|提现|取款|出款")
    ]
    private static let aliases: [String: [String]] = [
        "NVDA": ["英伟达", "英伟大", "NVIDIA"], "AAPL": ["苹果", "Apple"],
        "MSFT": ["微软", "Microsoft"], "TSLA": ["特斯拉", "Tesla"],
        "AMZN": ["亚马逊", "Amazon"], "GOOG": ["谷歌", "Google"],
        "META": ["Meta", "脸书"], "AMD": ["超微半导体"], "TSM": ["台积电"],
        "QQQM": ["纳指一百ETF", "纳指100ETF"]
    ].merging(Dictionary(uniqueKeysWithValues: USSecurityIdentity.listings.map { ($0.symbol, $0.aliases) })) { _, verified in verified }

    static func parse(_ transcript: String, securities: [VoiceLedgerSecurity], defaultCurrency: Currency, now: Date = Date(), calendar: Calendar = .current) throws -> VoiceLedgerDraft {
        var text = transcript.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? transcript
        text = text.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        text = replacing("(?<=[0-9]),(?=[0-9]{3}(?:[^0-9]|$))", in: text, with: "")
        text = text.replacingOccurrences(of: "，", with: " ")
        let noteParts = text.components(separatedBy: "备注")
        text = noteParts[0]
        guard matches("不要|取消|撤销|别买|别卖|没买|没卖|未买|未卖|尚未|如果|假如|打算|准备|计划|考虑|想买|想卖|查询|查一下", in: text).isEmpty else {
            throw PortfolioLedgerCSV.Failure(message: "这句话包含取消、计划或条件表达。请只描述一笔已发生的交易。")
        }
        let detected = actions.filter { !matches($0.1, in: text).isEmpty }
        guard detected.count == 1 else { throw PortfolioLedgerCSV.Failure(message: "请一次只说一笔买入、卖出、入金或出金，明确说出交易类型。") }
        guard matches(detected[0].1, in: text).count == 1 else {
            throw PortfolioLedgerCSV.Failure(message: "检测到多次交易，请分开逐笔记账。")
        }
        guard matches("[-−负]\\s*\(number)", in: text).isEmpty else {
            throw PortfolioLedgerCSV.Failure(message: "金额、股数和成交价应为正数，请确认语音内容。")
        }
        var draft = VoiceLedgerDraft(kind: detected[0].0, currency: defaultCurrency, date: now)
        draft.note = noteParts.count > 1 ? noteParts.dropFirst().joined(separator: "备注").trimmingCharacters(in: .whitespacesAndNewlines) : "语音记账：" + transcript
        if text.contains("前天") { draft.date = calendar.date(byAdding: .day, value: -2, to: now) ?? now }
        else if text.contains("昨天") { draft.date = calendar.date(byAdding: .day, value: -1, to: now) ?? now }
        if let date = matches("(20[0-9]{2})年([0-9]{1,2})月([0-9]{1,2})[日号]", in: text).first,
           let year = Int(date[1]), let month = Int(date[2]), let day = Int(date[3]) {
            var components = calendar.dateComponents([.hour, .minute, .second], from: now)
            components.year = year; components.month = month; components.day = day
            guard let parsed = calendar.date(from: components),
                  calendar.component(.month, from: parsed) == month,
                  calendar.component(.day, from: parsed) == day else {
                throw PortfolioLedgerCSV.Failure(message: "识别到的日期无效，请重新描述日期。")
            }
            draft.date = parsed
            text = replacing("20[0-9]{2}年[0-9]{1,2}月[0-9]{1,2}[日号]", in: text, with: "")
        }
        let spokenCurrencies = Set(matches("USD|CNY|RMB|HKD|美元|美金|人民币|港币|港元|(?<!美|港)元|块", in: text).compactMap { match -> Currency? in
            if ["USD", "美元", "美金"].contains(match[0]) { return .usd }
            if ["HKD", "港币", "港元"].contains(match[0]) { return .hkd }
            return .cny
        })
        guard spokenCurrencies.count <= 1 else { throw PortfolioLedgerCSV.Failure(message: "识别到了多个币种，请一次只描述一种币种的交易。") }
        let spokenCurrency = spokenCurrencies.first
        if draft.kind == .deposit || draft.kind == .withdrawal {
            let amounts = matches("(\(number))", in: text)
            guard amounts.count <= 1 else { throw PortfolioLedgerCSV.Failure(message: "识别到多个金额，请只说这一笔入金或出金的金额。") }
            draft.amount = amounts.first.flatMap { decimalText($0[1]) } ?? ""
            draft.currency = spokenCurrency ?? defaultCurrency
            if draft.amount.isEmpty { draft.warnings.append("未识别到金额，请补填。") }
            if spokenCurrency == nil { draft.warnings.append("未说出币种，暂用 \(defaultCurrency.rawValue)，请核对。") }
            return draft
        }

        // Spoken English ticker letters may be separated by spaces.
        for match in matches("(?<![A-Z])(?:[A-Z]\\s+){1,}[A-Z](?![A-Z])", in: text).reversed() {
            text = text.replacingOccurrences(of: match[0], with: match[0].replacingOccurrences(of: " ", with: ""))
        }
        // Spoken numeric security codes retain leading zeroes.
        for match in matches("[零〇一二三四五六七八九]{5,6}", in: text).reversed() {
            if let digits = digitString(match[0]) { text = text.replacingOccurrences(of: match[0], with: digits) }
        }
        for match in matches(#"(?<![A-Z0-9])[A-Z]+\s*[:/-]\s*[A-Z][A-Z0-9.]*(?![A-Z0-9])"#, in: text) {
            let qualified = match[0].filter { !$0.isWhitespace }
            if USSecurityIdentity.hasConflictingQualifier(qualified) {
                throw PortfolioLedgerCSV.Failure(message: "证券市场与代码不匹配。")
            }
            if let symbol = USSecurityIdentity.listedSymbol(for: qualified) {
                text = text.replacingOccurrences(of: match[0], with: symbol)
            }
        }
        var candidates = Set<String>()
        let ignored = Set(["USD", "CNY", "HKD", "RMB", "ETF"])
        let knownTerms = securities.flatMap { [$0.name] + $0.aliases } + aliases.values.flatMap { $0 }
        let matchedNameWords = Set(knownTerms.filter { text.contains($0.uppercased()) }.flatMap {
            $0.uppercased().split(whereSeparator: { !$0.isASCII || !$0.isLetter }).map(String.init)
        })
        for match in matches("(?<![A-Z0-9])(?:HK[0-9]{5}|[A-Z][A-Z0-9.]{0,9}|[0-9]{5,6})(?![A-Z0-9])", in: text) {
            let token = match[0]
            guard !ignored.contains(token) else { continue }
            if USSecurityIdentity.hasConflictingQualifier(token) {
                throw PortfolioLedgerCSV.Failure(message: "证券市场与代码不匹配。")
            }
            if token == "A", text.contains("A股") { continue }
            if matchedNameWords.contains(token), !securities.contains(where: { $0.symbol == token }), aliases[token] == nil { continue }
            // A large share count or cash amount must not become a ticker.
            if token.allSatisfy(\.isNumber), !matches(NSRegularExpression.escapedPattern(for: token) + "\\s*(?:股|元|美元|美金|港元|港币|块)", in: text).isEmpty { continue }
            candidates.insert(TradingMarket.normalizedSymbol(token))
        }
        var names: [String: String] = [:]
        for item in securities {
            names[item.symbol] = item.name
            let terms = [item.name] + item.aliases + (aliases[item.symbol] ?? [])
            if terms.contains(where: { $0.count >= 2 && text.contains($0.uppercased()) }) { candidates.insert(item.symbol) }
        }
        for (symbol, terms) in aliases where terms.contains(where: { text.contains($0.uppercased()) }) {
            candidates.insert(symbol)
            if names[symbol] == nil { names[symbol] = terms[0] }
        }
        if text.contains("港股") { candidates = candidates.filter { TradingMarket.inferred(from: $0) == .hongKong } }
        if text.contains("A股") { candidates = candidates.filter { TradingMarket.inferred(from: $0) == .chinaA } }
        guard candidates.count <= 1 else { throw PortfolioLedgerCSV.Failure(message: "证券名称或代码有歧义（\(candidates.sorted().joined(separator: "、"))），请明确市场和代码。") }
        draft.symbol = candidates.first ?? ""
        draft.name = names[draft.symbol] ?? USSecurityIdentity.listing(for: draft.symbol)?.name ?? ""
        if draft.symbol.isEmpty { draft.warnings.append("未识别到明确的证券代码，请补填。") }
        else {
            draft.currency = TradingMarket.inferred(from: draft.symbol).currency
            if let spokenCurrency, spokenCurrency != draft.currency {
                draft.warnings.append("说出的币种与证券市场不符，已按代码显示 \(draft.currency.rawValue)，请核对代码和成交价。")
            }
        }
        let shareMatches = matches("(\(number))\\s*股", in: text)
        guard shareMatches.count <= 1 else { throw PortfolioLedgerCSV.Failure(message: "检测到多个股数，请分开逐笔记账。") }
        draft.shares = shareMatches.first.flatMap { decimalText($0[1]) } ?? ""
        var priceMatches = matches("(?:每股|单价|成交价|价格|股价|按|以)\\s*(\(number))", in: text).compactMap { decimalText($0[1]) }
        priceMatches += matches("(\(number))\\s*(?:美元|美金|人民币|港币|港元|元|块)\\s*(?:一股|每股)", in: text).compactMap { decimalText($0[1]) }
        guard Set(priceMatches).count <= 1 else { throw PortfolioLedgerCSV.Failure(message: "识别到不同的成交价，请只说一笔交易的每股成交价。") }
        draft.price = priceMatches.first ?? ""
        let totalMatches = matches("(?:合计|总额|总金额|花了|共花)\\s*(\(number))", in: text).compactMap { decimalText($0[1]).flatMap(Double.init) }
        guard totalMatches.count <= 1 else { throw PortfolioLedgerCSV.Failure(message: "识别到多个总金额，请重新描述这一笔交易。") }
        if let total = totalMatches.first, let shares = Double(draft.shares), shares > 0 {
            if draft.price.isEmpty {
                draft.price = decimalText(String(total / shares)) ?? ""
                draft.warnings.append("成交价由总金额 ÷ 股数计算，请核对。")
            } else if let price = Double(draft.price), abs(price * shares - total) > 0.01 {
                throw PortfolioLedgerCSV.Failure(message: "总金额与股数 × 成交价不符，请核对后重新识别。")
            }
        }
        if draft.shares.isEmpty { draft.warnings.append("未识别到股数，请补填。") }
        if draft.price.isEmpty { draft.warnings.append("未识别到成交价，请补填“每股多少钱”。") }
        return draft
    }

    static func decimalText(_ input: String) -> String? {
        guard let value = chineseNumber(input), value.isFinite, value > 0 else { return nil }
        return value.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never).precision(.fractionLength(0...8)))
    }

    static func chineseNumber(_ input: String) -> Double? {
        let text = input.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "点", with: ".")
        if let value = Double(text) { return value.isFinite ? value : nil }
        let digits: [Character: Character] = ["零":"0", "〇":"0", "一":"1", "壹":"1", "二":"2", "两":"2", "贰":"2", "三":"3", "叁":"3", "四":"4", "肆":"4", "五":"5", "伍":"5", "六":"6", "陆":"6", "七":"7", "柒":"7", "八":"8", "捌":"8", "九":"9", "玖":"9"]
        let units: [Character: Double] = ["十":10, "拾":10, "百":100, "佰":100, "千":1000, "仟":1000, "万":10000, "亿":100000000]
        var total = 0.0, section = 0.0
        var buffer = ""
        for character in text {
            if let digit = digits[character] { buffer.append(digit) }
            else if character.isASCII && (character.isNumber || character == ".") { buffer.append(character) }
            else if let unit = units[character] {
                guard buffer.isEmpty || Double(buffer) != nil else { return nil }
                let value = Double(buffer) ?? (unit < 10000 ? 1 : 0)
                if unit < 10000 { section += value * unit }
                else if unit == 10000 { total += (section + value) * unit; section = 0 }
                else { total = (total + section + value) * unit; section = 0 }
                buffer = ""
            } else { return nil }
        }
        guard buffer.isEmpty || Double(buffer) != nil else { return nil }
        let result = total + section + (Double(buffer) ?? 0)
        return result.isFinite ? result : nil
    }

    private static func digitString(_ input: String) -> String? {
        let digits: [Character: Character] = ["零":"0", "〇":"0", "一":"1", "二":"2", "三":"3", "四":"4", "五":"5", "六":"6", "七":"7", "八":"8", "九":"9"]
        let result = input.compactMap { digits[$0] }
        return result.count == input.count ? String(result) : nil
    }

    private static func matches(_ pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let string = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: string.length)).map { match in
            (0..<match.numberOfRanges).map { match.range(at: $0).location == NSNotFound ? "" : string.substring(with: match.range(at: $0)) }
        }
    }

    private static func replacing(_ pattern: String, in text: String, with replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: replacement)
    }
}
