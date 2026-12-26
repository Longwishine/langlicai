import Foundation

enum NewsImpactReviewError: LocalizedError {
    case invalidModelJSON

    var errorDescription: String? {
        "评分模型连续两次未返回完整的结构化事件列表。"
    }
}

enum NewsImpactDirection: String, Codable, CaseIterable, Identifiable {
    case positive
    case negative

    var id: String { rawValue }

    var title: String {
        switch self {
        case .positive: return "利好"
        case .negative: return "利空"
        }
    }

    var symbolName: String {
        switch self {
        case .positive: return "arrow.up.right"
        case .negative: return "arrow.down.right"
        }
    }
}

enum NewsImpactTransmission: String, Codable, CaseIterable {
    case direct
    case sector
    case macro

    var title: String {
        switch self {
        case .direct: return "直接公司"
        case .sector: return "行业链传导"
        case .macro: return "宏观传导"
        }
    }
}

enum NewsImpactHorizon: String, Codable, CaseIterable {
    case immediate
    case short
    case medium

    var title: String {
        switch self {
        case .immediate: return "即时"
        case .short: return "短期"
        case .medium: return "中期"
        }
    }
}

enum NewsImpactEvidenceOrigin: String, Codable, CaseIterable {
    case incremental
    case carried

    var title: String {
        switch self {
        case .incremental: return "本轮新增"
        case .carried: return "48h 沿用"
        }
    }
}

struct NewsImpactPortfolioExposure: Hashable {
    let symbol: String
    let name: String
    let sector: String
    let weight: Double
    let isDirect: Bool
}

struct NewsImpactAffectedExposure: Codable, Hashable, Identifiable {
    var id: String { symbol }
    let symbol: String
    let name: String
    let sector: String
    let weight: Double
    let isDirect: Bool
}

struct NewsImpactArticle: Codable, Hashable, Identifiable {
    let id: String
    let title: String
    let summary: String?
    let source: String
    let publishedAt: Date
    let url: URL
}

struct NewsImpactEvidence: Codable, Hashable, Identifiable {
    let id: String
    let direction: NewsImpactDirection
    let articles: [NewsImpactArticle]
    let affectedExposures: [NewsImpactAffectedExposure]
    let impact: Int
    let relevance: Double
    let modelConfidence: Double
    let novelty: Double
    let recencyWeight: Double
    let corroboration: Double
    let transmission: NewsImpactTransmission
    let horizon: NewsImpactHorizon
    let rationale: String
    let rawContribution: Double
    let scorePointContribution: Double
    let origin: NewsImpactEvidenceOrigin

    var title: String { articles.first?.title ?? "未命名事件" }
    var source: String { Array(Set(articles.map(\.source))).sorted().joined(separator: "、") }
    var publishedAt: Date { articles.map(\.publishedAt).max() ?? .distantPast }
    var impactedExposure: Double { min(1, affectedExposures.reduce(0) { $0 + $1.weight }) }
    var newsCount: Int { articles.count }

    private enum CodingKeys: String, CodingKey {
        case id, direction, articles, affectedExposures, impact, relevance, modelConfidence, novelty
        case recencyWeight, corroboration, transmission, horizon, rationale, rawContribution, scorePointContribution, origin
        case newsID, title, source, publishedAt
    }

    init(
        id: String,
        direction: NewsImpactDirection,
        articles: [NewsImpactArticle],
        affectedExposures: [NewsImpactAffectedExposure],
        impact: Int,
        relevance: Double,
        modelConfidence: Double,
        novelty: Double,
        recencyWeight: Double,
        corroboration: Double,
        transmission: NewsImpactTransmission,
        horizon: NewsImpactHorizon,
        rationale: String,
        rawContribution: Double,
        scorePointContribution: Double,
        origin: NewsImpactEvidenceOrigin = .incremental
    ) {
        self.id = id
        self.direction = direction
        self.articles = articles
        self.affectedExposures = affectedExposures
        self.impact = impact
        self.relevance = relevance
        self.modelConfidence = modelConfidence
        self.novelty = novelty
        self.recencyWeight = recencyWeight
        self.corroboration = corroboration
        self.transmission = transmission
        self.horizon = horizon
        self.rationale = rationale
        self.rawContribution = rawContribution
        self.scorePointContribution = scorePointContribution
        self.origin = origin
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let articles = try container.decodeIfPresent([NewsImpactArticle].self, forKey: .articles) {
            self.id = try container.decode(String.self, forKey: .id)
            self.direction = try container.decode(NewsImpactDirection.self, forKey: .direction)
            self.articles = articles
            self.affectedExposures = try container.decodeIfPresent([NewsImpactAffectedExposure].self, forKey: .affectedExposures) ?? []
            self.impact = try container.decode(Int.self, forKey: .impact)
            self.relevance = try container.decodeIfPresent(Double.self, forKey: .relevance) ?? 0
            self.modelConfidence = try container.decodeIfPresent(Double.self, forKey: .modelConfidence) ?? 0
            self.novelty = try container.decodeIfPresent(Double.self, forKey: .novelty) ?? 0
            self.recencyWeight = try container.decodeIfPresent(Double.self, forKey: .recencyWeight) ?? 0
            self.corroboration = try container.decodeIfPresent(Double.self, forKey: .corroboration) ?? 1
            self.transmission = try container.decodeIfPresent(NewsImpactTransmission.self, forKey: .transmission) ?? .direct
            self.horizon = try container.decodeIfPresent(NewsImpactHorizon.self, forKey: .horizon) ?? .short
            self.rationale = try container.decodeIfPresent(String.self, forKey: .rationale) ?? ""
            self.rawContribution = try container.decodeIfPresent(Double.self, forKey: .rawContribution) ?? 0
            self.scorePointContribution = try container.decodeIfPresent(Double.self, forKey: .scorePointContribution) ?? 0
            self.origin = try container.decodeIfPresent(NewsImpactEvidenceOrigin.self, forKey: .origin) ?? .carried
            return
        }

        // v1 migration: retain the user's last verified headline without inventing factor details.
        let legacyID = try container.decode(String.self, forKey: .newsID)
        let title = try container.decode(String.self, forKey: .title)
        let source = try container.decode(String.self, forKey: .source)
        let publishedAt = try container.decode(Date.self, forKey: .publishedAt)
        self.id = legacyID
        self.direction = .positive
        self.articles = [NewsImpactArticle(
            id: legacyID,
            title: title,
            summary: nil,
            source: source,
            publishedAt: publishedAt,
            url: URL(string: "about:blank")!
        )]
        self.affectedExposures = []
        self.impact = try container.decode(Int.self, forKey: .impact)
        self.relevance = 0
        self.modelConfidence = 0
        self.novelty = 0
        self.recencyWeight = 0
        self.corroboration = 1
        self.transmission = .direct
        self.horizon = .short
        self.rationale = ""
        self.rawContribution = 0
        self.scorePointContribution = 0
        self.origin = .carried
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(direction, forKey: .direction)
        try container.encode(articles, forKey: .articles)
        try container.encode(affectedExposures, forKey: .affectedExposures)
        try container.encode(impact, forKey: .impact)
        try container.encode(relevance, forKey: .relevance)
        try container.encode(modelConfidence, forKey: .modelConfidence)
        try container.encode(novelty, forKey: .novelty)
        try container.encode(recencyWeight, forKey: .recencyWeight)
        try container.encode(corroboration, forKey: .corroboration)
        try container.encode(transmission, forKey: .transmission)
        try container.encode(horizon, forKey: .horizon)
        try container.encode(rationale, forKey: .rationale)
        try container.encode(rawContribution, forKey: .rawContribution)
        try container.encode(scorePointContribution, forKey: .scorePointContribution)
        try container.encode(origin, forKey: .origin)
    }
}

