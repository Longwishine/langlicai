import Foundation

/// Versioned, deterministic policy used after the language model has extracted
/// event semantics. Keeping the final calculation local makes every score
/// reproducible from persisted evidence and prevents the model from inventing a
/// portfolio-level number.
enum NewsImpactScoringPolicy {
    static let methodVersion = 4
    static let version = "NIS-4.0.0"
    static let baseline = 60
    static let positivePointRange = 40.0
    static let negativePointRange = 60.0
    static let saturationLambda = 1.25
    static let maximumEventContribution = 0.85

    static let minimumRelevance = 0.20
    static let minimumConfidence = 0.30
    static let minimumNovelty = 0.10

    static let impactWeight = 0.30
    static let relevanceWeight = 0.25
    static let confidenceWeight = 0.20
    static let noveltyWeight = 0.15
    static let sourceQualityWeight = 0.10

    static let semanticWeights: [(title: String, value: Double, detail: String)] = [
        ("事件强度", impactWeight, "事件改变盈利、估值或风险预期的潜在幅度"),
        ("持仓相关", relevanceWeight, "新闻与直接持仓、ETF 穿透或明确风险暴露的关联"),
        ("判断可信", confidenceWeight, "事实明确度、推断链长度与原始语料充分度"),
        ("信息新颖", noveltyWeight, "相对本批语料的新增信息量，重复跟进会降权"),
        ("来源先验", sourceQualityWeight, "按可配置来源层级给出的保守可靠性先验")
    ]

    struct EventBreakdown: Equatable {
        let normalizedImpact: Double
        let relevance: Double
        let confidence: Double
        let novelty: Double
        let sourceQuality: Double
        let semanticScore: Double
        let recencyWeight: Double
        let exposureFactor: Double
        let transmissionMultiplier: Double
        let corroboration: Double
        let passedQualityGate: Bool
        let rawContribution: Double
    }

    struct PortfolioResult: Equatable {
        let positiveRaw: Double
        let negativeRaw: Double
        let positivePressure: Double
        let negativePressure: Double
        let netPressure: Double
        let conflictIndex: Double
        let value: Int

        func pointContribution(for evidence: NewsImpactEvidence) -> Double {
            let directionRaw = evidence.direction == .positive ? positiveRaw : negativeRaw
            let directionPressure = evidence.direction == .positive ? positivePressure : negativePressure
            let pointRange = netPressure >= 0 ? positivePointRange : negativePointRange
            let share = directionRaw > 0 ? evidence.rawContribution / directionRaw : 0
            return pointRange * directionPressure * share * (evidence.direction == .positive ? 1 : -1)
        }
    }

    static func eventBreakdown(
        impact: Int,
        relevance: Double,
        confidence: Double,
        novelty: Double,
        sourceQuality: Double,
        recencyWeight: Double,
        exposureFactor: Double,
        transmission: NewsImpactTransmission,
        corroboration: Double
    ) -> EventBreakdown {
        let normalizedImpact = unitInterval(Double(impact) / 5)
        let normalizedRelevance = unitInterval(relevance)
        let normalizedConfidence = unitInterval(confidence)
        let normalizedNovelty = unitInterval(novelty)
        let normalizedSourceQuality = unitInterval(sourceQuality)
        let normalizedRecency = unitInterval(recencyWeight)
        let normalizedExposure = unitInterval(exposureFactor)
        let transmissionMultiplier = transmissionWeight(for: transmission)
        let normalizedCorroboration = min(1.16, max(0.80, corroboration))
        let passedQualityGate = normalizedRelevance >= minimumRelevance
            && normalizedConfidence >= minimumConfidence
            && normalizedNovelty >= minimumNovelty

        let semanticScore = impactWeight * normalizedImpact
            + relevanceWeight * normalizedRelevance
            + confidenceWeight * normalizedConfidence
            + noveltyWeight * normalizedNovelty
            + sourceQualityWeight * normalizedSourceQuality
        let uncappedContribution = semanticScore
            * normalizedRecency
            * normalizedExposure
            * transmissionMultiplier
            * normalizedCorroboration
        let rawContribution = passedQualityGate
            ? min(maximumEventContribution, max(0, uncappedContribution))
            : 0

        return EventBreakdown(
            normalizedImpact: normalizedImpact,
            relevance: normalizedRelevance,
            confidence: normalizedConfidence,
            novelty: normalizedNovelty,
            sourceQuality: normalizedSourceQuality,
            semanticScore: semanticScore,
            recencyWeight: normalizedRecency,
            exposureFactor: normalizedExposure,
            transmissionMultiplier: transmissionMultiplier,
            corroboration: normalizedCorroboration,
            passedQualityGate: passedQualityGate,
            rawContribution: rawContribution
        )
    }

    static func eventBreakdown(for evidence: NewsImpactEvidence) -> EventBreakdown {
        eventBreakdown(
            impact: evidence.impact,
            relevance: evidence.relevance,
            confidence: evidence.modelConfidence,
            novelty: evidence.novelty,
            sourceQuality: sourceQuality(for: evidence.articles),
            recencyWeight: evidence.recencyWeight,
            exposureFactor: exposureFactor(
                transmission: evidence.transmission,
                affectedExposures: evidence.affectedExposures
            ),
            transmission: evidence.transmission,
            corroboration: evidence.corroboration
        )
    }

