import Foundation

@MainActor
struct PortfolioAnalyst {
    func context(
        for portfolio: PortfolioViewModel,
        newsCorpus: String = "",
        advisorSkill: String = "",
        precomputedAssetTrendCandles: [AssetTrendCandle]? = nil,
        newsImpactScore: NewsImpactScore?,
        liveMarketContext: String = ""
    ) -> String {
        let snapshotTime = Date().formatted(.dateTime.year().month().day().hour().minute().second())
        let marketWeather = portfolio.marketWeather()
        let holdingsWeather = portfolio.holdingsWeather()
        let holdings = portfolio.holdings.map { holding in
            let quote = portfolio.quotes[holding.code]
            let marketValue = portfolio.displayAmount(portfolio.valueInBaseCurrency(holding.marketValue, currency: holding.currency))
            let totalPnl = portfolio.displayAmount(portfolio.valueInBaseCurrency(holding.pnl, currency: holding.currency))
            let totalPnlNative = portfolio.displayNativeAmount(holding.pnl, currency: holding.currency)
            let todayChangeNative = portfolio.displayNativeAmount(holding.priceChange * holding.shares, currency: holding.currency)
            let todayChangeBase = portfolio.displayAmount(portfolio.valueInBaseCurrency(holding.priceChange * holding.shares, currency: holding.currency))
            let costPerShare = portfolio.displayNativeAmount(holding.cost, currency: holding.currency)
            let costBasis = portfolio.displayNativeAmount(holding.costBasis, currency: holding.currency)
            let price = portfolio.displayNativeAmount(holding.price, currency: holding.currency)
            let quoteMeta: String
            if let quote {
                let timeTitle = quote.source.hasPrefix("TradingView") ? "行情时段" : "更新时间"
                quoteMeta = "\(quote.source)，\(quote.changeBasis.shortTitle)，\(timeTitle) \(quote.sourceTime.formatted(.dateTime.month().day().hour().minute()))"
            } else {
                quoteMeta = "暂无行情源"
            }
            return """
            - \(holding.code) \(holding.name)：市场 \(holding.market.title)，行业 \(holding.sector)，币种 \(holding.currency.rawValue)，股数 \(holding.shares.formatted(.number.precision(.fractionLength(4))))
              成本口径：每股成本 \(costPerShare)，总成本 \(costBasis)
              当前价格/市值：现价 \(price)，折算市值 \(marketValue)，仓位 \(portfolio.displayRatio(portfolio.weight(for: holding)))
              今日/本行情周期涨跌：每股涨跌 \(portfolio.displayNativeAmount(holding.priceChange, currency: holding.currency))，涨跌幅 \(portfolio.displayPercent(holding.priceChangePct))，持仓贡献 \(todayChangeNative) / 折算 \(todayChangeBase)
              持仓总盈亏（从成本到当前价，绝不是今日涨跌）：\(totalPnlNative) / 折算 \(totalPnl)，总收益率 \(portfolio.displayPercent(holding.pnlPct))
              行情来源：\(quoteMeta)
            """
        }.joined(separator: "\n")

        let trackedSecurities = trackedSecuritySnapshot(portfolio)

        let indices = portfolio.indices.map { index in
            let quote = portfolio.quotes[index.symbol]
            let source = quote.map {
                let timeTitle = $0.source.hasPrefix("TradingView") ? "行情时段" : "更新时间"
                return "\($0.source)，\($0.changeBasis.shortTitle)，\(timeTitle) \($0.sourceTime.formatted(.dateTime.month().day().hour().minute()))"
            } ?? "本地指数快照"
            return "- \(index.name)(\(index.symbol))：\(index.price.formatted(.number.precision(.fractionLength(2))))，涨跌 \(index.change.formatted(.number.precision(.fractionLength(2)))) / \(portfolio.displayPercent(index.changePct))，来源 \(source)"
        }.joined(separator: "\n")

        let etfExposure = combinedETFExposure(portfolio).prefix(12).map {
            "- \($0.symbol)：穿透金额 \(portfolio.displayAmount($0.value))"
        }.joined(separator: "\n")

        let globalSnapshot = globalMarketSnapshot(portfolio)
        let incrementalNews = incrementalNewsSnapshot(portfolio)
        let holdingNews = holdingNewsSnapshot(portfolio)
        let newsImpactScoreContext = newsImpactScoreSnapshot(newsImpactScore)
        let manualNewsKeywords = manualNewsKeywordSnapshot(portfolio)
        let assetTrend = assetTrendSnapshot(portfolio, precomputedCandles: precomputedAssetTrendCandles)
        let logs = portfolio.logs.map {
            "- \($0.source)：\($0.summary)"
        }.joined(separator: "\n")

        return """
        【本地数据快照】
        快照生成时间：\(snapshotTime)
        说明：下面是用户发出问题这一时点 App 内可见的本地数据快照。回答时必须区分“今日/本行情周期涨跌”和“从成本到当前价的持仓总盈亏”，不要把总盈亏误读成今日涨跌。

        资产市场结构：\(portfolio.portfolioMarketStructureTitle)
        当前全局显示货币：\(portfolio.currency.rawValue)
        实时汇率：USDCNY \(portfolio.usdCnyRate.formatted(.number.precision(.fractionLength(4))))，USDHKD \(portfolio.usdHkdRate.formatted(.number.precision(.fractionLength(4))))，HKDCNY \(portfolio.hkdCnyRate.formatted(.number.precision(.fractionLength(4))))
        账户总资产：\(portfolio.displayAmount(portfolio.totalAssets))
        券商账户内闲置现金：\(portfolio.displayAmount(portfolio.cash))，占当前 App 记录资产 \(portfolio.displayRatio(portfolio.cashWeight))
        分币种券商闲置现金：\(portfolio.cashBreakdownText)
        现金语义说明：这里的现金只代表券商账户内当前闲置资金，不代表用户外部可动用资金，也不能单独推断补仓能力。
        持仓市值：\(portfolio.displayAmount(portfolio.totalMarketValue))
        持仓总盈亏（从成本到当前价，不是今日涨跌）：\(portfolio.displayAmount(portfolio.totalPnl))，总收益率：\(portfolio.displayPercent(portfolio.totalPnlPct))
        \(portfolio.todayPnlTitle)：\(portfolio.displayAmount(portfolio.todayPnl))，\(portfolio.displayPercent(portfolio.todayPnlPct))，基准：\(portfolio.todayPnlBasisLabel)
        当前指数口径：\(portfolio.marketIndexSubtitle)

        【持仓明细】
        \(holdings.isEmpty ? "暂无持仓" : holdings)

        【自选目录｜不代表持仓】
        \(trackedSecurities)

        【主要市场指数】
        \(indices.isEmpty ? "暂无指数数据" : indices)

        【市场天气】
        美股/主市场天气：\(weatherLine(marketWeather, averageLabel: "指数平均涨跌", worstLabel: "最弱指数", portfolio: portfolio))
        我的持仓天气：\(weatherLine(holdingsWeather, averageLabel: "持仓加权涨跌", worstLabel: "最弱持仓", portfolio: portfolio))

        【全球主要股指和全球市场天气】
        \(globalSnapshot)

        【ETF 穿透前 12 项】
        \(etfExposure.isEmpty ? "暂无 ETF 穿透" : etfExposure)

        【消息面新闻评分｜持仓分析中优先参考】
        \(newsImpactScoreContext)

        【用户手动新闻关注词】
        \(manualNewsKeywords)

        【最近一次 AI 新闻摘要】
        \(newsCorpus.isEmpty ? "暂无新闻语料" : newsCorpus)

        【增量新闻/最近新闻】
        \(incrementalNews)

        【持仓相关新闻】
        \(holdingNews)

        【东财实时联网检索语料｜仅本次问答】
        \(liveMarketContext.isEmpty ? "本次问题未触发东财实时检索，或没有获得可用的东财结果。" : liveMarketContext)

        【总资产时K底仓流水】
        \(assetTrend)

        【最近数据日志】
        \(logs.isEmpty ? "暂无日志" : logs)

        【用户自定义“我的理财师Skill”】
        这是高优先级行为合同；回答投资辅助问题时必须参考其中的时间尺度、信息优先级、风险边界、战术偏好和输出结构。若用户问题与风险边界冲突，优先提醒风险并说明原因。
        \(advisorSkill.isEmpty ? "暂无自定义 Skill，使用默认稳健理财师风格。" : advisorSkill)
        """
    }