struct NewsImpactTokenMetrics: Codable, Hashable {
    static let strategyVersion = "TOK-2.0"
    static let empty = NewsImpactTokenMetrics(
        rawCorpusCharacters: 0,
        optimizedCorpusCharacters: 0,
        estimatedInputTokens: 0,
        estimatedSavedTokens: 0,
        submittedCoverage: 1,
        batchCount: 0
    )

    let rawCorpusCharacters: Int
    let optimizedCorpusCharacters: Int
    let estimatedInputTokens: Int
    let estimatedSavedTokens: Int
    let actualInputTokens: Int?
    let submittedCoverage: Double
    let batchCount: Int

    init(
        rawCorpusCharacters: Int,
        optimizedCorpusCharacters: Int,
        estimatedInputTokens: Int,
        estimatedSavedTokens: Int,
        actualInputTokens: Int? = nil,
        submittedCoverage: Double,
        batchCount: Int
    ) {
        self.rawCorpusCharacters = rawCorpusCharacters
        self.optimizedCorpusCharacters = optimizedCorpusCharacters
        self.estimatedInputTokens = estimatedInputTokens
        self.estimatedSavedTokens = estimatedSavedTokens
        self.actualInputTokens = actualInputTokens
        self.submittedCoverage = submittedCoverage
        self.batchCount = batchCount
    }

    var savedPercent: Int {
        guard rawCorpusCharacters > 0 else { return 0 }
        let ratio = Double(rawCorpusCharacters - optimizedCorpusCharacters) / Double(rawCorpusCharacters)
        return min(100, max(0, Int((ratio * 100).rounded())))
    }

    static func estimatedTokens(for text: String) -> Int {
        var tokenUnits = 0.0
        for scalar in text.unicodeScalars {
            if scalar.value <= 0x7F {
                tokenUnits += scalar.properties.isWhitespace ? 0.18 : 0.25
            } else {
                tokenUnits += 0.62
            }
        }
        return max(0, Int(tokenUnits.rounded(.up)))
    }

    func recordingActualInputTokens(_ value: Int?) -> NewsImpactTokenMetrics {
        NewsImpactTokenMetrics(
            rawCorpusCharacters: rawCorpusCharacters,
            optimizedCorpusCharacters: optimizedCorpusCharacters,
            estimatedInputTokens: estimatedInputTokens,
            estimatedSavedTokens: estimatedSavedTokens,
            actualInputTokens: value,
            submittedCoverage: submittedCoverage,
            batchCount: batchCount
        )
    }
}

struct NewsImpactScore: Codable, Hashable {
    let methodVersion: Int
    let value: Int
    let baseline: Int
    let generatedAt: Date
    let modelName: String
    let confidence: String
    let windowHours: Int
    let windowItemCount: Int
    let submittedItemCount: Int
    let retainedItemCount: Int
    let incrementalItemCount: Int
    let reviewBatchCount: Int
    let tokenMetrics: NewsImpactTokenMetrics
    let positivePressure: Double
    let negativePressure: Double
    let positiveEvidence: [NewsImpactEvidence]
    let negativeEvidence: [NewsImpactEvidence]

