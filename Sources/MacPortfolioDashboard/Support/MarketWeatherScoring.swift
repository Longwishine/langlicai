import Foundation

enum WeatherScoringContext: Equatable, Sendable {
    case market
    case holdings
}

struct WeatherWeightedSample: Equatable, Sendable {
    let changePct: Double
    let weight: Double
}

enum MarketWeatherScoring {
    static func market(changes: [Double]) -> MarketWeather {
        score(
            samples: changes.map { WeatherWeightedSample(changePct: $0, weight: 1) },
            context: .market
        )
    }

    static func holdings(samples: [WeatherWeightedSample]) -> MarketWeather {
        score(samples: samples, context: .holdings)
    }

    static func global(changes: [Double], region: String) -> MarketWeather {
        let normalizedRegion = region.trimmingCharacters(in: .whitespacesAndNewlines)
        let isGlobal = normalizedRegion.isEmpty || normalizedRegion == "全部" || normalizedRegion == "全球"
        let subject = isGlobal ? "全球市场" : "\(normalizedRegion)市场"
        let scope = isGlobal ? "全球主要指数" : "\(normalizedRegion)指数"
        return score(
            samples: changes.map { WeatherWeightedSample(changePct: $0, weight: 1) },
            context: .market,
            subjectOverride: subject,
            marketScope: scope
        )
    }

    static func holdingRelativePerformance(
        holdings: MarketWeather,
        market: MarketWeather
    ) -> WeatherRelativePerformance? {
        guard holdings.sampleCount > 0, market.sampleCount > 0 else { return nil }
        let difference = holdings.averageChangePct - market.averageChangePct
        if abs(difference) < 0.01 {
            return .close(difference)
        }
        return difference > 0 ? .ahead(difference) : .behind(difference)
    }

    private static func score(
        samples rawSamples: [WeatherWeightedSample],
        context: WeatherScoringContext,
        subjectOverride: String? = nil,
        marketScope: String? = nil
    ) -> MarketWeather {
        let subject = subjectOverride ?? (context == .market ? "市场" : "持仓")
        let samples = rawSamples.filter {
            $0.changePct.isFinite && $0.weight.isFinite && $0.weight > 0
        }
        guard !samples.isEmpty else {
            return MarketWeather(
                temperature: 18,
                weather: "多云",
                symbolName: "cloud.sun.fill",
                animationName: "cloudy",
                title: "暂无\(subject)气象",
                detail: "当前没有足够的有效行情样本。这里暂时保持中性，不根据缺失数据推测市场方向。",
                tintName: "gray",
                averageChangePct: 0,
                worstChangePct: 0,
                positiveRatio: 0.5,
                dispersion: 0,
                sampleCount: 0,
                observations: [],
                classificationRule: "无有效行情样本，因此不做天气归类。",
                calculationBasis: "等待下一次有效行情刷新后再生成天气。"
            )
        }

        let totalWeight = samples.reduce(0) { $0 + $1.weight }
        let average = samples.reduce(0) { $0 + $1.changePct * $1.weight } / totalWeight
        let worst = samples.map(\.changePct).min() ?? 0
        let positiveCount = samples.filter { $0.changePct >= 0 }.count
        let positiveRatio = Double(positiveCount) / Double(samples.count)
        let variance = samples.reduce(0) {
            let deviation = $1.changePct - average
            return $0 + deviation * deviation * $1.weight
        } / totalWeight
        let dispersion = sqrt(max(0, variance))
        let largestWeightRatio = (samples.map(\.weight).max() ?? 0) / totalWeight

        // “气温”只是把当前涨跌强弱转换为连续视觉刻度；天气标签由下方可读规则直接决定。
        let directionMultiplier = context == .market ? 4.0 : 4.5
        let breadthAdjustment = (positiveRatio - 0.5) * (context == .market ? 5.0 : 7.0)
        let riskPenalty = min(
            context == .market ? 8.0 : 10.0,
            max(0, -worst) * (context == .market ? 0.70 : 0.75)
        )
        let dispersionPenalty = min(context == .market ? 3.0 : 4.0, dispersion * 0.5)
        let concentrationPenalty = context == .holdings
            ? max(0, largestWeightRatio - 0.40) * 5.0
            : 0
        let rawTemperature = 22
            + average * directionMultiplier
            + breadthAdjustment
            - riskPenalty
            - dispersionPenalty
            - concentrationPenalty
        let bounds = context == .market ? (-6, 39) : (-8, 42)
        let temperature = min(bounds.1, max(bounds.0, Int(rawTemperature.rounded())))
        let condition = condition(subject: subject, temperature: temperature)

        var observations = [
            WeatherObservation(
                title: context == .market ? "指数平均涨跌" : "仓位加权涨跌",
                value: signedPercent(average),
                detail: context == .market
                    ? "当前指数样本等权计算，避免体量差异掩盖整体方向。"
                    : "按每个持仓的当前市值加权，更接近账户的实际涨跌体感。",
                tintName: average >= 0 ? "green" : "red"
            ),
            WeatherObservation(
                title: "上涨广度",
                value: "\(positiveCount)/\(samples.count) · \(percent(positiveRatio))",
                detail: "统计上涨标的数量，分辨行情是普遍变化还是由少数样本带动。",
                tintName: positiveRatio >= 0.5 ? "green" : "red"
            ),
            WeatherObservation(
                title: "最弱样本",
                value: signedPercent(worst),
                detail: "保留当前跌幅最大的样本，避免平均值遮住局部极端风险。",
                tintName: worst < 0 ? "red" : "green"
            ),
            WeatherObservation(
                title: "样本分化",
                value: String(format: "σ %.2f", dispersion),
                detail: "标准差越高，说明不同样本的走势差异越大，整体体感越不稳定。",
                tintName: "orange"
            )
        ]
        if context == .holdings {
            observations.append(
                WeatherObservation(
                    title: "最大单一仓位",
                    value: percent(largestWeightRatio),
                    detail: "展示组合中最大的单一仓位占比，提醒天气是否主要由重仓标的决定。",
                    tintName: largestWeightRatio > 0.40 ? "orange" : "gray"
                )
            )
        }

        return MarketWeather(
            temperature: temperature,
            weather: condition.weather,
            symbolName: condition.symbolName,
            animationName: condition.animationName,
            title: condition.title,
            detail: condition.detail,
            tintName: condition.tintName,
            averageChangePct: average,
            worstChangePct: worst,
            positiveRatio: positiveRatio,
            dispersion: dispersion,
            sampleCount: samples.count,
            observations: observations,
            classificationRule: condition.rule,
            calculationBasis: context == .market
                ? "使用当前 \(samples.count) 个\(marketScope ?? "指数样本")的日涨跌，指数间等权。它描述这一刻的市场体感，不预测下一步走势。"
                : "使用当前 \(samples.count) 个非零持仓的日涨跌，方向按市值加权，上涨广度按标的数量统计。"
        )
    }