    private func newsImpactScoreSnapshot(_ score: NewsImpactScore?) -> String {
        guard let score else {
            return """
            来源：新闻页首屏独立胶囊中的消息面评分。当前尚未由用户手动刷新生成。
            算法：\(NewsImpactScoringPolicy.version)，60 分中性基准；API 只提取事件因子，最终分数由 App 本地确定性计算。
            使用规则：没有评分时不得猜测分数，也不得把 AI 新闻摘要当作评分替代品。
            生成后的可回查事件，在持仓、异动、风险和催化问题中优先级适度高于 AI 新闻摘要和普通增量快讯。
            """
        }

        let eventLines = score.evidence
            .sorted { abs($0.scorePointContribution) > abs($1.scorePointContribution) }
            .prefix(8)
            .map { evidence in
                let holdings = evidence.affectedExposures.prefix(4).map { "\($0.name)(\($0.symbol))" }.joined(separator: "、")
                let points = String(format: "%+.1f", evidence.scorePointContribution)
                return "- \(evidence.direction.title)｜\(evidence.title)｜影响持仓：\(holdings.isEmpty ? "宏观组合" : holdings)｜本地贡献 \(points) 分｜\(evidence.rationale)"
            }
            .joined(separator: "\n")
        let reviewLine = score.incrementalItemCount > 0
            ? "本次 API 仅初审上次成功刷新后的增量语料 \(score.incrementalItemCount) 条，共 \(score.reviewBatchCount) 批；本地沿用 48 小时内既有相关语料 \(score.retainedItemCount) 条。"
            : "上次成功刷新后没有新增语料，本次未调用 API；只在本地沿用并重新计算 48 小时相关证据 \(score.retainedItemCount) 条。"
        let sourceLine = score.incrementalItemCount > 0
            ? "来源：用户在新闻页主动点击“刷新评分”后，\(score.modelName) 只审查上次成功刷新后新出现、从未分析过的增量新闻。旧的持仓相关证据不再发送给 API，由 App 在本地去重、更新仓位暴露与时间衰减，超过 48 小时自动淘汰。"
            : "来源：用户本次点击“刷新评分”时没有待初审的增量新闻，因此未调用外部 API；App 只在本地更新既有相关证据的仓位暴露、时间衰减和 48 小时过期状态。"
        let inputBudgetLine: String
        if score.isEnterpriseMethod {
            let inputTokenText = score.tokenMetrics.actualInputTokens.map { "\($0)（API 实际）" }
                ?? "约 \(score.tokenMetrics.estimatedInputTokens)（本地估算）"
            inputBudgetLine = "输入预算：增量覆盖 \(score.tokenMetrics.submittedCoverage.formatted(.percent.precision(.fractionLength(0))))，输入 \(inputTokenText) tokens，新闻语料紧凑化约节省 \(score.tokenMetrics.savedPercent)%；节省不依赖预筛删除新闻。"
        } else {
            inputBudgetLine = "输入预算：这是旧版评分记录，尚无 V4 token 审计；下次由用户主动刷新后生成。"
        }

        return """
        \(sourceLine)
        快照时间：\(score.generatedAt.formatted(.dateTime.year().month().day().hour().minute()))
        当前评分：\(score.value) 分，基准 \(score.baseline) 分，方向 \(score.directionTitle)，模型置信 \(score.confidence)。
        审计：算法 \(score.algorithmVersion)，运行号 \(score.auditRunID)，综合可靠度 \(score.reliabilityIndex.formatted(.percent.precision(.fractionLength(0))))，多空冲突 \(score.conflictIndex.formatted(.percent.precision(.fractionLength(0))))。
        \(inputBudgetLine)
        \(reviewLine)
        当前证据池：核验相关原始语料 \(score.relatedItemCount) 条，独立事件 \(score.eventCount) 个。
        方向强度占比（合计 100%）：利好 \(score.positiveIntensityPercent)%；利空 \(score.negativeIntensityPercent)%。
        使用规则：这是带时间戳且经过原文引用校验的消息面快照。问题涉及持仓、行情变化原因、新闻、风险、催化或下一步观察重点时，应把下列事件作为中高权重证据，其优先级适度高于 AI 新闻摘要和普通增量快讯；但必须与当前行情、持仓结构和用户问题对齐，不得只看总分，不得把分数当作未来收益预测或买卖指令。
        主要事件：
        \(eventLines.isEmpty ? "暂无通过本地核验的事件。" : eventLines)
        """
    }

