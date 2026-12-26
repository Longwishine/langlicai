import Foundation

enum QuoteChangeMeasurementPhase: Equatable, Sendable {
    case overnight
    case premarket
    case regular
    case postmarket
    case weekendPerp
    case weekendReference
    case manual
    case unknown

    var isWeekend: Bool { self == .weekendPerp || self == .weekendReference }
}

enum QuoteChangeMeasurementMode: Equatable, Sendable {
    case selectedQuote
    case regularSessionOnly
}

struct QuoteChangeMeasurement: Equatable, Sendable {
    let phase: QuoteChangeMeasurementPhase
    let badgeTitle: String
    let startTitle: String
    let endTitle: String
    let detail: String
}

struct HoldingRowQuoteValues: Equatable {
    let price: Double
    let dailyChange: Double
    let dailyChangePct: Double
    let marketValue: Double
    let positionWeight: Double
    let pnl: Double
    let pnlPct: Double
}

enum HoldingRowQuoteValueResolver {
    static func resolve(
        holding: Holding,
        quote: Quote?,
        currentPositionWeight: Double,
        mode: QuoteChangeMeasurementMode,
        phase: QuoteChangeMeasurementPhase = .unknown
    ) -> HoldingRowQuoteValues {
        let usesRegularSession = mode == .regularSessionOnly
        let valuationPrice = usesRegularSession ? quote?.regularSessionPrice ?? holding.price : holding.price
        let price = phase.isWeekend ? quote?.price ?? valuationPrice : valuationPrice
        let dailyChange: Double
        let dailyChangePct: Double
        switch phase {
        case .weekendPerp, .weekendReference:
            dailyChange = quote?.change ?? 0
            dailyChangePct = quote?.changePct ?? 0
        default:
            dailyChange = usesRegularSession ? quote?.regularSessionChange ?? holding.priceChange : holding.priceChange
            dailyChangePct = usesRegularSession ? quote?.regularSessionChangePct ?? holding.priceChangePct : holding.priceChangePct
        }
        let marketValue = holding.shares * valuationPrice
        let pnl = marketValue - holding.costBasis
        let pnlPct = holding.costBasis == 0 ? 0 : pnl / holding.costBasis * 100
        let positionWeight = holding.marketValue > 0
            ? currentPositionWeight * marketValue / holding.marketValue
            : currentPositionWeight

        return HoldingRowQuoteValues(
            price: price,
            dailyChange: dailyChange,
            dailyChangePct: dailyChangePct,
            marketValue: marketValue,
            positionWeight: positionWeight,
            pnl: pnl,
            pnlPct: pnlPct
        )
    }
}