    private static func condition(
        subject: String,
        temperature: Int
    ) -> (
        weather: String,
        symbolName: String,
        animationName: String,
        title: String,
        detail: String,
        tintName: String,
        rule: String
    ) {
        if temperature <= 3 {
            return ("暴雨", "cloud.heavyrain.fill", "extreme-rain", "\(subject)风险骤冷", "整体弱势已经伴随极端下跌。先找到回撤来自哪里，再检查当前仓位是否仍在可承受范围内。", "red", "体感温度 \(temperature)°，位于暴雨区间（≤ 3°）。")
        }
        if temperature <= 9 {
            return ("雷雨", "cloud.bolt.rain.fill", "thunderstorms-rain", "\(subject)承压明显", "弱势正在从局部扩散。此时更值得看主要拖累和集中风险，而不是只盯着平均涨跌。", "red", "体感温度 \(temperature)°，位于雷雨区间（4–9°）。")
        }
        if temperature <= 14 {
            return ("阵雨", "cloud.rain.fill", "partly-cloudy-day-rain", "\(subject)正在降温", "多数样本偏弱，或平均跌幅已经扩大。短线体感转冷，但还没有进入极端压力区间。", "blue", "体感温度 \(temperature)°，位于阵雨区间（10–14°）。")
        }
        if temperature <= 20 {
            return ("阴", "cloud.fill", "overcast", "\(subject)偏弱", "下跌广度占优，整体体感偏冷。先分清是单一样本拖累，还是多数资产同步转弱。", "blue", "体感温度 \(temperature)°，位于阴天区间（15–20°）。")
        }
        if temperature <= 23 {
            return ("多云", "cloud.sun.fill", "cloudy", "\(subject)方向分化", "总体方向不强，样本之间的差异比平均值更值得关注。局部涨跌暂时不能代表全部体感。", "gray", "体感温度 \(temperature)°，位于多云区间（21–23°）。")
        }
        if temperature <= 27 {
            return ("晴间多云", "sun.haze.fill", "partly-cloudy-day", "\(subject)略有回暖", "正向样本开始占优，但趋势仍偏温和。继续观察上涨是否扩散到更多标的，而非只由少数样本带动。", "blue", "体感温度 \(temperature)°，位于晴间多云区间（24–27°）。")
        }
        if temperature <= 31 {
            return ("晴朗", "sun.max.fill", "clear-day", "\(subject)明显回暖", "上涨方向和广度较为协调，当前体感偏暖。仍需留意最弱样本是否与整体走势背离。", "green", "体感温度 \(temperature)°，位于晴朗区间（28–31°）。")
        }
        if temperature <= 35 {
            return ("烈日", "sun.max.trianglebadge.exclamationmark.fill", "uv-index-alert", "\(subject)升温较快", "涨幅已经进入强势区间，机会和短线拥挤同时增加。此时更要留意追高与回撤放大的风险。", "orange", "体感温度 \(temperature)°，位于烈日区间（32–35°）。")
        }
        return ("热浪", "sun.max.trianglebadge.exclamationmark.fill", "sun-hot", "\(subject)明显过热", "强势已经扩散到高温区间。除了继续跟踪上涨，也要把拥挤、追高和再平衡放进同一张图里。", "orange", "体感温度 \(temperature)°，位于热浪区间（≥ 36°）。")
    }

    private static func signedPercent(_ value: Double) -> String {
        String(format: "%+.2f%%", value)
    }

    private static func percent(_ value: Double) -> String {
        String(format: "%.0f%%", value * 100)
    }
}