    static func portfolioResult(for evidence: [NewsImpactEvidence]) -> PortfolioResult {
        portfolioResult(
            positiveRaw: evidence.filter { $0.direction == .positive }.reduce(0) { $0 + $1.rawContribution },
            negativeRaw: evidence.filter { $0.direction == .negative }.reduce(0) { $0 + $1.rawContribution },
            hasEvidence: !evidence.isEmpty
        )
    }

    static func portfolioResult(
        positiveRaw: Double,
        negativeRaw: Double,
        hasEvidence: Bool = true
    ) -> PortfolioResult {
        let safePositiveRaw = max(0, positiveRaw)
        let safeNegativeRaw = max(0, negativeRaw)
        let positivePressure = 1 - exp(-saturationLambda * safePositiveRaw)
        let negativePressure = 1 - exp(-saturationLambda * safeNegativeRaw)
        let netPressure = positivePressure - negativePressure
        let largerPressure = max(positivePressure, negativePressure)
        let conflictIndex = largerPressure > 0.000_001
            ? min(positivePressure, negativePressure) / largerPressure
            : 0
        let pointRange = netPressure >= 0 ? positivePointRange : negativePointRange
        let calculated = Int((Double(baseline) + pointRange * netPressure).rounded())
        let value = hasEvidence ? min(100, max(0, calculated)) : baseline
        return PortfolioResult(
            positiveRaw: safePositiveRaw,
            negativeRaw: safeNegativeRaw,
            positivePressure: positivePressure,
            negativePressure: negativePressure,
            netPressure: netPressure,
            conflictIndex: conflictIndex,
            value: value
        )
    }

    static func recencyWeight(ageHours: Double, horizon: NewsImpactHorizon) -> Double {
        let halfLifeHours: Double
        switch horizon {
        case .immediate: halfLifeHours = 8
        case .short: halfLifeHours = 24
        case .medium: halfLifeHours = 48
        }
        return exp(-log(2) * max(0, ageHours) / halfLifeHours)
    }

    static func exposureFactor(
        transmission: NewsImpactTransmission,
        affectedExposures: [NewsImpactAffectedExposure]
    ) -> Double {
        let totalWeight = min(1, affectedExposures.reduce(0) { $0 + max(0, $1.weight) })
        switch transmission {
        case .direct:
            let hasDirectHolding = affectedExposures.contains(where: \.isDirect)
            return hasDirectHolding
                ? 0.18 + 0.82 * sqrt(totalWeight)
                : 0.12 + 0.68 * sqrt(totalWeight)
        case .sector:
            return 0.10 + 0.55 * sqrt(totalWeight)
        case .macro:
            return 0.32
        }
    }

    static func exposureFactor(
        transmission: NewsImpactTransmission,
        exposureWeight: Double,
        hasDirectHolding: Bool
    ) -> Double {
        let exposure = NewsImpactAffectedExposure(
            symbol: "DEMO",
            name: "演示标的",
            sector: "演示行业",
            weight: unitInterval(exposureWeight),
            isDirect: hasDirectHolding
        )
        return exposureFactor(transmission: transmission, affectedExposures: [exposure])
    }

    static func transmissionWeight(for transmission: NewsImpactTransmission) -> Double {
        switch transmission {
        case .direct: return 1.00
        case .sector: return 0.78
        case .macro: return 0.64
        }
    }

    static func corroborationFactor(sourceCount: Int) -> Double {
        min(1.16, 1 + 0.05 * Double(max(0, sourceCount - 1)))
    }

    static func sourceQuality(for articles: [NewsImpactArticle]) -> Double {
        let sources = Set(articles.map(\.source))
        guard !sources.isEmpty else { return 0.75 }
        return sources.reduce(0) { $0 + sourceQuality(forSourceName: $1) } / Double(sources.count)
    }

    static func sourceQuality(forSourceName source: String) -> Double {
        switch source {
        case NewsSource.cls.rawValue: return 0.95
        case NewsSource.jin10.rawValue: return 0.92
        case NewsSource.wallstreetcn.rawValue: return 0.90
        case NewsSource.ths.rawValue: return 0.88
        default: return 0.82
        }
    }

    static func reliabilityIndex(for evidence: [NewsImpactEvidence], conflictIndex: Double) -> Double {
        let totalRaw = evidence.reduce(0) { $0 + $1.rawContribution }
        guard totalRaw > 0 else { return 0 }
        let weightedQuality = evidence.reduce(0) { partial, item in
            let source = sourceQuality(for: item.articles)
            return partial + item.rawContribution * (0.65 * item.modelConfidence + 0.35 * source)
        } / totalRaw
        return unitInterval(weightedQuality * (1 - 0.35 * unitInterval(conflictIndex)))
    }

    static func auditRunID(
        generatedAt: Date,
        evidence: [NewsImpactEvidence],
        value: Int
    ) -> String {
        let evidenceScope = evidence
            .sorted { $0.id < $1.id }
            .map { item in
                let contribution = String(format: "%.6f", item.rawContribution)
                return "\(item.id)|\(contribution)"
            }
            .joined(separator: ";")
        let raw = "\(version)|\(generatedAt.timeIntervalSince1970)|\(value)|\(evidenceScope)"
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in raw.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return "NIS-" + String(hash, radix: 16).uppercased()
    }

    private static func unitInterval(_ value: Double) -> Double {
        min(1, max(0, value))
    }
}