enum QuoteChangeMeasurementResolver {
    static func resolve(
        quote: Quote?,
        market: TradingMarket,
        mode: QuoteChangeMeasurementMode = .selectedQuote,
        isWeekendReference: Bool = false
    ) -> QuoteChangeMeasurement {
        if mode == .regularSessionOnly {
            let end = quote?.sessionPhase == .regular ? "当前盘中价" : "最近交易日常规收盘价"
            return QuoteChangeMeasurement(
                phase: .regular, badgeTitle: "只看盘中",
                startTitle: "前一交易日常规收盘价", endTitle: end,
                detail: "本卡片按常规交易时段显示，涨跌幅从前一交易日常规收盘价算起。"
            )
        }

        guard let quote else {
            return QuoteChangeMeasurement(
                phase: .unknown,
                badgeTitle: "口径待确认",
                startTitle: "未知",
                endTitle: "当前持仓价格",
                detail: "暂无可回查的行情报价，无法确认该涨跌比例的起止口径。"
            )
        }

        if isWeekendReference {
            let friday = USMarketCalendar.calendar.component(.weekday, from: quote.sourceTime) == 6
            let title = friday ? "周五盘后价" : "最近盘后收盘价"
            let timestamp = sourceTimeText(quote.sourceTime, market: market)
            return QuoteChangeMeasurement(
                phase: .weekendReference,
                badgeTitle: title,
                startTitle: friday ? "周五常规收盘价" : "最近交易日常规收盘价",
                endTitle: title,
                detail: "周末沿用\(title)，涨跌幅相对该交易日常规收盘价（\(timestamp)）。来源：\(quote.source)。"
            )
        }

        if [.overnight, .overnightClose].contains(quote.sessionPhase), mode == .selectedQuote, quote.availability != .live {
            let stale = quote.availability == .stale
            let key = USMarketCalendar.overnightTradingDayKey(for: quote.sourceTime) ?? "未知"
            return QuoteChangeMeasurement(
                phase: .overnight, badgeTitle: stale ? "历史夜盘缓存" : "夜盘缓存",
                startTitle: quote.changeBasis == .unknown ? "涨跌基准暂缺" : "该次夜盘的常规收盘价",
                endTitle: "最后成功夜盘价（交易日 \(key)）",
                detail: "保留最后成功夜盘成交，未回填盘后价。成交时间：\(sourceTimeText(quote.sourceTime, market: market))；交易日：\(key)。"
                    + (stale ? "历史缓存仅用于持仓估值，不计入今日收益或新趋势采样。" : "缓存参与持仓估值和同次夜盘收益，不计作新趋势成交。")
                    + "来源：\(quote.source)。"
            )
        }

        if quote.sessionPhase != .weekendPerp, quote.changeBasis == .unknown, quote.sessionPhase != .unknown {
            let quoteDescription = quote.source.hasPrefix("TradingView") && !quote.source.contains("BOATS")
                ? "展示有效报价；行情时段：\(sourceTimeText(quote.sourceTime, market: market))。该时间是上游时段锚点，不是逐笔成交时间。"
                : "展示实际成交价格与时间（\(sourceTimeText(quote.sourceTime, market: market))）。"
            return QuoteChangeMeasurement(
                phase: quote.sessionPhase == .overnight ? .overnight : .regular,
                badgeTitle: quote.sessionPhase == .overnight ? "夜盘·基准暂缺" : "涨跌基准暂缺",
                startTitle: "暂无可核验的前次常规收盘价", endTitle: "实际成交价",
                detail: quoteDescription + "涨跌基准暂缺，不将发行价当作昨收，不计入今日收益。来源：\(quote.source)。"
            )
        }

        let resolved: (QuoteChangeMeasurementPhase, String, String, String)
        switch quote.sessionPhase {
        case .weekendPerp:
            resolved = (
                .weekendPerp,
                "PERP报价",
                quote.regularSessionPrice != nil ? "周末前最后一个交易日的常规收盘价" : "常规收盘基准暂缺",
                "Polymarket 股票永续合约报价"
            )
        case .overnightClose:
            resolved = (.overnight, "夜盘收盘", "最近交易日常规收盘价", "最近夜盘收盘价")
        case .overnight:
            resolved = (
                .overnight,
                "夜盘变动",
                "最近交易日常规收盘价",
                "当前或最近夜盘价"
            )
        case .premarket:
            resolved = (
                .premarket,
                "盘前变动",
                "前一交易日常规收盘价",
                "当前或最近盘前价"
            )
        case .postmarket:
            resolved = (
                .postmarket,
                "收盘后变动",
                "当日常规收盘价",
                "当前或最近盘后价"
            )
        case .postmarketClose:
            resolved = (
                .postmarket,
                "盘后收盘",
                "当日常规收盘价",
                "当日盘后收盘价"
            )
        case .regular:
            resolved = (
                .regular,
                "盘中",
                "前一交易日常规收盘价",
                "当前或最近盘中价"
            )
        case .regularClose:
            resolved = (
                .regular,
                "常规收盘",
                "前一交易日常规收盘价",
                "当日常规收盘价"
            )
        case .continuous:
            resolved = (
                .regular,
                "连续交易",
                "前一结算或收盘基准",
                "当前延迟报价"
            )
        case .manual:
            resolved = (
                .manual,
                "手动",
                "无行情涨跌基准",
                "用户手动录入价"
            )
        case .unknown:
            switch quote.changeBasis {
            case .regularClose, .postmarketClose:
                resolved = (
                    .postmarket,
                    "收盘后变动",
                    "当日常规收盘价",
                    quote.source.contains("盘后收盘") ? "当日盘后收盘价" : "当前或最近盘后价"
                )
            case .previousClose:
                if market == .us, quote.source.contains("盘前") {
                    resolved = (
                        .premarket,
                        "盘前变动",
                        "前一交易日常规收盘价",
                        "当前或最近盘前价"
                    )
                } else {
                    resolved = (
                        .regular,
                        "盘中",
                        "前一交易日常规收盘价",
                        quote.source.contains("常规收盘") ? "当日常规收盘价" : "当前或最近盘中价"
                    )
                }
            case .manual:
                resolved = (
                    .manual,
                    "手动",
                    "无行情涨跌基准",
                    "用户手动录入价"
                )
            case .unknown:
                resolved = (
                    .unknown,
                    "待确认",
                    "未知基准价",
                    "当前报价"
                )
            }
        }

        let timestamp = sourceTimeText(quote.sourceTime, market: market)
        let timeTitle = quote.source.hasPrefix("TradingView") ? "行情时段" : "时间"
        let detail = "测算起点：\(resolved.2)；测算终点：\(resolved.3)（\(timeTitle) \(timestamp)）。来源：\(quote.source)。"
        return QuoteChangeMeasurement(
            phase: resolved.0,
            badgeTitle: resolved.1,
            startTitle: resolved.2,
            endTitle: resolved.3,
            detail: detail
        )
    }

    static func weekendChangePct(for quote: Quote?, isReference: Bool) -> Double? {
        if isReference {
            guard let quote, quote.changePct.isFinite else { return nil }
            return quote.changePct
        }
        guard let quote, quote.sessionPhase == .weekendPerp, quote.changeBasis == .regularClose,
              quote.regularSessionPrice?.isFinite == true, (quote.regularSessionPrice ?? 0) > 0,
              quote.changePct.isFinite else { return nil }
        return quote.changePct
    }

    private static func sourceTimeText(_ date: Date, market: TradingMarket) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "M月d日 HH:mm"
        switch market {
        case .us:
            formatter.timeZone = TimeZone(identifier: "America/New_York")
            return formatter.string(from: date) + " 美东"
        case .chinaA:
            formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
            return formatter.string(from: date) + " 北京"
        case .hongKong:
            formatter.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
            return formatter.string(from: date) + " 香港"
        }
    }
}

extension PortfolioViewModel {
    func isWeekendReferenceQuote(_ quote: Quote?, for symbol: String) -> Bool {
        guard isWeekendPerpWindow, let quote, quote.sessionPhase != .weekendPerp else { return false }
        return quote == weekendReferenceQuote(for: symbol)
    }

}