    private func manualNewsKeywordSnapshot(_ portfolio: PortfolioViewModel) -> String {
        let keywords = portfolio.customNewsFilterKeywords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(40)
        guard !keywords.isEmpty else {
            return """
            来源：数据 > 数据增强 > 新闻白名单。用户尚未手动增加关注词。
            使用规则：自动随持仓生成的筛选词不在这里冒充用户偏好。
            """
        }
        return """
        来源：数据 > 数据增强 > 新闻白名单；以下内容由用户手动增加，不是模型推断，也不是利好/利空词典。
        当前手动关注词：\(keywords.joined(separator: "、"))
        使用规则：将这些词作为公司别名、业务主题、产品名或查询扩展线索，提高新闻与持仓问题的召回和相关性理解；它们不能单独证明事实、不能决定情绪方向、不能绕过新闻来源核验，也不能被误读为用户持仓。
        """
    }

    private func weatherLine(_ weather: MarketWeather, averageLabel: String, worstLabel: String, portfolio: PortfolioViewModel) -> String {
        "\(weather.weather)，\(weather.title)，温度 \(weather.temperature) 度，\(averageLabel) \(portfolio.displayPercent(weather.averageChangePct))，\(worstLabel) \(portfolio.displayPercent(weather.worstChangePct))。\(weather.detail)"
    }

