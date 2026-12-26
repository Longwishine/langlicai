import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("九级市场天气评分")
struct MarketWeatherScoringTests {
    @Test("市场天气覆盖从暴雨到热浪的九级光谱", arguments: [
        ([-9.0, -6.0, -4.0], "暴雨"),
        ([-4.0, -3.0, -2.0], "雷雨"),
        ([-2.0, -1.5, -1.0], "阵雨"),
        ([-1.0, -0.8, -0.6], "阴"),
        ([1.5, -1.2, 0.2], "多云"),
        ([0.5, 0.5, 0.5], "晴间多云"),
        ([1.2, 1.2, 1.2], "晴朗"),
        ([2.2, 2.2, 2.2], "烈日"),
        ([3.5, 3.5, 3.5], "热浪")
    ])
    func classifiesExpandedWeatherSpectrum(changes: [Double], expected: String) {
        let result = MarketWeatherScoring.market(changes: changes)
        #expect(result.weather == expected)
        #expect(temperature(result.temperature, belongsTo: expected))
    }

    @Test("持仓说明只展示真实行情观察并标明市值加权口径")
    func holdingExplanationUsesObservableInputs() {
        let result = MarketWeatherScoring.holdings(samples: [
            WeatherWeightedSample(changePct: 2.0, weight: 60),
            WeatherWeightedSample(changePct: -1.0, weight: 25),
            WeatherWeightedSample(changePct: 0.5, weight: 15)
        ])

        #expect(result.observations.contains { $0.title == "仓位加权涨跌" })
        #expect(result.observations.contains { $0.title == "最大单一仓位" && $0.value == "60%" })
        #expect(result.calculationBasis.contains("按市值加权"))
        #expect(result.sampleCount == 3)
        #expect(result.positiveRatio == 2.0 / 3.0)
    }

    @Test("环球天气复用九级市场模型并保留全球指数口径")
    func globalWeatherReusesMarketModelWithGlobalScope() {
        let changes = [1.2, 0.4, -0.3, 0.8]
        let market = MarketWeatherScoring.market(changes: changes)
        let global = MarketWeatherScoring.global(changes: changes, region: "全球")

        #expect(global.temperature == market.temperature)
        #expect(global.weather == market.weather)
        #expect(global.sampleCount == changes.count)
        #expect(global.title.hasPrefix("全球市场"))
        #expect(global.calculationBasis.contains("全球主要指数"))
        #expect(global.observations.contains { $0.title == "指数平均涨跌" })
        #expect(global.observations.contains { $0.title == "上涨广度" })
    }

    @Test("市场指数配置提供二十九个唯一选项并包含六个新增指数")
    func marketIndexSelectionCatalogIsComplete() {
        let options = MarketIndexSelectionOption.all
        let requestedCodes = Set(["hkHSTECH", "sh000688", "sh000300", "sz399001", "sz399006", "sh000905"])
        #expect(options.count == 29)
        #expect(Set(options.map(\.id)).count == 29)
        #expect(requestedCodes.isSubset(of: Set(options.map(\.id))))
        #expect(Set(GlobalIndexQuote.directQuoteCodes) == requestedCodes)
        #expect(options.filter(\.usesExistingUSSource).count == 3)
        #expect(MarketIndexSelectionOption.defaultSelection == Set(["s_usIXIC", "s_usDJI", "s_usINX"]))
    }

    @Test("休市现货排除出天气而股指期货仍可计入")
    func weatherEligibilityRespectsTradingStateAndFutures() {
        #expect(MarketIndexWeatherEligibility.includes(globalMarketState: "open", isIndexFutures: false))
        #expect(!MarketIndexWeatherEligibility.includes(globalMarketState: "close", isIndexFutures: false))
        #expect(!MarketIndexWeatherEligibility.includes(globalMarketState: "break", isIndexFutures: false))
        #expect(MarketIndexWeatherEligibility.includes(globalMarketState: "close", isIndexFutures: true))
    }