    var delta: Int { value - baseline }
    var evidence: [NewsImpactEvidence] { positiveEvidence + negativeEvidence }
    var eventCount: Int { evidence.count }
    var relatedItemCount: Int { Set(evidence.flatMap { $0.articles.map(\.id) }).count }
    var positiveItemCount: Int { Set(positiveEvidence.flatMap { $0.articles.map(\.id) }).count }
    var negativeItemCount: Int { Set(negativeEvidence.flatMap { $0.articles.map(\.id) }).count }
    var isLegacyMethod: Bool { methodVersion < 2 }
    var isIncrementalMethod: Bool { methodVersion >= 3 }
    var isEnterpriseMethod: Bool { methodVersion >= NewsImpactScoringPolicy.methodVersion }
    var algorithmVersion: String {
        isEnterpriseMethod ? NewsImpactScoringPolicy.version : "NIS-legacy-v\(methodVersion)"
    }
    var auditRunID: String {
        NewsImpactScoringPolicy.auditRunID(generatedAt: generatedAt, evidence: evidence, value: value)
    }
    var conflictIndex: Double {
        NewsImpactScoringPolicy.portfolioResult(
            positiveRaw: positivePressure > 0 ? -log(max(0.000_001, 1 - positivePressure)) / NewsImpactScoringPolicy.saturationLambda : 0,
            negativeRaw: negativePressure > 0 ? -log(max(0.000_001, 1 - negativePressure)) / NewsImpactScoringPolicy.saturationLambda : 0,
            hasEvidence: !evidence.isEmpty
        ).conflictIndex
    }
    var reliabilityIndex: Double {
        NewsImpactScoringPolicy.reliabilityIndex(for: evidence, conflictIndex: conflictIndex)
    }
    var positiveIntensityShare: Double {
        let total = positivePressure + negativePressure
        return total > 0.000_001 ? positivePressure / total : 0.5
    }
    var negativeIntensityShare: Double { 1 - positiveIntensityShare }
    var positiveIntensityPercent: Int { min(100, max(0, Int((positiveIntensityShare * 100).rounded()))) }
    var negativeIntensityPercent: Int { 100 - positiveIntensityPercent }

    var directionTitle: String {
        switch value {
        case 88...100: return "强利多"
        case 72..<88: return "偏利多"
        case 55..<72: return "中性"
        case 35..<55: return "偏利空"
        default: return "强利空"
        }
    }

    var teacherGrade: String {
        switch value {
        case 90...100: return "优秀"
        case 80..<90: return "良好"
        case 70..<80: return "中上"
        case 55..<70: return "中性"
        case 40..<55: return "谨慎"
        case 20..<40: return "警戒"
        default: return "高压"
        }
    }

    private enum CodingKeys: String, CodingKey {
        case methodVersion, value, baseline, generatedAt, modelName, confidence, windowHours
        case windowItemCount, submittedItemCount, retainedItemCount, incrementalItemCount, reviewBatchCount
        case tokenMetrics
        case positivePressure, negativePressure
        case positiveEvidence, negativeEvidence
    }

    init(
        methodVersion: Int = NewsImpactScoringPolicy.methodVersion,
        value: Int,
        baseline: Int,
        generatedAt: Date,
        modelName: String,
        confidence: String,
        windowHours: Int,
        windowItemCount: Int,
        submittedItemCount: Int,
        positivePressure: Double,
        negativePressure: Double,
        positiveEvidence: [NewsImpactEvidence],
        negativeEvidence: [NewsImpactEvidence],
        retainedItemCount: Int = 0,
        incrementalItemCount: Int? = nil,
        reviewBatchCount: Int = 1,
        tokenMetrics: NewsImpactTokenMetrics = .empty
    ) {
        self.methodVersion = methodVersion
        self.value = value
        self.baseline = baseline
        self.generatedAt = generatedAt
        self.modelName = modelName
        self.confidence = confidence
        self.windowHours = windowHours
        self.windowItemCount = windowItemCount
        self.submittedItemCount = submittedItemCount
        self.retainedItemCount = max(0, retainedItemCount)
        self.incrementalItemCount = min(
            submittedItemCount,
            max(0, incrementalItemCount ?? (submittedItemCount - retainedItemCount))
        )
        self.reviewBatchCount = max(1, reviewBatchCount)
        self.tokenMetrics = tokenMetrics
        self.positivePressure = positivePressure
        self.negativePressure = negativePressure
        self.positiveEvidence = positiveEvidence
        self.negativeEvidence = negativeEvidence
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.methodVersion = try container.decodeIfPresent(Int.self, forKey: .methodVersion) ?? 1
        self.value = try container.decode(Int.self, forKey: .value)
        self.baseline = try container.decode(Int.self, forKey: .baseline)
        self.generatedAt = try container.decode(Date.self, forKey: .generatedAt)
        self.modelName = try container.decode(String.self, forKey: .modelName)
        self.confidence = try container.decode(String.self, forKey: .confidence)
        self.windowHours = try container.decode(Int.self, forKey: .windowHours)
        self.windowItemCount = try container.decode(Int.self, forKey: .windowItemCount)
        self.submittedItemCount = try container.decode(Int.self, forKey: .submittedItemCount)
        self.retainedItemCount = try container.decodeIfPresent(Int.self, forKey: .retainedItemCount) ?? 0
        self.incrementalItemCount = try container.decodeIfPresent(Int.self, forKey: .incrementalItemCount)
            ?? max(0, submittedItemCount - retainedItemCount)
        self.reviewBatchCount = max(1, try container.decodeIfPresent(Int.self, forKey: .reviewBatchCount) ?? 1)
        self.tokenMetrics = try container.decodeIfPresent(NewsImpactTokenMetrics.self, forKey: .tokenMetrics) ?? .empty
        self.positivePressure = try container.decodeIfPresent(Double.self, forKey: .positivePressure) ?? 0
        self.negativePressure = try container.decodeIfPresent(Double.self, forKey: .negativePressure) ?? 0

        let decodedPositive = try container.decode([NewsImpactEvidence].self, forKey: .positiveEvidence)
        let decodedNegative = try container.decode([NewsImpactEvidence].self, forKey: .negativeEvidence)
        self.positiveEvidence = decodedPositive.map { evidence in
            guard evidence.direction != .positive else { return evidence }
            return evidence.withDirection(.positive)
        }
        self.negativeEvidence = decodedNegative.map { evidence in
            guard evidence.direction != .negative else { return evidence }
            return evidence.withDirection(.negative)
        }
    }
}

