import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("Tencent quote parsing")
struct TencentQuoteParsingTests {
    @Test("Exchange rates reject a missing provider timestamp")
    func exchangeRateRejectsMissingProviderTimestamp() {
        var fields = Array(repeating: "", count: 22)
        fields[0] = "310"
        fields[1] = "美元人民币"
        fields[2] = "USDCNY"
        fields[3] = "7.1000"
        fields[6] = "7.0000"

        let line = #"v_whUSDCNY="\#(fields.joined(separator: "~"))""#

        #expect(TencentQuoteService.parseExchangeLine(line) == nil)
    }

    @Test("Exchange rates retain provider time and continuous phase")
    func exchangeRateRetainsProviderTimestamp() throws {
        var fields = Array(repeating: "", count: 22)
        fields[0] = "310"
        fields[1] = "美元人民币"
        fields[2] = "USDCNY"
        fields[3] = "7.1000"
        fields[5] = "20260730162159"
        fields[6] = "7.0000"
        fields[21] = "2026-07-30"

        let line = #"v_whUSDCNY="\#(fields.joined(separator: "~"))""#
        let quote = try #require(TencentQuoteService.parseExchangeLine(line))

        #expect(quote.sessionPhase == .continuous)
        #expect(quote.sourceTime == marketDate(
            year: 2026,
            month: 7,
            day: 30,
            hour: 16,
            minute: 21,
            second: 59,
            timeZoneID: "Asia/Shanghai"
        ))
    }

    @Test("Exchange rates reject missing change values when no previous close can recover them")
    func exchangeRateRejectsMissingChangeValues() {
        var fields = Array(repeating: "", count: 22)
        fields[1] = "美元人民币"
        fields[2] = "USDCNY"
        fields[3] = "7.1000"
        fields[5] = "20260730162159"

        let line = #"v_whUSDCNY="\#(fields.joined(separator: "~"))""#

        #expect(TencentQuoteService.parseExchangeLine(line) == nil)
    }

    @Test("Security quotes reject missing changes instead of fabricating a flat return")
    func securityQuoteRejectsMissingChangeValues() {
        let line = quoteLine(
            name: "Microsoft",
            code: "MSFT.OQ",
            price: "418.79",
            timestamp: "2026-07-30 04:20:00",
            instrumentTypeIndex: 56,
            instrumentType: "GP",
            extraFields: [4: "", 31: "", 32: ""]
        )

        #expect(TencentQuoteService.parseLine(line) == nil)
    }

    @Test("Security quotes may recover changes from a valid previous close")
    func securityQuoteRecoversChangeValuesFromPreviousClose() throws {
        let line = quoteLine(
            name: "Microsoft",
            code: "MSFT.OQ",
            price: "101",
            timestamp: "2026-07-30 10:00:00",
            instrumentTypeIndex: 56,
            instrumentType: "GP",
            extraFields: [4: "100", 31: "", 32: ""]
        )
        let quote = try #require(TencentQuoteService.parseLine(line))

        #expect(quote.change == 1)
        #expect(quote.changePct == 1)
    }

    @Test("A-share quotes use Shanghai time and expose ETF type")
    func parsesAshareTimestampAndInstrumentKind() throws {
        let quote = try #require(TencentQuoteService.parseLine(
            quoteLine(
                name: "南方中证申万有色金属ETF",
                code: "512400",
                price: "1.236",
                timestamp: "20260715145959",
                instrumentTypeIndex: 61,
                instrumentType: "ETF"
            )
        ))

        #expect(quote.symbol == "512400")
        #expect(TradingMarket.inferred(from: quote.symbol) == .chinaA)
        #expect(quote.instrumentKind == .etf)
        #expect(quote.vendorSymbol == "512400")
        #expect(quote.sourceTime == marketDate(
            year: 2026,
            month: 7,
            day: 15,
            hour: 14,
            minute: 59,
            second: 59,
            timeZoneID: "Asia/Shanghai"
        ))
    }

    @Test("Hong Kong quotes use Hong Kong time and market")
    func parsesHongKongTimestampAndInstrumentKind() throws {
        let quote = try #require(TencentQuoteService.parseLine(
            quoteLine(
                name: "腾讯控股",
                code: "00700",
                price: "551.500",
                timestamp: "2026/07/15 15:59:58",
                instrumentTypeIndex: 63,
                instrumentType: "GP"
            )
        ))

        #expect(quote.symbol == "HK00700")
        #expect(TradingMarket.inferred(from: quote.symbol) == .hongKong)
        #expect(quote.instrumentKind == .stock)
        #expect(quote.sourceTime == marketDate(
            year: 2026,
            month: 7,
            day: 15,
            hour: 15,
            minute: 59,
            second: 58,
            timeZoneID: "Asia/Hong_Kong"
        ))
    }

    @Test("US quotes use New York time and retain class-share dots")
    func parsesUSClassShareTimestampAndInstrumentKind() throws {
        let quote = try #require(TencentQuoteService.parseLine(
            quoteLine(
                name: "Berkshire Hathaway",
                code: "BRK.B.N",
                price: "507.120",
                timestamp: "2026-07-15 16:00:01",
                instrumentTypeIndex: 56,
                instrumentType: "GP",
                longName: "Berkshire Hathaway Inc. Class B"
            )
        ))

        #expect(quote.symbol == "BRK.B")
        #expect(TradingMarket.inferred(from: quote.symbol) == .us)
        #expect(quote.instrumentKind == .stock)
        #expect(quote.vendorSymbol == "BRK.B.N")
        #expect(quote.sourceTime == marketDate(
            year: 2026,
            month: 7,
            day: 15,
            hour: 16,
            minute: 0,
            second: 1,
            timeZoneID: "America/New_York"
        ))
    }

    @Test("Malformed quote times are rejected instead of being stamped as now")
    func rejectsMalformedTimestamp() {
        let quote = TencentQuoteService.parseLine(
            quoteLine(
                name: "浦发银行",
                code: "600000",
                price: "10.00",
                timestamp: "not-a-time",
                instrumentTypeIndex: 61,
                instrumentType: "GP"
            )
        )

        #expect(quote == nil)
    }

    @Test("Tencent symbol mapping supports Beijing exchange and US class shares")
    func normalizesTencentSymbols() {
        #expect(TencentQuoteService.tencentCode(for: "920001") == "bj920001")
        #expect(TencentQuoteService.tencentCode(for: "BRK.B") == "usBRK.B")
        #expect(TencentQuoteService.normalizeSymbol("BRK.B.N") == "BRK.B")
        #expect(TencentQuoteService.normalizeSymbol("BRK.B") == "BRK.B")
        #expect(TencentQuoteService.normalizeSymbol(".DJI") == "DJI")
        #expect(TencentQuoteService.normalizeSymbol(".IXIC") == "IXIC")
        #expect(TencentQuoteService.normalizeSymbol(".INX") == "SPX")
        #expect(TencentQuoteService.normalizeSymbol("USB.N") == "USB")
    }

    @Test("User-entered symbols normalize according to the selected market")
    func normalizesSymbolSearchInput() {
        #expect(TencentQuoteService.lookupSymbol(from: " SH600519 ", market: .chinaA) == "600519")
        #expect(TencentQuoteService.lookupSymbol(from: "510300.SH", market: .chinaA) == "510300")
        #expect(TencentQuoteService.lookupSymbol(from: "700", market: .hongKong) == "HK00700")
        #expect(TencentQuoteService.lookupSymbol(from: "02800.HK", market: .hongKong) == "HK02800")
        #expect(TencentQuoteService.lookupSymbol(from: "NASDAQ:AAPL", market: .us) == "AAPL")
        #expect(TencentQuoteService.lookupSymbol(from: "SPY.AM", market: .us) == "SPY")
        #expect(TencentQuoteService.lookupSymbol(from: "USB", market: .us) == "USB")
        #expect(TencentQuoteService.lookupSymbol(from: "700", market: .chinaA) == nil)
        #expect(TencentQuoteService.lookupSymbol(from: "AAPL", market: .hongKong) == nil)
    }

    @Test("Full Tencent cash-index payloads map back to the dashboard symbols")
    func parsesCashIndexSymbolsWithLeadingDots() throws {
        let nasdaq = try #require(TencentQuoteService.parseLine(
            quoteLine(
                name: "纳斯达克",
                code: ".IXIC",
                price: "26149.29",
                timestamp: "2026-07-14 13:57:20",
                instrumentTypeIndex: 56,
                instrumentType: "ZS"
            )
        ))
        let sp500 = try #require(TencentQuoteService.parseLine(
            quoteLine(
                name: "标普500",
                code: ".INX",
                price: "7547.78",
                timestamp: "2026-07-14 13:57:20",
                instrumentTypeIndex: 56,
                instrumentType: "ZS"
            )
        ))

        #expect(nasdaq.symbol == "IXIC")
        #expect(nasdaq.changePct == 0.75)
        #expect(nasdaq.instrumentKind == .index)
        #expect(sp500.symbol == "SPX")
        #expect(sp500.instrumentKind == .index)
    }

    @Test("六个新增指数按腾讯逐代码行情解析为完整环球指数数据")
    func parsesDirectGlobalIndexQuotes() throws {
        let fixtures: [(quoteCode: String, name: String, vendorSymbol: String, state: String, country: String)] = [
            ("hkHSTECH", "恒生科技指数", "HSTECH", "open", "中国香港"),
            ("sh000688", "科创50", "000688", "close", "中国"),
            ("sh000300", "沪深300", "000300", "close", "中国"),
            ("sz399001", "深证成指", "399001", "break", "中国"),
            ("sz399006", "创业板指", "399006", "break", "中国"),
            ("sh000905", "中证500", "000905", "close", "中国")
        ]

        for fixture in fixtures {
            let quote = try #require(GlobalIndexQuote.fromDirectQuoteLine(
                directGlobalIndexQuoteLine(
                    quoteCode: fixture.quoteCode,
                    name: fixture.name,
                    vendorSymbol: fixture.vendorSymbol,
                    timestamp: fixture.quoteCode.hasPrefix("hk") ? "2026/07/28 16:08:44" : "20260728145959"
                ),
                marketState: fixture.state
            ))

            #expect(quote.quoteCode == fixture.quoteCode)
            #expect(quote.name == fixture.name)
            #expect(quote.region == "亚洲")
            #expect(quote.country == fixture.country)
            #expect(quote.marketState == fixture.state)
            #expect(quote.price == 4569.52)
            #expect(quote.change == -132.91)
            #expect(quote.changePct == -2.83)
            #expect(quote.source == "腾讯亚洲指数")
            #expect(!quote.location.isEmpty)
            #expect(quote.latitude.isFinite)
            #expect(quote.longitude.isFinite)
        }

        var cachedLegacyQuote = try #require(GlobalIndexQuote.fromDirectQuoteLine(
            directGlobalIndexQuoteLine(
                quoteCode: "sh000300",
                name: "沪深300",
                vendorSymbol: "000300",
                timestamp: "20260728145959"
            ),
            marketState: "close"
        ))
        cachedLegacyQuote.source = "腾讯行情（指数代码，状态随主市场）"
        #expect(GlobalIndexQuote.ordered([cachedLegacyQuote]).first?.source == "腾讯亚洲指数")
    }

    @Test("Global indices reject missing changes instead of fabricating zero percent")
    func globalIndicesRejectMissingChangeValues() {
        let direct = directGlobalIndexQuoteLine(
            quoteCode: "sh000300",
            name: "沪深300",
            vendorSymbol: "000300",
            timestamp: "20260728145959",
            extraFields: [4: "", 31: "", 32: ""]
        )
        let rank = GlobalIndexRankItem(
            qtcode: "s_usINX",
            name: "标普500",
            location: "纽约",
            zxj: "6000",
            zde: nil,
            zdf: "",
            state: "open",
            time: "2026-07-30 10:00:00"
        )

        #expect(GlobalIndexQuote.fromDirectQuoteLine(direct, marketState: "close") == nil)
        #expect(GlobalIndexQuote.from(rankItem: rank, category: "america") == nil)
    }

    @Test("Global indices require real provider timestamps or disclose their absence")
    func globalIndexTimestampProvenanceIsExplicit() throws {
        let missingDirectTime = directGlobalIndexQuoteLine(
            quoteCode: "sh000300",
            name: "沪深300",
            vendorSymbol: "000300",
            timestamp: ""
        )
        let rankWithoutTime = GlobalIndexRankItem(
            qtcode: "s_usINX",
            name: "标普500",
            location: "纽约",
            zxj: "6000",
            zde: "30",
            zdf: "0.5",
            state: "open",
            time: nil
        )
        let quote = try #require(GlobalIndexQuote.from(rankItem: rankWithoutTime, category: "america"))

        #expect(GlobalIndexQuote.fromDirectQuoteLine(missingDirectTime, marketState: "close") == nil)
        #expect(quote.updatedAt == "供应商未提供时刻")
    }

    @Test("新增指数优先跟随腾讯同市场状态并用本地真实交易时段兜底")
    func resolvesDirectGlobalIndexMarketState() {
        let anchorStates = [
            "hkHSI": "break",
            "sh000001": "close",
            "sz399001": "open"
        ]
        let referenceDate = marketDate(
            year: 2026,
            month: 7,
            day: 28,
            hour: 10,
            minute: 0,
            second: 0,
            timeZoneID: "Asia/Shanghai"
        )

        #expect(TencentQuoteService.marketState(
            forDirectGlobalIndexQuoteCode: "hkHSTECH",
            anchorStates: anchorStates,
            at: referenceDate
        ) == "break")
        #expect(TencentQuoteService.marketState(
            forDirectGlobalIndexQuoteCode: "sh000688",
            anchorStates: anchorStates,
            at: referenceDate
        ) == "close")
        #expect(TencentQuoteService.marketState(
            forDirectGlobalIndexQuoteCode: "sz399006",
            anchorStates: anchorStates,
            at: referenceDate
        ) == "open")

        #expect(TencentQuoteService.marketState(
            forDirectGlobalIndexQuoteCode: "sh000300",
            anchorStates: [:],
            at: referenceDate
        ) == "open")
        #expect(TencentQuoteService.marketState(
            forDirectGlobalIndexQuoteCode: "sh000905",
            anchorStates: [:],
            at: marketDate(
                year: 2026,
                month: 7,
                day: 28,
                hour: 12,
                minute: 0,
                second: 0,
                timeZoneID: "Asia/Shanghai"
            )
        ) == "break")
        #expect(TencentQuoteService.marketState(
            forDirectGlobalIndexQuoteCode: "hkHSTECH",
            anchorStates: [:],
            at: marketDate(
                year: 2026,
                month: 2,
                day: 16,
                hour: 12,
                minute: 10,
                second: 0,
                timeZoneID: "Asia/Hong_Kong"
            )
        ) == "close")
        #expect(TencentQuoteService.marketState(
            forDirectGlobalIndexQuoteCode: "sh000688",
            anchorStates: [:],
            at: marketDate(
                year: 2026,
                month: 10,
                day: 2,
                hour: 10,
                minute: 0,
                second: 0,
                timeZoneID: "Asia/Shanghai"
            )
        ) == "close")
    }

    @Test("新增指数开盘时识别上一交易日和午休前的陈旧报价")
    func rejectsStaleDirectGlobalIndexQuotesAtSessionRollover() {
        let opening = marketDate(
            year: 2026,
            month: 7,
            day: 30,
            hour: 9,
            minute: 31,
            second: 0,
            timeZoneID: "Asia/Shanghai"
        )
        let priorClose = marketDate(
            year: 2026,
            month: 7,
            day: 29,
            hour: 15,
            minute: 0,
            second: 0,
            timeZoneID: "Asia/Shanghai"
        )
        let current = marketDate(
            year: 2026,
            month: 7,
            day: 30,
            hour: 9,
            minute: 30,
            second: 30,
            timeZoneID: "Asia/Shanghai"
        )
        let afternoonReopen = marketDate(
            year: 2026,
            month: 7,
            day: 30,
            hour: 13,
            minute: 1,
            second: 0,
            timeZoneID: "Asia/Shanghai"
        )
        let morningClose = marketDate(
            year: 2026,
            month: 7,
            day: 30,
            hour: 11,
            minute: 30,
            second: 0,
            timeZoneID: "Asia/Shanghai"
        )

        #expect(!TencentQuoteService.directGlobalIndexQuoteMatchesState(
            quoteCode: "sh000300",
            providerTime: priorClose,
            marketState: "open",
            at: opening
        ))
        #expect(TencentQuoteService.directGlobalIndexQuoteMatchesState(
            quoteCode: "sh000300",
            providerTime: current,
            marketState: "open",
            at: opening
        ))
        #expect(!TencentQuoteService.directGlobalIndexQuoteMatchesState(
            quoteCode: "sh000300",
            providerTime: morningClose,
            marketState: "open",
            at: afternoonReopen
        ))
        #expect(TencentQuoteService.directGlobalIndexQuoteMatchesState(
            quoteCode: "sh000300",
            providerTime: priorClose,
            marketState: "close",
            at: opening
        ))
    }

    @Test("新增指数开盘陈旧时保留在实时行情并排除出实时天气")
    func staleDirectIndexRemainsInRealtimeListAndIsExcludedFromWeather() {
        let opening = marketDate(
            year: 2026,
            month: 7,
            day: 30,
            hour: 9,
            minute: 31,
            second: 0,
            timeZoneID: "Asia/Shanghai"
        )
        let rankResponse = GlobalIndexRankResponse(data: [
            "asia": [
                GlobalIndexRankItem(
                    qtcode: "sh000001",
                    name: "上证指数",
                    location: "上海",
                    zxj: "3800",
                    zde: "-10",
                    zdf: "-0.26",
                    state: "open",
                    time: nil
                ),
                GlobalIndexRankItem(
                    qtcode: "sh000300",
                    name: "沪深300",
                    location: "上海",
                    zxj: "4500",
                    zde: "-50",
                    zdf: "-1.10",
                    state: "open",
                    time: nil
                )
            ]
        ])
        let staleLine = directGlobalIndexQuoteLine(
            quoteCode: "sh000300",
            name: "沪深300",
            vendorSymbol: "000300",
            timestamp: "20260729150000"
        )
        let currentLine = directGlobalIndexQuoteLine(
            quoteCode: "sh000300",
            name: "沪深300",
            vendorSymbol: "000300",
            timestamp: "20260730093030"
        )

        let staleResult = TencentQuoteService.mergeGlobalIndexQuotes(
            rankResponse: rankResponse,
            directQuoteText: staleLine,
            at: opening
        )
        let currentResult = TencentQuoteService.mergeGlobalIndexQuotes(
            rankResponse: rankResponse,
            directQuoteText: currentLine,
            at: opening
        )

        let staleQuote = staleResult.first(where: { $0.quoteCode == "sh000300" })
        #expect(staleQuote?.marketState == "open-delayed")
        #expect(staleQuote?.stateTitle == "15:00")
        #expect(GlobalWeatherBasis.realtime.visibleQuotes(from: staleResult)
            .contains(where: { $0.quoteCode == "sh000300" }))
        #expect(!MarketIndexWeatherEligibility.includes(
            globalMarketState: staleQuote?.marketState ?? "",
            isIndexFutures: false
        ))
        #expect(currentResult.first(where: { $0.quoteCode == "sh000300" })?.updatedAt
            == "2026-07-30 09:30:30")
    }

    @Test("恒生科技直连时间异常时沿用上次返回时间并保留在实时行情")
    func keepsHSTECHInRealtimeWithPreviousReturnTimeWhenTimestampIsUnavailable() throws {
        let referenceDate = marketDate(
            year: 2026,
            month: 7,
            day: 30,
            hour: 10,
            minute: 0,
            second: 0,
            timeZoneID: "Asia/Hong_Kong"
        )
        let rankResponse = GlobalIndexRankResponse(data: [
            "common": [
                GlobalIndexRankItem(
                    qtcode: "hkHSI",
                    name: "恒生指数",
                    location: "香港",
                    zxj: "25000",
                    zde: "20",
                    zdf: "0.08",
                    state: "open",
                    time: nil
                )
            ]
        ])
        let previous = TencentQuoteService.mergeGlobalIndexQuotes(
            rankResponse: rankResponse,
            directQuoteText: directGlobalIndexQuoteLine(
                quoteCode: "hkHSTECH",
                name: "恒生科技指数",
                vendorSymbol: "HSTECH",
                timestamp: "2026/07/30 09:59:30"
            ),
            at: referenceDate
        )
        let latest = TencentQuoteService.mergeGlobalIndexQuotes(
            rankResponse: rankResponse,
            directQuoteText: directGlobalIndexQuoteLine(
                quoteCode: "hkHSTECH",
                name: "恒生科技指数",
                vendorSymbol: "HSTECH",
                timestamp: ""
            ),
            at: referenceDate
        )
        let result = GlobalIndexQuote.mergedPreservingPrevious(latest, previous: previous)

        let quote = try #require(result.first(where: { $0.quoteCode == "hkHSTECH" }))
        #expect(quote.price == 4569.52)
        #expect(quote.marketState == "open-delayed")
        #expect(quote.stateTitle == "09:59")
        #expect(quote.updatedAt == "2026-07-30 09:59:30")
        #expect(GlobalWeatherBasis.realtime.visibleQuotes(from: result)
            .contains(where: { $0.quoteCode == "hkHSTECH" }))
        #expect(!MarketIndexWeatherEligibility.includes(globalMarketState: quote.marketState, isIndexFutures: false))
    }

    @Test("恒生科技陈旧报价保留在实时行情并显示最后返回时刻")
    func keepsStaleHSTECHInRealtimeWithLastReturnTime() throws {
        let referenceDate = marketDate(
            year: 2026,
            month: 8,
            day: 31,
            hour: 11,
            minute: 36,
            second: 0,
            timeZoneID: "Asia/Hong_Kong"
        )
        let rankResponse = GlobalIndexRankResponse(data: [
            "common": [
                GlobalIndexRankItem(
                    qtcode: "hkHSI",
                    name: "恒生指数",
                    location: "香港",
                    zxj: "25459.54",
                    zde: "-125.25",
                    zdf: "-0.49",
                    state: "open",
                    time: nil
                )
            ]
        ])
        let result = TencentQuoteService.mergeGlobalIndexQuotes(
            rankResponse: rankResponse,
            directQuoteText: directGlobalIndexQuoteLine(
                quoteCode: "hkHSTECH",
                name: "恒生科技指数",
                vendorSymbol: "HSTECH",
                timestamp: "2026/08/31 09:31:48"
            ),
            at: referenceDate
        )

        let quote = try #require(result.first(where: { $0.quoteCode == "hkHSTECH" }))
        #expect(quote.marketState == "open-delayed")
        #expect(quote.stateTitle == "09:31")
        #expect(quote.updatedAt == "2026-08-31 09:31:48")
        #expect(GlobalWeatherBasis.realtime.visibleQuotes(from: result)
            .contains(where: { $0.quoteCode == "hkHSTECH" }))
        #expect(!GlobalWeatherBasis.realtime.includes(marketState: quote.marketState))
        #expect(!MarketIndexWeatherEligibility.includes(
            globalMarketState: quote.marketState,
            isIndexFutures: false
        ))
    }

    @Test("供应商各种延迟状态都保留在实时行情并显示返回时间")
    func allDelayedIndexStatesRemainInRealtimeWithReturnTime() {
        for state in ["open-delayed", "delayed", "delay", "stale"] {
            let quote = GlobalIndexQuote(
                region: "亚洲",
                country: "测试市场",
                name: "延迟指数",
                quoteCode: "test-\(state)",
                location: "测试",
                latitude: 0,
                longitude: 0,
                price: 100,
                change: -1,
                changePct: -1,
                updatedAt: "2026-08-31 14:26:35",
                source: "测试行情",
                marketState: state
            )

            #expect(quote.stateTitle == "14:26")
            #expect(GlobalWeatherBasis.realtime.visibleQuotes(from: [quote]) == [quote])
            #expect(!GlobalWeatherBasis.realtime.includes(marketState: state))
            #expect(!MarketIndexWeatherEligibility.includes(
                globalMarketState: state,
                isIndexFutures: false
            ))
        }
    }

    @Test("A-share ETF quotes parse premium, IOPV, and fund NAV fields")
    func parsesChinaETFPricingReferenceFields() throws {
        let quote = try #require(TencentQuoteService.parseLine(
            quoteLine(
                name: "南方中证申万有色金属ETF",
                code: "512400",
                price: "1.774",
                timestamp: "20260715145959",
                instrumentTypeIndex: 61,
                instrumentType: "ETF",
                extraFields: [
                    77: "0.12",
                    78: "1.7719",
                    81: "1.7729"
                ]
            )
        ))

        #expect(quote.instrumentKind == .etf)
        #expect(quote.premiumDiscountPct == 0.12)
        #expect(quote.indicativeNAV == 1.7719)
        #expect(quote.fundNAV == 1.7729)
    }

    @Test("Ordinary A shares never reinterpret ETF pricing field positions")
    func ignoresETFPricingFieldsForOrdinaryChinaStock() throws {
        let quote = try #require(TencentQuoteService.parseLine(
            quoteLine(
                name: "贵州茅台",
                code: "600519",
                price: "1420.00",
                timestamp: "20260715145959",
                instrumentTypeIndex: 61,
                instrumentType: "GP",
                extraFields: [
                    77: "0.12",
                    78: "1.7719",
                    81: "1.7729"
                ]
            )
        ))

        #expect(quote.instrumentKind == .stock)
        #expect(quote.premiumDiscountPct == nil)
        #expect(quote.indicativeNAV == nil)
        #expect(quote.fundNAV == nil)
    }
}