    private func globalMarketSnapshot(_ portfolio: PortfolioViewModel) -> String {
        let quotes = portfolio.globalIndexQuotes
        guard !quotes.isEmpty else {
            return "暂无全球指数快照。用户可能尚未打开或刷新环球市场页。"
        }

        let refreshText = portfolio.lastGlobalIndexRefreshTime?.formatted(.dateTime.year().month().day().hour().minute()) ?? "未知"
        let globalWeather = globalWeatherLine(region: "全球", quotes: quotes, portfolio: portfolio)
        let regionLines = ["美洲", "欧洲", "亚洲", "大洋洲"]
            .compactMap { region in
                globalWeatherLine(region: region, quotes: quotes.filter { $0.region == region }, portfolio: portfolio)
            }
            .joined(separator: "\n")
        let quoteLines = GlobalIndexQuote.ordered(quotes)
            .prefix(24)
            .map { quote in
                "- \(quote.region) \(quote.country) \(quote.name)(\(quote.quoteCode))：\(quote.price.formatted(.number.precision(.fractionLength(2))))，涨跌 \(quote.change.formatted(.number.precision(.fractionLength(2)))) / \(portfolio.displayPercent(quote.changePct))，状态 \(quote.stateTitle)，更新时间 \(quote.updatedAt)，来源 \(quote.source)"
            }
            .joined(separator: "\n")

        return """
        全球指数快照更新时间：\(refreshText)
        全球市场天气：\(globalWeather ?? "暂无")
        分大洲市场天气：
        \(regionLines.isEmpty ? "暂无分大洲天气" : regionLines)
        全球主要指数：
        \(quoteLines)
        """
    }