private extension NewsImpactEvidence {
    func withDirection(_ direction: NewsImpactDirection) -> NewsImpactEvidence {
        NewsImpactEvidence(
            id: id,
            direction: direction,
            articles: articles,
            affectedExposures: affectedExposures,
            impact: impact,
            relevance: relevance,
            modelConfidence: modelConfidence,
            novelty: novelty,
            recencyWeight: recencyWeight,
            corroboration: corroboration,
            transmission: transmission,
            horizon: horizon,
            rationale: rationale,
            rawContribution: rawContribution,
            scorePointContribution: direction == .positive ? abs(scorePointContribution) : -abs(scorePointContribution),
            origin: origin
        )
    }
}

private struct NewsImpactReviewCandidate {
    let item: MarketNewsItem
    let isRetained: Bool
}

private struct NewsImpactReviewPayload {
    let candidates: [NewsImpactReviewCandidate]
    let lines: [String]
    let rawCharacterCount: Int
}

struct NewsImpactReviewInput {
    let generatedAt: Date
    let windowStart: Date
    let windowItems: [MarketNewsItem]
    let submittedItems: [MarketNewsItem]
    let retainedItems: [MarketNewsItem]
    let incrementalItems: [MarketNewsItem]
    let corpus: String
    let referenceMap: [String: MarketNewsItem]
    let batchIndex: Int
    let batchCount: Int
    let refreshSubmittedItemCount: Int
    let rawCorpusCharacterCount: Int

    var tokenMetrics: NewsImpactTokenMetrics {
        let estimatedInput = NewsImpactTokenMetrics.estimatedTokens(for: corpus)
        let estimatedRaw = max(estimatedInput, Int((Double(rawCorpusCharacterCount) * 0.55).rounded(.up)))
        return NewsImpactTokenMetrics(
            rawCorpusCharacters: rawCorpusCharacterCount,
            optimizedCorpusCharacters: corpus.count,
            estimatedInputTokens: estimatedInput,
            estimatedSavedTokens: max(0, estimatedRaw - estimatedInput),
            submittedCoverage: submittedItems.isEmpty ? 1 : 1,
            batchCount: 1
        )
    }

    static func make(
        items: [MarketNewsItem],
        now: Date = Date(),
        maximumCharacters: Int = 150_000
    ) -> NewsImpactReviewInput {
        let windowStart = now.addingTimeInterval(-48 * 3_600)
        let windowItems = items
            .filter { $0.publishedAt >= windowStart && $0.publishedAt <= now }
            .sorted { $0.publishedAt > $1.publishedAt }

        let candidates = windowItems.map { NewsImpactReviewCandidate(item: $0, isRetained: false) }
        let payload = makePayload(from: candidates, maximumCharacters: maximumCharacters)
        return makeInput(
            generatedAt: now,
            windowStart: windowStart,
            windowItems: windowItems,
            payload: payload,
            batchIndex: 1,
            batchCount: 1,
            refreshSubmittedItemCount: payload.candidates.count
        )
    }

    private static func renderedLine(
        for candidate: NewsImpactReviewCandidate,
        reference: String,
        includesSummary: Bool
    ) -> String {
        let item = candidate.item
        let timestamp = item.publishedAt.formatted(
            .iso8601.year().month().day().dateSeparator(.omitted)
                .time(includingFractionalSeconds: false)
                .timeSeparator(.omitted)
        )
        let summary = includesSummary
            ? item.summary?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .limited(to: 180) ?? ""
            : ""
        return "[\(reference)|I|\(timestamp)|\(item.source.rawValue)] \(item.title)\(summary.isEmpty ? "" : "｜\(summary)")"
    }

    private static func rawLine(for candidate: NewsImpactReviewCandidate) -> String {
        let item = candidate.item
        let summary = item.summary?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression) ?? ""
        return "初审：上次成功评分后新增｜\(item.publishedAt.formatted(.iso8601))｜\(item.source.rawValue)｜\(item.title)\(summary.isEmpty ? "" : "｜摘要：\(summary)")"
    }

    fileprivate static func makePayload(
        from candidates: [NewsImpactReviewCandidate],
        maximumCharacters: Int
    ) -> NewsImpactReviewPayload {
        let characterBudget = max(1_024, maximumCharacters)
        var included: [NewsImpactReviewCandidate] = []
        var lines: [String] = []
        var usedCharacters = 0
        var rawCharacterCount = 0

        for candidate in candidates {
            let reference = String(format: "N%04d", included.count + 1)
            let fullLine = renderedLine(for: candidate, reference: reference, includesSummary: true)
            let titleOnlyLine = renderedLine(for: candidate, reference: reference, includesSummary: false)
            let selectedLine: String
            if usedCharacters + fullLine.count + 1 <= characterBudget {
                selectedLine = fullLine
            } else if usedCharacters + titleOnlyLine.count + 1 <= characterBudget {
                selectedLine = titleOnlyLine
            } else if included.isEmpty {
                selectedLine = titleOnlyLine.limited(to: max(1, characterBudget - 1))
            } else {
                break
            }

            included.append(candidate)
            lines.append(selectedLine)
            usedCharacters += selectedLine.count + 1
            rawCharacterCount += rawLine(for: candidate).count + 1
        }
        return NewsImpactReviewPayload(
            candidates: included,
            lines: lines,
            rawCharacterCount: rawCharacterCount
        )
    }

    fileprivate static func makeInput(
        generatedAt: Date,
        windowStart: Date,
        windowItems: [MarketNewsItem],
        payload: NewsImpactReviewPayload,
        batchIndex: Int,
        batchCount: Int,
        refreshSubmittedItemCount: Int
    ) -> NewsImpactReviewInput {
        var referenceMap: [String: MarketNewsItem] = [:]
        for (offset, candidate) in payload.candidates.enumerated() {
            referenceMap[String(format: "N%04d", offset + 1)] = candidate.item
        }
        return NewsImpactReviewInput(
            generatedAt: generatedAt,
            windowStart: windowStart,
            windowItems: windowItems,
            submittedItems: payload.candidates.map(\.item),
            retainedItems: payload.candidates.filter(\.isRetained).map(\.item),
            incrementalItems: payload.candidates.filter { !$0.isRetained }.map(\.item),
            corpus: (["I=初审：上次成功评分后新增"] + payload.lines).joined(separator: "\n"),
            referenceMap: referenceMap,
            batchIndex: batchIndex,
            batchCount: batchCount,
            refreshSubmittedItemCount: refreshSubmittedItemCount,
            rawCorpusCharacterCount: payload.rawCharacterCount
        )
    }
}

