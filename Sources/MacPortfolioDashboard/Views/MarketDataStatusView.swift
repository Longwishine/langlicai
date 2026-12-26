import SwiftUI

@MainActor
struct MarketDataStatusView: View {
    var viewModel: PortfolioViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var observations: [MarketFeed: MarketFeedActivity.Observation] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Self.groups) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(group.title).font(.headline).accessibilityAddTraits(.isHeader)
                            VStack(spacing: 0) {
                                ForEach(group.rows) { row in
                                    if row.id != group.rows.first?.id { Divider() }
                                    statusRow(row)
                                }
                            }
                            .padding(.horizontal, 12)
                            .glassCard()
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 3)
            }
            HStack {
                if let updated = viewModel.lastNewsFetchTime {
                    Text("快讯更新于 \(updated.formatted(.dateTime.month().day().hour().minute()))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(19)
        .frame(width: 540, height: 660)
        .task {
            while !Task.isCancelled {
                observations = await MarketFeedActivity.shared.snapshot()
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("数据状态").font(.title2.bold())
                Spacer()
                Button {
                    Task {
                        async let quotes: Void = viewModel.fetchLatestQuotes(manual: true)
                        async let market: Bool = viewModel.refreshGlobalIndexQuotes(force: true, manual: true)
                        async let news: Void = viewModel.fetchLatestNews()
                        _ = await (quotes, market, news)
                        observations = await MarketFeedActivity.shared.snapshot()
                    }
                } label: {
                    Label("刷新行情", systemImage: "arrow.clockwise")
                }
                .disabled(viewModel.isFetching)
            }
            Toggle("自动刷新", isOn: Binding(
                get: { !viewModel.isQuoteFetchingPaused },
                set: { enabled in
                    if enabled == viewModel.isQuoteFetchingPaused { viewModel.toggleQuoteFetching() }
                }
            ))
            .toggleStyle(.switch)
            Text("关闭后停止自动更新，仍可使用上方按钮手动刷新。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func statusRow(_ row: Row) -> some View {
        let observation = observations[row.id]
        let status = rowStatus(row, observation: observation)
        let time = observation.flatMap { $0.outcome == .data ? $0.sourceTime ?? $0.checkedAt : $0.lastSuccess ?? $0.checkedAt }
        let detail = [row.provider, adoption(row.id), time?.formatted(.dateTime.month().day().hour().minute().second())]
            .compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(row.title).font(.subheadline.weight(.medium))
                Spacer()
                Text(status.title).font(.caption.weight(.medium)).foregroundStyle(status.color)
            }
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rowStatus(
        _ row: Row, observation: MarketFeedActivity.Observation?
    ) -> (title: String, color: Color) {
        switch observation?.outcome {
        case .data: return ("正常", .green)
        case .failed: return ("更新失败", .orange)
        case .empty: return ("暂无有效数据", .secondary)
        case nil: return (row.idle, .secondary)
        }
    }

    private func adoption(_ feed: MarketFeed) -> String? {
        switch feed {
        case .tradeXYZ, .binance, .polymarket, .weekendSpot:
            guard viewModel.quoteDataSourceMode == .automatic else { return "仅盘中" }
            guard viewModel.isWeekendPerpWindow else { return "非当前时段" }
            let stocks = viewModel.holdings.filter { $0.market == .us && $0.shares > 0 }
            if feed == .weekendSpot {
                let count = stocks.filter {
                    viewModel.isWeekendReferenceQuote(viewModel.displayQuote(for: $0.code), for: $0.code)
                }.count
                return "采用 \(count)/\(stocks.count)"
            }
            let provider: WeekendPerpProvider = feed == .tradeXYZ ? .tradeXYZ : feed == .binance ? .binance : .polymarket
            return "采用 \(viewModel.weekendPerpAdoption[provider, default: 0])/\(stocks.count)"
        case .regular:
            let holdings = viewModel.holdings.filter { $0.shares > 0 }
            let priced = holdings.filter { viewModel.displayQuote(for: $0.code) != nil }.count
            return "\(priced)/\(holdings.count) 只持仓有报价"
        case .indices:
            return "\(viewModel.globalIndexQuotes.count) 个指数"
        case .region:
            switch viewModel.marketNetworkRegion {
            case .country(let code): return "区域 \(code)"
            case .domesticSourcesOnly: return "境外探测无响应"
            case .unknown, nil: return nil
            }
        default: return nil
        }
    }

    private struct Row: Identifiable {
        let id: MarketFeed
        let title: String
        let provider: String
        var idle: String = "待请求"
    }

    private struct Group: Identifiable {
        let title: String
        let rows: [Row]
        var id: String { title }
    }

    private static let groups: [Group] = [
        Group(title: "核心行情", rows: [
            Row(id: .regular, title: "持仓与自选报价", provider: "腾讯"),
            Row(id: .chart, title: "盘中分时", provider: "腾讯", idle: "按需"),
            Row(id: .baiduMinutes, title: "美股分时补盲", provider: "百度", idle: "缺价或平盘触发"),
            Row(id: .kline, title: "个股 K 线", provider: "腾讯", idle: "按需"),
            Row(id: .search, title: "自选搜索联想", provider: "腾讯 Smartbox", idle: "按需")
        ]),
        Group(title: "美股盘前、盘后与夜盘", rows: [
            Row(id: .baiduPremarket, title: "盘前 · 百度", provider: "首选"),
            Row(id: .eastmoneyPremarket, title: "盘前 · 东方财富", provider: "快照备用", idle: "待命"),
            Row(id: .baiduPostmarket, title: "盘后 · 百度", provider: "首选"),
            Row(id: .eastmoneyPostmarket, title: "盘后 · 东方财富", provider: "快照备用", idle: "待命"),
            Row(id: .baiduOvernight, title: "夜盘 · 百度", provider: "首选"),
            Row(id: .eastmoneyOvernight, title: "夜盘 · 东方财富", provider: "快照备用", idle: "待命"),
            Row(id: .boats, title: "夜盘 · TradingView BOATS", provider: "真实成交补价", idle: "按需")
        ]),
        Group(title: "休市与周末", rows: [
            Row(id: .tradeXYZ, title: "Trade.xyz", provider: "首选"),
            Row(id: .binance, title: "Binance TradFi", provider: "备用", idle: "待命"),
            Row(id: .polymarket, title: "Polymarket", provider: "兜底", idle: "待命"),
            Row(id: .weekendSpot, title: "盘后收盘参考", provider: "腾讯自选股", idle: "按需")
        ]),
        Group(title: "市场、汇率与热力图", rows: [
            Row(id: .indices, title: "全球指数", provider: "腾讯"),
            Row(id: .indexChart, title: "指数分时", provider: "腾讯 / Yahoo Finance", idle: "按需"),
            Row(id: .fx, title: "美元及港币汇率", provider: "腾讯"),
            Row(id: .map, title: "热力图行情", provider: "腾讯", idle: "按需"),
            Row(id: .mapMinutes, title: "热力图 5 分钟", provider: "腾讯 / 百度", idle: "按需"),
            Row(id: .mapDaily, title: "热力图区间涨跌", provider: "腾讯前复权", idle: "按需"),
            Row(id: .finviz, title: "个股异动解读", provider: "Finviz", idle: "按需")
        ]),
        Group(title: "快讯、外媒与社区", rows: [
            Row(id: .wallstreet, title: "华尔街见闻", provider: "快讯"),
            Row(id: .jin10, title: "金十数据", provider: "快讯"),
            Row(id: .cls, title: "财联社", provider: "快讯"),
            Row(id: .ths, title: "同花顺", provider: "快讯"),
            Row(id: .tencentNews, title: "腾讯自选股", provider: "关注个股", idle: "按持仓"),
            Row(id: .press, title: "外媒聚合", provider: "31 家媒体", idle: "按需"),
            Row(id: .forum, title: "东方财富股吧", provider: "持仓讨论", idle: "按持仓")
        ]),
        Group(title: "内置服务", rows: [
            Row(id: .translator, title: "外媒标题翻译", provider: "有道 / Google", idle: "按需"),
            Row(id: .region, title: "网络地区检测", provider: "Cloudflare / country.is", idle: "启动检测")
        ])
    ]
}