    private func globalWeatherLine(region: String, quotes: [GlobalIndexQuote], portfolio: PortfolioViewModel) -> String? {
        guard !quotes.isEmpty else { return nil }
        let averageChange = quotes.reduce(0) { $0 + $1.changePct } / Double(quotes.count)
        let worst = quotes.map(\.changePct).min() ?? 0
        let riskPenalty = min(8, max(0, abs(min(0, worst)) * 0.7))
        let rawTemperature = 22 + averageChange * 4 - riskPenalty
        let temperature = min(39, max(-6, Int(rawTemperature.rounded())))
        let weather: String
        let title: String
        if worst <= -5 || averageChange <= -3.5 {
            weather = "雷雨"; title = "风险急剧升温"
        } else if averageChange <= -1.5 {
            weather = "阴"; title = "市场偏弱"
        } else if averageChange < 0.5 {
            weather = "多云"; title = "市场震荡"
        } else if averageChange < 2.0 {
            weather = "晴"; title = "市场回暖"
        } else {
            weather = "烈日"; title = "市场亢奋"
        }
        return "- \(region)：\(weather)，\(title)，温度 \(temperature) 度，平均涨跌 \(portfolio.displayPercent(averageChange))，最弱指数 \(portfolio.displayPercent(worst))"
    }

    private func incrementalNewsSnapshot(_ portfolio: PortfolioViewModel) -> String {
        let coveredIDs = Set(portfolio.newsCorpusDigest?.coveredItemIDs ?? [])
        let sourceItems = Array((portfolio.newsCorpusItems.isEmpty ? portfolio.newsItems : portfolio.newsCorpusItems).prefix(240))
        let candidates = sourceItems
            .filter { coveredIDs.isEmpty || !coveredIDs.contains($0.id) }
            .sorted { $0.publishedAt > $1.publishedAt }
            .prefix(24)
        let lines = candidates.map(\.corpusLine).joined(separator: "\n")
        if !lines.isEmpty {
            return lines
        }
        let fallback = sourceItems
            .sorted { $0.publishedAt > $1.publishedAt }
            .prefix(16)
            .map(\.corpusLine)
            .joined(separator: "\n")
        return fallback.isEmpty ? "暂无增量新闻或最近新闻。" : "暂无未压缩增量新闻；以下为最近新闻：\n\(fallback)"
    }

    private func holdingNewsSnapshot(_ portfolio: PortfolioViewModel) -> String {
        let lines = portfolio.holdingNewsItems
            .prefix(180)
            .sorted { $0.publishedAt > $1.publishedAt }
            .prefix(18)
            .map(\.corpusLine)
            .joined(separator: "\n")
        return lines.isEmpty ? "暂无持仓相关新闻归档。" : lines
    }

    private func trackedSecuritySnapshot(_ portfolio: PortfolioViewModel) -> String {
        let items = portfolio.displayedTrackedSecurities.prefix(40)
        guard !items.isEmpty else { return "暂无自选标的。" }

        return items.map { item in
            let kind = item.isFavorite ? "星标自选" : "自选"
            let recommendation = item.isSystemRecommended == true ? "，系统推荐" : ""
            let quoteLine: String
            if let quote = portfolio.quotes[item.symbol] {
                quoteLine = "，现价 \(quote.price.formatted(.number.precision(.fractionLength(4))))，涨跌 \(portfolio.displayPercent(quote.changePct))，行情来源 \(quote.source)"
            } else {
                quoteLine = "，暂无当前行情"
            }
            return "- \(kind) \(item.symbol) \(item.name)（市场 \(item.market.title)\(recommendation)）\(quoteLine)"
        }.joined(separator: "\n")
    }