struct NewsImpactReviewPlan {
    let generatedAt: Date
    let windowStart: Date
    let windowItems: [MarketNewsItem]
    let retainedItems: [MarketNewsItem]
    let incrementalItems: [MarketNewsItem]
    let batches: [NewsImpactReviewInput]

    var submittedItems: [MarketNewsItem] { incrementalItems }

    func tokenMetrics(
        compactContext: String,
        perBatchRuleCharacters: Int = 3_600
    ) -> NewsImpactTokenMetrics {
        let rawCharacters = batches.reduce(0) { $0 + $1.rawCorpusCharacterCount }
        let optimizedCharacters = batches.reduce(0) { $0 + $1.corpus.count }
        let optimizedInput = batches.reduce(0) { partial, batch in
            partial + NewsImpactTokenMetrics.estimatedTokens(for: compactContext + batch.corpus)
                + Int((Double(perBatchRuleCharacters) * 0.38).rounded(.up))
        }
        let rawNewsTokens = Int((Double(rawCharacters) * 0.55).rounded(.up))
        let optimizedNewsTokens = batches.reduce(0) {
            $0 + NewsImpactTokenMetrics.estimatedTokens(for: $1.corpus)
        }
        let coverage = incrementalItems.isEmpty
            ? 1
            : Double(batches.flatMap(\.submittedItems).count) / Double(incrementalItems.count)
        return NewsImpactTokenMetrics(
            rawCorpusCharacters: rawCharacters,
            optimizedCorpusCharacters: optimizedCharacters,
            estimatedInputTokens: max(0, optimizedInput),
            estimatedSavedTokens: max(0, rawNewsTokens - optimizedNewsTokens),
            submittedCoverage: min(1, max(0, coverage)),
            batchCount: batches.count
        )
    }

    static func make(
        items: [MarketNewsItem],
        retainedItemIDs: Set<String>,
        observedItemIDs: Set<String>,
        now: Date = Date(),
        maximumCharactersPerBatch: Int = 60_000
    ) -> NewsImpactReviewPlan {
        let windowStart = now.addingTimeInterval(-48 * 3_600)
        var seenIDs: Set<String> = []
        let windowItems = items
            .filter { $0.publishedAt >= windowStart && $0.publishedAt <= now }
            .sorted { $0.publishedAt > $1.publishedAt }
            .filter { seenIDs.insert($0.id).inserted }
        let retainedItems = windowItems.filter { retainedItemIDs.contains($0.id) }
        let incrementalItems = windowItems.filter {
            !retainedItemIDs.contains($0.id) && !observedItemIDs.contains($0.id)
        }
        let candidates = incrementalItems.map { NewsImpactReviewCandidate(item: $0, isRetained: false) }

        var payloads: [NewsImpactReviewPayload] = []
        var cursor = 0
        while cursor < candidates.count {
            let payload = NewsImpactReviewInput.makePayload(
                from: Array(candidates[cursor...]),
                maximumCharacters: maximumCharactersPerBatch
            )
            guard !payload.candidates.isEmpty else { break }
            payloads.append(payload)
            cursor += payload.candidates.count
        }
        let batchCount = payloads.count
        let batches = payloads.enumerated().map { offset, payload in
            NewsImpactReviewInput.makeInput(
                generatedAt: now,
                windowStart: windowStart,
                windowItems: windowItems,
                payload: payload,
                batchIndex: offset + 1,
                batchCount: batchCount,
                refreshSubmittedItemCount: candidates.count
            )
        }

        return NewsImpactReviewPlan(
            generatedAt: now,
            windowStart: windowStart,
            windowItems: windowItems,
            retainedItems: retainedItems,
            incrementalItems: incrementalItems,
            batches: batches
        )
    }
}