    @Test("全球实时天气只纳入交易中指数而交易日天气保留全部")
    func globalWeatherBasisFiltersOnlyRealtimeSamples() {
        #expect(GlobalWeatherBasis.realtime.includes(marketState: "open"))
        #expect(!GlobalWeatherBasis.realtime.includes(marketState: "close"))
        #expect(!GlobalWeatherBasis.realtime.includes(marketState: "break"))
        #expect(GlobalWeatherBasis.tradingDay.includes(marketState: "open"))
        #expect(GlobalWeatherBasis.tradingDay.includes(marketState: "close"))
        #expect(GlobalWeatherBasis.tradingDay.includes(marketState: "break"))

        let quotes = [
            globalIndexQuote(code: "open", marketState: "open"),
            globalIndexQuote(code: "break", marketState: "break"),
            globalIndexQuote(code: "close", marketState: "close")
        ]
        #expect(GlobalWeatherBasis.realtime.visibleQuotes(from: quotes).map(\.id) == ["open"])
        #expect(GlobalWeatherBasis.tradingDay.visibleQuotes(from: quotes).map(\.id) == ["open", "break", "close"])
    }

    @Test("九个 Meteocons 资源都包含无限循环动画")
    func bundledMeteoconsLoopIndefinitely() {
        let animationNames = [
            "extreme-rain",
            "thunderstorms-rain",
            "partly-cloudy-day-rain",
            "overcast",
            "cloudy",
            "partly-cloudy-day",
            "clear-day",
            "uv-index-alert",
            "sun-hot"
        ]

        for animationName in animationNames {
            let svg = MeteoconAsset.svg(named: animationName)
            #expect(svg != nil)
            #expect(svg?.contains("repeatCount=\"indefinite\"") == true)
        }
    }

    @Test("持仓只有按真实日涨跌跑赢市场时才显示领先标记")
    func holdingOutperformanceUsesObservableDailyChange() {
        let market = MarketWeatherScoring.market(changes: [0.4, 0.5, 0.6])
        let winningHoldings = MarketWeatherScoring.holdings(samples: [
            WeatherWeightedSample(changePct: 1.2, weight: 70),
            WeatherWeightedSample(changePct: 0.8, weight: 30)
        ])
        let trailingHoldings = MarketWeatherScoring.holdings(samples: [
            WeatherWeightedSample(changePct: -0.2, weight: 100)
        ])

        guard case .ahead(let winningDifference)? = MarketWeatherScoring.holdingRelativePerformance(holdings: winningHoldings, market: market),
              case .behind(let trailingDifference)? = MarketWeatherScoring.holdingRelativePerformance(holdings: trailingHoldings, market: market) else {
            Issue.record("持仓与市场的相对表现方向不正确")
            return
        }
        #expect(abs(winningDifference - 0.58) < 0.000_001)
        #expect(abs(trailingDifference + 0.70) < 0.000_001)
    }

    @Test("无有效样本时明示中性占位而不猜测")
    func emptySamplesUseNeutralPlaceholder() {
        let result = MarketWeatherScoring.market(changes: [])
        #expect(result.temperature == 18)
        #expect(result.sampleCount == 0)
        #expect(result.classificationRule.contains("无有效行情样本"))
    }

    private func temperature(_ temperature: Int, belongsTo weather: String) -> Bool {
        switch weather {
        case "暴雨": return temperature <= 3
        case "雷雨": return (4...9).contains(temperature)
        case "阵雨": return (10...14).contains(temperature)
        case "阴": return (15...20).contains(temperature)
        case "多云": return (21...23).contains(temperature)
        case "晴间多云": return (24...27).contains(temperature)
        case "晴朗": return (28...31).contains(temperature)
        case "烈日": return (32...35).contains(temperature)
        case "热浪": return temperature >= 36
        default: return false
        }
    }

    private func globalIndexQuote(code: String, marketState: String) -> GlobalIndexQuote {
        GlobalIndexQuote(
            region: "亚洲",
            country: "中国",
            name: code,
            quoteCode: code,
            location: "上海",
            latitude: 31.2304,
            longitude: 121.4737,
            price: 1,
            change: 0,
            changePct: 0,
            updatedAt: "fixture",
            source: "fixture",
            marketState: marketState
        )
    }
}