    private func assetTrendSnapshot(_ portfolio: PortfolioViewModel, precomputedCandles: [AssetTrendCandle]? = nil) -> String {
        let candles: ArraySlice<AssetTrendCandle>
        if let precomputedCandles {
            candles = precomputedCandles.suffix(24)
        } else {
            let recentSamples = Array(portfolio.assetTrend.suffix(6_000))
            candles = PortfolioViewModel.assetTrendCandles(
                from: recentSamples,
                interval: .oneHour,
                includeExtendedHours: portfolio.assetTrendIncludesExtendedHours,
                sessionScope: portfolio.assetTrendSessionScope
            ).suffix(24)
        }
        let sessionScope = portfolio.assetTrendSessionScope.title
        guard !candles.isEmpty else {
            return "暂无\(sessionScope)总资产时K数据。只统计当前持仓市场对应的有效交易日与交易时段；没有采样的时段留空。"
        }
        let lines = candles.map { candle in
            let change = candle.open == 0 ? 0 : (candle.close - candle.open) / candle.open * 100
            return "- \(candle.start.formatted(.dateTime.month().day().hour()))：开 \(portfolio.displayAmount(candle.open))，高 \(portfolio.displayAmount(candle.high))，低 \(portfolio.displayAmount(candle.low))，收 \(portfolio.displayAmount(candle.close))，涨跌 \(portfolio.displayPercent(change))，样本 \(candle.sampleCount)"
        }.joined(separator: "\n")
        return """
        口径：由最近可用的每 5 秒总资产采样按「\(sessionScope)」聚合为 1 小时K；完整原始流水仍在本地容器中，问答上下文只截取近期窗口以保证界面不阻塞。
        \(lines)
        """
    }

    func reply(to question: String, portfolio: PortfolioViewModel) -> String {
        let lowercased = question.lowercased()
        if lowercased.contains("nvda") || question.contains("英伟达") {
            return nvdaExposureSummary(portfolio)
        }
        if question.contains("风险") || question.contains("回撤") || lowercased.contains("risk") {
            return riskSummary(portfolio)
        }
        if question.contains("现金") || lowercased.contains("cash") {
            return cashSummary(portfolio)
        }
        if question.contains("穿透") || lowercased.contains("etf") {
            return exposureSummary(portfolio)
        }
        if question.contains("行情") || question.contains("夜盘") || question.contains("盘前") || question.contains("盘后") || question.contains("周末") || lowercased.contains("perp") || lowercased.contains("quote") {
            return quoteSummary(portfolio)
        }
        return overviewSummary(portfolio)
    }

    private func overviewSummary(_ portfolio: PortfolioViewModel) -> String {
        let best = portfolio.holdings.max { $0.pnlPct < $1.pnlPct }
        let worst = portfolio.holdings.min { $0.pnlPct < $1.pnlPct }
        var lines = [
            "当前总资产为 \(portfolio.displayAmount(portfolio.totalAssets))，浮动盈亏 \(portfolio.displayAmount(portfolio.totalPnl))，收益率 \(portfolio.displayPercent(portfolio.totalPnlPct))。",
            "现金占比 \(portfolio.displayRatio(portfolio.cashWeight))，持仓占比 \(portfolio.displayRatio(portfolio.totalPositionWeight))。"
        ]
        if let best {
            lines.append("组合里相对最强的是 \(best.code)，浮盈率 \(portfolio.displayPercent(best.pnlPct))。")
        }
        if let worst {
            lines.append("相对最弱的是 \(worst.code)，浮盈率 \(portfolio.displayPercent(worst.pnlPct))，适合优先复盘它拖累组合的原因。")
        }
        lines.append("这不是交易建议，只是按当前本地流水和行情做的组合体检。")
        return lines.joined(separator: "\n")
    }

    private func riskSummary(_ portfolio: PortfolioViewModel) -> String {
        let weather = portfolio.marketWeather()
        let topWeights = portfolio.holdings
            .sorted { portfolio.weight(for: $0) > portfolio.weight(for: $1) }
            .prefix(3)
            .map { "\($0.code) \(portfolio.displayRatio(portfolio.weight(for: $0)))" }
            .joined(separator: "、")
        return [
            "当前市场天气为“\(weather.weather)”，三大指数平均变化 \(portfolio.displayPercent(weather.averageChangePct))，最弱指数 \(portfolio.displayPercent(weather.worstChangePct))。",
            topWeights.isEmpty ? "当前没有直接持仓。" : "直接仓位集中在：\(topWeights)。",
            "组合风险主要来自半导体和纳指成长股方向的同向波动，尤其是 SMH、QQQM 和直接持有 NVDA 之间的重叠暴露。",
            "如果后续要降波动，优先观察 ETF 重叠持仓、最大亏损标的和单一主题暴露，而不是只看单日涨跌。券商账户内现金少不等于外部补仓能力不足。"
        ].joined(separator: "\n")
    }