extension NewsImpactScore {
    static func merging(
        _ batchScores: [NewsImpactScore],
        plan: NewsImpactReviewPlan,
        modelName: String,
        existingEvidence: [NewsImpactEvidence] = [],
        portfolioExposures: [NewsImpactPortfolioExposure] = [],
        tokenMetrics: NewsImpactTokenMetrics? = nil
    ) -> NewsImpactScore {
        let exposureBySymbol = Dictionary(uniqueKeysWithValues: portfolioExposures.map {
            (TradingMarket.normalizedSymbol($0.symbol), $0)
        })
        let carriedEvidence = existingEvidence.compactMap {
            refreshedEvidence(
                $0,
                origin: .carried,
                generatedAt: plan.generatedAt,
                windowStart: plan.windowStart,
                exposureBySymbol: exposureBySymbol
            )
        }
        let incrementalEvidence = batchScores.flatMap(\.evidence).compactMap {
            refreshedEvidence(
                $0,
                origin: .incremental,
                generatedAt: plan.generatedAt,
                windowStart: plan.windowStart,
                exposureBySymbol: exposureBySymbol
            )
        }
        let rankedEvidence = (carriedEvidence + incrementalEvidence)
            .sorted { $0.rawContribution > $1.rawContribution }
        var consumedArticleIDs: [NewsImpactDirection: Set<String>] = [
            .positive: [],
            .negative: []
        ]
        var uniqueEvidence: [NewsImpactEvidence] = []
        for evidence in rankedEvidence {
            let articleIDs = Set(evidence.articles.map(\.id))
            guard !articleIDs.isEmpty,
                  articleIDs.isDisjoint(with: consumedArticleIDs[evidence.direction, default: []]) else {
                continue
            }
            consumedArticleIDs[evidence.direction, default: []].formUnion(articleIDs)
            uniqueEvidence.append(evidence)
            if uniqueEvidence.count == 12 { break }
        }

        let portfolioResult = NewsImpactScoringPolicy.portfolioResult(for: uniqueEvidence)
        let rescored = uniqueEvidence.map { evidence -> NewsImpactEvidence in
            return NewsImpactEvidence(
                id: evidence.id,
                direction: evidence.direction,
                articles: evidence.articles,
                affectedExposures: evidence.affectedExposures,
                impact: evidence.impact,
                relevance: evidence.relevance,
                modelConfidence: evidence.modelConfidence,
                novelty: evidence.novelty,
                recencyWeight: evidence.recencyWeight,
                corroboration: evidence.corroboration,
                transmission: evidence.transmission,
                horizon: evidence.horizon,
                rationale: evidence.rationale,
                rawContribution: evidence.rawContribution,
                scorePointContribution: portfolioResult.pointContribution(for: evidence),
                origin: evidence.origin
            )
        }
        let confidence: String
        let batchConfidences = batchScores.map(\.confidence)
        if batchConfidences.contains("低") {
            confidence = "低"
        } else if batchConfidences.contains("中") {
            confidence = "中"
        } else {
            confidence = batchScores.isEmpty ? "低" : "高"
        }

        return NewsImpactScore(
            methodVersion: NewsImpactScoringPolicy.methodVersion,
            value: portfolioResult.value,
            baseline: NewsImpactScoringPolicy.baseline,
            generatedAt: plan.generatedAt,
            modelName: modelName,
            confidence: confidence,
            windowHours: 48,
            windowItemCount: plan.windowItems.count,
            submittedItemCount: plan.submittedItems.count,
            positivePressure: portfolioResult.positivePressure,
            negativePressure: portfolioResult.negativePressure,
            positiveEvidence: rescored
                .filter { $0.direction == .positive }
                .sorted { $0.rawContribution > $1.rawContribution },
            negativeEvidence: rescored
                .filter { $0.direction == .negative }
                .sorted { $0.rawContribution > $1.rawContribution },
            retainedItemCount: plan.retainedItems.count,
            incrementalItemCount: plan.incrementalItems.count,
            reviewBatchCount: max(1, plan.batches.count),
            tokenMetrics: tokenMetrics ?? plan.tokenMetrics(compactContext: "", perBatchRuleCharacters: 0)
        )
    }

    private static func refreshedEvidence(
        _ evidence: NewsImpactEvidence,
        origin: NewsImpactEvidenceOrigin,
        generatedAt: Date,
        windowStart: Date,
        exposureBySymbol: [String: NewsImpactPortfolioExposure]
    ) -> NewsImpactEvidence? {
        let articles = evidence.articles.filter {
            $0.publishedAt >= windowStart && $0.publishedAt <= generatedAt
        }
        guard !articles.isEmpty else { return nil }

        let currentAffected = evidence.affectedExposures.compactMap { old in
            exposureBySymbol[TradingMarket.normalizedSymbol(old.symbol)]
        }
        let uniqueAffected = Dictionary(
            grouping: currentAffected,
            by: { TradingMarket.normalizedSymbol($0.symbol) }
        )
        .compactMap { $0.value.first }
        .sorted { $0.weight > $1.weight }
        if evidence.transmission != .macro && uniqueAffected.isEmpty { return nil }

        let newestDate = articles.map(\.publishedAt).max() ?? windowStart
        let ageHours = max(0, generatedAt.timeIntervalSince(newestDate) / 3_600)
        let recencyWeight = NewsImpactScoringPolicy.recencyWeight(ageHours: ageHours, horizon: evidence.horizon)
        let sources = Set(articles.map(\.source)).count
        let corroboration = NewsImpactScoringPolicy.corroborationFactor(sourceCount: sources)
        let affectedExposures = uniqueAffected.map {
            NewsImpactAffectedExposure(
                symbol: $0.symbol,
                name: $0.name,
                sector: $0.sector,
                weight: $0.weight,
                isDirect: $0.isDirect
            )
        }
        let breakdown = NewsImpactScoringPolicy.eventBreakdown(
            impact: evidence.impact,
            relevance: evidence.relevance,
            confidence: evidence.modelConfidence,
            novelty: evidence.novelty,
            sourceQuality: NewsImpactScoringPolicy.sourceQuality(for: articles),
            recencyWeight: recencyWeight,
            exposureFactor: NewsImpactScoringPolicy.exposureFactor(
                transmission: evidence.transmission,
                affectedExposures: affectedExposures
            ),
            transmission: evidence.transmission,
            corroboration: corroboration
        )
        guard breakdown.passedQualityGate else { return nil }

        return NewsImpactEvidence(
            id: evidence.id,
            direction: evidence.direction,
            articles: articles,
            affectedExposures: affectedExposures,
            impact: evidence.impact,
            relevance: evidence.relevance,
            modelConfidence: evidence.modelConfidence,
            novelty: evidence.novelty,
            recencyWeight: recencyWeight,
            corroboration: corroboration,
            transmission: evidence.transmission,
            horizon: evidence.horizon,
            rationale: evidence.rationale,
            rawContribution: breakdown.rawContribution,
            scorePointContribution: 0,
            origin: origin
        )
    }
}