@Suite("Tencent metadata enrichment")
struct TencentMetadataEnrichmentTests {
    @Test("ETF disclosure and US company metadata decode from validated Tencent fixtures")
    func decodesETFDisclosureAndCompanyMetadata() async throws {
        StubURLProtocol.requestHandler = { request in
            let url = try #require(request.url)
            let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
            let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in
                item.value.map { (item.name, $0) }
            })

            let json: String
            switch url.path {
            case "/fund/newfund/fundBase/getPriceZone":
                #expect(query["symbol"] == "sh512400")
                json = #"""
                {
                  "code": 0,
                  "data": {
                    "info": {
                      "jjdm": "512400",
                      "jjqc": "南方中证申万有色金属交易型开放式指数证券投资基金",
                      "jjjc": "南方有色金属ETF",
                      "sclx": "sh",
                      "smartbox_type": "ETF"
                    }
                  }
                }
                """#
            case "/ifzqgtimg/appstock/fund/baseInfo/asset":
                #expect(query["code"] == "sh512400")
                json = #"""
                {
                  "code": 0,
                  "data": {
                    "report_time": "2026-03-31",
                    "asset": [
                      {"name": "股票", "ratio": "99.42"},
                      {"name": "现金", "ratio": "0.58"}
                    ],
                    "industry": [
                      {"name": "有色金属", "ratio": "93.50"}
                    ],
                    "stock": [
                      {"name": "江西铜业", "ratio": "9.86", "code": "600362"},
                      {"name": "紫金矿业", "ratio": "8.14", "code": "601899"}
                    ],
                    "total_stock": "18.00"
                  }
                }
                """#
            case "/ifzqgtimg/appstock/app/stockinfo/jiankuang":
                #expect(query["app"] == "official_website")
                switch query["code"] {
                case "sh600362":
                    json = #"""
                    {
                      "code": 0,
                      "data": {
                        "gsjj": {
                          "gsmz": "江西铜业股份有限公司",
                          "plate": [
                            {"name": "有色金属", "level": "1"},
                            {"name": "工业金属", "level": "2"}
                          ]
                        }
                      }
                    }
                    """#
                case "sh601899":
                    json = #"""
                    {
                      "code": 0,
                      "data": {
                        "gsjj": {
                          "gsmz": "紫金矿业集团股份有限公司",
                          "plate": [
                            {"name": "贵金属", "level": "2"}
                          ]
                        }
                      }
                    }
                    """#
                default:
                    throw URLError(.unsupportedURL)
                }
            case "/ifzqgtimg/appstock/us/introduce/brief":
                #expect(query["symbol"] == "usNVDA")
                #expect(query["app"] == "official_website")
                json = #"""
                {
                  "code": 0,
                  "data": {
                    "jbxx": {
                      "gsmc": "NVIDIA Corporation",
                      "industry": {"name": "Semiconductors"}
                    }
                  }
                }
                """#
            default:
                throw URLError(.unsupportedURL)
            }

            return StubURLProtocol.response(for: url, json: json)
        }
        defer { StubURLProtocol.requestHandler = nil }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let service = TencentMarketDataService(session: session)

        let etfQuote = Quote(
            symbol: "512400",
            name: "有色金属ETF",
            price: 1.236,
            change: 0.01,
            changePct: 0.82,
            changeBasis: .previousClose,
            sector: nil,
            source: "腾讯行情",
            sourceTime: marketDate(
                year: 2026,
                month: 7,
                day: 15,
                hour: 15,
                minute: 0,
                second: 0,
                timeZoneID: "Asia/Shanghai"
            ),
            vendorSymbol: "512400",
            instrumentKind: .etf
        )
        let etfEnrichment = await service.enrichment(for: etfQuote)
        let metadata = try #require(etfEnrichment.metadata)
        let exposure = try #require(etfEnrichment.etfExposure)

        #expect(metadata.name == "南方有色金属ETF")
        #expect(metadata.fullName == "南方中证申万有色金属交易型开放式指数证券投资基金")
        #expect(metadata.instrumentKind == .etf)
        #expect(exposure.reportDate == "2026-03-31")
        #expect(exposure.stockAllocationPct == 99.42)
        #expect(exposure.disclosedStockPct == 18.0)
        #expect(exposure.holdings.map(\.ticker) == ["600362", "601899"])
        #expect(exposure.holdings.map(\.weight) == [9.86, 8.14])
        #expect(exposure.holdings.map(\.sector) == ["工业金属", "贵金属"])
        #expect(etfEnrichment.relatedMetadata.map(\.symbol) == ["600362", "601899"])
        #expect(etfEnrichment.relatedMetadata.map(\.fullName) == ["江西铜业股份有限公司", "紫金矿业集团股份有限公司"])
        #expect(exposure.assetAllocation == [
            ETFAllocation(name: "股票", weight: 99.42),
            ETFAllocation(name: "现金", weight: 0.58)
        ])

        let usQuote = Quote(
            symbol: "NVDA",
            name: "英伟达",
            price: 170,
            change: 1,
            changePct: 0.59,
            changeBasis: .previousClose,
            sector: nil,
            source: "腾讯行情",
            sourceTime: marketDate(
                year: 2026,
                month: 7,
                day: 15,
                hour: 16,
                minute: 0,
                second: 0,
                timeZoneID: "America/New_York"
            ),
            vendorSymbol: "NVDA.OQ",
            instrumentKind: .stock
        )
        let usEnrichment = await service.enrichment(for: usQuote)

        #expect(usEnrichment.metadata?.fullName == "NVIDIA Corporation")
        #expect(usEnrichment.metadata?.sector == "Semiconductors")
        #expect(usEnrichment.metadata?.instrumentKind == .stock)
        #expect(usEnrichment.etfExposure == nil)
    }
}

@Suite("持仓专属配色")
struct PortfolioSymbolColorTests {
    @Test("新导入的直接持仓与 ETF 穿透成分使用稳定且不重复的颜色")
    func assignsUniqueStableColors() {
        let symbols = [
            "SMH", "QQQM", "NVDA", "AAPL", "MSFT", "GOOG", "AMD", "AVGO",
            "512400", "600362", "601899", "600519", "000001", "300750", "688981"
        ]
        let colors = symbols.map { portfolioSymbolColorComponents(for: $0) }

        #expect(Set(colors).count == symbols.count)
        #expect(portfolioSymbolColorComponents(for: "600519") == portfolioSymbolColorComponents(for: "600519"))
        #expect(colors.allSatisfy { (0.28...0.58).contains($0.saturation) })
        #expect(colors.allSatisfy { (0.76...0.93).contains($0.brightness) })
    }

    @Test("同行业颜色保持同一和谐色族但仍然互不重复")
    func sectorFamiliesStayHarmonious() {
        let colors = ["NVDA", "AMD", "AVGO", "ASML"].map {
            portfolioSymbolColorComponents(for: $0, sector: "半导体")
        }

        #expect(Set(colors).count == colors.count)
        #expect(colors.allSatisfy { color in
            (0.48...0.68).contains(color.hue)
        })
    }
}

@Suite("持仓消息面打分")
struct NewsImpactReviewTests {
    @Test("结构化解析可跳过无关对象并兼容数字字符串")
    func toleratesCommonModelJSONFormattingDrift() throws {
        let response = try NewsImpactModelResponse.decode(from: #"""
        处理记录：{"status":"ready"}
        ```json
        {"confidence":"high","events":[{"news_ids":"N0001","direction":"positive","impact":"4.0","relevance":"0.90","confidence":"0.80","novelty":"0.70","transmission":"direct","horizon":"short","affected_symbols":"NVDA","rationale":"格式兼容测试"}]}
        ```
        """#)

        #expect(response.confidence == "high")
        #expect(response.events.count == 1)
        #expect(response.events[0].newsIDs == ["N0001"])
        #expect(response.events[0].impact == 4)
        #expect(response.events[0].relevance == 0.9)
        #expect(response.events[0].affectedSymbols == ["NVDA"])
    }

    @Test("只把最近四十八小时且不来自未来的原始语料交给模型")
    func buildsStrictFortyEightHourInput() {
        let now = marketDate(year: 2026, month: 7, day: 15, hour: 18, minute: 0, second: 0, timeZoneID: "Asia/Shanghai")
        let current = newsItem(
            title: "英伟达发布业务更新",
            summary: "这是模型需要审查的原始摘要。",
            publishedAt: now.addingTimeInterval(-1_800)
        )
        let expired = newsItem(
            title: "过期新闻",
            summary: "不应提交。",
            publishedAt: now.addingTimeInterval(-49 * 3_600)
        )
        let future = newsItem(
            title: "未来新闻",
            summary: "不应提交。",
            publishedAt: now.addingTimeInterval(60)
        )

        let input = NewsImpactReviewInput.make(items: [expired, future, current], now: now)

        #expect(input.windowItems == [current])
        #expect(input.submittedItems == [current])
        #expect(input.corpus.contains("英伟达发布业务更新"))
        #expect(input.corpus.contains("这是模型需要审查的原始摘要"))
        #expect(!input.corpus.contains("过期新闻"))
        #expect(!input.corpus.contains("未来新闻"))
    }

    @Test("连续刷新只向 API 发送增量语料，旧相关证据仅本地沿用")
    func buildsIncrementalReviewPlanWithoutResendingIrrelevantNews() {
        let now = marketDate(year: 2026, month: 7, day: 15, hour: 18, minute: 0, second: 0, timeZoneID: "Asia/Shanghai")
        let reviewedIrrelevant = newsItem(
            title: "上次已审但与持仓无关",
            summary: "不应重复送审。",
            publishedAt: now.addingTimeInterval(-3_600)
        )
        let retainedEvidence = newsItem(
            title: "上次已证实影响持仓",
            summary: "仍在四十八小时时效内，需要复核。",
            publishedAt: now.addingTimeInterval(-2_400)
        )
        let incremental = newsItem(
            title: "上次成功评分后新增",
            summary: "需要首次审查。",
            publishedAt: now.addingTimeInterval(-300)
        )

        let plan = NewsImpactReviewPlan.make(
            items: [reviewedIrrelevant, retainedEvidence, incremental],
            retainedItemIDs: [retainedEvidence.id],
            observedItemIDs: [reviewedIrrelevant.id, retainedEvidence.id],
            now: now
        )

        #expect(plan.retainedItems == [retainedEvidence])
        #expect(plan.incrementalItems == [incremental])
        #expect(plan.batches.count == 1)
        #expect(plan.batches[0].corpus.contains("初审：上次成功评分后新增"))
        #expect(!plan.batches[0].corpus.contains("上次已证实影响持仓"))
        #expect(!plan.batches[0].corpus.contains("上次已审但与持仓无关"))
        #expect(plan.batches[0].submittedItems == [incremental])
    }

    @Test("大批未审增量会分批全量覆盖且不重复")
    func batchesIncrementalBacklogWithoutDroppingOrDuplicatingItems() {
        let now = marketDate(year: 2026, month: 7, day: 15, hour: 18, minute: 0, second: 0, timeZoneID: "Asia/Shanghai")
        let items = (0..<24).map { index in
            newsItem(
                title: "增量快讯 \(index) \(String(repeating: "详", count: 80))",
                summary: String(repeating: "原始摘要", count: 50),
                publishedAt: now.addingTimeInterval(-Double(index * 60))
            )
        }

        let plan = NewsImpactReviewPlan.make(
            items: items,
            retainedItemIDs: [],
            observedItemIDs: [],
            now: now,
            maximumCharactersPerBatch: 1_024
        )
        let submittedIDs = plan.batches.flatMap(\.submittedItems).map(\.id)

        #expect(plan.batches.count > 1)
        #expect(submittedIDs.count == items.count)
        #expect(Set(submittedIDs).count == items.count)
        #expect(plan.batches.allSatisfy { $0.batchCount == plan.batches.count })
        #expect(plan.batches.allSatisfy { $0.refreshSubmittedItemCount == items.count })
    }

    @Test("模型证据必须能回查到本次原始语料")
    func rejectsHallucinatedEvidenceReferences() throws {
        let now = marketDate(year: 2026, month: 7, day: 15, hour: 18, minute: 0, second: 0, timeZoneID: "Asia/Shanghai")
        let item = newsItem(
            title: "英伟达发布业务更新",
            summary: "原始语料正文。",
            publishedAt: now.addingTimeInterval(-900)
        )
        let input = NewsImpactReviewInput.make(items: [item], now: now)
        let response = try NewsImpactModelResponse.decode(from: #"""
        ```json
        {"confidence":"high","events":[
          {"news_ids":["N0001","N0001","N9999"],"direction":"positive","impact":5,"relevance":1,"confidence":1,"novelty":1,"transmission":"direct","horizon":"short","affected_symbols":["NVDA"],"rationale":"直接影响持仓"},
          {"news_ids":["N9999"],"direction":"positive","impact":5,"relevance":1,"confidence":1,"novelty":1,"transmission":"direct","horizon":"short","affected_symbols":["NVDA"],"rationale":"虚构证据"}
        ]}
        ```
        """#)

        let score = response.validatedScore(
            input: input,
            modelName: "测试模型",
            portfolioExposures: [NewsImpactPortfolioExposure(symbol: "NVDA", name: "英伟达", sector: "半导体", weight: 0.25, isDirect: true)]
        )

        #expect(score.value > 60)
        #expect(score.positiveEvidence.count == 1)
        #expect(score.positiveEvidence.first?.title == item.title)
        #expect(score.positiveEvidence.first?.articles.count == 1)
        #expect(score.relatedItemCount == 1)
        #expect(score.modelName == "测试模型")
        #expect(score.positivePressure > 0)
        #expect(abs(score.positiveIntensityShare + score.negativeIntensityShare - 1) < 0.000_001)
        #expect(score.positiveIntensityPercent + score.negativeIntensityPercent == 100)
    }

    @Test("没有可验证方向证据时强制回到六十分基准")
    func forcesBaselineWithoutVerifiedDirectionalEvidence() throws {
        let now = marketDate(year: 2026, month: 7, day: 15, hour: 18, minute: 0, second: 0, timeZoneID: "Asia/Shanghai")
        let item = newsItem(title: "普通市场新闻", summary: nil, publishedAt: now.addingTimeInterval(-600))
        let input = NewsImpactReviewInput.make(items: [item], now: now)
        let response = try NewsImpactModelResponse.decode(from: #"{"confidence":"medium","events":[{"news_ids":["N8888"],"direction":"negative","impact":5,"relevance":1,"confidence":1,"novelty":1,"transmission":"direct","horizon":"immediate","affected_symbols":["NVDA"],"rationale":"无法回查"}]}"#)

        let score = response.validatedScore(
            input: input,
            modelName: "测试模型",
            portfolioExposures: [NewsImpactPortfolioExposure(symbol: "NVDA", name: "英伟达", sector: "半导体", weight: 0.25, isDirect: true)]
        )

        #expect(score.value == 60)
        #expect(score.negativeEvidence.isEmpty)
    }

    @Test("评分按事件强度与相关性加权而不是新闻条数")
    func weightsEventMagnitudeInsteadOfCountingHeadlines() throws {
        let now = marketDate(year: 2026, month: 7, day: 15, hour: 18, minute: 0, second: 0, timeZoneID: "Asia/Shanghai")
        let item = newsItem(title: "公司发布明确业务更新", summary: "原始语料正文。", publishedAt: now.addingTimeInterval(-600))
        let input = NewsImpactReviewInput.make(items: [item], now: now)
        let exposure = [NewsImpactPortfolioExposure(symbol: "NVDA", name: "英伟达", sector: "半导体", weight: 0.25, isDirect: true)]
        let weak = try NewsImpactModelResponse.decode(from: #"{"confidence":"high","events":[{"news_ids":["N0001"],"direction":"positive","impact":1,"relevance":0.4,"confidence":0.6,"novelty":0.5,"transmission":"direct","horizon":"short","affected_symbols":["NVDA"],"rationale":"弱影响"}]}"#)
        let strong = try NewsImpactModelResponse.decode(from: #"{"confidence":"high","events":[{"news_ids":["N0001"],"direction":"positive","impact":5,"relevance":1,"confidence":1,"novelty":1,"transmission":"direct","horizon":"short","affected_symbols":["NVDA"],"rationale":"强影响"}]}"#)

        let weakScore = weak.validatedScore(input: input, modelName: "测试模型", portfolioExposures: exposure)
        let strongScore = strong.validatedScore(input: input, modelName: "测试模型", portfolioExposures: exposure)

        #expect(strongScore.value > weakScore.value)
        #expect(strongScore.positiveEvidence[0].scorePointContribution > weakScore.positiveEvidence[0].scorePointContribution)
    }

    @Test("同一新闻对不同持仓方向相反时允许拆分后抵消")
    func supportsMixedPortfolioTransmissionFromOneArticle() throws {
        let now = marketDate(year: 2026, month: 7, day: 15, hour: 18, minute: 0, second: 0, timeZoneID: "Asia/Shanghai")
        let item = newsItem(title: "供应关系发生变化", summary: "同一事件对两家公司影响方向相反。", publishedAt: now.addingTimeInterval(-600))
        let input = NewsImpactReviewInput.make(items: [item], now: now)
        let response = try NewsImpactModelResponse.decode(from: #"{"confidence":"high","events":[{"news_ids":["N0001"],"direction":"positive","impact":4,"relevance":0.9,"confidence":0.8,"novelty":0.8,"transmission":"direct","horizon":"short","affected_symbols":["NVDA"],"rationale":"对供应商有利"},{"news_ids":["N0001"],"direction":"negative","impact":4,"relevance":0.9,"confidence":0.8,"novelty":0.8,"transmission":"direct","horizon":"short","affected_symbols":["AAPL"],"rationale":"对采购方不利"}]}"#)
        let exposures = [
            NewsImpactPortfolioExposure(symbol: "NVDA", name: "英伟达", sector: "半导体", weight: 0.2, isDirect: true),
            NewsImpactPortfolioExposure(symbol: "AAPL", name: "苹果", sector: "消费电子", weight: 0.2, isDirect: true)
        ]

        let score = response.validatedScore(input: input, modelName: "测试模型", portfolioExposures: exposures)

        #expect(score.positiveEvidence.count == 1)
        #expect(score.negativeEvidence.count == 1)
        #expect(score.relatedItemCount == 1)
        #expect(score.value == 60)
    }

    @Test("增量相关事件写入本地证据池，旧证据不再送审")
    func mergesIncrementalEvidenceIntoLocalFortyEightHourPool() throws {
        let firstReviewAt = marketDate(year: 2026, month: 7, day: 15, hour: 16, minute: 0, second: 0, timeZoneID: "Asia/Shanghai")
        let existingItem = newsItem(
            title: "已证实与持仓相关的旧事件",
            summary: "只在本地证据池沿用。",
            publishedAt: firstReviewAt.addingTimeInterval(-1_800)
        )
        let exposure = [
            NewsImpactPortfolioExposure(symbol: "NVDA", name: "英伟达", sector: "半导体", weight: 0.25, isDirect: true)
        ]
        let firstInput = NewsImpactReviewInput.make(items: [existingItem], now: firstReviewAt)
        let firstResponse = try NewsImpactModelResponse.decode(from: #"{"confidence":"high","events":[{"news_ids":["N0001"],"direction":"positive","impact":4,"relevance":0.9,"confidence":0.9,"novelty":0.8,"transmission":"direct","horizon":"short","affected_symbols":["NVDA"],"rationale":"直接影响持仓"}]}"#)
        let firstScore = firstResponse.validatedScore(
            input: firstInput,
            modelName: "测试模型",
            portfolioExposures: exposure
        )

        let secondReviewAt = firstReviewAt.addingTimeInterval(3_600)
        let incrementalItem = newsItem(
            title: "两次刷新之间的新事件",
            summary: "只有这条应向 API 发送。",
            publishedAt: secondReviewAt.addingTimeInterval(-300)
        )
        let plan = NewsImpactReviewPlan.make(
            items: [existingItem, incrementalItem],
            retainedItemIDs: [existingItem.id],
            observedItemIDs: [existingItem.id],
            now: secondReviewAt
        )
        #expect(plan.batches.count == 1)
        #expect(plan.batches[0].submittedItems == [incrementalItem])

        let incrementalResponse = try NewsImpactModelResponse.decode(from: #"{"confidence":"high","events":[{"news_ids":["N0001"],"direction":"negative","impact":3,"relevance":0.8,"confidence":0.8,"novelty":0.9,"transmission":"direct","horizon":"short","affected_symbols":["NVDA"],"rationale":"新增风险"}]}"#)
        let incrementalScore = incrementalResponse.validatedScore(
            input: plan.batches[0],
            modelName: "测试模型",
            portfolioExposures: exposure
        )
        let merged = NewsImpactScore.merging(
            [incrementalScore],
            plan: plan,
            modelName: "测试模型",
            existingEvidence: firstScore.evidence,
            portfolioExposures: exposure
        )

        #expect(merged.incrementalItemCount == 1)
        #expect(merged.retainedItemCount == 1)
        #expect(merged.evidence.count == 2)
        #expect(Set(merged.evidence.map(\.origin)) == [.incremental, .carried])
        #expect(merged.relatedItemCount == 2)
    }

    @Test("V4 语义权重严格归一且版本可追踪")
    func enterpriseWeightsAreNormalizedAndVersioned() {
        let total = NewsImpactScoringPolicy.semanticWeights.reduce(0) { $0 + $1.value }

        #expect(abs(total - 1) < 0.000_001)
        #expect(NewsImpactScoringPolicy.methodVersion == 4)
        #expect(NewsImpactScoringPolicy.version == "NIS-4.0.0")
    }

    @Test("低相关低可信或低新颖事件无法绕过质量门控")
    func rejectsEventsBelowQualityGates() {
        let rejected = NewsImpactScoringPolicy.eventBreakdown(
            impact: 5,
            relevance: NewsImpactScoringPolicy.minimumRelevance - 0.01,
            confidence: 1,
            novelty: 1,
            sourceQuality: 1,
            recencyWeight: 1,
            exposureFactor: 1,
            transmission: .direct,
            corroboration: 1.16
        )
        let accepted = NewsImpactScoringPolicy.eventBreakdown(
            impact: 5,
            relevance: NewsImpactScoringPolicy.minimumRelevance,
            confidence: NewsImpactScoringPolicy.minimumConfidence,
            novelty: NewsImpactScoringPolicy.minimumNovelty,
            sourceQuality: 0.9,
            recencyWeight: 1,
            exposureFactor: 1,
            transmission: .direct,
            corroboration: 1
        )

        #expect(!rejected.passedQualityGate)
        #expect(rejected.rawContribution == 0)
        #expect(accepted.passedQualityGate)
        #expect(accepted.rawContribution > 0)
    }

    @Test("事件周期决定时间半衰期且同向压力边际递减")
    func horizonDecayAndSaturationAreDeterministic() {
        let immediate = NewsImpactScoringPolicy.recencyWeight(ageHours: 24, horizon: .immediate)
        let short = NewsImpactScoringPolicy.recencyWeight(ageHours: 24, horizon: .short)
        let medium = NewsImpactScoringPolicy.recencyWeight(ageHours: 24, horizon: .medium)
        let one = NewsImpactScoringPolicy.portfolioResult(positiveRaw: 0.5, negativeRaw: 0)
        let two = NewsImpactScoringPolicy.portfolioResult(positiveRaw: 1.0, negativeRaw: 0)

        #expect(immediate < short)
        #expect(short < medium)
        #expect(abs(short - 0.5) < 0.000_001)
        #expect(two.positivePressure > one.positivePressure)
        #expect(two.positivePressure - one.positivePressure < one.positivePressure)
    }

    @Test("同等原始压力采用风险优先的不对称分数映射")
    func usesAsymmetricRiskFirstMapping() {
        let positive = NewsImpactScoringPolicy.portfolioResult(positiveRaw: 0.5, negativeRaw: 0)
        let negative = NewsImpactScoringPolicy.portfolioResult(positiveRaw: 0, negativeRaw: 0.5)

        #expect(positive.value > NewsImpactScoringPolicy.baseline)
        #expect(negative.value < NewsImpactScoringPolicy.baseline)
        #expect(NewsImpactScoringPolicy.baseline - negative.value > positive.value - NewsImpactScoringPolicy.baseline)
    }

    @Test("token 紧凑化保持增量全覆盖并可审计节省量")
    func tokenOptimizationPreservesCoverage() {
        let now = marketDate(year: 2026, month: 7, day: 15, hour: 18, minute: 0, second: 0, timeZoneID: "Asia/Shanghai")
        let items = (0..<8).map { index in
            newsItem(
                title: "公司业务更新 \(index)",
                summary: String(repeating: "这是一段需要保留必要信息但会执行空白归一与长度预算的原始新闻摘要。", count: 20),
                publishedAt: now.addingTimeInterval(-Double(index * 60))
            )
        }
        let plan = NewsImpactReviewPlan.make(
            items: items,
            retainedItemIDs: [],
            observedItemIDs: [],
            now: now,
            maximumCharactersPerBatch: 2_000
        )
        let metrics = plan.tokenMetrics(compactContext: "D|NVDA|英伟达|半导体|w=0.25")

        #expect(plan.batches.flatMap(\.submittedItems).count == items.count)
        #expect(metrics.submittedCoverage == 1)
        #expect(metrics.rawCorpusCharacters > metrics.optimizedCorpusCharacters)
        #expect(metrics.estimatedInputTokens > 0)
        #expect(metrics.estimatedSavedTokens > 0)
        #expect(metrics.batchCount == plan.batches.count)
    }
}

@Suite("Dynamic holding-news matching")
struct DynamicHoldingNewsMatchingTests {
    @Test("A dynamic holding keyword may match the news summary")
    func matchesSummaryAsWellAsTitle() {
        let item = newsItem(
            title: "隔夜市场要闻速览",
            summary: "英伟达推出新一代加速卡，数据中心需求仍然强劲。"
        )

        #expect(HoldingNewsKeywordWhitelist.matches(item, keywords: ["英伟达"]))
        #expect(HoldingNewsKeywordWhitelist.matchingKeywords(for: item, keywords: ["英伟达"]) == ["英伟达"])
    }

    @Test("Ticker matching uses token boundaries")
    func tickerDoesNotMatchInsideAnotherWord() {
        let unrelated = newsItem(
            title: "Enterprise application spending expands",
            summary: "A broad software survey"
        )
        let related = newsItem(
            title: "APP rises after earnings",
            summary: "AppLovin lifts its outlook"
        )

        #expect(!HoldingNewsKeywordWhitelist.matches(unrelated, keywords: ["APP"]))
        #expect(HoldingNewsKeywordWhitelist.matches(related, keywords: ["APP"]))
    }

    @Test("Matching reports the most specific dynamic keyword first without duplicates")
    func returnsSpecificDeduplicatedMatches() {
        let item = newsItem(
            title: "半导体设备需求回暖",
            summary: "半导体产业链资本开支上升"
        )

        #expect(HoldingNewsKeywordWhitelist.matchingKeywords(
            for: item,
            keywords: ["半导体", "半导体设备", "半导体"]
        ) == ["半导体设备", "半导体"])
    }
}

@Suite("ETF exposure persistence")
struct ETFExposureCodableTests {
    @Test("Legacy ETF cache files receive safe defaults for newly added fields")
    func decodesLegacyExposure() throws {
        let legacyJSON = Data(#"""
        {
          "code": "512400",
          "name": "南方中证申万有色金属ETF",
          "holdings": [
            {
              "rank": 1,
              "ticker": "600362",
              "name": "江西铜业",
              "weight": 9.86,
              "sector": "有色金属"
            }
          ]
        }
        """#.utf8)

        let exposure = try JSONDecoder().decode(ETFExposure.self, from: legacyJSON)

        #expect(exposure.code == "512400")
        #expect(exposure.holdings.first?.ticker == "600362")
        #expect(exposure.reportDate == nil)
        #expect(exposure.fetchedAt == nil)
        #expect(exposure.stockAllocationPct == nil)
        #expect(exposure.disclosedStockPct == nil)
        #expect(exposure.assetAllocation.isEmpty)
        #expect(exposure.industryAllocation.isEmpty)
        #expect(exposure.source == "本地 ETF 资料")
        #expect(exposure.sourceURL == nil)
    }

    @Test("Current ETF exposure fields survive a JSON round trip")
    func roundTripsCurrentExposure() throws {
        let fetchedAt = Date(timeIntervalSince1970: 1_768_435_200)
        let original = ETFExposure(
            code: "512400",
            name: "南方中证申万有色金属ETF",
            holdings: [
                ETFConstituent(rank: 1, ticker: "600362", name: "江西铜业", weight: 9.86, sector: "有色金属")
            ],
            reportDate: "2026-03-31",
            fetchedAt: fetchedAt,
            stockAllocationPct: 99.42,
            disclosedStockPct: 46.92,
            assetAllocation: [ETFAllocation(name: "股票", weight: 99.42)],
            industryAllocation: [ETFAllocation(name: "有色金属", weight: 93.50)],
            source: "腾讯基金",
            sourceURL: "https://example.test/fund/512400"
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ETFExposure.self, from: data)

        #expect(decoded == original)
    }
}

private func quoteLine(
    name: String,
    code: String,
    price: String,
    timestamp: String,
    instrumentTypeIndex: Int,
    instrumentType: String,
    longName: String = "",
    extraFields: [Int: String] = [:]
) -> String {
    let highestIndex = max(63, extraFields.keys.max() ?? 0)
    var fields = Array(repeating: "", count: highestIndex + 1)
    fields[1] = name
    fields[2] = code
    fields[3] = price
    fields[30] = timestamp
    fields[31] = "1.25"
    fields[32] = "0.75"
    fields[46] = longName
    fields[instrumentTypeIndex] = instrumentType
    for (index, value) in extraFields {
        fields[index] = value
    }
    return "v_test=\"\(fields.joined(separator: "~"))\""
}

private func directGlobalIndexQuoteLine(
    quoteCode: String,
    name: String,
    vendorSymbol: String,
    timestamp: String,
    extraFields: [Int: String] = [:]
) -> String {
    var fields = Array(repeating: "", count: 64)
    fields[1] = name
    fields[2] = vendorSymbol
    fields[3] = "4569.52"
    fields[4] = "4702.43"
    fields[30] = timestamp
    fields[31] = "-132.91"
    fields[32] = "-2.83"
    fields[61] = "ZS"
    for (index, value) in extraFields {
        fields[index] = value
    }
    return "v_\(quoteCode)=\"\(fields.joined(separator: "~"))\""
}

private func marketDate(
    year: Int,
    month: Int,
    day: Int,
    hour: Int,
    minute: Int,
    second: Int,
    timeZoneID: String
) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: timeZoneID)!
    return calendar.date(from: DateComponents(
        year: year,
        month: month,
        day: day,
        hour: hour,
        minute: minute,
        second: second
    ))!
}

private func newsItem(
    title: String,
    summary: String?,
    publishedAt: Date = Date(timeIntervalSince1970: 1_768_435_200)
) -> MarketNewsItem {
    MarketNewsItem(
        title: title,
        publishedAt: publishedAt,
        source: .cls,
        url: URL(string: "https://example.test/news/fixture")!,
        summary: summary
    )
}

private final class StubURLProtocol: URLProtocol {
    static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    static func response(for url: URL, json: String) -> (HTTPURLResponse, Data) {
        (
            HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!,
            Data(json.utf8)
        )
    }
}