    private func cashSummary(_ portfolio: PortfolioViewModel) -> String {
        let cash = portfolio.cash
        let base = max(1, portfolio.allocationBase)
        let buyPowerText = cash > 0 ? "App 内记录的券商闲置现金为 \(portfolio.displayAmount(cash))。" : "App 内记录的券商闲置现金不为正；这只说明当前券商账户内闲置资金不足，不代表你不能从外部入金。"
        return [
            "当前券商账户内闲置现金为 \(portfolio.displayAmount(cash))，占 App 记录资产约 \(portfolio.displayRatio(cash / base * 100))。",
            buyPowerText,
            "App 会在录入买入前校验账户内现金，主要是为了流水记账准确；真实补仓能力还取决于你是否愿意从其他来源入金。"
        ].joined(separator: "\n")
    }

    private func exposureSummary(_ portfolio: PortfolioViewModel) -> String {
        let rows = combinedETFExposure(portfolio)
            .prefix(6)
            .map { "\($0.symbol) \(portfolio.displayAmount($0.value))" }
            .joined(separator: "、")
        if rows.isEmpty {
            return "当前没有可穿透的 ETF 持仓。直接持仓可以在明细页查看仓位和盈亏。"
        }
        return [
            "按 ETF 当前市值穿透后，前几项底层暴露是：\(rows)。",
            "SMH 与 QQQM 会在 NVDA、MU、AMD、AVGO 等方向产生重叠，因此组合真实科技/半导体暴露高于单看直接持仓。",
            "穿透金额按 ETF 市值乘以成分权重估算，适合看结构，不等同于基金实时全量持仓。"
        ].joined(separator: "\n")
    }

    private func nvdaExposureSummary(_ portfolio: PortfolioViewModel) -> String {
        let direct = portfolio.holdings.first { $0.code == "NVDA" }?.marketValue ?? 0
        let etfValue = portfolio.activeETFExposures.reduce(0) { total, exposure in
            guard let item = exposure.holdings.first(where: { $0.ticker == "NVDA" }) else { return total }
            return total + portfolio.impliedValue(for: item, in: exposure)
        }
        let total = direct + etfValue
        let weight = portfolio.totalAssets == 0 ? 0 : total / portfolio.totalAssets * 100
        return [
            "NVDA 直接市值约 \(portfolio.displayAmount(direct))，ETF 穿透暴露约 \(portfolio.displayAmount(etfValue))。",
            "合计 NVDA 相关暴露约 \(portfolio.displayAmount(total))，占总资产 \(portfolio.displayRatio(weight))。",
            "这里已经把直接持有 NVDA 与 SMH / QQQM 中的 NVDA 权重合并看待。"
        ].joined(separator: "\n")
    }

    private func quoteSummary(_ portfolio: PortfolioViewModel) -> String {
        [
            "当前使用「\(portfolio.quoteDataSourceMode.title)」全局报价模式。\(portfolio.quoteDataSourceMode.detail)。",
            "周五盘后结束至下一次美股夜盘开盘，默认模式优先采用可用的股票 PERP 标记价，其余持仓沿用最近盘后价。周末涨跌以最近交易日的常规收盘价为基准。"
        ].joined(separator: "\n")
    }

    private func combinedETFExposure(_ portfolio: PortfolioViewModel) -> [(symbol: String, value: Double)] {
        var values: [String: Double] = [:]
        for exposure in portfolio.activeETFExposures {
            for item in exposure.holdings {
                values[item.ticker, default: 0] += portfolio.impliedValue(for: item, in: exposure)
            }
        }
        return values.map { ($0.key, $0.value) }.sorted { $0.value > $1.value }
    }
}