struct NewsImpactModelResponse: Decodable, Equatable {
    struct Event: Decodable, Equatable {
        let newsIDs: [String]
        let direction: String
        let impact: Int
        let relevance: Double
        let confidence: Double
        let novelty: Double
        let transmission: String
        let horizon: String
        let affectedSymbols: [String]
        let rationale: String

        enum CodingKeys: String, CodingKey {
            case newsIDs = "news_ids"
            case newsID = "news_id"
            case direction, impact, relevance, confidence, novelty, transmission, horizon
            case affectedSymbols = "affected_symbols"
            case affectedSymbol = "affected_symbol"
            case rationale
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let values = try? container.decode([String].self, forKey: .newsIDs) {
                newsIDs = values
            } else if let value = try? container.decode(String.self, forKey: .newsIDs) {
                newsIDs = [value]
            } else if let value = try? container.decode(String.self, forKey: .newsID) {
                newsIDs = [value]
            } else {
                newsIDs = []
            }
            direction = try container.decode(String.self, forKey: .direction)
            impact = try container.flexibleInt(forKey: .impact)
            relevance = try container.flexibleDouble(forKey: .relevance)
            confidence = try container.flexibleDouble(forKey: .confidence)
            novelty = try container.flexibleDouble(forKey: .novelty)
            transmission = try container.decode(String.self, forKey: .transmission)
            horizon = try container.decode(String.self, forKey: .horizon)
            if let values = try? container.decode([String].self, forKey: .affectedSymbols) {
                affectedSymbols = values
            } else if let value = try? container.decode(String.self, forKey: .affectedSymbols) {
                affectedSymbols = [value]
            } else if let value = try? container.decode(String.self, forKey: .affectedSymbol) {
                affectedSymbols = [value]
            } else {
                affectedSymbols = []
            }
            rationale = (try? container.decode(String.self, forKey: .rationale)) ?? ""
        }
    }

    let confidence: String
    let events: [Event]

    static func decode(from answer: String) throws -> NewsImpactModelResponse {
        for json in jsonObjectCandidates(in: answer) {
            if let response = try? JSONDecoder().decode(NewsImpactModelResponse.self, from: Data(json.utf8)) {
                return response
            }
        }
        throw NewsImpactReviewError.invalidModelJSON
    }

    private static func jsonObjectCandidates(in answer: String) -> [String] {
        var candidates: [String] = []
        var start: String.Index?
        var depth = 0
        var isInsideString = false
        var isEscaping = false

        for index in answer.indices {
            let character = answer[index]
            guard start != nil else {
                if character == "{" {
                    start = index
                    depth = 1
                    isInsideString = false
                    isEscaping = false
                }
                continue
            }

            if isInsideString {
                if isEscaping {
                    isEscaping = false
                } else if character == "\\" {
                    isEscaping = true
                } else if character == "\"" {
                    isInsideString = false
                }
                continue
            }

            if character == "\"" {
                isInsideString = true
            } else if character == "{" {
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth == 0, let objectStart = start {
                    candidates.append(String(answer[objectStart...index]))
                    start = nil
                    depth = 0
                    isInsideString = false
                    isEscaping = false
                }
            }
        }
        return candidates
    }

    func validatedScore(
        input: NewsImpactReviewInput,
        modelName: String,
        portfolioExposures: [NewsImpactPortfolioExposure],
        actualInputTokens: Int? = nil
    ) -> NewsImpactScore {
        let exposureBySymbol = Dictionary(uniqueKeysWithValues: portfolioExposures.map {
            (Self.normalizedSymbol($0.symbol), $0)
        })
        var consumedNewsIDs: [NewsImpactDirection: Set<String>] = [
            .positive: [],
            .negative: []
        ]
        var validated: [NewsImpactEvidence] = []

        for event in events.prefix(12) {
            guard let direction = NewsImpactDirection(rawValue: event.direction.localizedLowercase),
                  let transmission = NewsImpactTransmission(rawValue: event.transmission.localizedLowercase),
                  let horizon = NewsImpactHorizon(rawValue: event.horizon.localizedLowercase) else {
                continue
            }

            var referencesSeenInsideEvent: Set<String> = []
            let references = event.newsIDs
                .map { $0.uppercased() }
                .filter {
                    referencesSeenInsideEvent.insert($0).inserted
                        && !(consumedNewsIDs[direction]?.contains($0) ?? false)
                        && input.referenceMap[$0] != nil
                }
                .prefix(4)
            guard !references.isEmpty else { continue }

            let affected = event.affectedSymbols.compactMap { exposureBySymbol[Self.normalizedSymbol($0)] }
            let uniqueAffected = Dictionary(grouping: affected, by: { Self.normalizedSymbol($0.symbol) })
                .compactMap { $0.value.first }
                .sorted { $0.weight > $1.weight }
            if transmission != .macro && uniqueAffected.isEmpty { continue }

            references.forEach { consumedNewsIDs[direction, default: []].insert($0) }
            let articles = references.compactMap { reference -> NewsImpactArticle? in
                guard let item = input.referenceMap[reference] else { return nil }
                return NewsImpactArticle(
                    id: item.id,
                    title: item.title,
                    summary: item.summary?.trimmingCharacters(in: .whitespacesAndNewlines),
                    source: item.source.rawValue,
                    publishedAt: item.publishedAt,
                    url: item.url
                )
            }
            guard !articles.isEmpty else { continue }

            let impact = min(5, max(1, event.impact))
            let relevance = Self.unitInterval(event.relevance)
            let eventConfidence = Self.unitInterval(event.confidence)
            let novelty = Self.unitInterval(event.novelty)
            let newestDate = articles.map(\.publishedAt).max() ?? input.windowStart
            let ageHours = max(0, input.generatedAt.timeIntervalSince(newestDate) / 3_600)
            let recencyWeight = NewsImpactScoringPolicy.recencyWeight(ageHours: ageHours, horizon: horizon)
            let sources = Set(articles.map(\.source)).count
            let corroboration = NewsImpactScoringPolicy.corroborationFactor(sourceCount: sources)

            let affectedExposures = uniqueAffected.map {
                NewsImpactAffectedExposure(
                    symbol: $0.symbol,
                    name: $0.name,
                    sector: $0.sector,
                    weight: $0.weight,
                    isDirect: $0.isDirect
                )
            }
            let breakdown = NewsImpactScoringPolicy.eventBreakdown(
                impact: impact,
                relevance: relevance,
                confidence: eventConfidence,
                novelty: novelty,
                sourceQuality: NewsImpactScoringPolicy.sourceQuality(for: articles),
                recencyWeight: recencyWeight,
                exposureFactor: NewsImpactScoringPolicy.exposureFactor(
                    transmission: transmission,
                    affectedExposures: affectedExposures
                ),
                transmission: transmission,
                corroboration: corroboration
            )
            guard breakdown.passedQualityGate else { continue }
            validated.append(NewsImpactEvidence(
                id: "\(direction.rawValue)-\(articles[0].id)",
                direction: direction,
                articles: articles,
                affectedExposures: affectedExposures,
                impact: impact,
                relevance: relevance,
                modelConfidence: eventConfidence,
                novelty: novelty,
                recencyWeight: recencyWeight,
                corroboration: corroboration,
                transmission: transmission,
                horizon: horizon,
                rationale: event.rationale.trimmingCharacters(in: .whitespacesAndNewlines).limited(to: 220),
                rawContribution: breakdown.rawContribution,
                scorePointContribution: 0
            ))
        }

        let portfolioResult = NewsImpactScoringPolicy.portfolioResult(for: validated)

        let scored = validated.map { evidence -> NewsImpactEvidence in
            return NewsImpactEvidence(
                id: evidence.id,
                direction: evidence.direction,
                articles: evidence.articles,
                affectedExposures: evidence.affectedExposures,
                impact: evidence.impact,
                relevance: evidence.relevance,
                modelConfidence: evidence.modelConfidence,
                novelty: evidence.novelty,
                recencyWeight: evidence.recencyWeight,
                corroboration: evidence.corroboration,
                transmission: evidence.transmission,
                horizon: evidence.horizon,
                rationale: evidence.rationale,
                rawContribution: evidence.rawContribution,
                scorePointContribution: portfolioResult.pointContribution(for: evidence),
                origin: evidence.origin
            )
        }

        let positive = scored.filter { $0.direction == .positive }.sorted { $0.rawContribution > $1.rawContribution }
        let negative = scored.filter { $0.direction == .negative }.sorted { $0.rawContribution > $1.rawContribution }

        return NewsImpactScore(
            methodVersion: NewsImpactScoringPolicy.methodVersion,
            value: portfolioResult.value,
            baseline: NewsImpactScoringPolicy.baseline,
            generatedAt: input.generatedAt,
            modelName: modelName,
            confidence: Self.normalizedConfidence(confidence),
            windowHours: 48,
            windowItemCount: input.windowItems.count,
            submittedItemCount: input.submittedItems.count,
            positivePressure: portfolioResult.positivePressure,
            negativePressure: portfolioResult.negativePressure,
            positiveEvidence: positive,
            negativeEvidence: negative,
            retainedItemCount: input.retainedItems.count,
            incrementalItemCount: input.incrementalItems.count,
            reviewBatchCount: input.batchCount,
            tokenMetrics: input.tokenMetrics.recordingActualInputTokens(actualInputTokens)
        )
    }

    private static func normalizedSymbol(_ symbol: String) -> String {
        TradingMarket.normalizedSymbol(symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
    }

    private static func unitInterval(_ value: Double) -> Double {
        min(1, max(0, value))
    }

    private static func normalizedConfidence(_ value: String) -> String {
        switch value.localizedLowercase {
        case "high", "高": return "高"
        case "medium", "中": return "中"
        default: return "低"
        }
    }
}

private extension KeyedDecodingContainer {
    func flexibleDouble(forKey key: Key) throws -> Double {
        if let value = try? decode(Double.self, forKey: key) {
            return value
        }
        if let value = try? decode(Int.self, forKey: key) {
            return Double(value)
        }
        if let text = try? decode(String.self, forKey: key),
           let value = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return value
        }
        throw DecodingError.typeMismatch(
            Double.self,
            DecodingError.Context(codingPath: codingPath + [key], debugDescription: "Expected a numeric value or numeric string")
        )
    }

    func flexibleInt(forKey key: Key) throws -> Int {
        Int(try flexibleDouble(forKey: key).rounded())
    }
}
