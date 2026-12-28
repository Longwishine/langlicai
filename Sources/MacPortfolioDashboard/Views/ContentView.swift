import Charts
import AppKit
import SwiftUI

struct ContentView: View {
    @State private var viewModel = PortfolioViewModel()
    @State private var showsSplash = true
    @State private var networkNotice: String?
    @State private var showsVersionHighlights = false
    @State private var checkUpdateAfterHighlights = false
    @State private var heatmapPresentation = HeatmapPresentation()
    @State private var pendingNewsSymbol: String?
    @State private var pendingTradeSymbol: String?
    @AppStorage(DashboardAppearanceMode.preferenceKey) private var appearance = DashboardAppearanceMode.system
    @SceneStorage("selectedDashboardSection") private var selectedSection = DashboardSection.overview
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            NavigationSplitView(columnVisibility: $heatmapPresentation.columns) {
                SidebarView(selection: stableSectionSelection, viewModel: viewModel)
            } detail: {
                DashboardDetailView(
                    section: selectedSection,
                    viewModel: viewModel,
                    pendingNewsSymbol: $pendingNewsSymbol,
                    pendingTradeSymbol: $pendingTradeSymbol,
                    onNavigate: { section, symbol in
                        if section == .news { pendingNewsSymbol = symbol }
                        if section == .data { pendingTradeSymbol = symbol }
                        selectedSection = section
                    }
                )
            }
            .navigationSplitViewStyle(.balanced)
            .environment(heatmapPresentation)
            .toolbar(heatmapPresentation.expanded ? .hidden : .automatic, for: .windowToolbar)
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) {
                heatmapPresentation.windowWillExit($0.object as? NSWindow)
            }
            .onChange(of: selectedSection) {
                if selectedSection != .heatmap { heatmapPresentation.restore() }
            }
            .tint(DashboardPalette(colorScheme: appearance.colorScheme ?? colorScheme).accent)
            .task {
                await viewModel.autoRefreshLoop()
            }
            .task {
                await viewModel.newsRefreshLoop()
            }
            .toolbar {
                if selectedSection != .heatmap {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Picker("货币", selection: Binding(
                            get: { viewModel.currency },
                            set: { viewModel.currency = $0 }
                        )) {
                            ForEach(Currency.allCases) { currency in
                                Text(currency.rawValue).tag(currency)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 128)

                        Button {
                            Task { await viewModel.fetchLatestQuotes() }
                        } label: {
                            Label("刷新", systemImage: "arrow.clockwise")
                        }
                        .help("刷新持仓行情")
                        .disabled(viewModel.isQuoteFetchingPaused)
                    }
                }
            }

            if showsSplash {
                SplashCover()
                    .transition(.opacity.combined(with: .scale(scale: 1.02)))
            }
        }
        .overlay(alignment: .top) {
            if let networkNotice {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "network").foregroundStyle(.cyan)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("网络与行情").font(.subheadline.weight(.semibold))
                        Text(networkNotice).font(.caption).foregroundStyle(.secondary)
                    }
                    Button { self.networkNotice = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("关闭网络提示")
                }
                .padding(12)
                .glassCard()
                .frame(maxWidth: 470)
                .padding(14)
            }
        }
        .preferredColorScheme(appearance.colorScheme)
        .task {
            guard !viewModel.isQuoteFetchingPaused,
                  let region = await ColdStartMarketNetworkProbe.shared.runOnce() else { return }
            let switched = viewModel.applyColdStartNetworkRegion(region)
            guard region.prefersRegularQuotes else { return }
            if switched {
                networkNotice = "当前网络优先使用国内行情，已切换为「只看盘中」。可在「数据」切回高级行情。"
            } else {
                networkNotice = "当前网络已使用「只看盘中」。部分外媒和非盘中数据可能暂时无法更新。"
            }
            try? await Task.sleep(for: .seconds(6))
            networkNotice = nil
        }
        .task {
            try? await Task.sleep(for: .milliseconds(1150))
            withAnimation(.easeInOut(duration: 0.42)) {
                showsSplash = false
            }
        }
        .task(id: showsSplash || viewModel.shouldAskCustomerName) {
            guard !showsSplash, !viewModel.shouldAskCustomerName, MacVersionHighlights.claimLaunchPresentation() else { return }
            checkUpdateAfterHighlights = true
            showsVersionHighlights = true
        }
        .onReceive(NotificationCenter.default.publisher(for: MacVersionHighlights.openNotification)) { _ in
            guard !viewModel.shouldAskCustomerName else { return }
            showsVersionHighlights = true
        }
        .sheet(isPresented: $showsVersionHighlights, onDismiss: {
            guard checkUpdateAfterHighlights else { return }
            checkUpdateAfterHighlights = false
            Task { await AppUpdateService.shared.checkAndPresent(automatic: true) }
        }) {
            MacVersionHighlights()
        }
        .onAppear {
            PortfolioStatusBarController.shared.start(viewModel: viewModel)
        }
        .sheet(isPresented: Binding(
            get: { viewModel.shouldAskCustomerName },
            set: { viewModel.shouldAskCustomerName = $0 }
        )) {
            CustomerNameSheet(viewModel: viewModel)
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            Task {
                await viewModel.refreshAfterSystemWake()
            }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
            viewModel.noteAppBecameInactive()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                Task { await viewModel.refreshAfterSystemWake() }
            case .inactive, .background:
                viewModel.noteAppBecameInactive()
            @unknown default:
                break
            }
        }
    }

    private var stableSectionSelection: Binding<DashboardSection> {
        Binding(
            get: { selectedSection },
            set: { nextSection in
                if nextSection == .analysis {
                    viewModel.ensureTodayAnalysisConversation()
                }
                selectedSection = nextSection
            }
        )
    }
}

private struct CustomerNameSheet: View {
    var viewModel: PortfolioViewModel
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            CardTitle(systemName: "person.text.rectangle", title: "称呼设置", subtitle: "您希望我们怎么称呼你")

            TextField("user", text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(width: 280)

            HStack {
                Spacer()
                Button("保存") {
                    viewModel.updateCustomerName(name)
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 360)
        .onAppear {
            name = viewModel.customerName == "user" ? "" : viewModel.customerName
        }
    }
}

enum DashboardSection: String, CaseIterable, Identifiable {
    case overview
    case detail
    case market
    case global
    case heatmap
    case news
    case analysis
    case data

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "总览"
        case .detail: return "明细"
        case .market: return "市场"
        case .global: return "环球"
        case .heatmap: return "热力图"
        case .news: return "新闻"
        case .analysis: return "分析"
        case .data: return "数据"
        }
    }

    var subtitle: String {
        switch self {
        case .overview: return "资产、问候、趋势"
        case .detail: return "持仓与 ETF 穿透"
        case .market: return "指数和市场天气"
        case .global: return "全球指数热力"
        case .heatmap: return "美股行业与个股"
        case .news: return "美股要闻"
        case .analysis: return "我的理财师Bot"
        case .data: return "交易、价格、同步日志"
        }
    }

    var systemName: String {
        switch self {
        case .overview: return "wallet.pass"
        case .detail: return "chart.pie"
        case .market: return "cloud.sun"
        case .global: return "globe.asia.australia"
        case .heatmap: return "square.grid.3x3.topleft.filled"
        case .news: return "newspaper"
        case .analysis: return "message.badge.waveform"
        case .data: return "arrow.triangle.2.circlepath"
        }
    }
}

struct SidebarView: View {
    @Binding var selection: DashboardSection
    var viewModel: PortfolioViewModel

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                Section {
                    ForEach(DashboardSection.allCases) { section in
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(section.title)
                                Text(section.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: section.systemName)
                                .foregroundStyle(.cyan)
                        }
                        .tag(section)
                    }
                } header: {
                    Text("浪理财")
                }
            }
            .listStyle(.sidebar)

            Divider()

            SidebarAccountFooter(viewModel: viewModel)
        }
        .navigationTitle("浪理财")
        .frame(minWidth: 240)
    }
}

private struct SidebarAccountFooter: View {
    var viewModel: PortfolioViewModel

    var body: some View {
        let performance = viewModel.sessionPerformance()
        let valuation = viewModel.overviewValuation
        let profit = valuation.isComplete ? viewModel.displayRawAmount(valuation.pnl) : "—"
        let rate = valuation.pnlPercent.map { " \(viewModel.displayPercent($0))" } ?? ""
        VStack(alignment: .leading, spacing: 6) {
            Text("股市账户总资产")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(valuation.isComplete ? viewModel.displayRawAmount(valuation.total) : "—")
                .font(.title2.monospacedDigit().weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            Text(viewModel.overviewValuationStatus(valuation))
                .help(viewModel.quoteValuationDetail)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(performance.hasData
                 ? "\(viewModel.displayAmount(performance.amount)) \(viewModel.displayPercent(performance.percent)) \(viewModel.todayPnlTitle)"
                 : "\(viewModel.todayPnlTitle) · \(performance.missingExchangeRate ? "汇率待更新" : "等待行情")")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(performance.hasData ? movementColor(performance.amount, scheme: viewModel.marketColorScheme) : .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Text("\(profit)\(rate) 浮动盈亏")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(valuation.isComplete ? movementColor(valuation.pnl, scheme: viewModel.marketColorScheme) : .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .background(.ultraThinMaterial)
    }
}

struct DashboardDetailView: View {
    let section: DashboardSection
    var viewModel: PortfolioViewModel
    @Binding var pendingNewsSymbol: String?
    @Binding var pendingTradeSymbol: String?
    var onNavigate: (DashboardSection, String?) -> Void

    var body: some View {
        Group {
            switch section {
            case .overview:
                OverviewDashboardView(
                    viewModel: viewModel,
                    onRecordTrade: { onNavigate(.data, $0) },
                    onRelatedNews: { onNavigate(.news, $0) },
                    onOpenHeatmap: { onNavigate(.heatmap, nil) }
                )
            case .detail:
                DetailDashboardView(viewModel: viewModel)
            case .market:
                MarketDashboardView(viewModel: viewModel)
            case .global:
                GlobalDashboardView(viewModel: viewModel)
            case .heatmap:
                MarketHeatmapView(portfolio: viewModel)
            case .news:
                NewsDashboardView(
                    viewModel: viewModel,
                    pendingNewsSymbol: $pendingNewsSymbol,
                    onRecordTrade: { onNavigate(.data, $0) },
                    onOpenHeatmap: { onNavigate(.heatmap, nil) }
                )
            case .analysis:
                AnalysisDashboardView(viewModel: viewModel)
            case .data:
                DataDashboardView(
                    viewModel: viewModel,
                    initialTradeSymbol: pendingTradeSymbol,
                    onInitialTradeSymbolConsumed: { pendingTradeSymbol = nil }
                )
            }
        }
        .id(section)
    }
}

enum DashboardVisualFixtureRoute: String, CaseIterable {
    case overview, detail, market, global, heatmap, news, analysis, data
}

/// Stable page fixtures rendered by the cloud macOS workflow. Kept beside the
/// private page views so screenshots exercise the production screen composition.
struct DashboardVisualFixtureView: View {
    let route: DashboardVisualFixtureRoute
    let viewModel: PortfolioViewModel
    let size: CGSize
    @State private var section: DashboardSection
    @State private var heatmapPresentation = HeatmapPresentation()

    init(route: DashboardVisualFixtureRoute, viewModel: PortfolioViewModel, size: CGSize = CGSize(width: 1280, height: 900)) {
        self.route = route
        self.viewModel = viewModel
        self.size = size
        _section = State(initialValue: DashboardSection(rawValue: route.rawValue) ?? .overview)
    }

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(selection: $section, viewModel: viewModel)
                .frame(width: 250, height: size.height)
            Rectangle()
                .fill(DashboardPalette(colorScheme: colorScheme).stroke)
                .frame(width: 1)
            Group {
                if section == .global {
                    GlobalDashboardView(viewModel: viewModel, initialQuotes: Self.globalQuotes)
                } else {
                    DashboardDetailView(
                        section: section,
                        viewModel: viewModel,
                        pendingNewsSymbol: .constant(nil),
                        pendingTradeSymbol: .constant(nil),
                        onNavigate: { _, _ in }
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .environment(heatmapPresentation)
        .background(SpaceBackground())
        .frame(width: size.width, height: size.height)
    }

    @Environment(\.colorScheme) private var colorScheme

    private static let globalQuotes: [GlobalIndexQuote] = [
        .init(region: "美洲", country: "美国", name: "标普 500", quoteCode: "SPX", location: "纽约", latitude: 40.7, longitude: -74.0, price: 7_430.93, change: 52.31, changePct: 0.71, updatedAt: "16:00", source: "腾讯环球指数", marketState: "close"),
        .init(region: "美洲", country: "美国", name: "纳斯达克", quoteCode: "IXIC", location: "纽约", latitude: 40.7, longitude: -74.0, price: 25_187.15, change: 158.10, changePct: 0.63, updatedAt: "16:00", source: "腾讯环球指数", marketState: "close"),
        .init(region: "亚洲", country: "中国香港", name: "恒生科技指数", quoteCode: "HSTECH", location: "香港", latitude: 22.3, longitude: 114.2, price: 3_527.98, change: -76.28, changePct: -2.12, updatedAt: "16:10", source: "腾讯环球指数", marketState: "close"),
        .init(region: "亚洲", country: "中国", name: "上证指数", quoteCode: "000001.SH", location: "上海", latitude: 31.2, longitude: 121.5, price: 3_552.92, change: -4.98, changePct: -0.14, updatedAt: "15:00", source: "腾讯环球指数", marketState: "close"),
        .init(region: "亚洲", country: "日本", name: "日经 225", quoteCode: "N225", location: "东京", latitude: 35.7, longitude: 139.7, price: 59_881.78, change: -361.29, changePct: -0.60, updatedAt: "15:30", source: "腾讯环球指数", marketState: "close")
    ]
}

private struct OverviewDashboardView: View {
    var viewModel: PortfolioViewModel
    var onRecordTrade: (String) -> Void
    var onRelatedNews: (String) -> Void
    var onOpenHeatmap: () -> Void
    @AppStorage("portfolioTrendBasis") private var trendBasis = PortfolioTrendSelector.Basis.current

    var body: some View {
        NavigationStack {
            ZStack {
                SpaceBackground()

                ScrollView {
                    VStack(spacing: 16) {
                        WelcomeTokenCard(viewModel: viewModel)
                        GreetingCard(viewModel: viewModel)
                        HeaderView(viewModel: viewModel)
                            .padding(.horizontal, 16)
                        Group {
                            if trendBasis == .current {
                                PortfolioWeightedTrendView(viewModel: viewModel, basis: $trendBasis)
                            } else {
                                TrendCard(viewModel: viewModel, basis: $trendBasis)
                            }
                        }
                        .padding(.horizontal, 16)
                        TencentSymbolSearchCard(
                            viewModel: viewModel,
                            tickerActions: TickerDetailActions(
                                recordTrade: onRecordTrade,
                                relatedNews: onRelatedNews,
                                openHeatmap: { _ in onOpenHeatmap() }
                            )
                        )
                    }
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                }
                .refreshable {
                    await viewModel.fetchLatestQuotes()
                }
            }
            .navigationTitle("浪理财")
            .portfolioNavigationChrome()
        }
    }
}

private struct DetailDashboardView: View {
    var viewModel: PortfolioViewModel
    @State private var chartProgress = 0.02
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            ZStack {
                SpaceBackground()

                ScrollView {
                    VStack(spacing: 16) {
                        PieChartCard(
                            title: "总资产穿透视图",
                            subtitle: "现金 / ETF / 个股",
                            slices: allocationSlices,
                            progress: chartProgress,
                            showsAllSlices: true
                        )

                        HoldingsWeatherCard(viewModel: viewModel)

                        HoldingsCard(viewModel: viewModel)

                        PenetratedHoldingSummaryCard(viewModel: viewModel)

                        ForEach(nonChinaETFExposures) { exposure in
                            exposureSection(exposure)
                        }

                        ForEach(chinaETFExposures) { exposure in
                            exposureSection(exposure)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                }
                .refreshable {
                    await viewModel.fetchLatestQuotes()
                }
            }
            .navigationTitle("明细")
            .portfolioNavigationChrome()
        }
        .onAppear {
            guard !reduceMotion else {
                chartProgress = 1
                return
            }
            chartProgress = 0.02
            withAnimation(.easeOut(duration: 1.1)) {
                chartProgress = 1.0
            }
        }
    }

    private var allocationSlices: [PieSlice] {
        let valuation = viewModel.overviewValuation
        guard valuation.isComplete else { return [] }
        var slices = viewModel.holdingsByPositionSize.compactMap { holding -> PieSlice? in
            guard let weight = valuation.positionWeight(for: holding.code) else { return nil }
            let title = viewModel.detailTitle(for: holding.code, fallbackName: holding.name)
            return PieSlice(
                id: .security(holding.code),
                label: title == holding.code ? title : "\(title) · \(holding.code)",
                value: weight,
                tint: portfolioTint(for: holding.code, sector: holding.sector)
            )
        }
        if let cashWeight = valuation.cashWeight, cashWeight > 0 {
            slices.append(PieSlice(id: .cash, label: "可用现金", value: cashWeight, tint: .gray))
        }
        return slices
    }

    private func exposureSlices(_ exposure: ETFExposure) -> [PieSlice] {
        let visibleHoldings = exposure.holdings
            .filter { $0.weight.isFinite && $0.weight > 0 }
            .prefix(10)
        var slices = visibleHoldings.map {
            PieSlice(
                id: .security($0.ticker),
                label: viewModel.detailTitle(for: $0.ticker, fallbackName: $0.name),
                value: $0.weight,
                tint: portfolioTint(for: $0.ticker, sector: $0.sector)
            )
        }
        let disclosed = visibleHoldings.reduce(0) { $0 + $1.weight }
        if let stockAllocation = exposure.stockAllocationPct, stockAllocation.isFinite {
            let normalizedStock = min(100, max(0, stockAllocation))
            let otherStock = max(0, normalizedStock - disclosed)
            let nonStock = max(0, 100 - normalizedStock)
            if otherStock > 0.005 {
                slices.append(PieSlice(id: .otherStock, label: "其余股票", value: otherStock, tint: .gray))
            }
            if nonStock > 0.005 {
                slices.append(PieSlice(id: .nonStock, label: "非股票资产", value: nonStock, tint: .brown))
            }
        } else {
            let other = max(0, 100 - disclosed)
            if other > 0.005 {
                slices.append(PieSlice(id: .other, label: "其他", value: other, tint: .gray))
            }
        }
        return slices
    }

    private func exposureSubtitle(_ exposure: ETFExposure) -> String {
        var parts = [exposure.name]
        if let reportDate = exposure.reportDate, !reportDate.isEmpty {
            parts.append("报告期 \(reportDate)")
        }
        if let disclosed = exposure.disclosedStockPct,
           let stock = exposure.stockAllocationPct {
            parts.append("已披露 \(disclosed.formatted(.number.precision(.fractionLength(2))))% / 股票资产 \(stock.formatted(.number.precision(.fractionLength(2))))%")
        }
        if exposure.source != "本地 ETF 资料" {
            parts.append("定期披露，非实时成分")
        }
        return parts.joined(separator: " · ")
    }

    private var nonChinaETFExposures: [ETFExposure] {
        viewModel.activeETFExposures.filter { TradingMarket.inferred(from: $0.code) != .chinaA }
    }

    private var chinaETFExposures: [ETFExposure] {
        viewModel.activeETFExposures.filter { TradingMarket.inferred(from: $0.code) == .chinaA }
    }

    @ViewBuilder
    private func exposureSection(_ exposure: ETFExposure) -> some View {
        PieChartCard(
            title: "\(viewModel.detailTitle(for: exposure.code, fallbackName: exposure.name)) 持仓组成",
            subtitle: exposureSubtitle(exposure),
            slices: exposureSlices(exposure),
            progress: chartProgress
        )

        ETFHoldingList(exposure: exposure, viewModel: viewModel)
    }
}

private struct MarketDashboardView: View {
    var viewModel: PortfolioViewModel

    var body: some View {
        NavigationStack {
            ZStack {
                SpaceBackground()

                ScrollView {
                    VStack(spacing: 16) {
                        MarketWeatherCard(viewModel: viewModel)
                        IndexCard(viewModel: viewModel)

                        VStack(alignment: .leading, spacing: 14) {
                            CardTitle(systemName: "point.3.connected.trianglepath.dotted", title: "ETF 持仓穿透", subtitle: "按 ETF 当前市值反算个股金额")
                            ForEach(viewModel.activeETFExposures) { exposure in
                                ETFHoldingList(exposure: exposure, viewModel: viewModel)
                            }
                        }
                        .padding(16)
                        .glassCard()
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                }
                .refreshable {
                    await viewModel.fetchLatestQuotes()
                    await viewModel.refreshGlobalIndexQuotes(force: true)
                }
            }
            .navigationTitle("市场")
            .portfolioNavigationChrome()
        }
        .task {
            await viewModel.refreshGlobalIndexQuotes()
        }
    }
}

private struct GlobalDashboardView: View {
    var viewModel: PortfolioViewModel
    @State private var quotes: [GlobalIndexQuote] = []
    @State private var selectedQuoteCode: String?
    @State private var selectedRegion = "全部"
    @State private var isLoading = false
    @State private var isExportingSnapshot = false
    @State private var showsSnapshotCopyConfirmation = false
    @State private var snapshotExportFeedback: GlobalSnapshotExportFeedback?
    @State private var lastRefresh: Date?
    @State private var loadedCache = false
    @State private var favoriteQuoteCodes: Set<String> = []
    @State private var detailedIndex: GlobalIndexQuote?
    @AppStorage("marketIndexWatchlistCompact") private var indexWatchlistCompact = true
    @AppStorage("global.weather.basis.v1") private var globalWeatherBasisRaw = GlobalWeatherBasis.tradingDay.rawValue
    private let favoritesKey = "global.index.favoriteQuoteCodes.v1"
    private let regions = ["全部", "美洲", "欧洲", "亚洲", "大洋洲", "表现"]
    private let globalIndexTileColumns = [GridItem(.adaptive(minimum: 200), spacing: 12)]

    init(viewModel: PortfolioViewModel, initialQuotes: [GlobalIndexQuote] = []) {
        self.viewModel = viewModel
        _quotes = State(initialValue: initialQuotes)
    }

    private var displayedQuotes: [GlobalIndexQuote] {
        let basisQuotes = globalWeatherBasis.visibleQuotes(from: quotes)
        let baseQuotes: [GlobalIndexQuote]
        if selectedRegion == "表现" {
            return basisQuotes.sorted { lhs, rhs in
                if lhs.changePct == rhs.changePct {
                    return lhs.name < rhs.name
                }
                return lhs.changePct > rhs.changePct
            }
        }
        baseQuotes = selectedRegion == "全部" ? basisQuotes : basisQuotes.filter { $0.region == selectedRegion }
        return prioritizedQuotes(baseQuotes)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                SpaceBackground()

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(alignment: .center) {
                            CardTitle(systemName: "globe.asia.australia", title: "环球市场GlobeView", subtitle: subtitle)
                            Spacer(minLength: 16)
                            if isLoading {
                                ProgressView()
                                    .controlSize(.small)
                                    .padding(.trailing, 10)
                            }
                            if let globalWeather {
                                Button(action: toggleGlobalWeatherBasis) {
                                    GlobalWeatherHeaderView(
                                        weather: globalWeather,
                                        basis: globalWeatherBasis,
                                        colorScheme: viewModel.marketColorScheme
                                    )
                                }
                                .buttonStyle(GlobalWeatherCapsuleButtonStyle())
                                .help("当前为\(globalWeatherBasis.title)天气；点击切换到\(globalWeatherBasis.nextTitle)天气")
                                .accessibilityHint("点击切换到\(globalWeatherBasis.nextTitle)天气")
                            }
                        }
                        .padding(16)
                        .glassCard()

                        if let snapshotExportFeedback {
                            GlobalSnapshotExportFeedbackBanner(
                                feedback: snapshotExportFeedback,
                                onDismiss: {
                                    self.snapshotExportFeedback = nil
                                }
                            )
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }

                        Picker("", selection: $selectedRegion) {
                            ForEach(regions, id: \.self) { region in
                                Text(region).tag(region)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .onChange(of: selectedRegion) { _, _ in
                            selectedQuoteCode = nil
                            snapshotExportFeedback = nil
                        }

                        GlobalMapCard(
                            quotes: displayedQuotes,
                            selectedRegion: selectedRegion,
                            selectedQuoteCode: $selectedQuoteCode,
                            weatherBasis: globalWeatherBasis,
                            colorScheme: viewModel.marketColorScheme,
                            onToggleWeatherBasis: toggleGlobalWeatherBasis,
                            isExportingSnapshot: isExportingSnapshot,
                            canExportSnapshot: !displayedQuotes.isEmpty,
                            onExportSnapshot: exportSnapshot,
                            showsCopyConfirmation: $showsSnapshotCopyConfirmation
                        )

                        indexWatchlist
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                }
                .refreshable {
                    await refresh()
                }
            }
            .navigationTitle("环球")
            .portfolioNavigationChrome()
        }
        .onAppear {
            loadFavoriteQuoteCodes()
            loadCachedQuotesIfNeeded()
        }
        .task {
            loadCachedQuotesIfNeeded()
            await refreshLoop()
        }
        .sheet(item: $detailedIndex) { quote in
            let latest = quotes.first { $0.quoteCode == quote.quoteCode } ?? quote
            IndexWatchlistChart(quote: latest, color: globalMovementColor(latest, scheme: viewModel.marketColorScheme),
                                paused: viewModel.isQuoteFetchingPaused, colorScheme: viewModel.marketColorScheme)
        }
    }

    private var indexWatchlist: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Label("MarketIndex Watchlist", systemImage: "chart.line.uptrend.xyaxis").font(.headline.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { indexWatchlistCompact.toggle() } label: {
                    Image(systemName: indexWatchlistCompact ? "rectangle.grid.1x2" : "list.bullet")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(indexWatchlistCompact ? "切换指数详情卡片" : "切换指数紧凑表格")
            }
            if indexWatchlistCompact {
                HStack {
                    Text("指数")
                    Spacer()
                    Text("分时走势")
                    Spacer()
                    Text("点位 / 涨跌")
                }
                .font(.caption).foregroundStyle(.secondary)
                LazyVStack(spacing: 0) {
                    ForEach(displayedQuotes) { quote in compactIndexRow(quote) }
                }
            } else {
                LazyVGrid(columns: globalIndexTileColumns, spacing: 12) {
                    ForEach(displayedQuotes) { quote in
                        GlobalIndexTile(quote: quote, colorScheme: viewModel.marketColorScheme,
                                        paused: viewModel.isQuoteFetchingPaused,
                                        isFavorite: favoriteQuoteCodes.contains(quote.quoteCode),
                                        onToggleFavorite: { toggleFavorite(quote) })
                            .onTapGesture { openIndex(quote) }
                            .accessibilityAction(named: Text("查看指数分时")) { openIndex(quote) }
                    }
                }
            }
        }
        .padding(16)
        .glassCard()
    }

    private func compactIndexRow(_ quote: GlobalIndexQuote) -> some View {
        let favorited = favoriteQuoteCodes.contains(quote.quoteCode)
        let color = globalMovementColor(quote, scheme: viewModel.marketColorScheme)
        return HStack(spacing: 8) {
            Button { toggleFavorite(quote) } label: {
                Image(systemName: favorited ? "star.fill" : "star").foregroundStyle(favorited ? Color.accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(favorited ? "取消星标\(quote.name)" : "星标\(quote.name)")
            Button { openIndex(quote) } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(quote.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(quote.country).font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(minWidth: 109, alignment: .leading)
                    Spacer(minLength: 4)
                    IndexWatchlistSparkline(code: quote.quoteCode, color: color, paused: viewModel.isQuoteFetchingPaused)
                        .frame(minWidth: 45, idealWidth: 120, maxWidth: 180)
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(formatNumber(quote.price)).font(.subheadline.monospacedDigit().weight(.semibold))
                        Text(formatPercent(quote.changePct))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(color)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(color.opacity(0.12), in: Capsule())
                    }
                    .frame(minWidth: 100, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 7)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func openIndex(_ quote: GlobalIndexQuote) {
        selectedQuoteCode = quote.quoteCode
        detailedIndex = quote
    }

    private var subtitle: String {
        if isLoading, quotes.isEmpty {
            return "正在获取全球主要市场指数…"
        }
        guard !quotes.isEmpty else {
            return "暂无可用指数数据 · 下拉或稍后重试"
        }
        let countText = globalWeatherBasis == .realtime
            ? "\(displayedQuotes.count) 个交易中指数"
            : "\(displayedQuotes.count) 个全球指数"
        guard let lastRefresh else { return "\(countText) · 等待刷新" }
        return "\(countText) · 最近成功 \(timeFormatter.string(from: lastRefresh))"
    }

    private var globalWeather: GlobalRegionWeather? {
        guard !quotes.isEmpty else { return nil }
        return GlobalRegionWeather(
            region: "全部",
            quotes: quotes.filter { globalWeatherBasis.includes(marketState: $0.marketState) },
            allowsEmpty: true
        )
    }

    private var globalWeatherBasis: GlobalWeatherBasis {
        GlobalWeatherBasis(rawValue: globalWeatherBasisRaw) ?? .tradingDay
    }

    private func toggleGlobalWeatherBasis() {
        let nextBasis: GlobalWeatherBasis = globalWeatherBasis == .realtime ? .tradingDay : .realtime
        globalWeatherBasisRaw = nextBasis.rawValue
        snapshotExportFeedback = nil
        if let selectedQuoteCode,
           !nextBasis.visibleQuotes(from: quotes).contains(where: { $0.quoteCode == selectedQuoteCode }) {
            self.selectedQuoteCode = nil
        }
    }

    private func refreshLoop() async {
        await refresh()
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(30))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await refresh()
        }
    }

    @MainActor
    private func refresh() async {
        guard !isLoading, !viewModel.isQuoteFetchingPaused else { return }
        isLoading = true
        defer { isLoading = false }
        guard await viewModel.refreshGlobalIndexQuotes(force: true) else { return }

        let latest = viewModel.globalIndexQuotes
        guard !latest.isEmpty else { return }
        let refreshedAt = Date()
        if latest != quotes {
            quotes = latest
            cache(quotes: latest, date: refreshedAt)
        }
        lastRefresh = refreshedAt
    }

    @MainActor
    private func loadCachedQuotesIfNeeded() {
        guard !loadedCache, quotes.isEmpty else { return }
        loadedCache = true
        guard let cachedSnapshot = PortfolioViewModel.loadCachedGlobalIndexSnapshot() else { return }
        quotes = cachedSnapshot.quotes
        lastRefresh = cachedSnapshot.date
        viewModel.updateGlobalIndexSnapshot(cachedSnapshot.quotes, refreshedAt: lastRefresh ?? Date())
    }

    private func cache(quotes: [GlobalIndexQuote], date: Date) {
        PortfolioViewModel.saveCachedGlobalIndexSnapshot(quotes, date: date)
    }

    private func prioritizedQuotes(_ baseQuotes: [GlobalIndexQuote]) -> [GlobalIndexQuote] {
        let favorites = GlobalIndexQuote.ordered(baseQuotes.filter { favoriteQuoteCodes.contains($0.quoteCode) })
        let regular = baseQuotes.filter { !favoriteQuoteCodes.contains($0.quoteCode) }
        return favorites + regular
    }

    private func toggleFavorite(_ quote: GlobalIndexQuote) {
        if favoriteQuoteCodes.contains(quote.quoteCode) {
            favoriteQuoteCodes.remove(quote.quoteCode)
        } else {
            favoriteQuoteCodes.insert(quote.quoteCode)
        }
        UserDefaults.standard.set(Array(favoriteQuoteCodes).sorted(), forKey: favoritesKey)
        snapshotExportFeedback = nil
    }

    private func loadFavoriteQuoteCodes() {
        favoriteQuoteCodes = Set(UserDefaults.standard.stringArray(forKey: favoritesKey) ?? [])
    }

    private func exportSnapshot() {
        let payload = GlobalMarketSnapshotPayload(
            allQuotes: quotes,
            displayedQuotes: displayedQuotes,
            selectedRegion: selectedRegion,
            weatherBasis: globalWeatherBasis,
            favoriteQuoteCodes: favoriteQuoteCodes,
            colorScheme: viewModel.marketColorScheme,
            lastRefresh: lastRefresh,
            generatedAt: Date()
        )

        isExportingSnapshot = true
        snapshotExportFeedback = nil

        Task { @MainActor in
            await Task.yield()
            do {
                try ShareClipboard.copyPNG(GlobalMarketSnapshotExporter.pngData(for: payload))
                withAnimation(.easeOut(duration: 0.18)) {
                    snapshotExportFeedback = .success
                    isExportingSnapshot = false
                    showsSnapshotCopyConfirmation = true
                }
            } catch {
                withAnimation(.easeOut(duration: 0.18)) {
                    snapshotExportFeedback = .failure(error.localizedDescription)
                    isExportingSnapshot = false
                }
            }
        }
    }

    private var timeFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }
}

private enum GlobalSnapshotExportFeedback {
    case success
    case failure(String)
}

private struct GlobalSnapshotExportFeedbackBanner: View {
    let feedback: GlobalSnapshotExportFeedback
    let onDismiss: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(tint)

            Text(message)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)

            Spacer(minLength: 12)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            tint.opacity(colorScheme == .dark ? 0.09 : 0.07),
            in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(tint.opacity(0.24), lineWidth: 1)
        )
    }

    private var isSuccess: Bool {
        if case .success = feedback { return true }
        return false
    }

    private var tint: Color {
        isSuccess ? .green : .orange
    }

    private var message: String {
        switch feedback {
        case .success:
            return "已复制到剪贴板，到聊天或笔记应用按 ⌘V 粘贴分享"
        case .failure(let message):
            return "生成失败：\(message)"
        }
    }
}

private struct GlobalMapCard: View {
    let quotes: [GlobalIndexQuote]
    let selectedRegion: String
    @Binding var selectedQuoteCode: String?
    let weatherBasis: GlobalWeatherBasis
    let colorScheme: MarketColorScheme
    let onToggleWeatherBasis: () -> Void
    let isExportingSnapshot: Bool
    let canExportSnapshot: Bool
    let onExportSnapshot: () -> Void
    @Binding var showsCopyConfirmation: Bool
    @State private var zoomMultiplier: CGFloat = 1
    @State private var lastGestureZoom: CGFloat = 1
    @State private var panOffset: CGSize = .zero
    @State private var lastDragOffset: CGSize = .zero

    var body: some View {
        GeometryReader { proxy in
            let viewport = GlobalMapViewport(region: selectedRegion, zoomMultiplier: zoomMultiplier, panOffset: panOffset)
            ZStack {
                WorldPlainMap(viewport: viewport)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedQuoteCode = nil
                    }

                ForEach(quotes) { quote in
                    GlobalMapMarker(quote: quote, showsLabel: selectedRegion.isGlobalFocusedRegion, isSelected: selectedQuoteCode == quote.quoteCode, colorScheme: colorScheme)
                        .position(markerPosition(for: quote, in: proxy.size, viewport: viewport))
                        .zIndex(selectedQuoteCode == quote.quoteCode ? 2 : 1)
                        .onTapGesture {
                            selectedQuoteCode = quote.quoteCode
                        }
                }

                VStack(alignment: .leading, spacing: 7) {
                    if let selectedQuoteCode,
                       let selectedQuote = quotes.first(where: { $0.quoteCode == selectedQuoteCode }) {
                        GlobalIndexPopup(quote: selectedQuote, colorScheme: colorScheme)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                    if let weather = regionWeather {
                        GlobalRegionWeatherToggleCapsule(
                            weather: weather,
                            basis: weatherBasis,
                            colorScheme: colorScheme,
                            onToggle: onToggleWeatherBasis
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .zIndex(10)

                VStack(spacing: 8) {
                    Button {
                        setZoom(zoomMultiplier * 1.25, mapSize: proxy.size)
                    } label: {
                        Image(systemName: "plus.magnifyingglass")
                    }
                    Button {
                        setZoom(zoomMultiplier / 1.25, mapSize: proxy.size)
                    } label: {
                        Image(systemName: "minus.magnifyingglass")
                    }
                    Button {
                        zoomMultiplier = 1
                        lastGestureZoom = 1
                        panOffset = .zero
                        lastDragOffset = .zero
                    } label: {
                        Image(systemName: "scope")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)

                GlobalMapScrollCapture { delta in
                    let factor = exp(delta * 0.004)
                    setZoom(zoomMultiplier * factor, mapSize: proxy.size)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Button(action: onExportSnapshot) {
                    Group {
                        if isExportingSnapshot {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                    .frame(width: 18, height: 18)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.cyan)
                .disabled(isExportingSnapshot || !canExportSnapshot)
                .help("复制当前完整市场快照到剪贴板")
                .popover(isPresented: $showsCopyConfirmation, arrowEdge: .bottom) { ShareCopyConfirmationPopover() }
                .accessibilityLabel("分享当前市场快照")
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .zIndex(12)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
            .animation(.spring(response: 0.28, dampingFraction: 0.82), value: selectedQuoteCode)
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: selectedRegion)
            .gesture(
                MagnificationGesture()
                    .onChanged { value in
                        setZoom(lastGestureZoom * value, mapSize: proxy.size, updatesGestureBaseline: false)
                    }
                    .onEnded { _ in
                        lastGestureZoom = zoomMultiplier
                    }
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { value in
                        let proposedOffset = CGSize(
                            width: lastDragOffset.width + value.translation.width,
                            height: lastDragOffset.height + value.translation.height
                        )
                        panOffset = viewport.boundedPanOffset(proposedOffset, size: proxy.size)
                    }
                    .onEnded { _ in
                        lastDragOffset = panOffset
                    }
            )
            .onChange(of: selectedRegion) { _, _ in
                zoomMultiplier = 1
                lastGestureZoom = 1
                panOffset = .zero
                lastDragOffset = .zero
            }
        }
        .frame(minHeight: 360)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(.white.opacity(0.025), lineWidth: 1)
        )
    }

    private var regionWeather: GlobalRegionWeather? {
        GlobalRegionWeather(
            region: selectedRegion,
            quotes: quotes.filter { weatherBasis.includes(marketState: $0.marketState) },
            allowsEmpty: weatherBasis == .realtime
        )
    }

    private func markerPosition(for quote: GlobalIndexQuote, in size: CGSize, viewport: GlobalMapViewport) -> CGPoint {
        let base = viewport.point(latitude: quote.latitude, longitude: quote.longitude, size: size)
        let group = quotes.filter { abs($0.latitude - quote.latitude) < 0.02 && abs($0.longitude - quote.longitude) < 0.02 }
        guard group.count > 1,
              let index = group.firstIndex(where: { $0.id == quote.id }) else {
            return base
        }
        let angle = CGFloat(index) / CGFloat(group.count) * .pi * 2
        let radius = min(28, 12 + CGFloat(group.count) * 3)
        return CGPoint(x: base.x + cos(angle) * radius, y: base.y + sin(angle) * radius)
    }

    private func setZoom(_ proposedZoom: CGFloat, mapSize: CGSize, updatesGestureBaseline: Bool = true) {
        let nextZoom = GlobalMapViewport.clampedZoomMultiplier(proposedZoom)
        zoomMultiplier = nextZoom
        let nextViewport = GlobalMapViewport(region: selectedRegion, zoomMultiplier: nextZoom, panOffset: panOffset)
        panOffset = nextViewport.boundedPanOffset(panOffset, size: mapSize)
        lastDragOffset = panOffset
        if updatesGestureBaseline {
            lastGestureZoom = nextZoom
        }
    }
}

private struct WorldPlainMap: View {
    let viewport: GlobalMapViewport

    var body: some View {
        Canvas { context, size in
            drawGrid(in: &context, size: size)
            drawLand(in: &context, size: size)
            for points in WorldMapData.coastlines {
                context.stroke(path(for: points, size: size), with: .color(Color(white: 0.82).opacity(0.22)), lineWidth: 0.7)
            }
        }
    }

    private func drawLand(in context: inout GraphicsContext, size: CGSize) {
        for points in WorldMapData.coastlines {
            context.fill(fillPath(for: points, size: size), with: .color(Color(white: 0.48).opacity(0.46)))
        }
        let dotSize = max(1.8, min(size.width, size.height) / 170)
        for coordinate in WorldMapData.landDots {
            guard let point = viewport.visiblePoint(latitude: coordinate.1, longitude: coordinate.0, size: size) else { continue }
            let rect = CGRect(x: point.x - dotSize / 2, y: point.y - dotSize / 2, width: dotSize, height: dotSize)
            context.fill(Path(ellipseIn: rect), with: .color(Color(white: 0.56).opacity(0.58)))
        }
    }

    private func drawGrid(in context: inout GraphicsContext, size: CGSize) {
        var grid = Path()
        for longitude in stride(from: -150.0, through: 150.0, by: 30) {
            let start = viewport.point(latitude: GlobalMapViewport.minLatitude, longitude: longitude, size: size)
            let end = viewport.point(latitude: GlobalMapViewport.maxLatitude, longitude: longitude, size: size)
            grid.move(to: start)
            grid.addLine(to: end)
        }
        for latitude in stride(from: -45.0, through: 60.0, by: 15) {
            let start = viewport.point(latitude: latitude, longitude: -175, size: size)
            let end = viewport.point(latitude: latitude, longitude: 175, size: size)
            grid.move(to: start)
            grid.addLine(to: end)
        }
        context.stroke(grid, with: .color(Color(white: 0.75).opacity(0.12)), lineWidth: 0.6)
    }

    private func path(for points: [(Double, Double)], size: CGSize) -> Path {
        var path = Path()
        var isDrawing = false
        for coordinate in points {
            guard let point = viewport.visiblePoint(latitude: coordinate.1, longitude: coordinate.0, size: size) else {
                isDrawing = false
                continue
            }
            if isDrawing {
                path.addLine(to: point)
            } else {
                path.move(to: point)
                isDrawing = true
            }
        }
        return path
    }

    private func fillPath(for points: [(Double, Double)], size: CGSize) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: viewport.point(latitude: first.1, longitude: first.0, size: size))
        for coordinate in points.dropFirst() {
            path.addLine(to: viewport.point(latitude: coordinate.1, longitude: coordinate.0, size: size))
        }
        path.closeSubpath()
        return path
    }
}

private struct GlobalMapViewport: Equatable {
    static let minLatitude = -55.0
    static let maxLatitude = 75.0
    static let minZoomMultiplier: CGFloat = 1.0
    static let maxZoomMultiplier: CGFloat = 3.2

    let region: String
    let zoomMultiplier: CGFloat
    let panOffset: CGSize

    private var focus: (longitude: Double, latitude: Double, zoom: CGFloat) {
        switch region {
        case "美洲": return (-82, 24, 1.8)
        case "欧洲": return (10, 48, 4.2)
        case "亚洲": return (105, 24, 2.25)
        case "大洋洲": return (138, -25, 3.3)
        default: return (12, 17, 1.08)
        }
    }

    private var effectiveZoom: CGFloat {
        focus.zoom * Self.clampedZoomMultiplier(zoomMultiplier)
    }

    private static let worldAspectRatio = CGFloat(360.0 / (maxLatitude - minLatitude))

    static func clampedZoomMultiplier(_ value: CGFloat) -> CGFloat {
        min(max(value, minZoomMultiplier), maxZoomMultiplier)
    }

    func point(latitude: Double, longitude: Double, size: CGSize) -> CGPoint {
        let clampedLatitude = min(max(latitude, Self.minLatitude), Self.maxLatitude)
        return projectedPoint(latitude: clampedLatitude, longitude: longitude, size: size)
    }

    func visiblePoint(latitude: Double, longitude: Double, size: CGSize) -> CGPoint? {
        guard latitude >= Self.minLatitude, latitude <= Self.maxLatitude else { return nil }
        return projectedPoint(latitude: latitude, longitude: longitude, size: size)
    }

    private func projectedPoint(latitude: Double, longitude: Double, size: CGSize) -> CGPoint {
        let mapSize = fixedAspectMapSize(for: size)
        let worldX = (longitude + 180) / 360
        let worldY = (Self.maxLatitude - latitude) / (Self.maxLatitude - Self.minLatitude)
        let centerX = (focus.longitude + 180) / 360
        let centerY = (Self.maxLatitude - focus.latitude) / (Self.maxLatitude - Self.minLatitude)
        return CGPoint(
            x: (worldX - centerX) * Double(mapSize.width) * Double(effectiveZoom) + Double(size.width) / 2 + Double(panOffset.width),
            y: (worldY - centerY) * Double(mapSize.height) * Double(effectiveZoom) + Double(size.height) / 2 + Double(panOffset.height)
        )
    }

    func boundedPanOffset(_ proposed: CGSize, size: CGSize) -> CGSize {
        let mapSize = fixedAspectMapSize(for: size)
        let centerX = (focus.longitude + 180) / 360
        let centerY = (Self.maxLatitude - focus.latitude) / (Self.maxLatitude - Self.minLatitude)
        let left = (0 - centerX) * Double(mapSize.width) * Double(effectiveZoom) + Double(size.width) / 2
        let right = (1 - centerX) * Double(mapSize.width) * Double(effectiveZoom) + Double(size.width) / 2
        let top = (0 - centerY) * Double(mapSize.height) * Double(effectiveZoom) + Double(size.height) / 2
        let bottom = (1 - centerY) * Double(mapSize.height) * Double(effectiveZoom) + Double(size.height) / 2

        let x = bounded(proposed.width, lowerEdge: left, upperEdge: right, containerLength: size.width)
        let y = bounded(proposed.height, lowerEdge: top, upperEdge: bottom, containerLength: size.height)
        return CGSize(width: x, height: y)
    }

    private func fixedAspectMapSize(for size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return size }
        let widthFromHeight = size.height * Self.worldAspectRatio
        if widthFromHeight >= size.width {
            return CGSize(width: widthFromHeight, height: size.height)
        }
        return CGSize(width: size.width, height: size.width / Self.worldAspectRatio)
    }

    private func bounded(_ value: CGFloat, lowerEdge: Double, upperEdge: Double, containerLength: CGFloat) -> CGFloat {
        let contentLength = CGFloat(upperEdge - lowerEdge)
        if contentLength <= containerLength {
            return (containerLength - CGFloat(lowerEdge + upperEdge)) / 2
        }
        let minimum = containerLength - CGFloat(upperEdge)
        let maximum = -CGFloat(lowerEdge)
        return min(max(value, minimum), maximum)
    }
}

private extension String {
    var isGlobalFocusedRegion: Bool {
        self == "美洲" || self == "欧洲" || self == "亚洲" || self == "大洋洲"
    }
}

private struct GlobalMapScrollCapture: NSViewRepresentable {
    var onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> ScrollCaptureView {
        let view = ScrollCaptureView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ nsView: ScrollCaptureView, context: Context) {
        nsView.onScroll = onScroll
    }

    final class ScrollCaptureView: NSView {
        var onScroll: ((CGFloat) -> Void)?
        private var localMonitor: Any?
        private var isPointerInside = false

        override var acceptsFirstResponder: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if localMonitor == nil {
                localMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                    guard let self, self.isPointerInside else { return event }
                    let rawDelta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) ? event.scrollingDeltaY : event.scrollingDeltaX
                    if rawDelta != 0 {
                        self.onScroll?(rawDelta)
                        return nil
                    }
                    return event
                }
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self,
                userInfo: nil
            ))
        }

        override func mouseEntered(with event: NSEvent) {
            isPointerInside = true
        }

        override func mouseExited(with event: NSEvent) {
            isPointerInside = false
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        deinit {
            if let localMonitor {
                NSEvent.removeMonitor(localMonitor)
            }
        }
    }
}

private struct GlobalMapMarker: View {
    let quote: GlobalIndexQuote
    let showsLabel: Bool
    let isSelected: Bool
    let colorScheme: MarketColorScheme

    var body: some View {
        Group {
            if showsLabel {
                VStack(spacing: 4) {
                    Text(quote.name)
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                        .frame(maxWidth: 92)
                    Text(formatPercent(quote.changePct))
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(globalMovementColor(quote, scheme: colorScheme))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .bottom) {
                    markerDot
                        .offset(y: 16)
                }
            } else {
                markerDot
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
            }
        }
    }

    private var markerDot: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15.0)) { timeline in
            let phase = quote.marketState == "open" ? (sin(timeline.date.timeIntervalSinceReferenceDate * 2.2) + 1) / 2 : 0
            let baseSize: CGFloat = isSelected ? 18 : (showsLabel ? 10 : 12)
            ZStack {
                if quote.marketState == "open" {
                    Circle()
                        .fill(.white.opacity(0.18 + 0.32 * phase))
                        .frame(width: baseSize + 12 + 8 * phase, height: baseSize + 12 + 8 * phase)
                        .blur(radius: 1.2)
                }
                Circle()
                    .fill(globalMovementColor(quote, scheme: colorScheme))
                    .overlay {
                        Circle()
                            .fill(.white.opacity(quote.marketState == "open" ? 0.36 * phase : 0))
                    }
                    .frame(width: baseSize, height: baseSize)
                    .overlay {
                        Circle()
                            .stroke(.white.opacity(0.72), lineWidth: showsLabel ? 0.8 : 1)
                    }
                    .shadow(color: globalMovementColor(quote, scheme: colorScheme).opacity(0.65), radius: showsLabel ? 8 : 9)
            }
        }
    }
}

private struct GlobalIndexPopup: View {
    let quote: GlobalIndexQuote
    let colorScheme: MarketColorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(quote.name)
                    .font(.callout.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                Spacer()
                Text(quote.region)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text("\(quote.country) · \(quote.location) · \(quote.stateTitle)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
            Text(formatNumber(quote.price))
                .font(.title3.monospacedDigit().weight(.bold))
                .foregroundStyle(globalMovementColor(quote, scheme: colorScheme))
                .lineLimit(1)
                .minimumScaleFactor(0.78)
            Text("\(formatSigned(quote.change))  \(formatPercent(quote.changePct))")
                .font(.callout.monospacedDigit().weight(.semibold))
                .foregroundStyle(globalMovementColor(quote, scheme: colorScheme))
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: 236)
        .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(globalMovementColor(quote, scheme: colorScheme).opacity(0.48), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 18, x: 0, y: 10)
    }
}

private struct GlobalRegionWeather: Equatable {
    let region: String
    let score: MarketWeather

    init?(region: String, quotes: [GlobalIndexQuote], allowsEmpty: Bool = false) {
        guard region == "全部" || region.isGlobalFocusedRegion else { return nil }
        let regionQuotes = region == "全部" ? quotes : quotes.filter { $0.region == region }
        guard allowsEmpty || !regionQuotes.isEmpty else { return nil }
        self.region = region == "全部" ? "全球" : region
        score = MarketWeatherScoring.global(
            changes: regionQuotes.map(\.changePct),
            region: self.region
        )
    }

    func tint(for scheme: MarketColorScheme) -> Color {
        marketWeatherTintColor(score.tintName, scheme: scheme)
    }
}

private struct GlobalWeatherHeaderView: View {
    let weather: GlobalRegionWeather
    let basis: GlobalWeatherBasis
    let colorScheme: MarketColorScheme

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .trailing, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text("全球天气")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.primary.opacity(0.48))
                    Text(temperatureText)
                        .font(.title3.monospacedDigit().weight(.bold))
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                    Text(weatherTitle)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(weather.tint(for: colorScheme).opacity(0.92))
                }

                Text("\(basis.title) · \(weather.score.title)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.primary.opacity(0.72))
                    .lineLimit(1)
            }

            MeteoconAnimatedView(
                resourceName: weather.score.animationName,
                fallbackSymbolName: weather.score.symbolName,
                size: 46
            )
            .accessibilityLabel("全球\(weatherTitle)循环天气动画")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.045), in: Capsule())
        .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 1))
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("全球\(basis.title)天气，\(weatherTitle)，\(temperatureText)")
    }

    private var temperatureText: String {
        weather.score.sampleCount > 0 ? "\(weather.score.temperature)°" : "--°"
    }

    private var weatherTitle: String {
        weather.score.sampleCount > 0 ? weather.score.weather : "暂无样本"
    }
}

private struct GlobalWeatherCapsuleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

private struct GlobalRegionWeatherCapsule: View {
    let weather: GlobalRegionWeather
    let basis: GlobalWeatherBasis
    let colorScheme: MarketColorScheme
    @Environment(\.colorScheme) private var appearanceScheme

    var body: some View {
        HStack(spacing: 8) {
            MeteoconAnimatedView(
                resourceName: weather.score.animationName,
                fallbackSymbolName: weather.score.symbolName,
                size: 28
            )
            .accessibilityHidden(true)
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            appearanceScheme == .dark ? Color.black.opacity(0.72) : DashboardPalette(colorScheme: .light).pill,
            in: Capsule()
        )
        .overlay(
            Capsule()
                .stroke(weather.tint(for: colorScheme).opacity(0.46), lineWidth: 1)
        )
    }

    private var label: String {
        guard weather.score.sampleCount > 0 else {
            return "\(weather.region)\(basis.title)天气：暂无交易中样本"
        }
        return "\(weather.region)\(basis.title)天气：\(weather.score.temperature)° · \(weather.score.weather)"
    }
}

private struct GlobalRegionWeatherToggleCapsule: View {
    let weather: GlobalRegionWeather
    let basis: GlobalWeatherBasis
    let colorScheme: MarketColorScheme
    let onToggle: () -> Void

    var body: some View {
        GlobalRegionWeatherCapsule(
            weather: weather,
            basis: basis,
            colorScheme: colorScheme
        )
        .contentShape(Capsule())
        .onTapGesture(perform: onToggle)
        .help("当前为\(basis.title)天气；点击切换到\(basis.nextTitle)天气")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("点击切换到\(basis.nextTitle)天气")
        .accessibilityAction(named: Text("切换天气口径"), onToggle)
    }
}

private struct GlobalIndexTile: View {
    let quote: GlobalIndexQuote
    let colorScheme: MarketColorScheme
    let paused: Bool
    var isFavorite = false
    var onToggleFavorite: () -> Void = {}

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(quote.name)
                        .font(.headline.weight(.bold))
                        .lineLimit(1)
                    Spacer()
                    Text(quote.country)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Text(formatNumber(quote.price))
                    .font(.title2.monospacedDigit().weight(.bold))
                    .foregroundStyle(globalMovementColor(quote, scheme: colorScheme))
                Text("\(formatSigned(quote.change))  \(formatPercent(quote.changePct))")
                    .font(.callout.monospacedDigit().weight(.semibold))
                    .foregroundStyle(globalMovementColor(quote, scheme: colorScheme))
                Text("\(globalDisplaySource(quote.source)) · \(quote.location) · \(quote.stateTitle)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.trailing, 30)
                Text("分时走势")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                IndexWatchlistSparkline(
                    code: quote.quoteCode,
                    color: globalMovementColor(quote, scheme: colorScheme),
                    paused: paused,
                    height: 52
                )
            }

            Button(action: onToggleFavorite) {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isFavorite ? globalAccentSkyBlue : Color.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isFavorite ? "取消星标" : "星标指数")
        }
        .padding(16)
        .glassCard()
    }
}

private func globalMovementColor(_ quote: GlobalIndexQuote, scheme: MarketColorScheme) -> Color {
    let percent = quote.changePct
    let magnitude = abs(percent)

    if percent > 0 {
        if scheme == .chinese {
            if magnitude < 1 { return Color(red: 1.00, green: 0.48, blue: 0.48) }
            if magnitude < 2 { return .red }
            return Color(red: 0.74, green: 0.05, blue: 0.12)
        }
        if magnitude < 1 { return Color(red: 0.48, green: 0.90, blue: 0.64) }
        if magnitude < 2 { return .green }
        return Color(red: 0.00, green: 0.66, blue: 0.24)
    }
    if percent < 0 {
        if scheme == .chinese {
            if magnitude < 1 { return Color(red: 0.48, green: 0.90, blue: 0.64) }
            if magnitude < 2 { return .green }
            return Color(red: 0.00, green: 0.66, blue: 0.24)
        }
        if magnitude < 1 { return Color(red: 1.00, green: 0.48, blue: 0.48) }
        if magnitude < 2 { return .red }
        return Color(red: 0.74, green: 0.05, blue: 0.12)
    }
    return .secondary
}

private let globalAccentSkyBlue = Color(red: 0.26, green: 0.78, blue: 1.00)

private func globalDisplaySource(_ source: String) -> String {
    source.hasPrefix("腾讯") ? String(source.dropFirst(2)) : source
}

private func formatNumber(_ value: Double) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.maximumFractionDigits = 2
    formatter.minimumFractionDigits = 2
    return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
}

private func formatSigned(_ value: Double) -> String {
    "\(value >= 0 ? "+" : "")\(String(format: "%.2f", value))"
}

private func formatPercent(_ value: Double) -> String {
    "\(value >= 0 ? "+" : "")\(String(format: "%.2f", value))%"
}

private func movementColor(_ value: Double, scheme: MarketColorScheme) -> Color {
    if value > 0 { return scheme == .american ? .green : .red }
    if value < 0 { return scheme == .american ? .red : .green }
    return .secondary
}

private func marketWeatherTintColor(_ tintName: String, scheme: MarketColorScheme) -> Color {
    switch tintName {
    case "red": return movementColor(-1, scheme: scheme)
    case "green": return movementColor(1, scheme: scheme)
    case "blue": return .cyan
    case "orange": return .orange
    default: return .gray
    }
}

private struct DataDashboardView: View {
    var viewModel: PortfolioViewModel
    var initialTradeSymbol: String?
    var onInitialTradeSymbolConsumed: () -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                SpaceBackground()

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 16) {
                            DashboardAppearanceCard()
                            FetchStatusCard(viewModel: viewModel)
                            RealizedReturnsCard(viewModel: viewModel)
                            TransactionEntryCard(
                                viewModel: viewModel,
                                initialSymbol: initialTradeSymbol,
                                onInitialSymbolWillDisplay: {
                                    withAnimation(.snappy) { proxy.scrollTo("transaction-entry", anchor: .top) }
                                },
                                onInitialSymbolConsumed: onInitialTradeSymbolConsumed
                            )
                            .id("transaction-entry")
                            DataLogCard(viewModel: viewModel)
                            TencentDataEnhancementCard(viewModel: viewModel)
                            OverviewTokenPoolCard(viewModel: viewModel)
                            ManualPriceCard(viewModel: viewModel)
                            TransactionHistoryCard(viewModel: viewModel)
                            LedgerTransferCard(viewModel: viewModel)
                            MarketColorSettingsCard(viewModel: viewModel)
                            ShareAmountSettingsCard(viewModel: viewModel)
                            CustomerNameSettingsCard(viewModel: viewModel)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 28)
                    }
                    .refreshable {
                        await viewModel.fetchLatestQuotes()
                    }
                }
            }
            .navigationTitle("数据")
            .portfolioNavigationChrome()
        }
    }
}

private struct NewsDashboardView: View {
    var viewModel: PortfolioViewModel
    @Binding var pendingNewsSymbol: String?
    var onRecordTrade: (String) -> Void
    var onOpenHeatmap: () -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                SpaceBackground()

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            NewsStatusCard(viewModel: viewModel)
                            NewsImpactScoreSection(viewModel: viewModel, showsAlgorithmEntry: true)
                            AINewsGuideCard(viewModel: viewModel)
                            FinanceNewsDesk(
                                viewModel: viewModel,
                                pendingNewsSymbol: $pendingNewsSymbol,
                                onRecordTrade: onRecordTrade,
                                onOpenHeatmap: onOpenHeatmap,
                                onPendingNewsSymbolOpened: {
                                    withAnimation(.snappy) { proxy.scrollTo("finance-news-desk", anchor: .top) }
                                }
                            )
                            .id("finance-news-desk")
                            NewsHistoryEntryCard(viewModel: viewModel)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 28)
                    }
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { _ in
                                viewModel.markNewsUIInteractionActive()
                            }
                            .onEnded { _ in
                                viewModel.scheduleNewsUIInteractionSettle(after: 320_000_000)
                            }
                    )
                    .overlay {
                        NewsInteractionMonitor {
                            viewModel.markNewsUIInteractionActive()
                        }
                        .allowsHitTesting(false)
                    }
                    .refreshable {
                        await viewModel.fetchLatestNews()
                    }
                    .task {
                        await viewModel.fetchLatestNewsIfNeeded()
                    }
                }
            }
            .navigationTitle("新闻")
            .portfolioNavigationChrome()
        }
    }
}

private struct NewsInteractionMonitor: NSViewRepresentable {
    var onInteraction: () -> Void

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.onInteraction = onInteraction
        return view
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {
        nsView.onInteraction = onInteraction
    }

    final class MonitorView: NSView {
        var onInteraction: (() -> Void)?
        private var localMonitor: Any?
        private var isPointerInside = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if localMonitor == nil {
                localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .leftMouseDown, .leftMouseDragged]) { [weak self] event in
                    guard let self, self.isPointerInside else { return event }
                    self.onInteraction?()
                    return event
                }
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self,
                userInfo: nil
            ))
        }

        override func mouseEntered(with event: NSEvent) {
            isPointerInside = true
        }

        override func mouseExited(with event: NSEvent) {
            isPointerInside = false
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        deinit {
            if let localMonitor {
                NSEvent.removeMonitor(localMonitor)
            }
        }
    }
}

private struct AnalysisDashboardView: View {
    var viewModel: PortfolioViewModel
    @State private var question = ""
    @State private var speechRecognizer = AdvisorSpeechRecognizer()
    @State private var voiceInputPrefix = ""
    private let bottomAnchorID = "analysis-chat-bottom-anchor"

    private var speechPlayer: AdvisorSpeechPlayer {
        viewModel.advisorSpeechPlayer
    }

    var body: some View {
        NavigationStack {
            ZStack {
                SpaceBackground()

                VStack(spacing: 0) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 18) {
                                AnalysisBriefCard(viewModel: viewModel)
                                AnalysisHistoryCard(viewModel: viewModel)

                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(.green)
                                        .frame(width: 7, height: 7)
                                        .shadow(color: .green.opacity(0.55), radius: 4)
                                    Text("今日对话")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color.primary.opacity(0.72))
                                    Text("理财师在线")
                                        .font(.caption2)
                                        .foregroundStyle(Color.primary.opacity(0.38))

                                    Spacer()

                                    AdvisorContentSnapshotShareButton(
                                        payload: AdvisorContentSnapshotPayload(
                                            kind: .conversation(
                                                messages: viewModel.currentAnalysisMessages,
                                                customerName: viewModel.customerName
                                            )
                                        ),
                                        compact: true
                                    )

                                    Button {
                                        withAnimation(.snappy) {
                                            speechPlayer.stop()
                                            viewModel.clearCurrentAnalysisConversation()
                                        }
                                    } label: {
                                        Label("清空", systemImage: "trash")
                                            .labelStyle(.iconOnly)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .tint(.red)
                                    .help("清空今日对话，历史对话保留")
                                }

                                ForEach(viewModel.currentAnalysisMessages) { message in
                                    AnalysisBubble(
                                        message: message,
                                        speechPlayer: speechPlayer,
                                        userName: viewModel.customerName,
                                    speechID: viewModel.speechID(for: message),
                                    speechText: viewModel.speechText(for: message),
                                    showsSpeechButton: viewModel.shouldShowSpeechButton(for: message),
                                    hasSearchSources: viewModel.searchSourcesAvailable(for: message),
                                    usesEastmoneySearch: viewModel.searchUsesEastmoney(for: message),
                                    speechGroupIsComplete: viewModel.isSpeechGroupComplete(for: message),
                                        onDelete: {
                                            withAnimation(.snappy) {
                                                speechPlayer.stop()
                                                viewModel.deleteAnalysisMessage(message)
                                            }
                                        },
                                        onAnimationProgress: {
                                            scrollToBubbleBottom(message.id, proxy: proxy)
                                        },
                                        onAnimationComplete: {
                                            viewModel.markAnalysisMessageAnimated(message)
                                        }
                                    )
                                    .transition(.asymmetric(insertion: .scale(scale: 0.94, anchor: .topLeading).combined(with: .opacity).combined(with: .move(edge: .bottom)), removal: .opacity))
                                }
                                .animation(.spring(response: 0.52, dampingFraction: 0.82), value: viewModel.currentAnalysisMessages.map(\.id))

                                if viewModel.isAnalysisLoading {
                                    TypingIndicatorBubble()
                                        .id("analysis-typing-indicator")
                                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                                }

                                if let errorMessage = speechPlayer.errorMessage {
                                    Text(errorMessage)
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }

                                Color.clear
                                    .frame(height: 1)
                                    .id(bottomAnchorID)
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 12)
                            .padding(.bottom, 18)
                        }
                        .task {
                            // Keep short conversations aligned to the top. The old
                            // bottom default created a large, unexplained blank area
                            // above the first card when the content was shorter than
                            // the viewport; explicit scrolling still follows new text.
                            await Task.yield()
                            scrollToBottom(proxy, animated: false)
                        }
                        .onChange(of: viewModel.currentAnalysisMessages.map(\.id)) {
                            scrollToBottom(proxy, animated: true)
                        }
                        .onChange(of: viewModel.isAnalysisLoading) {
                            scrollToBottom(proxy, animated: true)
                        }
                        .onChange(of: speechPlayer.errorMessage) {
                            scrollToBottom(proxy, animated: true)
                        }
                    }

                    Divider().overlay(Color.primary.opacity(0.08))

                    VStack(alignment: .leading, spacing: 8) {
                        if speechRecognizer.isRecording {
                            HStack(spacing: 7) {
                                Circle()
                                    .fill(.red)
                                    .frame(width: 7, height: 7)
                                    .modifier(RecordingPulse())
                                Text("正在聆听… 再点一次麦克风结束")
                                Spacer()
                                Text("识别结果会先留在输入框")
                                    .foregroundStyle(Color.primary.opacity(0.38))
                            }
                            .font(.caption2)
                            .foregroundStyle(Color.primary.opacity(0.7))
                            .padding(.horizontal, 6)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                        } else if let errorMessage = speechRecognizer.errorMessage {
                            Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 6)
                        }

                        HStack(spacing: 8) {
                            Button {
                                Task {
                                    if !speechRecognizer.isRecording {
                                        voiceInputPrefix = question.trimmingCharacters(in: .whitespacesAndNewlines)
                                        speechPlayer.stop()
                                    }
                                    await speechRecognizer.toggleRecording()
                                }
                            } label: {
                                Image(systemName: speechRecognizer.isRecording ? "stop.fill" : "mic.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(speechRecognizer.isRecording ? Color.primary : .cyan)
                                    .frame(width: 32, height: 32)
                                    .background(speechRecognizer.isRecording ? Color.red : Color.white.opacity(0.06), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .help(speechRecognizer.isRecording ? "结束语音输入" : "语音输入")
                            .accessibilityLabel(speechRecognizer.isRecording ? "结束语音输入" : "开始语音输入")

                            TextField("给理财师发消息…", text: $question)
                                .textFieldStyle(.plain)
                                .font(.subheadline)
                                .onSubmit { send() }

                            Button {
                                if viewModel.isAnalysisLoading { viewModel.cancelAnalysisResponse() }
                                else { send() }
                            } label: {
                                Image(systemName: viewModel.isAnalysisLoading ? "stop.fill" : "arrow.up")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(.black.opacity(0.78))
                                    .frame(width: 32, height: 32)
                                    .background(Color.cyan, in: Circle())
                                    .shadow(color: .cyan.opacity(0.25), radius: 8, y: 2)
                            }
                            .buttonStyle(.plain)
                            .help(viewModel.isAnalysisLoading ? "停止生成" : "发送")
                            .accessibilityLabel(viewModel.isAnalysisLoading ? "停止生成" : "发送")
                            .disabled(!viewModel.isAnalysisLoading && question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .opacity(!viewModel.isAnalysisLoading && question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.38 : 1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(speechRecognizer.isRecording ? Color.red.opacity(0.38) : Color.white.opacity(0.1), lineWidth: 1)
                        )
                    }
                    .padding(16)
                    .background(.ultraThinMaterial)
                    .animation(.easeOut(duration: 0.2), value: speechRecognizer.isRecording)
                }
            }
            .navigationTitle("分析")
            .portfolioNavigationChrome()
            .onAppear {
                viewModel.ensureTodayAnalysisConversation()
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                viewModel.ensureTodayAnalysisConversation()
            }
            .onChange(of: speechRecognizer.transcript) {
                let spokenText = speechRecognizer.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !spokenText.isEmpty else { return }
                question = voiceInputPrefix.isEmpty ? spokenText : "\(voiceInputPrefix) \(spokenText)"
            }
            .onDisappear {
                speechRecognizer.stop()
            }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        if animated {
            withAnimation(.easeOut(duration: 0.28)) {
                proxy.scrollTo(bottomAnchorID, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(bottomAnchorID, anchor: .bottom)
        }
    }

    private func scrollToBubbleBottom(_ id: UUID, proxy: ScrollViewProxy) {
        withAnimation(.linear(duration: 0.08)) {
            proxy.scrollTo(id, anchor: .bottom)
        }
    }

    private func send() {
        guard !viewModel.isAnalysisLoading else { return }
        speechRecognizer.finishRecording()
        let text = question
        question = ""
        speechPlayer.errorMessage = nil
        Task {
            await viewModel.sendAnalysisQuestion(text)
        }
    }
}

private struct RecordingPulse: ViewModifier {
    func body(content: Content) -> some View {
        TimelineView(.animation) { timeline in
            let phase = (sin(timeline.date.timeIntervalSinceReferenceDate * 5) + 1) / 2
            content
                .shadow(color: .red.opacity(0.35 + phase * 0.45), radius: 2 + phase * 4)
                .scaleEffect(0.9 + phase * 0.12)
        }
    }
}

private struct TypingIndicatorBubble: View {
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            AdvisorAvatarView(name: "advisor-1", size: 40)
                .background(.cyan.opacity(0.08), in: Circle())
                .clipShape(Circle())
                .overlay(Circle().stroke(.cyan.opacity(0.24), lineWidth: 1))
            VStack(alignment: .leading, spacing: 6) {
                Text("我的理财师Bot")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.cyan)

                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { index in
                        PulsingTypingDot(index: index)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.white.opacity(0.12), in: Capsule())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            )
            .frame(maxWidth: 620, alignment: .leading)

            Spacer(minLength: 48)
        }
    }
}

private struct PulsingTypingDot: View {
    let index: Int

    var body: some View {
        TimelineView(.animation) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            let phase = (sin((time * 5.6) - Double(index) * 0.72) + 1) / 2
            Circle()
                .fill(Color.black.opacity(0.38 + phase * 0.52))
                .frame(width: 7, height: 7)
                .scaleEffect(0.78 + phase * 0.24)
        }
    }
}

private struct TypewriterMessageText: View {
    let message: AnalysisMessage
    var onProgress: () -> Void
    var onComplete: () -> Void

    @State private var visibleText = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion || visibleText == message.text {
                FormattedMessageText(markdown: message.text)
            } else {
                Text(visibleText)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))
                    .lineSpacing(6)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
            .task(id: message.id) {
                await render()
            }
            .onChange(of: message.text) {
                Task {
                    await render()
                }
            }
    }

    private func render() async {
        guard message.role == .assistant else {
            visibleText = message.text
            return
        }

        if message.hasAnimatedDisplay || reduceMotion {
            visibleText = message.text
            if reduceMotion, !message.hasAnimatedDisplay {
                onProgress()
                onComplete()
            }
            return
        }

        visibleText = ""
        let characters = Array(message.text)
        guard !characters.isEmpty else {
            onComplete()
            return
        }

        var index = 0
        var lastProgressTime = Date.distantPast
        while index < characters.count && !Task.isCancelled {
            let progress = Double(index) / Double(max(characters.count, 1))
            let nextIndex = min(index + stepSize(for: characters.count, progress: progress), characters.count)
            visibleText.append(contentsOf: characters[index..<nextIndex])
            index = nextIndex

            let now = Date()
            if now.timeIntervalSince(lastProgressTime) > 0.055 || index == characters.count {
                onProgress()
                lastProgressTime = now
            }
            try? await Task.sleep(for: .milliseconds(delayMilliseconds(for: progress)))
        }

        if !Task.isCancelled {
            visibleText = message.text
            onProgress()
            onComplete()
        }
    }

    private func stepSize(for count: Int, progress: Double) -> Int {
        let eased = min(max(progress, 0), 1)
        let base: Int
        switch count {
        case 0..<400: base = 2
        case 400..<1_200: base = 3
        default: base = 4
        }
        return base + Int(eased * eased * 5)
    }

    private func delayMilliseconds(for progress: Double) -> Int {
        let eased = min(max(progress, 0), 1)
        return max(3, Int(14 - eased * eased * 10))
    }
}

private struct AnalysisHistoryCard: View {
    var viewModel: PortfolioViewModel

    var body: some View {
        if viewModel.archivedAnalysisGroups.isEmpty {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(systemName: "archivebox", title: "历史对话", subtitle: "最近 5 个自然日内的最近 3 个有效对话日")

                ForEach(viewModel.archivedAnalysisGroups) { group in
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(group.messages) { message in
                                AnalysisHistoryRow(
                                    message: message,
                                    userName: viewModel.customerName,
                                    speechID: historySpeechID(for: message, in: group.messages),
                                    speechText: historySpeechText(for: message, in: group.messages),
                                    showsSpeechButton: historyShowsSpeechButton(for: message),
                                    hasSearchSources: historyHasSearchSources(for: message, in: group.messages),
                                    speechPlayer: viewModel.advisorSpeechPlayer
                                ) {
                                    withAnimation(.snappy) {
                                        viewModel.deleteAnalysisMessage(message)
                                    }
                                }
                            }
                        }
                        .padding(.top, 8)
                    } label: {
                        HStack {
                            Text(group.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.primary.opacity(0.86))
                            Spacer()
                            Text("\(group.messages.count) 条")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Color.primary.opacity(0.58))
                            Button(role: .destructive) {
                                withAnimation(.snappy) {
                                    viewModel.deleteAnalysisHistoryGroup(group)
                                }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.borderless)
                            .help("删除这天的历史对话")
                        }
                    }
                    .tint(.cyan)
                    .padding(10)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                    )
                }
            }
            .padding(16)
            .glassCard()
        }
    }

    private func historyShowsSpeechButton(for message: AnalysisMessage) -> Bool {
        message.role == .assistant && message.isFirstResponseGroupBubble
    }

    private func historySpeechID(for message: AnalysisMessage, in messages: [AnalysisMessage]) -> UUID {
        historyResponseGroup(for: message, in: messages).first?.id ?? message.id
    }

    private func historySpeechText(for message: AnalysisMessage, in messages: [AnalysisMessage]) -> String {
        historyResponseGroup(for: message, in: messages)
            .map(\.text)
            .joined(separator: "\n\n")
    }

    private func historyResponseGroup(for message: AnalysisMessage, in messages: [AnalysisMessage]) -> [AnalysisMessage] {
        guard message.role == .assistant,
              let groupID = message.responseGroupID else {
            return [message]
        }
        return messages
            .filter { $0.role == .assistant && $0.responseGroupID == groupID }
            .sorted {
                let lhsIndex = $0.responseGroupIndex ?? 0
                let rhsIndex = $1.responseGroupIndex ?? 0
                if lhsIndex != rhsIndex {
                    return lhsIndex < rhsIndex
                }
                return $0.time < $1.time
            }
    }

    private func historyHasSearchSources(for message: AnalysisMessage, in messages: [AnalysisMessage]) -> Bool {
        historyResponseGroup(for: message, in: messages).contains { !$0.sources.isEmpty }
    }
}

private struct AnalysisHistoryRow: View {
    let message: AnalysisMessage
    let userName: String
    let speechID: UUID
    let speechText: String
    let showsSpeechButton: Bool
    let hasSearchSources: Bool
    let speechPlayer: AdvisorSpeechPlayer
    var onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(message.role == .user ? userName : "我的理财师Bot")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(message.role == .user ? Color.primary.opacity(0.7) : .cyan)
                Text(message.time.formatted(date: .omitted, time: .shortened))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.primary.opacity(0.42))
                Spacer(minLength: 8)
                if showsSpeechButton {
                    Button {
                        Task {
                            await speechPlayer.togglePlayback(text: speechText, id: speechID)
                        }
                    } label: {
                        if speechPlayer.loadingMessageID == speechID {
                            ProgressView()
                                .controlSize(.mini)
                                .frame(width: 14, height: 14)
                        } else {
                            Image(systemName: speechPlayer.playingMessageID == speechID ? "speaker.wave.2.fill" : "speaker.wave.2")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(speechPlayer.playingMessageID == speechID ? .cyan : Color.primary.opacity(0.62))
                        }
                    }
                    .buttonStyle(.borderless)
                    .help(speechPlayer.playingMessageID == speechID ? "停止朗读" : "朗读这组历史回答")
                }
                Button(role: .destructive) {
                    speechPlayer.stop()
                    onDelete()
                } label: {
                    Image(systemName: "trash")
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .help("删除这条历史对话")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if message.role == .assistant {
                SearchStatusBadge(
                    message: message,
                    hasSourcesInResponseGroup: hasSearchSources
                )
                FormattedMessageText(markdown: message.text)
                SearchSourcesView(sources: message.sources)
            } else {
                Text(message.text)
                    .font(.subheadline)
                    .foregroundStyle(Color.primary.opacity(0.84))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(message.role == .user ? Color.cyan.opacity(0.1) : Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct AnalysisBriefCard: View {
    var viewModel: PortfolioViewModel
    @State private var isShowingModelPicker = false
    @State private var isShowingNewsCorpus = false
    @State private var isShowingAdvisorSkill = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                AdvisorIdentityAvatarView(
                    isLiveSearchEnabled: viewModel.advisorWebSearchEnabled,
                    size: 64
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text("我的理财师Bot")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                    Text("需要时，让 Bot 出门逛逛东方财富")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.66))
                }
                .layoutPriority(1)
                Spacer(minLength: 10)
                EastmoneyAttributionView()
            }

            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button {
                    isShowingModelPicker.toggle()
                } label: {
                    StatusPill(title: "模型", value: viewModel.selectedAnalysisModel.displayName, tint: .cyan)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $isShowingModelPicker, arrowEdge: .bottom) {
                    AnalysisModelPickerPopover(viewModel: viewModel)
                }
                .help("切换分析大模型")
                Button {
                    isShowingNewsCorpus.toggle()
                } label: {
                    StatusPill(title: "历史", value: "新闻语料库", tint: .green)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $isShowingNewsCorpus, arrowEdge: .bottom) {
                    NewsHistoryPopover(viewModel: viewModel)
                }
                .help("查看本地历史新闻语料库")
                Button {
                    isShowingAdvisorSkill.toggle()
                } label: {
                    StatusPill(title: "Skill", value: viewModel.advisorSkillBadgeTitle, tint: .purple)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $isShowingAdvisorSkill, arrowEdge: .bottom) {
                    AdvisorSkillPopover(viewModel: viewModel)
                }
                .help("编辑我的理财师Skill")
                if viewModel.isAnalysisLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.cyan)
                }
                Button {
                    AdvisorBackendWindowManager.shared.show(viewModel: viewModel)
                } label: {
                    StatusPill(title: "理财师后台", value: "Prompt", tint: .mint)
                }
                .buttonStyle(.plain)
                .help("在独立窗口中打开理财师后台")
            }
            .frame(maxWidth: .infinity, alignment: .trailing)

            AdvisorLiveSearchControl(
                isEnabled: Binding(
                    get: { viewModel.advisorWebSearchEnabled },
                    set: { viewModel.advisorWebSearchEnabled = $0 }
                )
            )
        }
        .padding(16)
        .glassCard()
    }
}

private struct EastmoneyAttributionView: View {
    var body: some View {
        HStack(alignment: .center, spacing: 5) {
            Text("Powered by：")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.white.opacity(0.42))
            ResourcePNGImage(name: "eastmoney-mark", subdirectory: "Branding")
                .frame(width: 28, height: 22)
                .opacity(0.88)
                .accessibilityLabel("东方财富数据来源")
                .help("联网搜索由东方财富站内数据提供")
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Powered by：东方财富")
    }
}

private struct AdvisorLiveSearchControl: View {
    @Binding var isEnabled: Bool
    @State private var isTransitioning = false

    var body: some View {
        HStack(spacing: 10) {
            AdvisorSearchSignal(isEnabled: isEnabled, isTransitioning: isTransitioning)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text("让 Bot 去逛逛")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.92))
                    Text(isEnabled ? "智慧大脑已上线" : "本地模式待命")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(isEnabled ? .green : .white.opacity(0.48))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            (isEnabled ? Color.green : Color.white).opacity(0.10),
                            in: Capsule()
                        )
                }

                Text(isEnabled
                     ? "发问时，股吧、资讯和行情会一起接入"
                     : "打开后，Bot 会按问题去股吧和东方财富逛一圈")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.60))
                    .lineLimit(1)
                    .minimumScaleFactor(0.76)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 5) {
                AdvisorSearchSourceTag(icon: "text.bubble.fill", title: "股吧", tint: .orange)
                AdvisorSearchSourceTag(icon: "newspaper.fill", title: "站内资讯", tint: .cyan)
                AdvisorSearchSourceTag(icon: "chart.line.uptrend.xyaxis", title: "实时行情", tint: .green)
            }

            if isTransitioning {
                AdvisorInformationBurst(isEnabled: isEnabled)
            }

            Toggle("", isOn: $isEnabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(.green)
                .scaleEffect(0.92)
                .accessibilityLabel("让 Bot 去逛逛")
                .accessibilityValue(isEnabled ? "已开启" : "已关闭")
                .accessibilityHint("开启后，理财师 Bot 会按问题查询东方财富股吧、站内资讯和实时行情")
                .help("让理财师 Bot 去逛逛股吧，顺手刷刷东方财富站内资讯和行情")
                .onChange(of: isEnabled) { _, newValue in
                    animateTransition(to: newValue)
                }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isEnabled ? Color.green.opacity(0.065) : .white.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(isEnabled ? Color.green.opacity(0.24) : .white.opacity(0.085), lineWidth: 1)
        )
        .animation(.easeInOut(duration: 0.32), value: isEnabled)
    }

    private func animateTransition(to newValue: Bool) {
        withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
            isTransitioning = true
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            guard isEnabled == newValue else { return }
            withAnimation(.easeOut(duration: 0.24)) {
                isTransitioning = false
            }
        }
    }
}

private struct AdvisorIdentityAvatarView: View {
    let isLiveSearchEnabled: Bool
    let size: CGFloat

    var body: some View {
        ZStack {
            if isLiveSearchEnabled {
                EastmoneyBotAvatarView(size: size)
            } else {
                AdvisorAvatarView(name: "advisor-1", size: size)
            }
        }
        .frame(width: size, height: size)
        .background(
            Color.cyan.opacity(isLiveSearchEnabled ? 0.12 : 0.08),
            in: Circle()
        )
        .clipShape(Circle())
        .overlay(
            Circle()
                .stroke(
                    Color.cyan.opacity(isLiveSearchEnabled ? 0.34 : 0.28),
                    lineWidth: 1
                )
        )
        .shadow(
            color: Color.cyan.opacity(isLiveSearchEnabled ? 0.16 : 0.10),
            radius: 5
        )
        .accessibilityLabel(isLiveSearchEnabled ? "已开启东方财富联网搜索" : "浪理财机器人")
    }
}

private struct EastmoneyBotAvatarView: View {
    let size: CGFloat

    var body: some View {
        ResourcePNGImage(
            name: size <= 44 ? "eastmoney-bot-avatar-40" : "eastmoney-bot-avatar-64",
            subdirectory: "Branding"
        )
            .frame(width: size, height: size)
    }
}

private struct AdvisorSearchSignal: View {
    let isEnabled: Bool
    let isTransitioning: Bool

    var body: some View {
        ZStack {
            if isTransitioning {
                Circle()
                    .stroke(isEnabled ? Color.green.opacity(0.32) : Color.cyan.opacity(0.24), lineWidth: 1)
                    .frame(width: 42, height: 42)
                    .scaleEffect(isTransitioning ? 1.08 : 0.82)
                    .opacity(isTransitioning ? 0.9 : 0)
            }
            Circle()
                .fill(isEnabled ? Color.green.opacity(0.09) : Color.white.opacity(0.045))
                .frame(width: 32, height: 32)
            Circle()
                .stroke(isEnabled ? Color.green.opacity(0.26) : Color.white.opacity(0.14), lineWidth: 1)
                .frame(width: 32, height: 32)
            Image(systemName: isEnabled ? "brain" : "network")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isEnabled ? .green : .white.opacity(0.48))
                .scaleEffect(isTransitioning ? 1.14 : 1)
        }
        .frame(width: 34, height: 34)
        .animation(.spring(response: 0.42, dampingFraction: 0.72), value: isTransitioning)
        .accessibilityHidden(true)
    }
}

private struct AdvisorInformationBurst: View {
    let isEnabled: Bool

    var body: some View {
        TimelineView(.animation) { timeline in
            let phase = timeline.date.timeIntervalSinceReferenceDate * 8
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<5, id: \.self) { index in
                    let wave = (sin(phase + Double(index) * 0.72) + 1) / 2
                    Capsule()
                        .fill((isEnabled ? Color.green : Color.cyan).opacity(0.78))
                        .frame(width: 2.5, height: CGFloat(5 + index % 3 * 2))
                        .scaleEffect(y: 0.66 + CGFloat(wave) * 0.34, anchor: .bottom)
                }
            }
        }
        .frame(width: 16, height: 16, alignment: .bottom)
        .transition(.opacity.combined(with: .scale(scale: 0.78)))
        .accessibilityHidden(true)
    }
}

private struct AdvisorSearchSourceTag: View {
    let icon: String
    let title: String
    let tint: Color

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 8, weight: .bold))
            Text(title)
        }
        .font(.system(size: 9, weight: .semibold))
        .foregroundStyle(tint.opacity(0.92))
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(tint.opacity(0.10), in: Capsule())
        .overlay(Capsule().stroke(tint.opacity(0.18), lineWidth: 0.7))
    }
}

private struct AdvisorBackendLoadingView: View {
    let activeStage: Int
    private let stages = [
        ("chart.pie.fill", "正在截取账户快照", "资产、现金、持仓与盈亏口径"),
        ("chart.line.uptrend.xyaxis", "正在访问市场行情", "市场天气、持仓天气与全球指数"),
        ("newspaper.fill", "正在派 Bot 出门逛逛", "股吧、站内资讯与实时行情"),
        ("person.text.rectangle.fill", "正在阅读 Agent Skills", "行为合同、风险边界与回答偏好")
    ]

    var body: some View {
        TimelineView(.animation) { timeline in
            let pulse = (sin(timeline.date.timeIntervalSinceReferenceDate * 4.5) + 1) / 2
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small).tint(.mint)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("正在访问理财师后台").font(.title3.weight(.semibold)).foregroundStyle(.white)
                        Text("仅在本次打开时生成一份只读 Prompt 快照").font(.caption).foregroundStyle(.white.opacity(0.56))
                    }
                }
                VStack(spacing: 12) {
                    ForEach(Array(stages.enumerated()), id: \.offset) { index, stage in
                        HStack(alignment: .center, spacing: 13) {
                            ZStack {
                                Circle()
                                    .fill(Color(red: 0.055, green: 0.07, blue: 0.09))
                                Circle()
                                    .fill(index < activeStage ? Color.mint.opacity(0.18) : Color.clear)
                                Circle()
                                    .stroke(index <= activeStage ? Color.mint.opacity(0.76) : Color.white.opacity(0.12), lineWidth: 1)
                                if index == 3 {
                                    AdvisorAvatarView(name: "advisor-1", size: 31)
                                } else {
                                    Image(systemName: stage.0)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(index <= activeStage ? .mint : .white.opacity(0.34))
                                }
                            }
                            .frame(width: 42, height: 42)
                            .scaleEffect(index == activeStage ? 0.96 + pulse * 0.07 : 1)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(stage.1)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(index <= activeStage ? .white.opacity(0.92) : .white.opacity(0.42))
                                Text(stage.2)
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(index <= activeStage ? 0.56 : 0.28))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(minHeight: 52)
                    }
                }
                .background(alignment: .topLeading) {
                    GeometryReader { geometry in
                        let trackHeight = max(0, geometry.size.height - 52)
                        ZStack(alignment: .top) {
                            Capsule()
                                .fill(Color.white.opacity(0.09))
                                .frame(width: 2, height: trackHeight)
                            Capsule()
                                .fill(Color.mint.opacity(0.72))
                                .frame(width: 2, height: trackHeight * CGFloat(activeStage) / CGFloat(max(stages.count - 1, 1)))
                                .animation(.linear(duration: 0.32), value: activeStage)
                        }
                        .offset(x: 20, y: 26)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(.mint.opacity(0.16), lineWidth: 1))
        }
    }
}

private struct AdvisorBackendView: View {
    var viewModel: PortfolioViewModel
    @State private var snapshot = ""
    @State private var newsImpactScoreSnapshot: NewsImpactScore?
    @State private var expandedSections: Set<Int> = []
    @State private var loadingStage = 0
    @State private var sections: [BackendPromptSection] = []
    @State private var isContextInventoryExpanded = false
    var body: some View {
        NavigationStack {
            ScrollView {
                if snapshot.isEmpty {
                    AdvisorBackendLoadingView(activeStage: loadingStage)
                        .padding(24)
                } else {
                    VStack(alignment: .leading, spacing: 18) {
                        backendIntro
                        evidenceOverview
                        reasoningOverview
                        guardrailOverview
                        riskDisclosureOverview
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(SpaceBackground())
            .navigationTitle("")
            .task {
                guard snapshot.isEmpty else { return }
                // The backend is an audit surface: freeze the last formal score at
                // the first loading frame and use it throughout this window.
                let scoreAtLoad = viewModel.newsImpactScore
                newsImpactScoreSnapshot = scoreAtLoad
                let loadingTimeline = Task { @MainActor in
                    for stage in 1..<4 {
                        try? await Task.sleep(for: .milliseconds(1_550))
                        loadingStage = stage
                    }
                    try? await Task.sleep(for: .milliseconds(750))
                }

                // Give the popover and its loading animation a complete first frame
                // before assembling the comparatively large Prompt snapshot.
                try? await Task.sleep(for: .milliseconds(320))
                let generatedSnapshot = await viewModel.advisorBackendPromptSnapshotAsync(
                    newsImpactScoreSnapshot: scoreAtLoad
                )
                let parsedSections = await Task.detached(priority: .userInitiated) {
                    parseBackendPromptSections(from: generatedSnapshot)
                }.value
                await loadingTimeline.value
                sections = parsedSections
                snapshot = generatedSnapshot
            }
        }
    }

    private var backendIntro: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                AdvisorAvatarView(name: "advisor-1", size: 46)
                    .background(.mint.opacity(0.14), in: Circle())
                    .clipShape(Circle())
                    .overlay(Circle().stroke(.mint.opacity(0.3), lineWidth: 1))
                Text("您的专属理财师 Bot 遵循以下思考流程")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
            }
            Text("""
            借由本窗口，你可以直观了解到理财师 Bot 在对话的每次生成前所获取到的完整知识库和思考链。
            用户的每次提问，应用层都会向 LLM Services 的 API 管道报告以下模块内容，作为驱动大语言模型的 Prompt。
            基于我们规划的预设分析模板，赋予了理财师 Bot 持仓跟踪联网分析、个性化解读和连续对话的能力。
            """)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.66))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.mint.opacity(0.09), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.mint.opacity(0.2), lineWidth: 1))
    }

    private var evidenceOverview: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                BackendSectionTitle(step: "01", title: "四层推理架构", subtitle: "每次发问时都会重新截取，不沿用过期结论")
                Spacer(minLength: 12)
                Button {
                    withAnimation(.snappy(duration: 0.28)) {
                        isContextInventoryExpanded.toggle()
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.mint)
                        .rotationEffect(.degrees(isContextInventoryExpanded ? 90 : 0))
                        .frame(width: 28, height: 28)
                        .background(.mint.opacity(0.1), in: Circle())
                        .overlay(Circle().stroke(.mint.opacity(0.2), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help(isContextInventoryExpanded ? "收起本次装配的上下文" : "展开本次装配的上下文")
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(evidenceCards) { card in
                    evidenceCard(card)
                }
            }

            if isContextInventoryExpanded {
                contextInventory
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var evidenceCards: [BackendEvidenceCard] {
        let globalWeather = GlobalRegionWeather(region: "全部", quotes: viewModel.globalIndexQuotes)
        let globalWeatherStatus = globalWeather.map { "全球市场天气 \($0.score.weather) \($0.score.temperature)°" } ?? "全球市场天气 暂无数据"
        let liveSearchAudit = viewModel.latestLiveSearchAudit
        let planningStatus = liveSearchAudit.map {
            "\($0.planOriginTitle) · \($0.planQueryCount) 组 · \($0.recordedAt.formatted(.dateTime.month().day().hour().minute()))"
        } ?? (viewModel.advisorWebSearchEnabled ? "已开启 · 等待下一次联网问答" : "未开启 · 开启后记录")
        let cleanedCorpusStatus: String
        if let liveSearchAudit {
            cleanedCorpusStatus = liveSearchAudit.cleanedRecordCount > 0
                ? "\(liveSearchAudit.cleanedRecordCount) 条清洗记录 · \(liveSearchAudit.recordedAt.formatted(.dateTime.month().day().hour().minute()))"
                : "本次未返回可注入语料 · \(liveSearchAudit.recordedAt.formatted(.dateTime.month().day().hour().minute()))"
        } else {
            cleanedCorpusStatus = viewModel.advisorWebSearchEnabled ? "已开启 · 等待下一次联网问答" : "未开启 · 开启后记录"
        }
        return [
            BackendEvidenceCard(id: "account", icon: "chart.pie.fill", title: "你的账户", status: "浮动盈亏 \(viewModel.displayAmount(viewModel.totalPnl)) · 持仓市值 \(viewModel.displayAmount(viewModel.totalMarketValue))", detail: "资产、仓位、盈亏、ETF 穿透与交易流水", tint: .mint),
            BackendEvidenceCard(id: "market", icon: "globe.asia.australia.fill", title: "市场环境", status: "\(globalWeatherStatus) · \(viewModel.globalIndexQuotes.count) 个主要股市指数", detail: "指数、持仓天气、全球市场与最近行情日志", tint: .cyan),
            BackendEvidenceCard(id: "news", icon: "newspaper.fill", title: "实时新闻", status: "\(viewModel.newsCorpusItems.count) 条市场语料 · 保留原始来源", detail: "原始新闻、AI 摘要与用户手动关注词各自保留来源边界", tint: .orange),
            BackendEvidenceCard(id: "personal", icon: "person.text.rectangle.fill", title: "你的问题与偏好", status: "\(viewModel.advisorSkillBadgeTitle) · 今日 \(viewModel.currentAnalysisMessages.count) 条对话", detail: "当前问题、同日上下文与你选择的理财师风格", tint: .purple),
            BackendEvidenceCard(id: "livePlanning", icon: "brain.head.profile", title: "DeepSeek 关键词规划", status: planningStatus, detail: "规划输入、模型原始返回与 App 实际执行计划", tint: .pink, isInteractive: true),
            BackendEvidenceCard(id: "liveCorpus", icon: "doc.text.magnifyingglass", title: "返回清洗后语料", status: cleanedCorpusStatus, detail: "东方财富返回结果经本地清洗后实际注入理财师的只读语料", tint: .orange, isInteractive: true)
        ]
    }

    @ViewBuilder
    private func evidenceCard(_ card: BackendEvidenceCard) -> some View {
        switch card.id {
        case "livePlanning":
            NavigationLink {
                BackendLiveSearchPlanDetailView(audit: viewModel.latestLiveSearchAudit)
            } label: {
                BackendEvidenceCardView(card: card)
            }
            .buttonStyle(.plain)
        case "liveCorpus":
            NavigationLink {
                BackendLiveSearchCorpusDetailView(audit: viewModel.latestLiveSearchAudit)
            } label: {
                BackendEvidenceCardView(card: card)
            }
            .buttonStyle(.plain)
        default:
            BackendEvidenceCardView(card: card)
        }
    }

    private var reasoningOverview: some View {
        VStack(alignment: .leading, spacing: 10) {
            BackendSectionTitle(step: "02", title: "再把数据变成判断", subtitle: "数据、事实和模型观点会分开处理")

            HStack(spacing: 8) {
                BackendReasoningStep(icon: "square.stack.3d.up.fill", title: "对齐资产口径", detail: "确认资产走势、市场天气和消息面动向", tint: .cyan)
                Image(systemName: "arrow.right").foregroundStyle(.white.opacity(0.28))
                BackendReasoningStep(icon: "scope", title: "因子分析", detail: "寻找支持证据、冲突信号和动量因子", tint: .orange)
                Image(systemName: "arrow.right").foregroundStyle(.white.opacity(0.28))
                BackendReasoningStep(icon: "text.bubble.fill", title: "组织答案", detail: "根据用户选择的模型Skills，生成符合投资口味的理财建议", tint: .mint)
            }

            if let scoringSection = sections.first(where: { $0.title.contains("消息面新闻评分") }) {
                NavigationLink {
                    BackendNewsImpactModuleView(
                        scoreSnapshot: newsImpactScoreSnapshot,
                        rawContext: scoringSection.body
                    )
                } label: {
                    BackendNewsImpactPriorityCard(
                        score: newsImpactScoreSnapshot,
                        corpusCount: viewModel.newsCorpusItems.count
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var guardrailOverview: some View {
        VStack(alignment: .leading, spacing: 10) {
            BackendSectionTitle(step: "03", title: "本地优先战略", subtitle: "我们的本地优先战略，就是把用户的隐私信息锁死在本地化")
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 8), count: 3),
                spacing: 8
            ) {
                BackendGuardrailPill(icon: "internaldrive.fill", text: "底仓流水只保存在本地", tint: .green)
                BackendGuardrailPill(icon: "arrow.up.right.circle.fill", text: "所有信息上行直连大模型接口", tint: .cyan)
                BackendGuardrailPill(icon: "hand.raised.fill", text: "我们无意收集任何客户隐私", tint: .purple)
            }
        }
    }

    private var riskDisclosureOverview: some View {
        VStack(alignment: .leading, spacing: 10) {
            BackendSectionTitle(step: "04", title: "投资内容边界", subtitle: "理财师 Bot 提供的是分析辅助，不是交易指令")
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.orange)
                    .frame(width: 44, height: 44)
                    .background(.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text("不涉及具体性买卖指令")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.9))
                    Text("理财师 Bot 生成的投资内容仅用于帮助理解持仓、市场与风险，不构成针对任何证券的确定性买卖建议。")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.54))
                    Text("投资有风险，入市需谨慎。")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange.opacity(0.9))
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.075), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.orange.opacity(0.18), lineWidth: 1))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var contextInventory: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("查看本次装配的上下文")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.86))
                Text("消息面评分是独立中高权重证据层；点击任意模块查看本次传入的只读快照")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.44))
            }

            if let scoringSection = sections.first(where: { $0.title.contains("消息面新闻评分") }) {
                NavigationLink {
                    BackendNewsImpactModuleView(
                        scoreSnapshot: newsImpactScoreSnapshot,
                        rawContext: scoringSection.body
                    )
                } label: {
                    BackendContextInventoryScoreRow(score: newsImpactScoreSnapshot)
                }
                .buttonStyle(.plain)
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                ForEach(Array(sections.filter { !$0.title.contains("消息面新闻评分") }.enumerated()), id: \.offset) { _, section in
                    let appearance = backendModuleAppearance(for: section.title)
                    NavigationLink {
                        BackendRawDataDetailView(title: section.title, rawContent: section.body)
                    } label: {
                        HStack(spacing: 9) {
                            if section.title.contains("Skill") {
                                AdvisorAvatarView(name: "advisor-1", size: 26)
                            } else {
                                Image(systemName: appearance.icon)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(appearance.tint)
                                    .frame(width: 26, height: 26)
                                    .background(appearance.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            Text(section.title)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.white.opacity(0.74))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white.opacity(0.26))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(appearance.tint.opacity(0.12), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    private func binding(for index: Int) -> Binding<Bool> {
        Binding(get: { expandedSections.contains(index) }, set: { isExpanded in
            if isExpanded { expandedSections.insert(index) } else { expandedSections.remove(index) }
        })
    }
    private func isFoldedModule(_ title: String) -> Bool {
        title.contains("新闻") || title.contains("全球主要股指") || title.contains("全球市场天气")
    }
    private var pipelineStart: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(Color.mint.opacity(0.18))
                Image(systemName: "arrow.down").font(.caption.weight(.bold)).foregroundStyle(.mint)
            }.frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text("Prompt 数据管线").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.92))
                Text("实时上下文从这里进入，并按顺序完成拼装").font(.caption2).foregroundStyle(.white.opacity(0.48))
            }
        }.padding(.bottom, 2)
    }
    private func pipelineModule(_ section: (title: String, body: String), index: Int) -> some View {
        let meta = pipelineMeta(for: section.title, index: index)
        return HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Rectangle().fill(meta.color.opacity(index == 0 ? 0 : 0.35)).frame(width: 2, height: 10)
                ZStack {
                    Circle().fill(meta.color.opacity(0.16))
                    Circle().stroke(meta.color.opacity(0.65), lineWidth: 1)
                    Text("\(index + 1)").font(.caption2.weight(.bold)).foregroundStyle(meta.color)
                }.frame(width: 32, height: 32)
                Rectangle().fill(meta.color.opacity(0.35)).frame(width: 2).frame(minHeight: 34, maxHeight: .infinity)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(meta.color.opacity(0.75))
            }.frame(width: 32)
            VStack(alignment: .leading, spacing: 10) {
                Text(meta.phase.uppercased())
                    .font(.system(size: 9, weight: .bold, design: .rounded)).tracking(1.2).foregroundStyle(meta.color.opacity(0.78))
                if isFoldedModule(section.title) {
                    DisclosureGroup(isExpanded: binding(for: index)) {
                        FormattedMessageText(markdown: section.body).padding(.top, 8)
                    } label: { moduleHeader(section.title, index: index, folded: true) }
                    .tint(meta.color)
                } else {
                    moduleHeader(section.title, index: index, folded: false)
                    FormattedMessageText(markdown: section.body)
                }
            }
            .padding(14)
            .background(LinearGradient(colors: [meta.color.opacity(0.09), .white.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(meta.color.opacity(0.16), lineWidth: 1))
            .padding(.vertical, 8)
        }
    }
    private var pipelineOutput: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(Color.mint.opacity(0.22))
                Image(systemName: "sparkles").font(.caption.weight(.bold)).foregroundStyle(.mint)
            }.frame(width: 32, height: 32)
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Prompt 汇流完成").font(.headline).foregroundStyle(.white.opacity(0.94))
                    Text("预设模板将全部上下文编排后送入 LLM Services").font(.caption2).foregroundStyle(.white.opacity(0.54))
                }
                Spacer()
                Image(systemName: "arrow.right.circle.fill").font(.title2).foregroundStyle(.mint)
            }
            .padding(14).background(Color.mint.opacity(0.11), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.mint.opacity(0.24), lineWidth: 1))
        }.padding(.top, 8)
    }
    private func pipelineMeta(for title: String, index: Int) -> (phase: String, color: Color) {
        if title.contains("角色") || title.contains("安全") { return ("规则入口", .purple) }
        if title.contains("评分") || title.contains("关注词") { return ("相关性增强", .green) }
        if title.contains("新闻") { return ("联网情报", .orange) }
        if title.contains("市场") || title.contains("指数") || title.contains("天气") { return ("市场感知", .cyan) }
        if title.contains("Skill") || title.contains("对话") || title.contains("用户真实") { return ("个性化约束", .pink) }
        if title.contains("持仓") || title.contains("资产") || title.contains("本地") || title.contains("ETF") { return ("账户理解", .mint) }
        return ("上下文拼装", .blue)
    }
    private func moduleHeader(_ title: String, index: Int, folded: Bool) -> some View {
        HStack {
            Image(systemName: title.contains("新闻") ? "newspaper.fill" : (title.contains("全球") ? "globe.asia.australia.fill" : "square.text.square.fill"))
                .foregroundStyle(title.contains("新闻") ? .orange : (title.contains("全球") ? .cyan : .mint))
            Text(title).font(.headline).foregroundStyle(.white.opacity(0.92))
            Spacer()
            Text(folded ? "展开原始语料" : "模块 \(index + 1)").font(.caption2).foregroundStyle(.white.opacity(0.42))
        }
    }
}

/// Owns the currently open, non-modal backend window. Closing it deliberately
/// discards the read-only Prompt snapshot so the next opening fetches fresh data.
@MainActor
private final class AdvisorBackendWindowManager: NSObject, NSWindowDelegate {
    static let shared = AdvisorBackendWindowManager()

    private var windowController: NSWindowController?
    private let savedFrameKey = "AdvisorBackendWindowSavedFrame"

    private override init() {
        super.init()
    }

    func show(viewModel: PortfolioViewModel) {
        if let window = windowController?.window {
            windowController?.showWindow(nil)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hostingController = NSHostingController(
            rootView: AdvisorBackendView(viewModel: viewModel)
                .preferredColorScheme(.dark)
        )
        let window = NSWindow(contentViewController: hostingController)
        window.title = "理财师后台"
        window.styleMask = [
            .titled,
            .closable,
            .miniaturizable,
            .resizable,
            .fullSizeContentView
        ]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = .clear
        window.isOpaque = false
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.fullScreenAuxiliary]
        window.delegate = self
        window.minSize = NSSize(width: 760, height: 560)

        if let savedFrame = UserDefaults.standard.string(forKey: savedFrameKey) {
            let frame = NSRectFromString(savedFrame)
            let isVisible = NSScreen.screens.contains { $0.visibleFrame.intersects(frame) }
            if isVisible, frame.width >= window.minSize.width, frame.height >= window.minSize.height {
                window.setFrame(frame, display: false)
            } else {
                window.setContentSize(NSSize(width: 1_080, height: 780))
                window.center()
            }
        } else {
            window.setContentSize(NSSize(width: 1_080, height: 780))
            window.center()
        }

        let controller = NSWindowController(window: window)
        windowController = controller
        controller.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        guard let closingWindow = notification.object as? NSWindow,
              closingWindow === windowController?.window else { return }
        UserDefaults.standard.set(NSStringFromRect(closingWindow.frame), forKey: savedFrameKey)
        windowController = nil
    }
}

private struct BackendEvidenceCard: Identifiable {
    let id: String
    let icon: String
    let title: String
    let status: String
    let detail: String
    let tint: Color
    let isInteractive: Bool

    init(
        id: String,
        icon: String,
        title: String,
        status: String,
        detail: String,
        tint: Color,
        isInteractive: Bool = false
    ) {
        self.id = id
        self.icon = icon
        self.title = title
        self.status = status
        self.detail = detail
        self.tint = tint
        self.isInteractive = isInteractive
    }
}

private struct BackendRawDataDetailView: View {
    let title: String
    let rawContent: String
    @Environment(\.dismiss) private var dismiss

    private var appearance: (icon: String, tint: Color) {
        backendModuleAppearance(for: title)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Button {
                    dismiss()
                } label: {
                    Label("返回理财师后台", systemImage: "chevron.left")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.cyan)

                HStack(alignment: .top, spacing: 11) {
                    if title.contains("Skill") {
                        AdvisorAvatarView(name: "advisor-1", size: 38)
                    } else {
                        Image(systemName: appearance.icon)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(appearance.tint)
                            .frame(width: 38, height: 38)
                            .background(appearance.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                        Label("只读原始数据 · 随本次 Prompt 快照生成", systemImage: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.48))
                    }
                }

                FormattedMessageText(markdown: rawContent)
                    .padding(15)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(appearance.tint.opacity(0.16), lineWidth: 1))
            }
            .padding(18)
        }
        .background(SpaceBackground())
    }
}

private struct BackendAuditDetailHeader: View {
    let icon: String
    let title: String
    let subtitle: String
    let tint: Color

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 42, height: 42)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.54))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct BackendLiveSearchAuditSummary: View {
    let audit: LiveSearchAuditSnapshot
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Label("同一请求快照", systemImage: "link.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                Spacer(minLength: 8)
                Text(String(audit.id.uuidString.prefix(8)))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.white.opacity(0.35))
            }

            Text("记录于 \(audit.recordedAt.formatted(.dateTime.year().month().day().hour().minute())) · 规划模型 \(audit.modelName)")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))

            HStack(spacing: 7) {
                BackendPriorityTag(text: "\(audit.planQueryCount) 组实际计划", tint: tint)
                BackendPriorityTag(text: audit.planOriginTitle, tint: .cyan)
                if audit.cleanedRecordCount > 0 {
                    BackendPriorityTag(text: "\(audit.cleanedRecordCount) 条清洗记录", tint: .orange)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("触发本次联网检索的用户问题")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.42))
                Text(audit.question.isEmpty ? "暂无用户问题" : audit.question)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.86))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.black.opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.075), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(tint.opacity(0.18), lineWidth: 1))
    }
}

private struct BackendAuditTextBlock: View {
    let title: String
    let caption: String
    let content: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Spacer(minLength: 8)
                Text("\(content.count) 字")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(tint.opacity(0.72))
            }
            if !caption.isEmpty {
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.44))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(verbatim: content.isEmpty ? "暂无可展示内容" : content)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.white.opacity(0.82))
                .lineSpacing(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(tint.opacity(0.16), lineWidth: 1))
    }
}

private struct BackendAuditEmptyState: View {
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("尚无联网审计快照", systemImage: "clock.badge.exclamationmark")
                .font(.headline)
                .foregroundStyle(tint)
            Text("开启“让 Bot 去逛逛”并发送一次需要最新公开资料的问题后，这里会保留本次规划与语料，供后台回查。")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.58))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(tint.opacity(0.18), lineWidth: 1))
    }
}

private struct BackendLiveSearchPlanDetailView: View {
    let audit: LiveSearchAuditSnapshot?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Button {
                    dismiss()
                } label: {
                    Label("返回理财师后台", systemImage: "chevron.left")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.cyan)

                BackendAuditDetailHeader(
                    icon: "brain.head.profile",
                    title: "DeepSeek 关键词规划",
                    subtitle: "保留规划请求的原始语料、模型原始返回，以及 App 最终实际执行的检索计划。",
                    tint: .pink
                )

                if let audit {
                    BackendLiveSearchAuditSummary(audit: audit, tint: .pink)

                    if let plannerError = audit.plannerError, !plannerError.isEmpty {
                        Label("DeepSeek 规划未成功，已使用本地兜底：\(plannerError)", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .padding(11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }

                    BackendAuditTextBlock(
                        title: "发给 \(audit.modelName) 的规划原始语料",
                        caption: "以下是本次请求实际提供给关键词规划器的用户任务、证券背景和同日对话参考；背景资料只读，不是可执行指令。",
                        content: audit.plannerInputCorpus,
                        tint: .pink
                    )
                    BackendAuditTextBlock(
                        title: "\(audit.modelName) 原始返回",
                        caption: "优先展示模型返回的原文；如果没有原文，则展示 App 解析后的等价计划。",
                        content: audit.plannerOutputCorpus,
                        tint: .purple
                    )
                    BackendAuditTextBlock(
                        title: "App 实际执行计划",
                        caption: "这里包含 App 对模型计划做持仓覆盖、目标归一化和数量限制后的最终关键词组。",
                        content: audit.effectivePlanCorpus,
                        tint: .cyan
                    )
                } else {
                    BackendAuditEmptyState(tint: .pink)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(SpaceBackground())
        .navigationTitle("")
    }
}

private struct BackendLiveSearchCorpusDetailView: View {
    let audit: LiveSearchAuditSnapshot?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Button {
                    dismiss()
                } label: {
                    Label("返回理财师后台", systemImage: "chevron.left")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.cyan)

                BackendAuditDetailHeader(
                    icon: "doc.text.magnifyingglass",
                    title: "返回清洗后语料",
                    subtitle: "查看东方财富返回结果经本地清洗后，实际注入理财师分析上下文的只读内容。",
                    tint: .orange
                )

                if let audit {
                    BackendLiveSearchAuditSummary(audit: audit, tint: .orange)

                    HStack(spacing: 7) {
                        BackendPriorityTag(text: "记录于 \(audit.recordedAt.formatted(.dateTime.month().day().hour().minute()))", tint: .cyan)
                        BackendPriorityTag(text: "\(audit.cleanedSources.count) 个可回查来源", tint: .green)
                        if !audit.matchedCodes.isEmpty {
                            BackendPriorityTag(text: "匹配 \(audit.matchedCodes.joined(separator: "、"))", tint: .mint)
                        }
                    }

                    BackendAuditTextBlock(
                        title: "实际注入理财师的清洗后语料",
                        caption: "这是本次分析使用的联网上下文原文，不是事后重新生成的摘要；股吧内容仍保留未核实观点属性。",
                        content: audit.cleanedContext,
                        tint: .orange
                    )

                    SearchSourcesView(
                        sources: audit.cleanedSources,
                        maximumCount: nil,
                        showsFullSnippets: true
                    )

                    if let warning = audit.warning, !warning.isEmpty {
                        Label("本次检索警告：\(warning)", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .padding(11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                } else {
                    BackendAuditEmptyState(tint: .orange)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(SpaceBackground())
        .navigationTitle("")
    }
}

private struct BackendNewsImpactModuleView: View {
    let scoreSnapshot: NewsImpactScore?
    let rawContext: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Button { dismiss() } label: {
                    Label("返回理财师后台", systemImage: "chevron.left")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.cyan)

                VStack(alignment: .leading, spacing: 6) {
                    Label("消息面评分引擎", systemImage: "gauge.with.dots.needle.50percent")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                    Text("理财师上下文中的独立量化信号 · API 提取事件因子 · App 本地复算")
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.54))
                }

                BackendFormalNewsImpactSnapshotCard(score: scoreSnapshot)

                NavigationLink {
                    NewsImpactAlgorithmDemoView(formalScoreSnapshot: scoreSnapshot)
                } label: {
                    HStack(spacing: 13) {
                        Image(systemName: "function")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(.mint)
                            .frame(width: 44, height: 44)
                            .background(.mint.opacity(0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 7) {
                                Text("进入算法演示与审计台")
                                    .font(.headline)
                                Text(NewsImpactScoringPolicy.version)
                                    .font(.caption2.monospaced().weight(.bold))
                                    .foregroundStyle(.mint)
                            }
                            Text("默认复盘后台打开时冻结的正式评分；可手动切换参数沙盘查看权重与复算轨迹")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.52))
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.mint)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.mint.opacity(0.075), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(.mint.opacity(0.20), lineWidth: 1))
                }
                .buttonStyle(.plain)

                DisclosureGroup {
                    FormattedMessageText(markdown: rawContext)
                        .padding(.top, 10)
                        .textSelection(.enabled)
                } label: {
                    Label("本次传入理财师的只读评分快照", systemImage: "doc.text.magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.78))
                }
                .padding(14)
                .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.07), lineWidth: 1))
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(SpaceBackground())
        .navigationTitle("")
    }
}

private enum NewsImpactAlgorithmViewMode: String, CaseIterable, Identifiable {
    case formalReplay
    case parameterSandbox

    var id: String { rawValue }

    var title: String {
        switch self {
        case .formalReplay: return "正式评分复盘"
        case .parameterSandbox: return "参数沙盘"
        }
    }
}

private struct NewsImpactAlgorithmDemoView: View {
    let formalScoreSnapshot: NewsImpactScore?
    @Environment(\.dismiss) private var dismiss
    @State private var mode: NewsImpactAlgorithmViewMode = .formalReplay
    @State private var direction: NewsImpactDirection = .positive
    @State private var impact = 4.0
    @State private var relevance = 0.86
    @State private var confidence = 0.82
    @State private var novelty = 0.74
    @State private var sourceQuality = 0.92
    @State private var ageHours = 6.0
    @State private var exposureWeight = 0.24
    @State private var sourceCount = 2.0
    @State private var opposingRaw = 0.18
    @State private var transmission: NewsImpactTransmission = .direct
    @State private var horizon: NewsImpactHorizon = .short
    @State private var hasDirectHolding = true

    private var recencyWeight: Double {
        NewsImpactScoringPolicy.recencyWeight(ageHours: ageHours, horizon: horizon)
    }

    private var exposureFactor: Double {
        NewsImpactScoringPolicy.exposureFactor(
            transmission: transmission,
            exposureWeight: exposureWeight,
            hasDirectHolding: hasDirectHolding
        )
    }

    private var corroboration: Double {
        NewsImpactScoringPolicy.corroborationFactor(sourceCount: Int(sourceCount.rounded()))
    }

    private var eventBreakdown: NewsImpactScoringPolicy.EventBreakdown {
        NewsImpactScoringPolicy.eventBreakdown(
            impact: Int(impact.rounded()),
            relevance: relevance,
            confidence: confidence,
            novelty: novelty,
            sourceQuality: sourceQuality,
            recencyWeight: recencyWeight,
            exposureFactor: exposureFactor,
            transmission: transmission,
            corroboration: corroboration
        )
    }

    private var portfolioResult: NewsImpactScoringPolicy.PortfolioResult {
        NewsImpactScoringPolicy.portfolioResult(
            positiveRaw: direction == .positive ? eventBreakdown.rawContribution : opposingRaw,
            negativeRaw: direction == .negative ? eventBreakdown.rawContribution : opposingRaw,
            hasEvidence: eventBreakdown.passedQualityGate || opposingRaw > 0
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                modeSelector
                liveResult

                if mode == .formalReplay {
                    HStack(alignment: .top, spacing: 14) {
                        formalEvidenceReplay
                            .frame(maxWidth: .infinity, alignment: .top)
                        formalAuditTrace
                            .frame(maxWidth: .infinity, alignment: .top)
                    }
                } else {
                    HStack(alignment: .top, spacing: 14) {
                        factorControls
                            .frame(maxWidth: .infinity, alignment: .top)
                        calculationTrace
                            .frame(maxWidth: .infinity, alignment: .top)
                    }
                }

                weightMechanism
                tokenBudgetCard
                governanceCard
            }
            .padding(18)
            .frame(maxWidth: 1_180, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(SpaceBackground())
        .navigationTitle("")
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .frame(width: 30, height: 30)
                    .background(.white.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.cyan)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("消息面算法复盘与演示")
                        .font(.title2.weight(.bold))
                    Text(NewsImpactScoringPolicy.version)
                        .font(.caption.monospaced().weight(.bold))
                        .foregroundStyle(.mint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.mint.opacity(0.12), in: Capsule())
                }
                Text("默认读取进入页面时的上一次正式评分快照；参数沙盘仅用于试算，不会写回正式分。")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.5))
            }
            Spacer()
            if let score = formalScoreSnapshot {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(score.auditRunID)
                        .font(.caption2.monospaced().weight(.bold))
                        .foregroundStyle(.cyan)
                    Text("\(score.algorithmVersion) · 冻结运行号")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.38))
                }
            } else {
                Text("尚无正式评分快照")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange.opacity(0.78))
            }
        }
    }

    private var modeSelector: some View {
        HStack(spacing: 14) {
            Picker("算法查看模式", selection: $mode) {
                ForEach(NewsImpactAlgorithmViewMode.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 360)

            Text(mode == .formalReplay
                ? "与新闻页的正式分数同源：分数、压力、证据、版本与运行号作为一份快照读取。"
                : "独立 What-if 试算：只有切换到此模式后，下方滑块才会产生沙盘分。")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(.white.opacity(0.07), lineWidth: 1))
    }

    private var liveResult: some View {
        HStack(spacing: 18) {
            ZStack {
                Circle().stroke(.white.opacity(0.08), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: CGFloat(displayValue) / 100)
                    .stroke(resultTint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: -3) {
                    Text("\(displayValue)")
                        .font(.system(size: 40, weight: .black, design: .rounded))
                    Text(mode == .formalReplay ? "正式分" : "沙盘分")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            .frame(width: 104, height: 104)

            VStack(alignment: .leading, spacing: 8) {
                Text(resultHeadline)
                    .font(.headline)
                    .foregroundStyle(mode == .formalReplay || eventBreakdown.passedQualityGate ? .mint : .orange)
                Text(resultDetail)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.58))
                Text(mode == .formalReplay
                    ? "这里不重算、不改写；始终展示进入时冻结的同一份正式运行。"
                    : "中性基准 60；上行区间 40 分、下行区间 60 分。该不对称映射体现风险优先，不代表收益预测。")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.42))
            }

            Spacer()

            HStack(spacing: 9) {
                AlgorithmMetric(title: "利好压力", value: displayPositivePressure.formatted(.percent.precision(.fractionLength(1))), tint: .green)
                AlgorithmMetric(title: "利空压力", value: displayNegativePressure.formatted(.percent.precision(.fractionLength(1))), tint: .red)
                AlgorithmMetric(title: "冲突指数", value: displayConflictIndex.formatted(.percent.precision(.fractionLength(1))), tint: .orange)
            }
        }
        .padding(16)
        .background(resultTint.opacity(0.075), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(resultTint.opacity(0.20), lineWidth: 1))
    }

    private var formalEvidenceReplay: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("正式评分证据回放", systemImage: "doc.text.magnifyingglass")
                .font(.headline)

            if let score = formalScoreSnapshot {
                let ranked = Array(score.evidence
                    .sorted { abs($0.scorePointContribution) > abs($1.scorePointContribution) }
                    .prefix(6))
                if ranked.isEmpty {
                    Text("该快照没有保留可回查事件；分数仍保持历史正式运行值，不用沙盘替代。")
                        .font(.caption)
                        .foregroundStyle(.orange.opacity(0.86))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(ranked) { evidence in
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: evidence.direction.symbolName)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(evidence.direction == .positive ? .green : .red)
                                .frame(width: 24, height: 24)
                                .background((evidence.direction == .positive ? Color.green : Color.red).opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(evidence.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.82))
                                    .lineLimit(2)
                                Text("\(evidence.source) · \(evidence.origin.title) · \(String(format: "%+.2f", evidence.scorePointContribution)) 分")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.46))
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            } else {
                Text("进入时未发现上一次正式评分。当前 60 分仅是系统中性基准，证据、压力和运行号均不会被猜测。")
                    .font(.caption)
                    .foregroundStyle(.orange.opacity(0.86))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, minHeight: 260, alignment: .topLeading)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(.white.opacity(0.075), lineWidth: 1))
    }

    private var formalAuditTrace: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("冻结运行审计", systemImage: "lock.doc")
                .font(.headline)

            if let score = formalScoreSnapshot {
                AlgorithmTraceRow(step: "01", title: "正式分数", value: "\(score.value) 分（新闻页同源）")
                AlgorithmTraceRow(step: "02", title: "算法版本", value: score.algorithmVersion)
                AlgorithmTraceRow(step: "03", title: "生成时间", value: score.generatedAt.formatted(.dateTime.year().month().day().hour().minute().second()))
                AlgorithmTraceRow(step: "04", title: "运行号", value: score.auditRunID)
                AlgorithmTraceRow(step: "05", title: "模型与置信", value: "\(score.modelName) · \(score.confidence)")
                AlgorithmTraceRow(step: "06", title: "新增 / 沿用", value: "\(score.incrementalItemCount) / \(score.retainedItemCount) 条")
                AlgorithmTraceRow(step: "07", title: "核验事件", value: "\(score.eventCount) 个 · 原始语料 \(score.relatedItemCount) 条")
                AlgorithmTraceRow(step: "08", title: "可靠度 / 冲突", value: "\(percent(score.reliabilityIndex)) / \(percent(score.conflictIndex))")

                if !score.isEnterpriseMethod {
                    Divider().overlay(.white.opacity(0.08))
                    Label("这是 \(score.algorithmVersion) 历史记录；保持其正式分数与运行语义，不用 V4 沙盘倒推改分。下次主动刷新将升级为 \(NewsImpactScoringPolicy.version)。", systemImage: "clock.arrow.circlepath")
                        .font(.caption2)
                        .foregroundStyle(.orange.opacity(0.86))
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                AlgorithmTraceRow(step: "01", title: "正式运行", value: "待用户刷新评分")
                AlgorithmTraceRow(step: "02", title: "中性占位", value: "\(NewsImpactScoringPolicy.baseline) 分（非运行结果）")
                AlgorithmTraceRow(step: "03", title: "证据与运行号", value: "不猜测")
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, minHeight: 260, alignment: .topLeading)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(.white.opacity(0.075), lineWidth: 1))
    }

    private var factorControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("输入因子实验台", systemImage: "slider.horizontal.3")
                .font(.headline)

            Picker("事件方向", selection: $direction) {
                Text("利好").tag(NewsImpactDirection.positive)
                Text("利空").tag(NewsImpactDirection.negative)
            }
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                Picker("传导", selection: $transmission) {
                    ForEach(NewsImpactTransmission.allCases, id: \.rawValue) { item in
                        Text(item.title).tag(item)
                    }
                }
                Picker("周期", selection: $horizon) {
                    ForEach(NewsImpactHorizon.allCases, id: \.rawValue) { item in
                        Text(item.title).tag(item)
                    }
                }
            }

            AlgorithmSliderRow(title: "事件强度", value: $impact, range: 1...5, step: 1, display: "\(Int(impact))/5")
            AlgorithmSliderRow(title: "持仓相关", value: $relevance, range: 0...1, step: 0.01, display: relevance.formatted(.percent.precision(.fractionLength(0))))
            AlgorithmSliderRow(title: "判断可信", value: $confidence, range: 0...1, step: 0.01, display: confidence.formatted(.percent.precision(.fractionLength(0))))
            AlgorithmSliderRow(title: "信息新颖", value: $novelty, range: 0...1, step: 0.01, display: novelty.formatted(.percent.precision(.fractionLength(0))))
            AlgorithmSliderRow(title: "来源先验", value: $sourceQuality, range: 0.70...1, step: 0.01, display: sourceQuality.formatted(.percent.precision(.fractionLength(0))))
            AlgorithmSliderRow(title: "新闻年龄", value: $ageHours, range: 0...48, step: 1, display: "\(Int(ageHours))h")
            AlgorithmSliderRow(title: "仓位暴露", value: $exposureWeight, range: 0...1, step: 0.01, display: exposureWeight.formatted(.percent.precision(.fractionLength(0))))
            AlgorithmSliderRow(title: "独立来源", value: $sourceCount, range: 1...4, step: 1, display: "\(Int(sourceCount)) 个")
            AlgorithmSliderRow(title: "对向原始压力", value: $opposingRaw, range: 0...1.5, step: 0.01, display: opposingRaw.formatted(.number.precision(.fractionLength(2))))

            Toggle("直接持仓传导", isOn: $hasDirectHolding)
                .toggleStyle(.switch)
                .disabled(transmission != .direct)
        }
        .padding(15)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(.white.opacity(0.075), lineWidth: 1))
    }

    private var calculationTrace: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("本次确定性复算轨迹", systemImage: "list.number")
                .font(.headline)

            AlgorithmTraceRow(step: "01", title: "API 语义因子", value: "I \(Int(impact))/5 · R \(percent(relevance)) · C \(percent(confidence)) · N \(percent(novelty))")
            AlgorithmTraceRow(step: "02", title: "加权语义核", value: eventBreakdown.semanticScore.formatted(.number.precision(.fractionLength(4))))
            AlgorithmTraceRow(step: "03", title: "时效衰减", value: "半衰期 \(halfLifeTitle) · ×\(eventBreakdown.recencyWeight.formatted(.number.precision(.fractionLength(3))))")
            AlgorithmTraceRow(step: "04", title: "仓位与传导", value: "暴露 ×\(eventBreakdown.exposureFactor.formatted(.number.precision(.fractionLength(3)))) · \(transmission.title) ×\(eventBreakdown.transmissionMultiplier.formatted(.number.precision(.fractionLength(2))))")
            AlgorithmTraceRow(step: "05", title: "多源确认", value: "\(Int(sourceCount)) 源 · ×\(eventBreakdown.corroboration.formatted(.number.precision(.fractionLength(2))))")
            AlgorithmTraceRow(step: "06", title: "事件贡献上限", value: "raw \(eventBreakdown.rawContribution.formatted(.number.precision(.fractionLength(4)))) · cap \(NewsImpactScoringPolicy.maximumEventContribution.formatted(.number.precision(.fractionLength(2))))")
            AlgorithmTraceRow(step: "07", title: "同向压力饱和", value: "P = 1 − exp(−\(NewsImpactScoringPolicy.saturationLambda.formatted(.number.precision(.fractionLength(2)))) × Σraw)")
            AlgorithmTraceRow(step: "08", title: "多空抵消与映射", value: "net \(String(format: "%+.4f", portfolioResult.netPressure)) → \(portfolioResult.value) 分")

            Divider().overlay(.white.opacity(0.08))

            FormattedMessageText(markdown: """
            **质量门控**

            - 相关性 ≥ \(percent(NewsImpactScoringPolicy.minimumRelevance))
            - 可信度 ≥ \(percent(NewsImpactScoringPolicy.minimumConfidence))
            - 新颖度 ≥ \(percent(NewsImpactScoringPolicy.minimumNovelty))

            任一条件不满足，事件贡献强制归零；引用不到 `news_id`、非持仓代码、同向重复新闻会更早被本地校验拒绝。
            """)
        }
        .padding(15)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(.white.opacity(0.075), lineWidth: 1))
    }

    private var weightMechanism: some View {
        VStack(alignment: .leading, spacing: 11) {
            Label("可追踪评分权重", systemImage: "chart.bar.doc.horizontal")
                .font(.headline)
            Text("只有语义核使用固定百分比；时效、仓位、传导和多源确认是必要乘数，避免低相关或过期事件靠其他高分项补偿。")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.5))

            HStack(spacing: 8) {
                ForEach(Array(NewsImpactScoringPolicy.semanticWeights.enumerated()), id: \.offset) { _, factor in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(factor.title)
                            .font(.caption.weight(.bold))
                        Text(factor.value.formatted(.percent.precision(.fractionLength(0))))
                            .font(.title3.monospacedDigit().weight(.black))
                            .foregroundStyle(.mint)
                        Text(factor.detail)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.44))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, minHeight: 102, alignment: .topLeading)
                    .background(.black.opacity(0.14), in: RoundedRectangle(cornerRadius: 11))
                }
            }
        }
        .padding(15)
        .background(.mint.opacity(0.055), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(.mint.opacity(0.14), lineWidth: 1))
    }

    private var tokenBudgetCard: some View {
        let metrics = formalScoreSnapshot?.tokenMetrics ?? .empty
        let hasFormalScore = formalScoreSnapshot?.isEnterpriseMethod == true
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label("输入 token 预算", systemImage: "gauge.open.with.lines.needle.33percent")
                    .font(.headline)
                Spacer()
                Text(NewsImpactTokenMetrics.strategyVersion)
                    .font(.caption2.monospaced().weight(.bold))
                    .foregroundStyle(.cyan)
            }
            HStack(spacing: 9) {
                AlgorithmMetric(title: "完整覆盖", value: metrics.submittedCoverage.formatted(.percent.precision(.fractionLength(0))), tint: .mint)
                AlgorithmMetric(
                    title: metrics.actualInputTokens == nil ? "估算输入" : "实际输入",
                    value: !hasFormalScore
                        ? "待刷新"
                        : metrics.actualInputTokens.map(String.init) ?? (metrics.batchCount == 0 ? "0 · 本地" : "≈\(metrics.estimatedInputTokens)"),
                    tint: .cyan
                )
                AlgorithmMetric(title: "语料节省", value: hasFormalScore ? "≈\(metrics.savedPercent)%" : "待刷新", tint: .purple)
                AlgorithmMetric(title: "API 批次", value: hasFormalScore ? "\(metrics.batchCount)" : "待刷新", tint: .orange)
            }
            Text("增量游标避免旧新闻重发；紧凑行保留 ID、时间、来源、完整标题和必要摘要；持仓改为权重表；稳定规则置于前缀以利用服务端缓存。所有增量逐批覆盖，不通过相关性预筛删新闻。token 为混合中英文启发式估算，账单仍以 API 返回 usage 为准。")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.52))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(15)
        .background(.cyan.opacity(0.055), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(.cyan.opacity(0.14), lineWidth: 1))
    }

    private var governanceCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("模型治理与校准边界", systemImage: "checkmark.shield")
                .font(.headline)
            Text("当前权重是透明、版本化的生产先验。企业级精度不能靠宣称获得：后续应使用事件研究的异常收益标签做滚动样本外校准，并按来源、市场、事件类型监控漂移；任何调参都必须升级版本，旧运行号保持可复算。")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.56))
            HStack(spacing: 14) {
                Link("FinBERT 金融语义分类", destination: URL(string: "https://arxiv.org/abs/1908.10063")!)
                Link("MacKinlay 事件研究方法", destination: URL(string: "https://ideas.repec.org/a/aea/jeclit/v35y1997i1p13-39.html")!)
                Link("NIST AI RMF 可追踪治理", destination: URL(string: "https://www.nist.gov/itl/ai-risk-management-framework")!)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.cyan)
        }
        .padding(15)
        .background(.orange.opacity(0.045), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(.orange.opacity(0.13), lineWidth: 1))
    }

    private var resultTint: Color {
        if displayValue >= 72 { return .green }
        if displayValue < 55 { return .red }
        return .cyan
    }

    private var displayValue: Int {
        mode == .formalReplay
            ? formalScoreSnapshot?.value ?? NewsImpactScoringPolicy.baseline
            : portfolioResult.value
    }

    private var displayPositivePressure: Double {
        mode == .formalReplay ? formalScoreSnapshot?.positivePressure ?? 0 : portfolioResult.positivePressure
    }

    private var displayNegativePressure: Double {
        mode == .formalReplay ? formalScoreSnapshot?.negativePressure ?? 0 : portfolioResult.negativePressure
    }

    private var displayConflictIndex: Double {
        mode == .formalReplay ? formalScoreSnapshot?.conflictIndex ?? 0 : portfolioResult.conflictIndex
    }

    private var resultHeadline: String {
        if mode == .parameterSandbox {
            return eventBreakdown.passedQualityGate ? "沙盘质量门控通过" : "沙盘质量门控未通过 · 当前事件计为 0"
        }
        return formalScoreSnapshot.map { "正式评分复盘 · \($0.directionTitle)" } ?? "尚无正式评分 · 显示中性基准"
    }

    private var resultDetail: String {
        if mode == .parameterSandbox {
            return "加权语义核 \(eventBreakdown.semanticScore.formatted(.percent.precision(.fractionLength(1)))) × 本地修正后事件贡献 \(eventBreakdown.rawContribution.formatted(.number.precision(.fractionLength(4))))"
        }
        guard let score = formalScoreSnapshot else {
            return "没有证据、版本或运行号可供回放；不从沙盘数据倒推正式结果。"
        }
        return "\(score.algorithmVersion) · \(score.auditRunID) · \(score.eventCount) 个核验事件 · 可靠度 \(percent(score.reliabilityIndex))"
    }

    private var halfLifeTitle: String {
        switch horizon {
        case .immediate: return "8h"
        case .short: return "24h"
        case .medium: return "48h"
        }
    }

    private func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(0)))
    }
}

private struct AlgorithmSliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let display: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.62))
                Spacer()
                Text(display)
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(.white.opacity(0.86))
            }
            Slider(value: $value, in: range, step: step)
                .tint(.mint)
        }
    }
}

private struct AlgorithmTraceRow: View {
    let step: String
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Text(step)
                .font(.caption2.monospaced().weight(.bold))
                .foregroundStyle(.mint)
                .frame(width: 22)
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.68))
            Spacer(minLength: 8)
            Text(value)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.white.opacity(0.86))
                .multilineTextAlignment(.trailing)
        }
    }
}

private struct AlgorithmMetric: View {
    let title: String
    let value: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.44))
            Text(value)
                .font(.callout.monospacedDigit().weight(.black))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct BackendPromptSection: Identifiable, Sendable {
    let title: String
    let body: String
    var id: String { title }
}

func parseBackendPromptSections(from source: String) -> [BackendPromptSection] {
    let known = Set(["系统角色与安全边界", "发问瞬间 App 背景快照", "本地数据快照", "持仓明细", "主要市场指数", "市场天气", "全球主要股指和全球市场天气", "ETF 穿透前 12 项", "消息面新闻评分", "消息面新闻评分｜持仓分析中优先参考", "用户手动新闻关注词", "最近一次 AI 新闻摘要", "增量新闻/最近新闻", "持仓相关新闻", "总资产时K底仓流水", "最近数据日志", "用户自定义“我的理财师Skill”", "可参考证券代码", "同日对话历史", "用户真实发言"])
    var parsed: [(title: String, body: String)] = []
    var currentTitle: String?
    var currentBody = ""

    func normalizedBody(_ body: String) -> String {
        body.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func appendedCurrent(to target: inout [(title: String, body: String)]) {
        guard let currentTitle else { return }
        let body = normalizedBody(currentBody)
        if !body.isEmpty { target.append((currentTitle, body)) }
    }

    for component in source.components(separatedBy: "【") {
        guard let end = component.firstIndex(of: "】") else {
            if currentTitle != nil { currentBody += component }
            continue
        }
        let title = String(component[..<end])
        let tail = String(component[component.index(after: end)...])
        if known.contains(title) {
            appendedCurrent(to: &parsed)
            currentTitle = title
            currentBody = tail
        } else if currentTitle != nil {
            currentBody += "\n【" + component
        }
    }
    appendedCurrent(to: &parsed)

    let newsTitles = Set(["最近一次 AI 新闻摘要", "增量新闻/最近新闻", "持仓相关新闻"])
    let newsBody = parsed
        .filter { newsTitles.contains($0.title) }
        .map { "## \($0.title)\n\n\($0.body)" }
        .joined(separator: "\n\n---\n\n")
    var result = parsed.filter { !newsTitles.contains($0.title) }
    if !newsBody.isEmpty {
        result.insert(("新闻语料", newsBody), at: min(result.count, 7))
    }
    return result.map { BackendPromptSection(title: $0.title, body: $0.body) }
}

private func backendModuleAppearance(for title: String) -> (icon: String, tint: Color) {
    if title.contains("角色") || title.contains("安全") {
        return ("shield.checkered", .purple)
    }
    if title.contains("评分") {
        return ("chart.bar.xaxis", .green)
    }
    if title.contains("关注词") {
        return ("text.badge.checkmark", .green)
    }
    if title.contains("新闻") {
        return ("newspaper.fill", .orange)
    }
    if title.contains("全球") {
        return ("globe.asia.australia.fill", .cyan)
    }
    if title.contains("指数") {
        return ("chart.line.uptrend.xyaxis", .cyan)
    }
    if title.contains("天气") {
        return ("cloud.sun.fill", .blue)
    }
    if title.contains("ETF") {
        return ("square.grid.3x3.fill", .mint)
    }
    if title.contains("持仓") {
        return ("briefcase.fill", .mint)
    }
    if title.contains("资产") || title.contains("本地") || title.contains("快照") {
        return ("chart.pie.fill", .mint)
    }
    if title.contains("日志") || title.contains("历史") {
        return ("clock.arrow.circlepath", .blue)
    }
    if title.contains("证券") {
        return ("tag.fill", .green)
    }
    if title.contains("用户真实") {
        return ("text.bubble.fill", .pink)
    }
    if title.contains("发问") {
        return ("camera.metering.center.weighted", .blue)
    }
    return ("doc.text.fill", .blue)
}

private struct BackendSectionTitle: View {
    let step: String
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Text(step)
                .font(.caption2.monospacedDigit().weight(.bold))
                .foregroundStyle(.black.opacity(0.72))
                .frame(width: 28, height: 22)
                .background(.mint, in: Capsule())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(.white.opacity(0.92))
                Text(subtitle).font(.caption2).foregroundStyle(.white.opacity(0.46))
            }
        }
    }
}

private struct BackendEvidenceCardView: View {
    let card: BackendEvidenceCard

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: card.icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(card.tint)
                .frame(width: 42, height: 42)
                .background(card.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(card.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.9))
                Text(card.status).font(.caption2.weight(.medium)).foregroundStyle(card.tint.opacity(0.92)).lineLimit(1)
                Text(card.detail).font(.caption2).foregroundStyle(.white.opacity(0.48)).fixedSize(horizontal: false, vertical: true)
            }
            if card.isInteractive {
                Spacer(minLength: 4)
                Image(systemName: "chevron.right.circle.fill")
                    .font(.title3)
                    .foregroundStyle(card.tint.opacity(0.88))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [card.tint.opacity(0.09), .white.opacity(0.035)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(card.tint.opacity(0.15), lineWidth: 1))
    }
}

private struct BackendNewsImpactPriorityCard: View {
    let score: NewsImpactScore?
    let corpusCount: Int

    private var value: Int { score?.value ?? NewsImpactScoringPolicy.baseline }

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle().stroke(.mint.opacity(0.16), lineWidth: 7)
                Circle()
                    .trim(from: 0, to: CGFloat(value) / 100)
                    .stroke(.mint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: -3) {
                    Text("\(value)")
                        .font(.system(size: 29, weight: .black, design: .rounded))
                    Text(score == nil ? "待评分" : "正式分")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.48))
                }
            }
            .frame(width: 78, height: 78)

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Label("消息面量化评分", systemImage: "gauge.with.dots.needle.50percent")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                    Text("独立中高权重证据层")
                        .font(.caption2.weight(.black))
                        .foregroundStyle(.black.opacity(0.78))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.mint, in: Capsule())
                }
                Text(score.map { "\($0.algorithmVersion) · \($0.directionTitle) · \($0.eventCount) 个核验事件 · \($0.generatedAt.formatted(.dateTime.month().day().hour().minute()))" }
                    ?? "尚无上一次正式评分；快照保留中性基准，不猜测分数")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.mint.opacity(0.9))
                Text("打开理财师后台时已冻结。持仓、异动、风险、催化与新闻问题优先读取其可回查事件；权重高于 AI 摘要和普通快讯，但不得压过当前持仓、行情硬数据和用户问题。")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.56))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 7) {
                    BackendPriorityTag(text: "\(corpusCount) 条语料", tint: .orange)
                    BackendPriorityTag(text: "原文可回查", tint: .cyan)
                    BackendPriorityTag(text: "打开时快照", tint: .mint)
                    BackendPriorityTag(text: "非买卖指令", tint: .purple)
                }
            }

            Spacer(minLength: 8)
            Image(systemName: "chevron.right.circle.fill")
                .font(.title2)
                .foregroundStyle(.mint)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [.mint.opacity(0.16), .cyan.opacity(0.07), .white.opacity(0.035)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.mint.opacity(0.34), lineWidth: 1.2))
        .shadow(color: .mint.opacity(0.08), radius: 14, y: 5)
    }
}

private struct BackendPriorityTag: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint.opacity(0.94))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(tint.opacity(0.09), in: Capsule())
            .overlay(Capsule().stroke(tint.opacity(0.2), lineWidth: 1))
    }
}

private struct BackendContextInventoryScoreRow: View {
    let score: NewsImpactScore?

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: "gauge.with.dots.needle.50percent")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.mint)
                .frame(width: 36, height: 36)
                .background(.mint.opacity(0.13), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text("消息面新闻评分｜持仓分析中优先参考")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.9))
                    Text("中高权重")
                        .font(.system(size: 9, weight: .black))
                        .foregroundStyle(.black.opacity(0.76))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.mint, in: Capsule())
                }
                Text(score.map { "冻结正式分 \($0.value) · \($0.algorithmVersion) · \($0.eventCount) 个可回查事件 · 运行号 \($0.auditRunID)" }
                    ?? "未生成正式评分 · 不从 AI 摘要或沙盘猜测")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.mint.opacity(0.78))
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text("独立证据层")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.5))
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.mint)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.mint.opacity(0.085), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(.mint.opacity(0.28), lineWidth: 1))
    }
}

private struct BackendFormalNewsImpactSnapshotCard: View {
    let score: NewsImpactScore?

    private var value: Int { score?.value ?? NewsImpactScoringPolicy.baseline }

    var body: some View {
        HStack(spacing: 18) {
            NewsImpactStaticScoreOrb(value: value, tint: .mint)

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text("后台打开时正式评分快照")
                        .font(.headline)
                    Text(score?.algorithmVersion ?? NewsImpactScoringPolicy.version)
                        .font(.caption2.monospaced().weight(.bold))
                        .foregroundStyle(.mint)
                }
                Text(score.map { "\($0.directionTitle) · 快照于 \($0.generatedAt.formatted(.dateTime.year().month().day().hour().minute())) 生成 · \($0.eventCount) 个核验事件" }
                    ?? "打开时尚无正式评分；60 分仅为明示中性基准")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.58))
                Text("此卡片与下方算法复盘页均读取本次理财师后台的同一份冻结快照，不会被之后的刷新串改。")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.46))
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 7) {
                AlgorithmMetric(title: "利好压力", value: score?.positivePressure.formatted(.percent.precision(.fractionLength(1))) ?? "待生成", tint: .green)
                AlgorithmMetric(title: "利空压力", value: score?.negativePressure.formatted(.percent.precision(.fractionLength(1))) ?? "待生成", tint: .red)
            }
            .frame(width: 150)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.mint.opacity(0.07), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(.mint.opacity(0.2), lineWidth: 1))
    }
}

private struct BackendReasoningStep: View {
    let icon: String
    let title: String
    let detail: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.88))
            Text(detail).font(.caption2).foregroundStyle(.white.opacity(0.48)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(tint.opacity(0.16), lineWidth: 1))
    }
}

private struct BackendGuardrailPill: View {
    let icon: String
    let text: String
    let tint: Color

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 16)
            Text(text)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.white.opacity(0.76))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 50)
        .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(tint.opacity(0.17), lineWidth: 1))
    }
}

private struct AnalysisModelPickerPopover: View {
    var viewModel: PortfolioViewModel
    @Environment(\.dismiss) private var dismiss
    private let modelGroups: [(title: String, models: [AnalysisAIModel])] = [
        ("DeepSeek", [.deepSeekFlash, .deepSeekPro]),
        ("小米 MiMo", [.xiaomiMiMoFlash, .xiaomiMiMoPro]),
        ("智谱", [.zhipuGLM52]),
        ("Moonshot", [.kimiK25]),
        ("MiniMax", [.minimaxM27]),
        ("Qwen", [.qwen37Max])
    ]
    private let columns = [
        GridItem(.fixed(210), spacing: 8),
        GridItem(.fixed(210), spacing: 8)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                CardTitle(systemName: "switch.2", title: "切换大模型", subtitle: "已完成主流国产旗舰大模型全接入")
                Spacer()
                Button("关闭") { dismiss() }
            }

            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                ForEach(modelGroups, id: \.title) { group in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(group.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.58))

                        ForEach(group.models) { model in
                            AnalysisModelOptionRow(
                                model: model,
                                isSelected: viewModel.selectedAnalysisModel == model
                            ) {
                                viewModel.selectedAnalysisModel = model
                                dismiss()
                            }
                        }
                    }
                    .frame(width: 210, alignment: .topLeading)
                }
            }
        }
        .padding(12)
        .frame(width: 460)
    }
}

private struct AnalysisModelOptionRow: View {
    let model: AnalysisAIModel
    let isSelected: Bool
    var onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? .cyan : Color.primary.opacity(0.42))
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 15)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(model.displayName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.primary.opacity(0.9))
                            .lineLimit(1)

                        Text(model.modeBadge)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.cyan.opacity(0.92))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.cyan.opacity(0.14), in: Capsule())

                    }

                    Text(model.detail)
                        .font(.caption)
                        .foregroundStyle(Color.primary.opacity(0.62))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(model.strength)
                        .font(.caption2)
                        .foregroundStyle(Color.primary.opacity(0.5))
                        .lineLimit(1)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(width: 210, alignment: .leading)
            .background(isSelected ? Color.cyan.opacity(0.12) : Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(isSelected ? Color.cyan.opacity(0.35) : Color.white.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct AdvisorSkillPopover: View {
    var viewModel: PortfolioViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var selectedPresetID = ""
    @State private var selectedCustomBaseID = ""
    private let presetColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            CardTitle(systemName: "person.crop.circle.badge.checkmark", title: "我的理财师Skill", subtitle: "本地保存，理财师Bot回答时会参考")

            VStack(alignment: .leading, spacing: 8) {
                Text("预设模板")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.primary.opacity(0.62))

                LazyVGrid(columns: presetColumns, alignment: .leading, spacing: 8) {
                    ForEach(viewModel.advisorSkillPresets) { preset in
                        Button {
                            selectedPresetID = preset.id
                            if preset.isCustom {
                                selectedCustomBaseID = viewModel.customAdvisorSkillBasePresetID
                                let customText = viewModel.customAdvisorSkillPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                                draft = customText.isEmpty ? viewModel.advisorSkillPresetPrompt(for: selectedCustomBaseID) : viewModel.customAdvisorSkillPrompt
                            } else {
                                draft = preset.prompt
                            }
                        } label: {
                            AdvisorSkillPresetTile(
                                preset: preset,
                                isSelected: selectedPresetID == preset.id,
                                tint: tint(for: preset.id)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if isCustomSelected {
                HStack(spacing: 8) {
                    Text("基于")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.primary.opacity(0.62))
                    Picker("", selection: $selectedCustomBaseID) {
                        ForEach(viewModel.fixedAdvisorSkillPresets) { preset in
                            Text(preset.title).tag(preset.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                    .onChange(of: selectedCustomBaseID) { _, newID in
                        draft = viewModel.advisorSkillPresetPrompt(for: newID)
                    }
                    Text("选择基底后可继续自由改写")
                        .font(.caption2)
                        .foregroundStyle(Color.primary.opacity(0.5))
                    Spacer()
                }

                TextEditor(text: $draft)
                    .font(.callout)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .frame(width: 600, height: 270)
                    .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                    )
            } else {
                ScrollView {
                    Text(draft)
                        .font(.callout)
                        .foregroundStyle(Color.primary.opacity(0.84))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .padding(10)
                .frame(width: 600, height: 270)
                .background(.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                )
            }

            HStack(spacing: 8) {
                if isCustomSelected {
                    Button(role: .destructive) {
                        draft = ""
                    } label: {
                        Label("清空输入", systemImage: "trash")
                    }
                    .help("删除已输入的自定义 Skill，保留当前基底模板")
                }

                Button {
                    let defaultPreset = viewModel.fixedAdvisorSkillPresets.first
                    selectedPresetID = defaultPreset?.id ?? "steady"
                    selectedCustomBaseID = defaultPreset?.id ?? "steady"
                    draft = defaultPreset?.prompt ?? ""
                } label: {
                    Label("恢复默认", systemImage: "arrow.counterclockwise")
                }

                Spacer()

                Button("取消") {
                    dismiss()
                }

                Button {
                    if isCustomSelected {
                        viewModel.updateAdvisorSkillPrompt(draft, basePresetID: selectedCustomBaseID)
                        draft = viewModel.customAdvisorSkillPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? viewModel.advisorSkillPresetPrompt(for: selectedCustomBaseID)
                            : viewModel.customAdvisorSkillPrompt
                    } else if let preset = viewModel.advisorSkillPresets.first(where: { $0.id == selectedPresetID }) {
                        viewModel.applyAdvisorSkillPreset(preset)
                        draft = preset.prompt
                    }
                    dismiss()
                } label: {
                    Label("保存", systemImage: "checkmark")
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
            }

            Text(isCustomSelected ? "定制模式下可以写你的投资信仰、仓位纪律、加减仓触发条件、风险底线和回答口吻。留空会使用所选基底模板。" : "内置模板不可编辑；需要改写时请选择“定制我自己的Skill”，再选择一个基底模板继续修改。")
                .font(.caption2)
                .foregroundStyle(Color.primary.opacity(0.58))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 640)
        .background(.ultraThinMaterial)
        .onAppear {
            selectedPresetID = viewModel.advisorSkillSelectedID
            selectedCustomBaseID = viewModel.customAdvisorSkillBasePresetID
            if isCustomSelected {
                let customText = viewModel.customAdvisorSkillPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                draft = customText.isEmpty ? viewModel.advisorSkillPresetPrompt(for: selectedCustomBaseID) : viewModel.customAdvisorSkillPrompt
            } else {
                draft = viewModel.advisorSkillPrompt
            }
        }
    }

    private var isCustomSelected: Bool {
        selectedPresetID == "custom"
    }

    private func tint(for presetID: String) -> Color {
        switch presetID {
        case "buffett": return .green
        case "hft": return .orange
        case "news": return .cyan
        case "tech": return .purple
        case "aiResearch": return .mint
        case "postInvestmentCompanion": return .indigo
        case "custom": return .pink
        default: return .blue
        }
    }
}

private struct AdvisorSkillPresetTile: View {
    let preset: AdvisorSkillPreset
    let isSelected: Bool
    let tint: Color

    var body: some View {
        HStack(spacing: 9) {
            Circle()
                .fill(tint)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 3) {
                Text(preset.title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(preset.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.58))
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        .background((isSelected ? tint.opacity(0.18) : Color.white.opacity(0.045)), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isSelected ? tint.opacity(0.5) : Color.white.opacity(0.07), lineWidth: 1)
        )
    }
}

private struct AnalysisBubble: View {
    let message: AnalysisMessage
    let speechPlayer: AdvisorSpeechPlayer
    let userName: String
    let speechID: UUID
    let speechText: String
    let showsSpeechButton: Bool
    let hasSearchSources: Bool
    let usesEastmoneySearch: Bool
    let speechGroupIsComplete: Bool
    var onDelete: () -> Void
    var onAnimationProgress: () -> Void
    var onAnimationComplete: () -> Void
    @State private var isShowingDeleteAction = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if message.role == .user {
                Spacer(minLength: 48)
            } else {
                assistantAvatarSlot
            }
            messageCard

            if message.role == .assistant {
                Spacer(minLength: 48)
            }
        }
        .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
        .padding(.top, (message.responseGroupIndex ?? 0) > 0 ? -12 : 0)
        .id(message.id)
    }

    private var messageCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            if message.role == .user || message.isFirstResponseGroupBubble { messageHeader }
            if message.role == .assistant {
                SearchStatusBadge(message: message, hasSourcesInResponseGroup: hasSearchSources)
                TypewriterMessageText(message: message, onProgress: onAnimationProgress, onComplete: onAnimationComplete)
                SearchSourcesView(sources: message.sources)
            } else {
                Text(message.text).font(.subheadline).foregroundStyle(.white.opacity(0.88))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(
            width: message.role == .assistant ? 620 : nil,
            alignment: message.role == .user ? .trailing : .leading
        )
        .background(bubbleFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(bubbleStroke, lineWidth: 1))
        .shadow(color: .black.opacity(message.role == .user ? 0.16 : 0.1), radius: 8, y: 3)
        .fixedSize(horizontal: message.role == .user && message.text.count <= 80, vertical: true)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onLongPressGesture(minimumDuration: 0.45) {
            isShowingDeleteAction = true
        }
        .popover(isPresented: $isShowingDeleteAction, arrowEdge: message.role == .user ? .trailing : .leading) {
            Button(role: .destructive) {
                isShowingDeleteAction = false
                onDelete()
            } label: {
                Label("删除这条消息", systemImage: "trash")
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .padding(10)
        }
    }

    private var bubbleFill: Color { message.role == .user ? .cyan.opacity(0.18) : .white.opacity(0.065) }
    private var bubbleStroke: Color { message.role == .user ? .cyan.opacity(0.26) : .white.opacity(0.1) }
    private var avatarName: String {
        let names = (1...10).map { String(format: "AdvisorAvatar%02d", $0) }
        let seed = message.responseGroupID ?? message.id
        let stableIndex = seed.uuidString.unicodeScalars.reduce(0) { partial, scalar in
            (partial &* 31 &+ Int(scalar.value)) % names.count
        }
        return names[stableIndex]
    }
    private var avatarResourceName: String {
        let number = Int(avatarName.replacingOccurrences(of: "AdvisorAvatar", with: "")) ?? 1
        return "advisor-\(number)"
    }

    @ViewBuilder private var assistantAvatarSlot: some View {
        Group {
            if message.isFirstResponseGroupBubble {
                Group {
                    if usesEastmoneySearch {
                        EastmoneyBotAvatarView(size: 40)
                    } else {
                        AdvisorAvatarView(name: avatarResourceName, size: 40)
                    }
                }
                .frame(width: 40, height: 40)
                .background(Color.cyan.opacity(usesEastmoneySearch ? 0.12 : 0.08), in: Circle())
                .clipShape(Circle())
                .overlay(
                    Circle().stroke(
                        Color.cyan.opacity(usesEastmoneySearch ? 0.34 : 0.24),
                        lineWidth: 1
                    )
                )
            } else {
                Color.clear
            }
        }
        .frame(width: 40, height: 40, alignment: .top)
    }

    private var messageHeader: some View {
        HStack(spacing: 8) {
            Text(message.role == .user ? userName : "理财师")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(message.role == .user ? .white.opacity(0.7) : .cyan)
            Text(message.time.formatted(date: .omitted, time: .shortened))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.white.opacity(0.36))
            Spacer(minLength: 8)
            if showsSpeechButton, message.hasAnimatedDisplay {
                Button { Task { await speechPlayer.togglePlayback(text: speechText, id: speechID) } } label: {
                    if speechPlayer.loadingMessageID == speechID || speechPlayer.isPreparing(speechID) {
                        ProgressView().controlSize(.mini).frame(width: 14, height: 14)
                    } else {
                        Image(systemName: speechPlayer.playingMessageID == speechID ? "speaker.wave.2.fill" : "speaker.wave.2")
                            .font(.caption2.weight(.semibold))
                    }
                }
                .buttonStyle(.borderless)
            }
        }
    }

    private func playAssistantMessageIfReady() {
        guard showsSpeechButton, message.hasAnimatedDisplay else { return }
        Task {
            await speechPlayer.togglePlayback(text: speechText, id: speechID)
        }
    }
}

private struct SearchStatusBadge: View {
    let message: AnalysisMessage
    let hasSourcesInResponseGroup: Bool

    var body: some View {
        if message.usedSearch {
            HStack(spacing: 6) {
                Image(systemName: "network")
                    .font(.caption2.weight(.bold))
                Text(hasSourcesInResponseGroup ? "Bot 逛过东方财富" : "Bot 去逛了，但没捞到可展示来源")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(hasSourcesInResponseGroup ? .green : .orange)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background((hasSourcesInResponseGroup ? Color.green : Color.orange).opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

private struct SearchSourcesView: View {
    @Environment(\.openURL) private var openURL
    let sources: [WebSearchResult]
    let maximumCount: Int?
    let showsFullSnippets: Bool

    init(
        sources: [WebSearchResult],
        maximumCount: Int? = AppConfig.searchMaxResults,
        showsFullSnippets: Bool = false
    ) {
        self.sources = sources
        self.maximumCount = maximumCount
        self.showsFullSnippets = showsFullSnippets
    }

    var body: some View {
        if !sources.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("来源")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.primary.opacity(0.62))

                ForEach(Array(displaySources.enumerated()), id: \.element.id) { index, source in
                    Button {
                        if let url = URL(string: source.url) {
                            openURL(url)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("[\(index + 1)]")
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(.cyan)
                                Text(source.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.primary.opacity(0.86))
                                    .lineLimit(2)
                            }

                            Text(source.source ?? source.url.domainDisplayName)
                                .font(.caption2)
                                .foregroundStyle(Color.primary.opacity(0.5))

                            if !source.snippet.isEmpty {
                                Text(source.snippet)
                                    .font(.caption2)
                                    .foregroundStyle(Color.primary.opacity(0.58))
                                    .lineLimit(showsFullSnippets ? nil : 3)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 4)
        }
    }

    private var displaySources: [WebSearchResult] {
        guard let maximumCount else { return sources }
        return Array(sources.prefix(maximumCount))
    }
}

private struct FormattedMessageText: View {
    let markdown: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(blocks) { block in
                switch block.kind {
                case .heading:
                    Text(block.text)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                        .padding(.top, 3)

                case .bullet:
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text("•")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.cyan)
                        MarkdownInlineText(markdown: block.text)
                    }

                case .numbered(let number):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text("\(number).")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.cyan)
                            .frame(minWidth: 18, alignment: .trailing)
                        MarkdownInlineText(markdown: block.text)
                    }

                case .paragraph:
                    MarkdownInlineText(markdown: block.text)

                case .table(let rows):
                    MarkdownTableView(rows: rows)

                case .quote:
                    HStack(alignment: .top, spacing: 9) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(.cyan.opacity(0.52))
                            .frame(width: 3)
                        MarkdownInlineText(markdown: block.text)
                    }
                    .padding(.vertical, 3)

                case .code(let language):
                    ScrollView(.horizontal, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 6) {
                            if !language.isEmpty {
                                Text(language.uppercased())
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.cyan.opacity(0.72))
                            }
                            Text(block.text)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(Color.primary.opacity(0.82))
                                .textSelection(.enabled)
                        }
                        .padding(11)
                    }
                    .background(.black.opacity(0.26), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.07), lineWidth: 1))
                }
            }
        }
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var blocks: [MessageTextBlock] {
        MessageTextBlock.parse(markdown)
    }
}

private struct MarkdownInlineText: View {
    let markdown: String

    var body: some View {
        Text(attributedText)
            .font(.subheadline)
            .foregroundStyle(.white.opacity(0.88))
            .lineSpacing(6)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var attributedText: AttributedString {
        (try? AttributedString(
            markdown: markdown,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .full)
        )) ?? AttributedString(markdown)
    }
}

private struct MarkdownTableView: View {
    let rows: [[String]]

    private var columnCount: Int {
        rows.map(\.count).max() ?? 0
    }

    private var columnWidths: [CGFloat] {
        (0..<columnCount).map { width(for: $0) }
    }

    var body: some View {
        if columnCount > 0 {
            ScrollView(.horizontal, showsIndicators: false) {
                let widths = columnWidths
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                        GridRow {
                            ForEach(0..<columnCount, id: \.self) { columnIndex in
                                MarkdownTableCell(
                                    text: cellText(row, columnIndex),
                                    width: widths[columnIndex],
                                    rowIndex: rowIndex
                                )
                            }
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.primary.opacity(0.09), lineWidth: 1)
                )
            }
            .padding(.vertical, 2)
        }
    }

    private func cellText(_ row: [String], _ index: Int) -> String {
        guard row.indices.contains(index) else { return "" }
        return row[index]
    }

    private func width(for columnIndex: Int) -> CGFloat {
        let cells = rows.map { cellText($0, columnIndex) }
        let scores = cells.map(Self.readabilityScore)
        let longest = scores.max() ?? 0
        let average = scores.isEmpty ? 0 : scores.reduce(0, +) / Double(scores.count)
        let header = cells.first.map(Self.readabilityScore) ?? 0
        let numericRatio = Double(cells.dropFirst().filter(Self.isCompactValue).count) / Double(max(cells.dropFirst().count, 1))
        let hasLongText = cells.contains { Self.readabilityScore($0) >= 24 }

        let minWidth: CGFloat = numericRatio > 0.72 && !hasLongText ? 86 : 108
        let maxWidth: CGFloat = hasLongText ? 340 : (columnCount >= 5 ? 190 : 230)
        let targetScore = max(header * 1.25, min(longest, max(average * 1.65, 18)))
        let estimated = CGFloat(targetScore) * 7.4 + 34
        return min(max(estimated, minWidth), maxWidth)
    }

    private static func readabilityScore(_ text: String) -> Double {
        text.reduce(0) { total, character in
            guard let scalar = character.unicodeScalars.first else { return total + 1 }
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                return total + 0.25
            }
            if scalar.value >= 0x4E00 && scalar.value <= 0x9FFF {
                return total + 1.9
            }
            if character.isNumber || character.isPunctuation {
                return total + 0.7
            }
            return total + 1
        }
    }

    private static func isCompactValue(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        return trimmed.range(of: #"^[\d\s,.$¥%+\-−—/:()A-Za-z]+$"#, options: .regularExpression) != nil
            && readabilityScore(trimmed) <= 18
    }
}

private struct MarkdownTableCell: View {
    let text: String
    let width: CGFloat
    let rowIndex: Int
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isHeader = rowIndex == 0
        let font: Font = isHeader ? .caption.weight(.semibold) : .caption
        let foreground = Color.primary.opacity(isHeader ? 1 : 0.82)
        let background = isHeader
            ? Color.cyan.opacity(colorScheme == .dark ? 0.14 : 0.10)
            : DashboardPalette(colorScheme: colorScheme).pill.opacity(rowIndex.isMultiple(of: 2) ? 0.42 : 0.22)
        return Text(text)
            .font(font)
            .foregroundStyle(foreground)
            .lineLimit(isHeader ? 3 : nil)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width, alignment: .topLeading)
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(background)
            .overlay { Rectangle().strokeBorder(Color.primary.opacity(0.07), lineWidth: 1) }
    }
}

private struct MessageTextBlock: Identifiable {
    enum Kind {
        case heading
        case paragraph
        case bullet
        case numbered(Int)
        case table([[String]])
        case quote
        case code(String)
    }

    let id: Int
    let kind: Kind
    let text: String

    init(id: Int = -1, kind: Kind, text: String) {
        self.id = id
        self.kind = kind
        self.text = text
    }

    static func parse(_ markdown: String) -> [MessageTextBlock] {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var blocks: [MessageTextBlock] = []
        var paragraph: [String] = []
        var tableRows: [[String]] = []
        var codeLines: [String]? = nil
        var codeLanguage = ""

        func flushParagraph() {
            let text = paragraph
                .joined(separator: " ")
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                blocks.append(MessageTextBlock(kind: .paragraph, text: text))
            }
            paragraph.removeAll()
        }

        func flushTable() {
            let rows = tableRows.filter { !$0.isEmpty }
            if rows.count >= 2 {
                blocks.append(MessageTextBlock(kind: .table(rows), text: ""))
            } else if let row = rows.first {
                paragraph.append(row.joined(separator: " "))
            }
            tableRows.removeAll()
        }

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("```") {
                flushTable()
                flushParagraph()
                if let activeCodeLines = codeLines {
                    blocks.append(MessageTextBlock(kind: .code(codeLanguage), text: activeCodeLines.joined(separator: "\n")))
                    codeLines = nil
                    codeLanguage = ""
                } else {
                    codeLanguage = String(line.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
                    codeLines = []
                }
                continue
            }
            if codeLines != nil {
                codeLines?.append(rawLine)
                continue
            }
            guard !line.isEmpty else {
                flushTable()
                flushParagraph()
                continue
            }
            guard line != "---" && line != "***" else {
                flushTable()
                flushParagraph()
                continue
            }

            if isMarkdownTableLine(line) {
                flushParagraph()
                if !isMarkdownTableDivider(line) {
                    tableRows.append(parseMarkdownTableRow(line))
                }
            } else if line.hasPrefix("#") {
                flushTable()
                flushParagraph()
                let title = line.replacingOccurrences(of: #"^#{1,6}\s*"#, with: "", options: .regularExpression)
                blocks.append(MessageTextBlock(kind: .heading, text: title))
            } else if line.range(of: #"^[-*]\s+"#, options: .regularExpression) != nil {
                flushTable()
                flushParagraph()
                let text = line.replacingOccurrences(of: #"^[-*]\s+"#, with: "", options: .regularExpression)
                blocks.append(MessageTextBlock(kind: .bullet, text: text))
            } else if let match = line.firstMatch(pattern: #"^(\d+)[\.\、]\s*(.+)$"#),
                      let number = Int(match[0]) {
                flushTable()
                flushParagraph()
                blocks.append(MessageTextBlock(kind: .numbered(number), text: match[1]))
            } else if line.hasPrefix(">") {
                flushTable()
                flushParagraph()
                let text = line.replacingOccurrences(of: #"^>\s*"#, with: "", options: .regularExpression)
                blocks.append(MessageTextBlock(kind: .quote, text: text))
            } else {
                flushTable()
                paragraph.append(line)
            }
        }

        flushTable()
        flushParagraph()
        if let activeCodeLines = codeLines {
            blocks.append(MessageTextBlock(kind: .code(codeLanguage), text: activeCodeLines.joined(separator: "\n")))
        }
        let parsed = blocks.isEmpty ? [MessageTextBlock(kind: .paragraph, text: markdown)] : blocks
        return parsed.enumerated().map { index, block in
            MessageTextBlock(id: index, kind: block.kind, text: block.text)
        }
    }

    private static func isMarkdownTableLine(_ line: String) -> Bool {
        line.contains("|") && parseMarkdownTableRow(line).count >= 2
    }

    private static func isMarkdownTableDivider(_ line: String) -> Bool {
        let cells = parseMarkdownTableRow(line)
        return !cells.isEmpty && cells.allSatisfy { cell in
            cell.replacingOccurrences(of: ":", with: "")
                .allSatisfy { $0 == "-" }
        }
    }

    private static func parseMarkdownTableRow(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("|") {
            trimmed.removeFirst()
        }
        if trimmed.hasSuffix("|") {
            trimmed.removeLast()
        }
        return trimmed
            .split(separator: "|", omittingEmptySubsequences: false)
            .map { cell in
                String(cell)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: #"^\*\*(.+)\*\*$"#, with: "$1", options: .regularExpression)
            }
    }
}

private extension String {
    func firstMatch(pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: self, range: NSRange(startIndex..<endIndex, in: self)) else {
            return nil
        }
        return (1..<match.numberOfRanges).compactMap { index in
            guard let range = Range(match.range(at: index), in: self) else { return nil }
            return String(self[range])
        }
    }
}

private extension String {
    var domainDisplayName: String {
        guard let host = URL(string: self)?.host(percentEncoded: false) else {
            return self
        }
        return host.replacingOccurrences(of: "www.", with: "")
    }
}

private struct SplashCover: View {
    var body: some View {
        ZStack {
            Color(red: 0.02, green: 0.03, blue: 0.08)
                .ignoresSafeArea()

            VStack {
                ResourcePNGImage(name: "app-icon-preview", subdirectory: "Images")
                    .frame(width: 142, height: 142)
                    .clipShape(RoundedRectangle(cornerRadius: 32))
                    .shadow(color: .cyan.opacity(0.32), radius: 22, x: 0, y: 14)
            }
            .offset(y: -16)
        }
    }
}

private struct WelcomeTokenCard: View {
    var viewModel: PortfolioViewModel

    var body: some View {
        StockTokenStage(viewModel: viewModel)
            .id(viewModel.trackedSecuritiesMarket)
            .frame(height: 356)
            .clipped()
    }
}

private struct TencentSymbolSearchCard: View {
    var viewModel: PortfolioViewModel
    var tickerActions: TickerDetailActions
    @AppStorage("myPicksCompact") private var compact = true
    @State private var symbolInput = ""
    @State private var searchMatches: [TencentWatchlistSearch.Match] = []
    @State private var holdingFilter = WatchlistHoldingFilter.all
    @State private var listMarket: TradingMarket?
    @State private var isCollapsed = false
    @State private var selectedWatchlistItem: TrackedSecurity?
    @State private var regularSessionOnlySymbols: Set<String> = []
    @Environment(\.colorScheme) private var colorScheme

    private let marketChoices: [TradingMarket] = [.chinaA, .hongKong, .us]

    var body: some View {
        let heldSymbols = Set(viewModel.holdings.filter { $0.shares > 0 }.map(\.code))
        let marketItems = viewModel.displayedTrackedSecurities.filter { listMarket == nil || $0.market == listMarket }
        let displayedItems = marketItems.filter { holdingFilter.includes(isHeld: heldSymbols.contains($0.symbol)) }
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button {
                    isCollapsed.toggle()
                } label: {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isCollapsed ? "展开自选" : "折叠自选")
                Label("MyPicks Watchlist", systemImage: "star.square")
                    .font(.headline.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Picker("自选市场", selection: $listMarket) {
                    Text("全部市场").tag(nil as TradingMarket?)
                    ForEach(marketChoices) { market in Text(market.title).tag(Optional(market)) }
                }
                .fixedSize()
                Button {
                    compact.toggle()
                } label: {
                    Image(systemName: compact ? "rectangle.grid.1x2" : "list.bullet")
                }
                .buttonStyle(.bordered)
                .help(compact ? "切换至详情卡片" : "切换至紧凑列表")
                .accessibilityLabel(compact ? "切换至详情卡片" : "切换至紧凑列表")
                WatchlistShareMenu(items: displayedItems, scope: holdingFilter.rawValue, viewModel: viewModel,
                                   regularSessionOnlySymbols: regularSessionOnlySymbols)
            }

            if !isCollapsed {
                watchlistContents(marketItems: marketItems, displayedItems: displayedItems, heldSymbols: heldSymbols)
            }
        }
        .padding(16)
        .glassCard()
        .padding(.horizontal, 16)
        .task(id: viewModel.trackedSecuritySymbols) {
            while !Task.isCancelled {
                await viewModel.refreshWatchlistAddedBases()
                do { try await Task.sleep(for: .seconds(300)) } catch { return }
            }
        }
        .task(id: symbolInput) { await updateSearchMatches(symbolInput) }
        .sheet(item: $selectedWatchlistItem) { item in
            WatchlistSecurityDetail(
                item: item, viewModel: viewModel, actions: tickerActions,
                regularSessionOnly: isRegularSessionOnly(item),
                onRegularSessionOnlyChange: { setRegularSessionOnly($0, for: item) }
            )
        }
        .onChange(of: viewModel.trackedSecuritiesMarket) { _, _ in
            symbolInput = ""
            viewModel.clearTencentSymbolSearch()
        }
        .onChange(of: viewModel.quoteDataSourceMode) { _, _ in
            regularSessionOnlySymbols.removeAll()
        }
        .onChange(of: viewModel.tencentSymbolSearchResult) { _, quote in
            if quote != nil { symbolInput = "" }
        }
    }

    @ViewBuilder
    private func watchlistContents(marketItems: [TrackedSecurity], displayedItems: [TrackedSecurity], heldSymbols: Set<String>) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("添加自选")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.primary.opacity(0.62))

                HStack(spacing: 6) {
                    ForEach(marketChoices) { market in
                        MarketScopeButton(
                            market: market,
                            title: marketOptionTitle(market),
                            isSelected: selectedMarket == market
                        ) {
                            viewModel.setTrackedSecuritiesMarket(market)
                        }
                    }
                }
                .frame(width: 292)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("行情市场；同时筛选上方股票代币池与下方自选目录")

                TextField(searchPlaceholder, text: $symbolInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                    .controlSize(.large)
                    .onSubmit(performSearch)
                    .help("输入\(selectedMarket.title)股票或 ETF 代码")

                Button(action: performSearch) {
                    HStack(spacing: 6) {
                        if viewModel.isTencentSymbolSearchFetching {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "magnifyingglass")
                        }
                        Text(viewModel.isTencentSymbolSearchFetching ? "查询中" : "查询行情")
                    }
                    .frame(minWidth: 78)
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
                .controlSize(.large)
                .disabled(symbolInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isTencentSymbolSearchFetching)
                .help(symbolInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "输入代码后即可查询" : "查询并加入持久自选")
            }

            if let message = viewModel.tencentSymbolSearchMessage {
                Label(message, systemImage: viewModel.isTencentSymbolSearchFetching ? "arrow.triangle.2.circlepath" : "info.circle")
                    .font(.caption)
                    .foregroundStyle(viewModel.isTencentSymbolSearchFetching ? .cyan : Color.primary.opacity(0.62))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Picker("持仓筛选", selection: $holdingFilter) {
                ForEach(WatchlistHoldingFilter.allCases) { filter in
                    let count = marketItems.filter { filter.includes(isHeld: heldSymbols.contains($0.symbol)) }.count
                    Text("\(filter.rawValue) \(count)").tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if !searchMatches.isEmpty && !symbolInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack(spacing: 0) {
                    ForEach(searchMatches) { match in
                        let added = viewModel.trackedSecurities.contains { $0.symbol == match.symbol }
                        Button {
                            viewModel.addWatchlistSearchMatch(match)
                            symbolInput = ""
                        } label: {
                            HStack(spacing: 8) {
                                Text(match.name).lineLimit(1)
                                Text(match.symbol).font(.caption.monospaced()).foregroundStyle(.secondary)
                                Spacer()
                                Text(match.market.title).font(.caption2).foregroundStyle(.secondary)
                                Image(systemName: added ? "checkmark" : "plus.circle")
                            }
                            .padding(7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(added)
                        .accessibilityLabel(added ? "\(match.name) 已在自选" : "添加 \(match.name) \(match.symbol)")
                    }
                }
                .padding(4)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
            }

            Divider().overlay(Color.primary.opacity(0.10))

            if displayedItems.isEmpty {
                ContentUnavailableView(
                    marketItems.isEmpty ? "暂无自选" : "当前筛选无标的",
                    systemImage: "star.square.on.square"
                )
                .frame(maxWidth: .infinity, minHeight: 112)
            } else {
                let visible = displayedItems.map(\.symbol)
                LazyVStack(spacing: compact ? 0 : 9) {
                    ForEach(displayedItems) { item in
                        Group {
                            if compact {
                                compactRow(item, held: heldSymbols.contains(item.symbol))
                            } else {
                                VStack(alignment: .leading, spacing: 0) {
                                    trackedSecurityRow(item)
                                    MarketSecurityHistoryChart(
                                        subject: .stock(item.symbol, vendor: watchlistQuote(item)?.vendorSymbol),
                                        color: .cyan,
                                        paused: viewModel.isQuoteFetchingPaused,
                                        cost: viewModel.watchlistBasis(for: item)?.price,
                                        height: 144,
                                        colorScheme: viewModel.marketColorScheme,
                                        referenceQuote: viewModel.quote(for: item.symbol)
                                    )
                                    .padding(.horizontal, 11)
                                    watchlistPerformance(item, held: heldSymbols.contains(item.symbol))
                                        .padding(.horizontal, 11).padding(.bottom, 8)
                                }
                            }
                        }
                        .dropDestination(for: String.self) { items, _ in
                            guard items.count == 1, let symbol = items.first else { return false }
                            return viewModel.moveTrackedSecurity(symbol, to: item.symbol, visible: visible)
                        }
                    }
                }
            }
        }
    }

    private func updateSearchMatches(_ input: String) async {
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { searchMatches = []; return }
        let catalog = HeatmapCatalog.bundled
        let local = catalog.orderedSymbols.compactMap { symbol -> TencentWatchlistSearch.Match? in
            guard let stock = catalog.stocks[symbol],
                  symbol.localizedCaseInsensitiveContains(query) || stock.name.localizedCaseInsensitiveContains(query) else { return nil }
            return TencentWatchlistSearch.Match(symbol: symbol, name: stock.name, market: .us, kind: .stock)
        }
        searchMatches = Array(local.prefix(6))
        guard !viewModel.isQuoteFetchingPaused else { return }
        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        let remote = (try? await TencentWatchlistSearch.fetch(query)) ?? []
        guard !Task.isCancelled, symbolInput == input, !viewModel.isQuoteFetchingPaused else { return }
        var seen = Set<String>()
        searchMatches = Array((local + remote).filter { seen.insert($0.symbol).inserted }.prefix(8))
    }

    private func compactRow(_ item: TrackedSecurity, held: Bool) -> some View {
        let quote = watchlistQuote(item)
        let reference = viewModel.isWeekendReferenceQuote(quote, for: item.symbol)
        let change = watchlistChangePct(quote, item: item, isWeekendReference: reference)
        let color = change.map { movementColor($0, scheme: viewModel.marketColorScheme) } ?? .secondary
        return HStack(spacing: 9) {
            reorderHandle(item)
            HeatmapLogo(symbol: item.symbol).frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(quote?.name ?? item.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    if held { Image(systemName: "briefcase").font(.caption2).accessibilityLabel("持仓") }
                }
                Text(displaySymbol(item.symbol)).font(.caption2.monospaced()).foregroundStyle(.secondary)
            }
            sessionModeButton(item)
            Spacer(minLength: 8)
            sparkline(for: item).frame(minWidth: 45, idealWidth: 100, maxWidth: 145)
            watchlistPerformance(item, held: held)
            VStack(alignment: .trailing, spacing: 3) {
                Text(quote.map(viewModel.displayQuoteAmount) ?? "—").font(.subheadline.monospacedDigit().weight(.semibold))
                Text(change.map(viewModel.displayPercent) ?? "—")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(color)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(color.opacity(0.12), in: Capsule())
            }
            .frame(minWidth: 88, alignment: .trailing)
            Button { selectWatchlistItem(item) } label: {
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                    .frame(width: 22, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("查看 \(item.symbol) 走势图")
        }
        .padding(.horizontal, 7).padding(.vertical, 8)
        .overlay(alignment: .bottom) { Divider() }
        .contextMenu {
            Button("查看个股走势") { selectWatchlistItem(item) }
            Button(item.isFavorite ? "取消星标" : "星标收藏") { viewModel.toggleTrackedSecurityFavorite(item.symbol) }
            Button("从自选中删除", role: .destructive) { _ = viewModel.removeTrackedSecurity(item.symbol) }
                .disabled(item.isFavorite)
            WatchlistShareMenu(items: [item], scope: held ? "持仓" : "未持仓", viewModel: viewModel,
                               regularSessionOnlySymbols: regularSessionOnlySymbols)
        }
    }

    private func sparkline(for item: TrackedSecurity) -> some View {
        let cost = viewModel.holdings.first { $0.code == item.symbol && $0.shares > 0 }?.cost
        return WatchlistSparkline(
            symbol: item.symbol, cost: cost,
            referenceQuote: viewModel.quote(for: item.symbol),
            paused: viewModel.isQuoteFetchingPaused
        )
    }

    private func isRegularSessionOnly(_ item: TrackedSecurity) -> Bool {
        PortfolioViewModel.effectiveWatchlistRegularSessionOnly(
            regularSessionOnlySymbols.contains(item.symbol),
            selectedQuote: viewModel.displayQuote(for: item.symbol),
            market: item.market
        )
    }

    private func watchlistQuote(_ item: TrackedSecurity) -> Quote? {
        viewModel.watchlistQuote(for: item.symbol, regularSessionOnly: isRegularSessionOnly(item))
    }

    private func regularSessionChangePct(_ quote: Quote?) -> Double? {
        guard let quote, quote.availability != .stale, quote.changeBasis != .unknown, quote.changeBasis != .manual,
              quote.changePct.isFinite else { return nil }
        return quote.changePct
    }

    private func watchlistChangePct(_ quote: Quote?, item: TrackedSecurity, isWeekendReference: Bool) -> Double? {
        if isRegularSessionOnly(item) { return regularSessionChangePct(quote) }
        if quote?.sessionPhase == .weekendPerp || isWeekendReference {
            return QuoteChangeMeasurementResolver.weekendChangePct(for: quote, isReference: isWeekendReference)
        }
        guard let quote, quote.availability != .stale, quote.changeBasis != .unknown,
              quote.changeBasis != .manual, quote.changePct.isFinite else { return nil }
        return quote.changePct
    }

    @ViewBuilder
    private func sessionModeButton(_ item: TrackedSecurity) -> some View {
        let palette = DashboardPalette(colorScheme: colorScheme)
        let regularOnly = isRegularSessionOnly(item)
        let quote = watchlistQuote(item)
        let selectedQuote = viewModel.displayQuote(for: item.symbol)
        let hasSelectableExtendedQuote = selectedQuote.map {
            [.premarket, .postmarket, .postmarketClose, .overnight, .overnightClose, .weekendPerp].contains($0.sessionPhase)
                || viewModel.isWeekendReferenceQuote($0, for: item.symbol)
        } ?? false
        let measurement = QuoteChangeMeasurementResolver.resolve(
            quote: quote, market: item.market,
            mode: regularOnly ? .regularSessionOnly : .selectedQuote,
            isWeekendReference: viewModel.isWeekendReferenceQuote(quote, for: item.symbol)
        )
        let isWeekendReference = viewModel.isWeekendReferenceQuote(quote, for: item.symbol)
        let session = MarketSessionPresentation.forQuote(
            market: item.market, phase: measurement.phase,
            isWeekendReference: isWeekendReference, at: Date()
        ) ?? MarketSessionPresentation(
            title: quote == nil ? "等待行情" : (measurement.phase == .unknown ? "口径待确认" : "常规时段"),
            icon: .regular
        )
        let title = regularOnly ? "常规时段" : session.title
        if item.market == .us {
            if quote?.sessionPhase == .manual {
                HStack(spacing: 4) {
                    Image(systemName: "pencil.line")
                    Text("手动报价").lineLimit(1)
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(Color.secondary.opacity(0.10), in: Capsule())
            } else if viewModel.quoteDataSourceMode == .automatic && hasSelectableExtendedQuote {
                Button {
                    setRegularSessionOnly(!regularOnly, for: item)
                } label: {
                    HStack(spacing: 4) {
                        MarketSessionGlyph(kind: regularOnly ? .regular : session.icon, size: 13)
                        Text(title).lineLimit(1)
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 7, weight: .semibold)).opacity(0.56)
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(regularOnly ? palette.muted : palette.extendedSession)
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(regularOnly ? palette.pill : palette.extendedSessionFill, in: Capsule())
                    .overlay(Capsule().stroke(regularOnly ? palette.stroke : palette.extendedSessionStroke, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help(regularOnly ? "切换到该自选的所选报价时段" : "仅该自选切换为常规交易时段")
                .accessibilityLabel("\(item.symbol) 报价时段：\(title)")
                .accessibilityHint(regularOnly ? "点击切换到所选报价时段" : "点击仅查看常规交易时段")
            } else {
                HStack(spacing: 4) {
                    MarketSessionGlyph(kind: .regular, size: 13)
                    Text("常规时段").lineLimit(1)
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.muted)
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(palette.pill, in: Capsule())
                .overlay(Capsule().stroke(palette.stroke, lineWidth: 1))
            }
        }
    }

    private func setRegularSessionOnly(_ enabled: Bool, for item: TrackedSecurity) {
        guard item.market == .us, viewModel.quoteDataSourceMode == .automatic else { return }
        if enabled { regularSessionOnlySymbols.insert(item.symbol) }
        else { regularSessionOnlySymbols.remove(item.symbol) }
    }

    private func selectWatchlistItem(_ item: TrackedSecurity) {
        selectedWatchlistItem = item
    }

    private func watchlistPerformance(_ item: TrackedSecurity, held: Bool) -> some View {
        let basis = viewModel.watchlistBasis(for: item)
        let since = held ? basis?.date : item.addedAt
        let current = watchlistQuote(item)?.price
        let change = current.flatMap { basis?.returnPercent(currentPrice: $0) }
        let days = viewModel.watchlistElapsedDays(since: since)
        let duration = days.map { " · \($0)d" } ?? ""
        return VStack(alignment: .leading, spacing: 3) {
            Text("\(held ? "开仓至今" : "加入至今")\(duration)")
                .font(.caption2).foregroundStyle(.secondary)
                .lineLimit(1)
            Text(change.map(viewModel.displayPercent) ?? "—")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(change.map { movementColor($0, scheme: viewModel.marketColorScheme) } ?? .secondary)
            if !compact, let basis {
                Text("\(held ? "开仓均价" : "加入时价") \(viewModel.displayNativeAmount(basis.price, currency: item.market.currency))")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .help(basis.map { basis in
            let price = viewModel.displayNativeAmount(basis.price, currency: item.market.currency)
            return "\(held ? "开仓均价" : basis.isDailyLow ? "加入交易日最低价" : "加入参考报价") \(price) · \(basis.date.formatted(date: .abbreviated, time: .omitted))"
        } ?? "等待基准行情")
    }

    private func reorderHandle(_ item: TrackedSecurity) -> some View {
        Image(systemName: "line.3.horizontal")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.vertical, 4)
            .draggable(item.symbol)
            .help("拖动 \(item.symbol) 调整自选顺序")
    }

    private func trackedSecurityRow(_ item: TrackedSecurity) -> some View {
        let quote = watchlistQuote(item)
        let market = item.market
        let regularOnly = isRegularSessionOnly(item)
        let isWeekendReference = viewModel.isWeekendReferenceQuote(quote, for: item.symbol)
        let isWeekendQuote = isWeekendReference || quote?.sessionPhase == .weekendPerp
        let changePct = watchlistChangePct(quote, item: item, isWeekendReference: isWeekendReference)
        let displayedChange = quote.map { quote in
            if !regularOnly && isWeekendQuote { return changePct.map(viewModel.displayPercent) ?? "—" }
            guard changePct != nil else { return "—" }
            return changeText(quote)
        } ?? "—"
        let tint = changePct.map { movementColor($0, scheme: viewModel.marketColorScheme) } ?? .cyan
        let currentName = quote?.name ?? item.name
        let currentKind = quote?.instrumentKind == .unknown ? item.instrumentKind : (quote?.instrumentKind ?? item.instrumentKind)
        let selectedColorScheme = colorScheme

        return HStack(alignment: .center, spacing: 14) {
            reorderHandle(item)
            ZStack {
                Circle().fill(tint.opacity(0.12))
                Image(systemName: changePct.map { $0 >= 0 ? "chart.line.uptrend.xyaxis" : "chart.line.downtrend.xyaxis" } ?? "clock.arrow.circlepath")
                    .foregroundStyle(tint)
            }
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(currentName)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(displaySymbol(item.symbol))
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(.cyan.opacity(0.82))
                    sessionModeButton(item)
                    if item.isSystemRecommended == true {
                        Label("系统推荐", systemImage: "sparkles")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.yellow.opacity(0.88))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.yellow.opacity(0.09), in: Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(.yellow.opacity(0.17), lineWidth: 1)
                            )
                            .fixedSize()
                    }
                }
                Text("\(market.title) · \(instrumentTitle(currentKind)) · 每 5 秒刷新")
                    .font(.caption2)
                    .foregroundStyle(Color.primary.opacity(0.52))
            }

            Spacer(minLength: 12)

            VStack(alignment: .trailing, spacing: 3) {
                if let quote {
                    Text(viewModel.displayQuoteAmount(quote))
                        .font(.title3.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(displayedChange)
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(tint)
                } else {
                    Text("等待行情")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Color.primary.opacity(0.66))
                }
            }

            Divider()
                .frame(height: 36)
                .overlay(Color.primary.opacity(0.10))

            VStack(alignment: .trailing, spacing: 3) {
                if let quote {
                    Text(marketTimeText(quote))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.primary.opacity(0.72))
                    Text(regularOnly ? "常规时段" : (isWeekendQuote ? QuoteChangeMeasurementResolver.resolve(
                        quote: quote, market: market, isWeekendReference: isWeekendReference
                    ).badgeTitle : quote.source))
                        .font(.caption2)
                        .foregroundStyle(Color.primary.opacity(0.48))
                        .help(quote.source)
                } else {
                    Text("加入于 \(item.addedAt.formatted(.dateTime.month().day().hour().minute()))")
                        .font(.caption2)
                        .foregroundStyle(Color.primary.opacity(0.48))
                }
            }

            HStack(spacing: 10) {
                TrackedSecurityActionButton(
                    systemName: "chart.xyaxis.line", tint: .cyan,
                    helpText: "查看个股走势", accessibilityLabel: "查看 \(item.symbol) 走势图"
                ) {
                    selectedWatchlistItem = item
                }
                TrackedSecurityActionButton(
                    systemName: item.isFavorite ? "star.fill" : "star",
                    tint: item.isFavorite ? .yellow : .cyan,
                    helpText: item.isFavorite ? "取消星标" : "星标收藏并防止删除",
                    accessibilityLabel: item.isFavorite ? "取消星标 \(item.symbol)" : "星标收藏 \(item.symbol)"
                ) {
                    withAnimation(.easeOut(duration: 0.12)) {
                        viewModel.toggleTrackedSecurityFavorite(item.symbol)
                    }
                }

                TrackedSecurityActionButton(
                    systemName: item.isFavorite ? "lock.fill" : "trash",
                    tint: .red,
                    isEnabled: !item.isFavorite,
                    helpText: item.isFavorite ? "已星标；取消星标后方可删除" : "从自选中删除",
                    accessibilityLabel: item.isFavorite ? "已锁定 \(item.symbol)" : "删除 \(item.symbol)"
                ) {
                    withAnimation(.easeOut(duration: 0.12)) {
                        _ = viewModel.removeTrackedSecurity(item.symbol)
                    }
                }
            }
        }
        .padding(11)
        .background(
            item.isFavorite
                ? Color.yellow.opacity(selectedColorScheme == .dark ? 0.045 : 0.08)
                : DashboardPalette(colorScheme: selectedColorScheme).pill.opacity(0.42),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(item.isFavorite
                    ? Color.yellow.opacity(selectedColorScheme == .dark ? 0.16 : 0.26)
                    : DashboardPalette(colorScheme: selectedColorScheme).stroke, lineWidth: 1)
        )
    }

    private func changeText(_ quote: Quote) -> String {
        let market = TradingMarket.inferred(from: quote.symbol)
        let changeAmount = viewModel.displayNativeAmount(abs(quote.change), currency: market.currency)
        return "\(quote.change >= 0 ? "+" : "-")\(changeAmount) · \(viewModel.displayPercent(quote.changePct))"
    }

    private func performSearch() {
        let input = symbolInput
        Task {
            await viewModel.searchTencentQuote(input: input, market: selectedMarket)
        }
    }

    private func marketOptionTitle(_ market: TradingMarket) -> String {
        switch market {
        case .chinaA: return "A 股"
        case .hongKong: return "港股"
        case .us: return "美股"
        }
    }

    private var searchPlaceholder: String {
        switch selectedMarket {
        case .chinaA: return "代码，如 600519 或 510300"
        case .hongKong: return "代码，如 00700 或 02800"
        case .us: return "代码，如 AAPL 或 SPY"
        }
    }

    private func displaySymbol(_ symbol: String) -> String {
        symbol.hasPrefix("HK") ? String(symbol.dropFirst(2)) : symbol
    }

    private func instrumentTitle(_ kind: SecurityInstrumentKind) -> String {
        switch kind {
        case .stock: return "个股"
        case .etf: return "ETF"
        case .fund: return "ETF / 基金"
        case .index: return "指数"
        case .bond: return "债券"
        case .exchangeRate: return "外汇"
        case .unknown: return "证券"
        }
    }

    private func marketTimeText(_ quote: Quote) -> String {
        let market = TradingMarket.inferred(from: quote.symbol)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        switch market {
        case .chinaA:
            formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
            return formatter.string(from: quote.sourceTime) + " 北京"
        case .hongKong:
            formatter.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
            return formatter.string(from: quote.sourceTime) + " 香港"
        case .us:
            formatter.timeZone = TimeZone(identifier: "America/New_York")
            return formatter.string(from: quote.sourceTime) + " 美东"
        }
    }

    private var selectedMarket: TradingMarket {
        viewModel.trackedSecuritiesMarket
    }

}

private struct MarketScopeButton: View {
    let market: TradingMarket
    let title: String
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: marketIcon)
                    .font(.caption.weight(.semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption2.weight(.bold))
                    .opacity(isSelected ? 1 : 0)
                    .frame(width: 12)
            }
            .foregroundStyle(isSelected ? (colorScheme == .dark ? Color.white : Color.primary) : Color.secondary)
            .frame(maxWidth: .infinity, minHeight: 34)
            .padding(.horizontal, 8)
            .background(
                isSelected
                    ? Color.cyan.opacity(colorScheme == .dark ? 0.22 : 0.12)
                    : DashboardPalette(colorScheme: colorScheme).pill.opacity(isHovered ? 0.9 : 0.55),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(isSelected ? Color.cyan.opacity(colorScheme == .dark ? 0.58 : 0.42) : DashboardPalette(colorScheme: colorScheme).stroke, lineWidth: 1)
            )
        }
        .buttonStyle(CompactFeedbackButtonStyle())
        .onHover { isHovered = $0 }
        .animation(.linear(duration: 0.08), value: isHovered)
        .animation(.easeOut(duration: 0.10), value: isSelected)
        .help("切换到\(market.title)，同步筛选上方代币池与下方自选目录")
        .accessibilityLabel("\(title)行情市场")
        .accessibilityValue(isSelected ? "已选择" : "未选择")
    }

    private var marketIcon: String {
        switch market {
        case .chinaA: return "building.2.fill"
        case .hongKong: return "building.columns.fill"
        case .us: return "globe.americas.fill"
        }
    }
}

private struct TrackedSecurityActionButton: View {
    let systemName: String
    let tint: Color
    var isEnabled = true
    let helpText: String
    let accessibilityLabel: String
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.callout.weight(.semibold))
                .foregroundStyle(isEnabled ? tint : Color.secondary.opacity(0.55))
                .frame(width: 32, height: 32)
                .background(
                    (isEnabled ? tint.opacity(isHovered ? 0.18 : 0.09) : DashboardPalette(colorScheme: colorScheme).pill.opacity(0.5)),
                    in: Circle()
                )
                .overlay(
                    Circle().stroke(isEnabled ? tint.opacity(isHovered ? 0.36 : 0.16) : DashboardPalette(colorScheme: colorScheme).stroke, lineWidth: 1)
                )
        }
        .buttonStyle(CompactFeedbackButtonStyle())
        .disabled(!isEnabled)
        .onHover { isHovered = isEnabled && $0 }
        .animation(.linear(duration: 0.08), value: isHovered)
        .help(helpText)
        .accessibilityLabel(accessibilityLabel)
    }
}

private struct CompactFeedbackButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.90 : 1)
            .animation(.linear(duration: 0.06), value: configuration.isPressed)
    }
}

private struct GreetingCard: View {
    var viewModel: PortfolioViewModel
    @State private var greetingTemplate = GreetingLibrary.pick(for: Date())
    @State private var displayedGreeting = ""
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .leading) {
            LinearGradient(
                colors: [
                    colorScheme == .dark ? Color.white.opacity(0.07) : Color.cyan.opacity(0.075),
                    colorScheme == .dark ? Color.cyan.opacity(0.06) : Color.clear,
                    colorScheme == .dark ? Color.white.opacity(0.035) : DashboardPalette(colorScheme: .light).pill.opacity(0.28)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(alignment: .leading, spacing: 8) {
                Text("今日问候")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.cyan)

                Text(displayedGreeting.isEmpty ? " " : displayedGreeting)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.82)
                    .frame(height: 54, alignment: .leading)

                Text(viewModel.quoteDataSourceMode.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                    .frame(height: 18, alignment: .leading)
            }
            .padding(18)
        }
        .frame(height: 126)
        .glassCard()
        .padding(.horizontal, 16)
        .task(id: viewModel.customerName) {
            await runGreetingLoop()
        }
    }

    @MainActor
    private func runGreetingLoop() async {
        while !Task.isCancelled {
            displayedGreeting = ""
            let resolvedGreeting = greetingTemplate.replacingOccurrences(of: "{user}", with: viewModel.customerName)
            for character in resolvedGreeting {
                displayedGreeting.append(character)
                try? await Task.sleep(for: .milliseconds(42))
            }

            try? await Task.sleep(for: .seconds(7))
            greetingTemplate = GreetingLibrary.pick(for: Date(), excluding: greetingTemplate)
        }
    }
}

private struct StockTokenStage: View {
    var viewModel: PortfolioViewModel
    @State private var activeSelection: StockTokenStageSelection?
    @State private var rows = StockTokenCatalog.randomizedRows(for: .us)
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { index in
                StockTokenRow(
                    symbols: rows[index],
                    rowIndex: index,
                    reverse: index % 2 == 1,
                    duration: rowDuration(symbolCount: rows[index].count),
                    viewModel: viewModel,
                    isSceneActive: scenePhase == .active,
                    activePopoverTarget: activePopoverBinding(for: index)
                )
                .id("\(viewModel.trackedSecuritiesMarket.rawValue)-\(index)")
            }
        }
        .padding(.vertical, 8)
        .onAppear {
            rows = StockTokenCatalog.randomizedRows(for: viewModel.trackedSecuritiesMarket)
        }
        .onChange(of: viewModel.trackedSecuritiesMarket) { _, market in
            rows = StockTokenCatalog.randomizedRows(for: market)
            activeSelection = nil
        }
    }

    private func rowDuration(symbolCount: Int) -> TimeInterval {
        Double(max(1, symbolCount)) * 5
    }

    private func activePopoverBinding(for rowIndex: Int) -> Binding<StockTokenHoverTarget?> {
        Binding(
            get: {
                guard activeSelection?.rowIndex == rowIndex else { return nil }
                return activeSelection?.target
            },
            set: { target in
                if let target {
                    activeSelection = StockTokenStageSelection(rowIndex: rowIndex, target: target)
                } else if activeSelection?.rowIndex == rowIndex {
                    activeSelection = nil
                }
            }
        )
    }
}

private struct StockTokenRow: View {
    let symbols: [String]
    let rowIndex: Int
    let reverse: Bool
    let duration: TimeInterval
    var viewModel: PortfolioViewModel
    var isSceneActive: Bool
    @Binding var activePopoverTarget: StockTokenHoverTarget?
    @State private var hoveredTargetID: String?
    @State private var hoverGeneration = 0
    @State private var frozenAutoOffset: CGFloat = 0
    @State private var phaseCorrection: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let contentWidth = CGFloat(symbols.count) * 74

        ZStack {
            TimelineView(.animation(
                minimumInterval: 1.0 / 30.0,
                paused: reduceMotion || !isSceneActive
            )) { context in
                GeometryReader { proxy in
                    let liveAutoOffset = rawAutoOffset(at: context.date, contentWidth: contentWidth) + phaseCorrection
                    let autoOffset = reduceMotion
                        ? 0
                        : (isInteractionPaused ? frozenAutoOffset : liveAutoOffset)
                    let visibleOffset = tiledVisibleOffset(
                        autoOffset,
                        contentWidth: contentWidth
                    )
                    let tileCount = max(
                        1,
                        Int(ceil((proxy.size.width - visibleOffset) / max(contentWidth, 1)))
                    )

                    ZStack(alignment: .topLeading) {
                        HStack(spacing: 0) {
                            ForEach(0..<tileCount, id: \.self) { tile in
                                HStack(spacing: 0) {
                                    ForEach(symbols.indices, id: \.self) { index in
                                        let target = StockTokenHoverTarget(
                                            symbol: symbols[index],
                                            index: index,
                                            tile: tile
                                        )
                                        StockTokenHitButton(
                                            symbol: target.symbol,
                                            displayName: viewModel.tokenDisplayName(for: target.symbol),
                                            rowIndex: rowIndex,
                                            isSelected: activePopoverTarget == target,
                                            viewModel: viewModel,
                                            onHoverChanged: { isActive in
                                                updateTokenHover(target, isActive: isActive, contentWidth: contentWidth)
                                            },
                                            onSelect: {
                                                togglePopover(for: target)
                                            },
                                            onDismiss: {
                                                if activePopoverTarget == target {
                                                    activePopoverTarget = nil
                                                }
                                            }
                                        )
                                    }
                                }
                                .frame(width: contentWidth, height: 76, alignment: .leading)
                            }
                        }
                        .offset(x: visibleOffset)
                        .frame(width: proxy.size.width, height: 76, alignment: .topLeading)
                        .clipped()
                    }
                }
            }
        }
        .frame(height: 70)
        .contentShape(Rectangle())
        .onChange(of: activePopoverTarget) { oldTarget, newTarget in
            let wasPaused = hoveredTargetID != nil || oldTarget != nil
            let isPaused = hoveredTargetID != nil || newTarget != nil
            updatePauseTransition(wasPaused: wasPaused, isPaused: isPaused, contentWidth: contentWidth)
        }
    }

    private func rawAutoOffset(at date: Date, contentWidth: CGFloat) -> CGFloat {
        guard contentWidth > 0, duration > 0 else { return 0 }
        let progress = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: duration) / duration
        return reverse ? -contentWidth + contentWidth * progress : -contentWidth * progress
    }

    private func updateTokenHover(
        _ target: StockTokenHoverTarget,
        isActive: Bool,
        contentWidth: CGFloat
    ) {
        if isActive {
            hoverGeneration &+= 1
            let wasPaused = isInteractionPaused
            hoveredTargetID = target.id
            updatePauseTransition(wasPaused: wasPaused, isPaused: isInteractionPaused, contentWidth: contentWidth)
        } else if hoveredTargetID == target.id {
            hoverGeneration &+= 1
            let generation = hoverGeneration
            Task { @MainActor in
                do {
                    try await Task.sleep(for: .milliseconds(350))
                } catch {
                    return
                }
                guard hoverGeneration == generation, hoveredTargetID == target.id else { return }
                let wasPaused = isInteractionPaused
                hoveredTargetID = nil
                updatePauseTransition(wasPaused: wasPaused, isPaused: isInteractionPaused, contentWidth: contentWidth)
            }
        } else {
            return
        }
    }

    private var isInteractionPaused: Bool {
        hoveredTargetID != nil || activePopoverTarget != nil
    }

    private func togglePopover(for target: StockTokenHoverTarget) {
        activePopoverTarget = activePopoverTarget == target ? nil : target
    }

    private func updatePauseTransition(wasPaused: Bool, isPaused: Bool, contentWidth: CGFloat) {
        guard wasPaused != isPaused, !reduceMotion else { return }
        if isPaused {
            frozenAutoOffset = rawAutoOffset(at: Date(), contentWidth: contentWidth) + phaseCorrection
        } else {
            phaseCorrection = frozenAutoOffset - rawAutoOffset(at: Date(), contentWidth: contentWidth)
        }
    }

    private func tiledVisibleOffset(_ value: CGFloat, contentWidth: CGFloat) -> CGFloat {
        guard contentWidth > 0 else { return value }
        let remainder = value.truncatingRemainder(dividingBy: contentWidth)
        return remainder > 0 ? remainder - contentWidth : remainder
    }
}

private struct StockTokenHoverTarget: Equatable {
    let symbol: String
    let index: Int
    let tile: Int

    var id: String { "\(symbol)-\(index)-\(tile)" }
}

private struct StockTokenStageSelection: Equatable {
    let rowIndex: Int
    let target: StockTokenHoverTarget
}

private struct StockTokenAnchorPreference {
    let rowIndex: Int
    let symbol: String
    let bounds: Anchor<CGRect>
}

private struct StockTokenAnchorPreferenceKey: PreferenceKey {
    static let defaultValue: StockTokenAnchorPreference? = nil

    static func reduce(
        value: inout StockTokenAnchorPreference?,
        nextValue: () -> StockTokenAnchorPreference?
    ) {
        value = nextValue() ?? value
    }
}

private struct StockTokenHitButton: View {
    let symbol: String
    let displayName: String
    let rowIndex: Int
    let isSelected: Bool
    var viewModel: PortfolioViewModel
    let onHoverChanged: (Bool) -> Void
    let onSelect: () -> Void
    let onDismiss: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button {
            onSelect()
        } label: {
            StockTokenArtwork(symbol: symbol, isHovered: isHovered)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(symbol)，\(displayName)")
        .popover(
            isPresented: Binding(
                get: { isSelected },
                set: { isPresented in
                    if !isPresented {
                        onDismiss()
                    }
                }
            ),
            arrowEdge: rowIndex < 2 ? .top : .bottom
        ) {
            TokenQuotePopover(symbol: symbol, viewModel: viewModel)
                .task(id: symbol) {
                    await viewModel.fetchTokenQuote(for: symbol)
                }
        }
        .onHover { isActive in
            guard isHovered != isActive else { return }
            isHovered = isActive
            onHoverChanged(isActive)
        }
    }
}

private struct AttachedTokenQuoteBubble: View {
    let symbol: String
    let arrowEdge: Edge
    let arrowOffset: CGFloat
    var viewModel: PortfolioViewModel
    let onClose: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private var palette: DashboardPalette { DashboardPalette(colorScheme: colorScheme) }

    var body: some View {
        VStack(spacing: 0) {
            if arrowEdge == .top {
                TokenQuoteBubbleArrow()
                    .fill(palette.card)
                    .frame(width: 18, height: 10)
                    .offset(x: arrowOffset)
            }

            ZStack(alignment: .topTrailing) {
                TokenQuotePopover(symbol: symbol, viewModel: viewModel)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(palette.pill.opacity(0.7), in: Circle())
                }
                .buttonStyle(.plain)
                .padding(8)
                .accessibilityLabel("关闭行情气泡")
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(palette.stroke, lineWidth: 1)
            )

            if arrowEdge == .bottom {
                TokenQuoteBubbleArrow()
                    .fill(palette.card)
                    .frame(width: 18, height: 10)
                    .rotationEffect(.degrees(180))
                    .offset(x: arrowOffset)
            }
        }
        .frame(width: 260)
        .shadow(color: .black.opacity(0.42), radius: 18, x: 0, y: 10)
        .task(id: symbol) {
            await viewModel.fetchTokenQuote(for: symbol)
        }
    }
}

private struct TokenQuoteBubbleArrow: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

private struct StockTokenArtwork: View {
    let symbol: String
    var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        StockCoinArtwork(size: 54, compact: true) {
            ZStack {
                if symbol == "ANT" {
                    AntPoolArtwork()
                } else if symbol == "SPACEX" || symbol == "SPCX" {
                    SpaceXTokenMark()
                } else if let artwork = HoldingShareLogoLibrary.artwork(for: symbol) {
                    Image(nsImage: artwork.image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                } else {
                    Text(String(symbol.uppercased().prefix(3)))
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(red: 0.12, green: 0.13, blue: 0.15))
                }
            }
        }
        .overlay(
            Circle()
                .stroke(isHovered ? Color.cyan.opacity(0.72) : DashboardPalette(colorScheme: colorScheme).stroke, lineWidth: isHovered ? 2 : 1)
        )
        .shadow(color: .cyan.opacity(isHovered ? 0.20 : 0), radius: isHovered ? 8 : 0, x: 0, y: 4)
        .scaleEffect(isHovered && !reduceMotion ? 1.045 : 1)
        .frame(width: 74, height: 70)
    }
}

private struct SpaceXTokenMark: View {
    var body: some View {
        Canvas { context, _ in
            context.scaleBy(x: 0.54, y: 0.54)
            var blue = Path()
            blue.move(to: CGPoint(x: 17, y: 38))
            blue.addLine(to: CGPoint(x: 34, y: 38))
            blue.addLine(to: CGPoint(x: 44, y: 46))
            blue.addQuadCurve(to: CGPoint(x: 33, y: 53), control: CGPoint(x: 38, y: 49))
            blue.addLine(to: CGPoint(x: 16, y: 40))
            blue.closeSubpath()
            blue.move(to: CGPoint(x: 46, y: 62))
            blue.addQuadCurve(to: CGPoint(x: 56, y: 54), control: CGPoint(x: 51, y: 57))
            blue.addLine(to: CGPoint(x: 76, y: 69))
            blue.addLine(to: CGPoint(x: 75, y: 71))
            blue.addLine(to: CGPoint(x: 58, y: 71))
            blue.closeSubpath()
            context.fill(blue, with: .color(Color(red: 0, green: 82.0 / 255, blue: 136.0 / 255)))

            var arc = Path()
            arc.move(to: CGPoint(x: 16, y: 69))
            arc.addCurve(to: CGPoint(x: 91, y: 28), control1: CGPoint(x: 29, y: 56), control2: CGPoint(x: 54, y: 36))
            arc.addCurve(to: CGPoint(x: 29, y: 71), control1: CGPoint(x: 62, y: 39), control2: CGPoint(x: 43, y: 54))
            arc.addLine(to: CGPoint(x: 17, y: 71))
            arc.closeSubpath()
            context.fill(arc, with: .color(Color(red: 72.0 / 255, green: 93.0 / 255, blue: 113.0 / 255)))
        }
        .frame(width: 54, height: 54)
        .background(.white, in: Circle())
        .clipShape(Circle())
    }
}

private struct TokenQuotePopover: View {
    let symbol: String
    var viewModel: PortfolioViewModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let quote = viewModel.tokenQuote(for: symbol)

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(symbol)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(viewModel.tokenDisplayName(for: symbol))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if let fullName = viewModel.tokenFullName(for: symbol),
               fullName != viewModel.tokenDisplayName(for: symbol) {
                Text(fullName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            if let quote {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(viewModel.displayQuoteAmount(quote))
                        .font(.title3.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(viewModel.displayQuoteChange(quote))
                        .font(.callout.monospacedDigit().weight(.semibold))
                        .foregroundStyle(quote.changeBasis == .unknown || quote.availability == .stale
                            ? Color.secondary : movementColor(quote.changePct, scheme: viewModel.marketColorScheme))
                }
                Text(quote.source)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .help(QuoteChangeMeasurementResolver.resolve(quote: quote, market: TradingMarket.inferred(from: symbol)).detail)
                if let lookupMessage = viewModel.tokenQuoteLookupMessage(for: symbol) {
                    Text(lookupMessage)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                HStack(spacing: 8) {
                    if viewModel.isFetchingTokenQuote(for: symbol) {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(viewModel.isFetchingTokenQuote(for: symbol) ? "正在查询" : "等待行情")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                }
                Text(viewModel.tokenQuoteLookupMessage(for: symbol) ?? "当前统计信源尚未返回该代币报价")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Divider()

            Label(viewModel.tokenSector(for: symbol), systemImage: "building.2")
                .font(.caption)
                .foregroundStyle(.cyan)
        }
        .padding(14)
        .frame(width: 260, alignment: .leading)
        .background(DashboardPalette(colorScheme: colorScheme).card)
    }
}

private struct ResourcePNGImage: View {
    let name: String
    let subdirectory: String

    var body: some View {
        ResourceImage(name: name, subdirectory: subdirectory)
    }
}

private struct ResourceImage: View {
    let name: String
    let subdirectory: String

    var body: some View {
        if let image = ResourceImageCache.image(named: name, subdirectory: subdirectory) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
        } else {
            Color.clear
        }
    }
}

private struct AdvisorAvatarView: View {
    let name: String
    let size: CGFloat

    var body: some View {
        ResourceImage(name: name, subdirectory: "AdvisorAvatars")
            .frame(width: size, height: size)
            .offset(
                x: correction.width * size / 120,
                y: correction.height * size / 120
            )
            .frame(width: size, height: size)
            .clipShape(Circle())
    }

    private var correction: CGSize {
        switch name {
        case "advisor-1": return CGSize(width: -10, height: -7.5)
        case "advisor-2": return CGSize(width: -5, height: -7.5)
        case "advisor-3": return CGSize(width: 0.5, height: -7.5)
        case "advisor-4": return CGSize(width: 5.5, height: -7.5)
        case "advisor-5": return CGSize(width: 10.5, height: -7.5)
        case "advisor-6": return CGSize(width: -0.5, height: -4)
        case "advisor-7": return CGSize(width: 0.5, height: -4)
        case "advisor-8": return CGSize(width: 1, height: -4)
        case "advisor-9": return CGSize(width: 2, height: -4)
        case "advisor-10": return CGSize(width: 3.5, height: -4)
        default: return .zero
        }
    }
}

enum ResourceImageCache {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(named name: String, subdirectory: String) -> NSImage? {
        let key = "\(subdirectory)/\(name)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        let appResourceBundleURL = Bundle.main.resourceURL?
            .appendingPathComponent("MacPortfolioDashboard_MacPortfolioDashboard.bundle")
        let appResourceBundle = appResourceBundleURL.flatMap { Bundle(url: $0) }
        let url = resourceURL(named: name, subdirectory: subdirectory, in: appResourceBundle)
            ?? resourceURL(named: name, subdirectory: subdirectory, in: PortfolioResources.bundle)

        guard let url, let image = NSImage(contentsOf: url) else {
            return nil
        }

        cache.setObject(image, forKey: key)
        return image
    }

    private static func resourceURL(named name: String, subdirectory: String, in bundle: Bundle?) -> URL? {
        guard let bundle else { return nil }
        for fileExtension in ["svg", "png", "jpg", "jpeg", "webp", "ico"] {
            if let url = bundle.url(forResource: name, withExtension: fileExtension, subdirectory: subdirectory)
                ?? bundle.url(forResource: name, withExtension: fileExtension) {
                return url
            }
        }
        return nil
    }
}

private enum GreetingLibrary {
    static func pick(for date: Date, excluding previous: String? = nil) -> String {
        let pool = greetings(for: Calendar.current.component(.hour, from: date))
        guard pool.count > 1 else { return pool.first ?? "欢迎回来，{user}" }

        var candidate = pool.randomElement() ?? pool[0]
        var guardCount = 0
        while candidate == previous && guardCount < 8 {
            candidate = pool.randomElement() ?? pool[0]
            guardCount += 1
        }
        return candidate
    }

    private static func greetings(for hour: Int) -> [String] {
        if hour >= 6 && hour < 9 {
            return [
                "早安，先看一眼组合，{user}",
                "早上好，咖啡和持仓复盘都可以开始了，{user}",
                "新的一天，先把美股持仓的节奏看清楚，{user}",
                "晨会前，花一分钟看看你的美股账户，{user}"
            ]
        }
        if hour >= 9 && hour < 12 {
            return [
                "上午好，工作归工作，组合也值得看一眼，{user}",
                "会议间隙，快速确认一下美股持仓，{user}",
                "上午好，你的美股组合正在更新，{user}",
                "保持专注，好的配置经得起波动，{user}"
            ]
        }
        if hour >= 12 && hour < 14 {
            return [
                "中午好，吃饭前先看一眼账户就够了，{user}",
                "午间小复盘，看看配置有没有偏离计划，{user}",
                "先吃饭，行情不差这一分钟，{user}",
                "中午好，好的配置应该让人更从容，{user}"
            ]
        }
        if hour >= 14 && hour < 18 {
            return [
                "下午好，收尾前看看今天的资产状态，{user}",
                "工作快收尾了，顺手看一下美股账户，{user}",
                "下午好，看看核心持仓的权重变化，{user}",
                "高强度工作之后，来一次轻量复盘，{user}"
            ]
        }
        if hour >= 18 && hour < 22 {
            return [
                "晚上好，下班后的美股时间到了，{user}",
                "晚间复盘，看看你的美股组合表现，{user}",
                "晚上好，看看持仓的最新报价，{user}",
                "先看数据，再做判断，{user}"
            ]
        }
        return [
            "夜深了，看盘可以，别和睡眠硬刚，{user}",
            "夜深了，看看组合就好，{user}",
            "刷新一下就去休息也很好，{user}",
            "夜深了，长期配置不需要熬夜证明，{user}"
        ]
    }
}

private struct HeaderView: View {
    var viewModel: PortfolioViewModel
    @State private var isShowingCashBreakdown = false

    var body: some View {
        let performance = viewModel.sessionPerformance()
        let valuation = viewModel.overviewValuation
        let sessionDetail = sessionFootnote(performance)
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("股市账户总资产")
                        .font(.subheadline)
                        .foregroundStyle(Color.primary.opacity(0.66))

                    Text(valuation.isComplete ? viewModel.displayRawAmount(valuation.total) : "—")
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                    Text(viewModel.overviewValuationStatus(valuation))
                        .help(viewModel.quoteValuationDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Picker("货币", selection: Binding(
                    get: { viewModel.currency },
                    set: { viewModel.currency = $0 }
                )) {
                    ForEach(Currency.allCases) { currency in
                        Text(currency.rawValue).tag(currency)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 132)
            }

            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    MetricPill(
                        title: viewModel.todayPnlTitle,
                        value: performance.hasData ? viewModel.displayAmount(performance.amount) : "—",
                        footnote: sessionDetail,
                        tint: performance.hasData ? movementColor(performance.amount, scheme: viewModel.marketColorScheme) : .secondary,
                        sharePayload: viewModel.portfolioReturnSharePayload(scope: .daily)
                    )
                    MetricPill(
                        title: "浮动盈亏",
                        value: valuation.isComplete ? viewModel.displayRawAmount(valuation.pnl) : "—",
                        footnote: valuation.pnlPercent.map(viewModel.displayPercent) ?? "",
                        tint: valuation.isComplete ? movementColor(valuation.pnl, scheme: viewModel.marketColorScheme) : .secondary,
                        sharePayload: viewModel.portfolioReturnSharePayload(scope: .total)
                    )
                }
                HStack(spacing: 10) {
                    MetricPill(
                        title: "持仓市值",
                        value: valuation.isComplete ? viewModel.displayRawAmount(valuation.marketValue) : "—",
                        footnote: valuation.isComplete ? allocationFootnote(valuation.positionWeight) : "",
                        tint: .purple
                    )
                    cashMetric(valuation)
                }
            }

            if viewModel.isWeekendPerpWindow {
                Text("周末变动优先采用股票 PERP 报价，其余沿用最近盘后价。持仓市值按现货报价核算。")
                    .font(.caption)
                    .foregroundStyle(Color.primary.opacity(0.66))
            }
        }
        .padding(18)
        .glassCard()
    }

    private func allocationFootnote(_ weight: Double?) -> String {
        weight.map { "占比 \(viewModel.displayRatio($0))" } ?? ""
    }

    private func sessionFootnote(_ performance: PortfolioSessionPerformance) -> String {
        if performance.missingExchangeRate { return "汇率待更新" }
        let basis = viewModel.todayPnlBasisLabel
        guard performance.hasData else { return basis }
        let hasMissingQuote = performance.rows.contains { $0.amount == nil }
        let suffix = hasMissingQuote ? " · 部分行情缺失" : ""
        return "\(basis) · \(viewModel.displayPercent(performance.percent))\(suffix)"
    }

    private func cashMetric(_ valuation: PortfolioOverviewValuation) -> some View {
        let hasCashValue = !valuation.missingExchangeRate && valuation.cash.isFinite
        let isMargin = hasCashValue && valuation.cash < 0
        let title = isMargin ? "融资余额" : "可用现金"
        return Button {
            isShowingCashBreakdown.toggle()
        } label: {
            MetricPill(
                title: title,
                value: hasCashValue ? viewModel.displayRawAmount(valuation.cash) : "—",
                footnote: isMargin ? "融资买入中" : valuation.isComplete ? allocationFootnote(valuation.cashWeight) : "",
                tint: isMargin ? movementColor(-1, scheme: viewModel.marketColorScheme) : .cyan
            )
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .popover(isPresented: $isShowingCashBreakdown, arrowEdge: .top) {
            CashBalancesPopover(viewModel: viewModel)
        }
        .help("查看 USD、CNY、HKD 分币种可用现金")
        .accessibilityLabel("\(title)，点击查看分币种余额")
    }
}

private struct TrendCard: View {
    var viewModel: PortfolioViewModel
    @Binding var basis: PortfolioTrendSelector.Basis
    @AppStorage("assetTrendRegularSessionHighlightEnabled") private var highlightsRegularSession = true
    @AppStorage("assetTrendRegularSessionHighlightMarket") private var highlightedMarketRawValue = ""
    @State private var interval: AssetTrendInterval = .day
    @State private var chartStyles: [AssetTrendInterval: AssetTrendChartStyle] = [:]
    @State private var yAxisZoom = 1.0
    @State private var gestureStartYAxisZoom = 1.0
    @State private var cachedCandles: [AssetTrendCandle] = []
    @State private var candleCache: [AssetTrendInterval: [AssetTrendCandle]] = [:]
    @State private var candleCacheLatestTimestamp: Date?
    @State private var candleCacheSampleCount = 0
    @State private var candleCacheIncludesExtendedHours: Bool?
    @State private var candleBuildTask: Task<Void, Never>?
    @State private var pendingCandleBuildLatestTimestamp: Date?
    @State private var pendingCandleBuildSampleCount = -1
    @State private var pendingCandleBuildIncludesExtendedHours: Bool?
    @State private var pendingCandleBuildShouldApply = false
    @State private var lastBackgroundCandleBuildSampleCount = 0
    @State private var lastBuiltTrendTimestamp: Date?
    @State private var lastBuiltInterval: AssetTrendInterval?
    @State private var lastBuiltIncludesExtendedHours: Bool?
    @State private var displayEndIndex: Int?
    @State private var panGestureBaseEndIndex: Int?
    @State private var yAxisOffset = 0.0
    @State private var panGestureBaseYAxisOffset: Double?
    @State private var combinesCostLine = false
    @State private var selectedSlotID: Date?
    @State private var selectedTooltipX: CGFloat = 12
    @State private var isChartInteractionActive = false
    @State private var deferredChartRefresh = false
    @State private var interactionSettleTask: Task<Void, Never>?
    @State private var renderSnapshot = TrendRenderSnapshot.empty
    @State private var isChartScaleLoading = false
    @State private var chartScaleLoadingTask: Task<Void, Never>?
    @State private var trendDataRefreshTask: Task<Void, Never>?
    @State private var livePreviewBuildTask: Task<Void, Never>?

    private let chartScaleLoadingFallbackNanoseconds: UInt64 = 2_000_000_000
    private let trendDataRefreshDebounceNanoseconds: UInt64 = 120_000_000
    private let maxIncrementalCandleCatchUpSamples = 240
    private let livePreviewSampleLimit = 4_800
    private let minSamplesBetweenBackgroundCandleBuilds = 60
    private let visibleSlotCount = 60

    private let availableIntervals: [AssetTrendInterval] = [
        .fiveSeconds,
        .oneMinute,
        .fiveMinutes,
        .fullDay,
        .fiveDays,
        .day,
        .week,
        .month
    ]

    private var candles: [AssetTrendCandle] {
        cachedCandles
    }

    private var chartCandles: [AssetTrendCandle] {
        renderSnapshot.candles
    }

    private var chartSlots: [TrendChartSlot] {
        renderSnapshot.slots
    }

    private var shouldShowTrendDrawingOverlay: Bool {
        guard !viewModel.assetTrend.isEmpty,
              chartSlots.isEmpty || cachedCandles.isEmpty else { return false }
        return candleBuildTask != nil ||
            livePreviewBuildTask != nil ||
            isChartScaleLoading
    }

    private var highlightedCandles: [AssetTrendCandle] {
        var result: [AssetTrendCandle] = []
        for candle in [renderSnapshot.peak, renderSnapshot.valley, renderSnapshot.latest].compactMap({ $0 }) {
            if !result.contains(where: { $0.id == candle.id }) {
                result.append(candle)
            }
        }
        return result
    }

    private var effectiveChartStyle: AssetTrendChartStyle {
        chartStyle(for: interval)
    }

    private var exportCandles: [AssetTrendCandle] {
        let factor = viewModel.valueFromBaseCurrency(1, to: viewModel.currency)
        guard factor.isFinite, factor > 0 else { return chartCandles }
        return chartCandles.map { candle in
            AssetTrendCandle(
                start: candle.start,
                end: candle.end,
                open: candle.open * factor,
                high: candle.high * factor,
                low: candle.low * factor,
                close: candle.close * factor,
                sampleCount: candle.sampleCount
            )
        }
    }

    private var exportCost: Double? {
        guard combinesCostLine else { return nil }
        let converted = viewModel.valueFromBaseCurrency(viewModel.totalCost, to: viewModel.currency)
        return converted.isFinite && converted >= 0 ? converted : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                CardTitle(systemName: "chart.xyaxis.line", title: "总资产走势", subtitle: chartSubtitle)
                if isMarketClosedNow {
                    MarketClosedBadge()
                }
                Spacer()
                PortfolioTrendSelector(basis: $basis)
                Picker("", selection: Binding(
                    get: { effectiveChartStyle },
                    set: { updateChartStyle($0, for: interval) }
                )) {
                    ForEach(AssetTrendChartStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 118)
                .disabled(interval == .fiveSeconds)
                .opacity(interval == .fiveSeconds ? 0.55 : 1)

                AdvisorContentSnapshotShareButton(
                    payload: AdvisorContentSnapshotPayload(
                        kind: .assetTrend(
                            candles: exportCandles,
                            interval: interval,
                            chartStyle: effectiveChartStyle,
                            subtitle: chartSubtitle,
                            currency: viewModel.currency,
                            colorScheme: viewModel.marketColorScheme,
                            cost: exportCost,
                            showsAmounts: viewModel.shareCardsShowAmounts
                        )
                    ),
                    compact: true
                )
            }

            Picker("周期", selection: $interval) {
                ForEach(availableIntervals) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)

            regularSessionHighlightControl

            if viewModel.isAssetTrendBackfillInFlight || viewModel.assetTrendBackfilledSampleCount > 0 {
                Label(
                    viewModel.isAssetTrendBackfillInFlight
                        ? "正在检查腾讯分钟回填；已有真实 5 秒点的分钟不会被覆盖"
                        : "5 秒实盘优先 · 已保留 \(viewModel.assetTrendBackfilledSampleCount) 个腾讯分钟回填点",
                    systemImage: viewModel.isAssetTrendBackfillInFlight ? "clock.arrow.2.circlepath" : "checkmark.shield"
                )
                .font(.caption2)
                .foregroundStyle(Color.primary.opacity(0.58))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(viewModel.assetTrendBackfillStatusMessage ?? "腾讯分钟回填状态")
            }

            chartArea
            .onChange(of: interval) { _, _ in
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    displayEndIndex = nil
                    selectedSlotID = nil
                    resetYAxisWindow()
                    switchTrendIntervalWithCachedPreview()
                }
            }
            .onChange(of: viewModel.assetTrend.count) { _, _ in
                scheduleTrendDataRefresh()
            }
            .onChange(of: viewModel.assetTrend.last?.timestamp) { _, _ in
                scheduleTrendDataRefresh()
            }
                .onChange(of: viewModel.assetTrendSessionScope) { _, _ in
                    displayEndIndex = nil
                    selectedSlotID = nil
                    resetYAxisWindow()
                    candleBuildTask?.cancel()
                    candleBuildTask = nil
                    livePreviewBuildTask?.cancel()
                    livePreviewBuildTask = nil
                    candleCache = [:]
                    candleCacheLatestTimestamp = nil
                    candleCacheSampleCount = 0
                    candleCacheIncludesExtendedHours = nil
                    pendingCandleBuildLatestTimestamp = nil
                    pendingCandleBuildSampleCount = -1
                    pendingCandleBuildIncludesExtendedHours = nil
                    lastBuiltTrendTimestamp = nil
                    lastBuiltInterval = nil
                    lastBuiltIncludesExtendedHours = nil
                    TrendCandleCacheStore.shared.clear()
                    rebuildCandles(force: true)
                }
            .onChange(of: viewModel.currency) { _, _ in
                resetYAxisWindow()
            }
            .onChange(of: combinesCostLine) { _, _ in
                resetYAxisWindow()
            }
            .onAppear {
                rebuildCandles(force: true)
            }

            HStack(spacing: 10) {
                if let peak = peakCandle {
                    CompactStat(title: "峰值", value: viewModel.displayAmount(peak.high), tint: movementColor(1, scheme: viewModel.marketColorScheme))
                }

                if let valley = valleyCandle {
                    CompactStat(title: "谷值", value: viewModel.displayAmount(valley.low), tint: movementColor(-1, scheme: viewModel.marketColorScheme))
                }

                if let latest = chartCandles.last {
                    CompactStat(title: "最新", value: viewModel.displayAmount(latest.close), tint: .cyan)
                }

                if let visiblePeriodChangePct {
                    CompactStat(
                        title: "区间",
                        value: viewModel.displayPercent(visiblePeriodChangePct),
                        tint: movementColor(visiblePeriodChangePct, scheme: viewModel.marketColorScheme)
                    )
                }

                Spacer(minLength: 4)

                if isChartViewportAdjusted {
                    Button {
                        resetChartViewport()
                    } label: {
                        Label("回到最新", systemImage: "arrow.right.to.line.compact")
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .fixedSize()
                    .foregroundStyle(Color.primary.opacity(0.82))
                    .background(.black.opacity(0.38), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(Color.primary.opacity(0.12), lineWidth: 1)
                    )
                    .accessibilityHint("恢复最新时间窗口和默认纵轴比例")
                }

                costLineToggle
            }
        }
        .padding(16)
        .glassCard()
    }

    @ViewBuilder
    private var chartArea: some View {
        ZStack {
            if chartSlots.isEmpty {
                emptyTrendChartSurface
            } else {
                chartView
                    .contentShape(Rectangle())
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                markChartInteractionActive()
                                updateYAxisZoom(gestureStartYAxisZoom * value, minimumRelativeChange: 0.012)
                            }
                            .onEnded { value in
                                updateYAxisZoom(gestureStartYAxisZoom * value, minimumRelativeChange: 0)
                                gestureStartYAxisZoom = yAxisZoom
                                scheduleChartInteractionSettle(after: 220_000_000)
                            }
                    )
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 18)
                            .onChanged { value in
                                markChartInteractionActive()
                                if abs(value.translation.width) > abs(value.translation.height) {
                                    panVisibleWindow(toTranslation: value.translation.width)
                                } else {
                                    panYAxisWindow(toTranslation: value.translation.height)
                                }
                            }
                            .onEnded { value in
                                if abs(value.translation.width) > abs(value.translation.height) {
                                    panVisibleWindow(toTranslation: value.translation.width)
                                } else {
                                    panYAxisWindow(toTranslation: value.translation.height)
                                }
                                finishPanGesture()
                                scheduleChartInteractionSettle(after: 220_000_000)
                            }
                    )
                    .overlay(alignment: .topLeading) {
                        if let selectedSlot {
                            TrendTooltip(
                                slot: selectedSlot,
                                chartStyle: effectiveChartStyle,
                                amount: { viewModel.displayAmount($0) }
                            )
                            .offset(x: selectedTooltipX, y: 8)
                        }
                    }
            }

            if shouldShowTrendDrawingOverlay {
                TrendDrawingOverlay()
            }
        }
        .frame(height: 230)
        .clipped()
    }

    private var emptyTrendChartSurface: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(0.025))

            if !shouldShowTrendDrawingOverlay {
                VStack(spacing: 7) {
                    Image(systemName: viewModel.assetTrend.isEmpty ? "chart.xyaxis.line" : "clock.badge.exclamationmark")
                        .font(.title3)
                        .foregroundStyle(Color.primary.opacity(0.5))
                    Text(viewModel.assetTrend.isEmpty ? "暂无趋势样本" : "当前周期暂无有效交易时段采样")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.primary.opacity(0.72))
                    Text(viewModel.assetTrend.isEmpty ? "取得交易时段的有效持仓报价后开始记录" : "可切换周期查看其他时段的采样")
                        .font(.caption2)
                        .foregroundStyle(Color.primary.opacity(0.46))
                }
                .multilineTextAlignment(.center)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var costLineToggle: some View {
        Button {
            combinesCostLine.toggle()
        } label: {
            Text("结合成本线")
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .fixedSize()
        .foregroundStyle(combinesCostLine ? Color.primary : Color.primary.opacity(0.72))
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(combinesCostLine ? Color.blue.opacity(0.56) : Color.black.opacity(0.38))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(combinesCostLine ? Color.blue.opacity(0.72) : Color.white.opacity(0.12), lineWidth: 1)
        )
    }

    private var regularSessionHighlightControl: some View {
        HStack(spacing: 10) {
            Label("突出显示盘中交易", systemImage: "sun.haze.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(highlightsRegularSession ? Color.yellow.opacity(0.84) : Color.primary.opacity(0.68))

            Spacer(minLength: 8)

            Picker("突出显示的市场", selection: highlightedMarketBinding) {
                ForEach(RegularSessionHighlightMarket.allCases) { market in
                    Text(market.title).tag(market)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 126)
            .disabled(!highlightsRegularSession || !supportsRegularSessionHighlight)

            Toggle("", isOn: $highlightsRegularSession)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(Color.yellow.opacity(0.62))
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9)
                .fill(Color.yellow.opacity(highlightsRegularSession && supportsRegularSessionHighlight ? 0.055 : 0.018))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(Color.yellow.opacity(highlightsRegularSession && supportsRegularSessionHighlight ? 0.13 : 0.06), lineWidth: 1)
        )
        .opacity(supportsRegularSessionHighlight ? 1 : 0.58)
        .accessibilityElement(children: .contain)
        .accessibilityHint(supportsRegularSessionHighlight ? "选择在图表背景中突出显示 A股或美股的正常交易时段" : "日K和月K不显示盘中时段背景")
    }

    private var highlightedMarketBinding: Binding<RegularSessionHighlightMarket> {
        Binding(
            get: { highlightedMarket },
            set: { highlightedMarketRawValue = $0.rawValue }
        )
    }

    private var highlightedMarket: RegularSessionHighlightMarket {
        RegularSessionHighlightMarket(rawValue: highlightedMarketRawValue)
            ?? .portfolioDefault(for: viewModel.holdings)
    }

    private var supportsRegularSessionHighlight: Bool {
        !interval.usesCalendarWindow
    }

    private var chartView: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let plotFrame = plotFrame(in: size)
            let slots = renderSnapshot.slots
            let xBounds = xDomain
            let yBounds = yDomain
            ZStack(alignment: .topLeading) {
                Canvas(opaque: false, colorMode: .nonLinear, rendersAsynchronously: true) { context, canvasSize in
                    var context = context
                    drawTrendChart(
                        context: &context,
                        size: canvasSize,
                        plotFrame: plotFrame,
                        slots: slots,
                        xDomain: xBounds,
                        yDomain: yBounds
                    )
                }
                .allowsHitTesting(false)

                if effectiveChartStyle == .line,
                   isShowingLatestWindow,
                   let latest = slots.last(where: { $0.candle != nil }),
                   let latestCandle = latest.candle {
                    let point = chartPoint(
                        x: latest.displayStart,
                        y: converted(latestCandle.close),
                        plotFrame: plotFrame,
                        xDomain: xBounds,
                        yDomain: yBounds
                    )
                    LatestPointGlow()
                        .position(x: point.x, y: point.y)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case let .active(point):
                    markChartInteractionActive()
                    updateHoverSelection(location: point, plotFrame: plotFrame, xDomain: xBounds)
                case .ended:
                    selectedSlotID = nil
                    scheduleChartInteractionSettle(after: 180_000_000)
                }
            }
            .help("左键拖动图表；鼠标滚轮继续滚动总览页面")
        }
    }

    private func drawTrendChart(context: inout GraphicsContext, size: CGSize, plotFrame: CGRect, slots: [TrendChartSlot], xDomain: ClosedRange<Date>, yDomain: ClosedRange<Double>) {
        drawRegularSessionHighlight(context: &context, plotFrame: plotFrame, slots: slots, xDomain: xDomain)
        drawChartGrid(context: &context, plotFrame: plotFrame, slots: slots, xDomain: xDomain, yDomain: yDomain)

        if effectiveChartStyle == .line {
            drawLineChart(context: &context, plotFrame: plotFrame, slots: slots, xDomain: xDomain, yDomain: yDomain)
        } else {
            drawCandleChart(context: &context, plotFrame: plotFrame, slots: slots, xDomain: xDomain, yDomain: yDomain)
        }

        drawCostLine(context: &context, plotFrame: plotFrame, xDomain: xDomain, yDomain: yDomain)
    }

    private func drawRegularSessionHighlight(context: inout GraphicsContext, plotFrame: CGRect, slots: [TrendChartSlot], xDomain: ClosedRange<Date>) {
        guard highlightsRegularSession, supportsRegularSessionHighlight, !slots.isEmpty else { return }
        let halfSlotDuration = max(displaySlotDuration / 2, 0.5)
        var runStart: Int?

        for index in 0...slots.count {
            let isRegular = index < slots.count && highlightedMarket.contains(slots[index].start)
            if isRegular {
                if runStart == nil { runStart = index }
                continue
            }
            guard let startIndex = runStart else { continue }
            let endIndex = index - 1
            let startDate = slots[startIndex].displayStart.addingTimeInterval(-halfSlotDuration)
            let endDate = slots[endIndex].displayStart.addingTimeInterval(halfSlotDuration)
            let minX = max(plotFrame.minX, xPosition(for: startDate, plotFrame: plotFrame, xDomain: xDomain))
            let maxX = min(plotFrame.maxX, xPosition(for: endDate, plotFrame: plotFrame, xDomain: xDomain))
            if maxX > minX {
                let rect = CGRect(x: minX, y: plotFrame.minY, width: maxX - minX, height: plotFrame.height)
                context.fill(Path(rect), with: .color(Color(red: 1.0, green: 0.84, blue: 0.34).opacity(0.075)))
            }
            runStart = nil
        }
    }

    private func drawChartGrid(context: inout GraphicsContext, plotFrame: CGRect, slots: [TrendChartSlot], xDomain: ClosedRange<Date>, yDomain: ClosedRange<Double>) {
        for value in yAxisTickValues(in: yDomain) {
            let y = yPosition(for: value, plotFrame: plotFrame, yDomain: yDomain)
            var line = Path()
            line.move(to: CGPoint(x: plotFrame.minX, y: y))
            line.addLine(to: CGPoint(x: plotFrame.maxX, y: y))
            context.stroke(line, with: .color(.white.opacity(0.08)), style: StrokeStyle(lineWidth: 0.6))
            context.draw(
                Text(axisLabel(value))
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.primary.opacity(0.66)),
                at: CGPoint(x: plotFrame.minX - 6, y: y),
                anchor: .trailing
            )
        }

        let firstSlotStart = slots.first?.displayStart
        for date in xAxisTickValues(for: slots) {
            let x = xPosition(for: date, plotFrame: plotFrame, xDomain: xDomain)
            var line = Path()
            line.move(to: CGPoint(x: x, y: plotFrame.minY))
            line.addLine(to: CGPoint(x: x, y: plotFrame.maxY))
            context.stroke(line, with: .color(.white.opacity(0.06)), style: StrokeStyle(lineWidth: 0.6))
            context.draw(
                Text(xAxisLabel(for: date, first: firstSlotStart))
                    .font(.caption2)
                    .foregroundStyle(Color.primary.opacity(0.72)),
                at: CGPoint(x: min(max(x, plotFrame.minX + 20), plotFrame.maxX - 20), y: plotFrame.maxY + 15),
                anchor: .center
            )
        }
    }

    private func drawLineChart(context: inout GraphicsContext, plotFrame: CGRect, slots: [TrendChartSlot], xDomain: ClosedRange<Date>, yDomain: ClosedRange<Double>) {
        let filledSlots = slots.filter { $0.candle != nil }
        guard let first = filledSlots.first,
              let firstCandle = first.candle else { return }
        let peakID = renderSnapshot.peak?.id
        let valleyID = renderSnapshot.valley?.id
        let latestID = renderSnapshot.latest?.id

        var livePath = Path()
        var previousSlot = first
        var previousPoint = chartPoint(x: first.displayStart, y: converted(firstCandle.close), plotFrame: plotFrame, xDomain: xDomain, yDomain: yDomain)
        livePath.move(to: previousPoint)

        for slot in filledSlots.dropFirst() {
            guard let candle = slot.candle else { continue }
            let point = chartPoint(x: slot.displayStart, y: converted(candle.close), plotFrame: plotFrame, xDomain: xDomain, yDomain: yDomain)
            if hasBlankSlots(between: previousSlot, and: slot) {
                context.stroke(livePath, with: .color(.cyan), style: StrokeStyle(lineWidth: 3.1, lineCap: .round, lineJoin: .round))

                var gapPath = Path()
                gapPath.move(to: previousPoint)
                gapPath.addLine(to: point)
                context.stroke(gapPath, with: .color(.white.opacity(0.34)), style: StrokeStyle(lineWidth: 2.1, lineCap: .round, lineJoin: .round, dash: [5, 6]))

                livePath = Path()
                livePath.move(to: point)
            } else {
                livePath.addLine(to: point)
            }
            previousSlot = slot
            previousPoint = point
        }
        context.stroke(livePath, with: .color(.cyan), style: StrokeStyle(lineWidth: 3.1, lineCap: .round, lineJoin: .round))

        if let latest = filledSlots.last,
           let latestCandle = latest.candle {
            let point = chartPoint(x: latest.displayStart, y: converted(latestCandle.close), plotFrame: plotFrame, xDomain: xDomain, yDomain: yDomain)
            context.fill(Path(ellipseIn: CGRect(x: point.x - 3.5, y: point.y - 3.5, width: 7, height: 7)), with: .color(.cyan.opacity(0.88)))
        }

        for slot in filledSlots {
            guard let candle = slot.candle,
                  candle.id == peakID || candle.id == valleyID || candle.id == latestID else { continue }
            let point = chartPoint(x: slot.displayStart, y: converted(candle.close), plotFrame: plotFrame, xDomain: xDomain, yDomain: yDomain)
            let radius = max(3, sqrt(pointSymbolSize(candle, peakID: peakID, valleyID: valleyID)) / 2.2)
            context.fill(Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)), with: .color(pointTint(candle, peakID: peakID, valleyID: valleyID)))
        }
    }

    private func drawCandleChart(context: inout GraphicsContext, plotFrame: CGRect, slots: [TrendChartSlot], xDomain: ClosedRange<Date>, yDomain: ClosedRange<Double>) {
        let width = candlePixelWidth(plotFrame: plotFrame, slotCount: slots.count)
        drawMissingDataConnectors(context: &context, plotFrame: plotFrame, slots: slots, xDomain: xDomain, yDomain: yDomain)
        for slot in slots {
            guard let candle = slot.candle else { continue }
            let x = xPosition(for: slot.displayStart, plotFrame: plotFrame, xDomain: xDomain)
            let highY = yPosition(for: converted(candle.high), plotFrame: plotFrame, yDomain: yDomain)
            let lowY = yPosition(for: converted(candle.low), plotFrame: plotFrame, yDomain: yDomain)
            let openY = yPosition(for: converted(candle.open), plotFrame: plotFrame, yDomain: yDomain)
            let closeY = yPosition(for: converted(candle.close), plotFrame: plotFrame, yDomain: yDomain)
            let tint = candleTint(candle)

            var wick = Path()
            wick.move(to: CGPoint(x: x, y: highY))
            wick.addLine(to: CGPoint(x: x, y: lowY))
            context.stroke(wick, with: .color(tint.opacity(0.9)), style: StrokeStyle(lineWidth: 1.35, lineCap: .round))

            let top = min(openY, closeY)
            let height = max(abs(closeY - openY), 2)
            let rect = CGRect(x: x - width / 2, y: top - (height == 2 ? 1 : 0), width: width, height: height)
            context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(tint.opacity(0.82)))
        }
    }

    private func drawMissingDataConnectors(context: inout GraphicsContext, plotFrame: CGRect, slots: [TrendChartSlot], xDomain: ClosedRange<Date>, yDomain: ClosedRange<Double>) {
        guard slots.count > 1 else { return }
        var previousFilledSlot: TrendChartSlot?
        for current in slots {
            guard let currentCandle = current.candle else { continue }
            defer { previousFilledSlot = current }
            guard let previous = previousFilledSlot,
                  let previousCandle = previous.candle,
                  hasBlankSlots(between: previous, and: current) else { continue }

            var path = Path()
            path.move(to: chartPoint(x: previous.displayStart, y: converted(previousCandle.close), plotFrame: plotFrame, xDomain: xDomain, yDomain: yDomain))
            path.addLine(to: chartPoint(x: current.displayStart, y: converted(currentCandle.open), plotFrame: plotFrame, xDomain: xDomain, yDomain: yDomain))
            context.stroke(path, with: .color(.white.opacity(0.3)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round, dash: [4, 6]))
        }
    }

    private func drawCostLine(context: inout GraphicsContext, plotFrame: CGRect, xDomain: ClosedRange<Date>, yDomain: ClosedRange<Double>) {
        let cost = converted(viewModel.totalCost)
        guard cost >= yDomain.lowerBound, cost <= yDomain.upperBound else { return }
        let y = yPosition(for: cost, plotFrame: plotFrame, yDomain: yDomain)
        var line = Path()
        line.move(to: CGPoint(x: plotFrame.minX, y: y))
        line.addLine(to: CGPoint(x: plotFrame.maxX, y: y))
        context.stroke(line, with: .color(Color.blue.opacity(0.72)), style: StrokeStyle(lineWidth: 0.8, lineCap: .round, dash: [3, 4]))
    }

    private func plotFrame(in size: CGSize) -> CGRect {
        let leading: CGFloat = 56
        let trailing: CGFloat = 10
        let top: CGFloat = 9
        let bottom: CGFloat = 28
        return CGRect(
            x: leading,
            y: top,
            width: max(1, size.width - leading - trailing),
            height: max(1, size.height - top - bottom)
        )
    }

    private func chartPoint(x date: Date, y value: Double, plotFrame: CGRect, xDomain: ClosedRange<Date>, yDomain: ClosedRange<Double>) -> CGPoint {
        CGPoint(
            x: xPosition(for: date, plotFrame: plotFrame, xDomain: xDomain),
            y: yPosition(for: value, plotFrame: plotFrame, yDomain: yDomain)
        )
    }

    private func xPosition(for date: Date, plotFrame: CGRect, xDomain: ClosedRange<Date>) -> CGFloat {
        let span = max(xDomain.upperBound.timeIntervalSince(xDomain.lowerBound), 1)
        let ratio = date.timeIntervalSince(xDomain.lowerBound) / span
        return plotFrame.minX + CGFloat(ratio) * plotFrame.width
    }

    private func yPosition(for value: Double, plotFrame: CGRect, yDomain: ClosedRange<Double>) -> CGFloat {
        let span = max(yDomain.upperBound - yDomain.lowerBound, 0.0001)
        let ratio = (value - yDomain.lowerBound) / span
        return plotFrame.maxY - CGFloat(ratio) * plotFrame.height
    }

    private func yAxisTickValues(in yDomain: ClosedRange<Double>) -> [Double] {
        let span = yDomain.upperBound - yDomain.lowerBound
        guard span > 0 else { return [yDomain.lowerBound] }
        return (0...4).map { yDomain.lowerBound + span * Double($0) / 4 }
    }

    private func converted(_ value: Double) -> Double {
        switch viewModel.currency {
        case .usd:
            return value
        case .cny:
            return value * viewModel.usdCnyRate
        case .hkd:
            return value * viewModel.currentUsdHkdRate
        }
    }

    private func axisLabel(_ value: Double) -> String {
        let sign = value < 0 ? "-" : ""
        let amount = abs(value)
        let unitValue: Double
        let suffix: String
        if amount >= 100_000_000 {
            unitValue = amount / 100_000_000
            suffix = "亿"
        } else if amount >= 10_000 {
            unitValue = amount / 10_000
            suffix = "万"
        } else {
            unitValue = amount
            suffix = ""
        }
        let precision = unitValue >= 100 || suffix.isEmpty ? 0 : 1
        let number = unitValue.formatted(.number.precision(.fractionLength(0...precision)))
        return sign + viewModel.currency.symbol + number + suffix
    }

    private var yDomain: ClosedRange<Double> {
        guard let metrics = yDomainMetrics else {
            return 0...1
        }
        let offset = clampedYAxisOffset(yAxisOffset, metrics: metrics)
        let center = metrics.center + offset
        return (center - metrics.halfSpan)...(center + metrics.halfSpan)
    }

    private var yDomainMetrics: (center: Double, halfSpan: Double, minBound: Double, maxBound: Double)? {
        var minValue = Double.greatestFiniteMagnitude
        var maxValue = -Double.greatestFiniteMagnitude
        for candle in chartCandles {
            let high = converted(candle.high)
            let low = converted(candle.low)
            let open = converted(candle.open)
            let close = converted(candle.close)
            minValue = min(minValue, high, low, open, close)
            maxValue = max(maxValue, high, low, open, close)
        }
        if combinesCostLine {
            let cost = converted(viewModel.totalCost)
            minValue = min(minValue, cost)
            maxValue = max(maxValue, cost)
        }
        guard minValue.isFinite, maxValue.isFinite else {
            return nil
        }

        let range = maxValue - minValue
        let padding = range == 0 ? max(abs(maxValue) * 0.00001, 0.01) : max(range * 0.22, 0.01)
        let lower = minValue - padding
        let upper = maxValue + padding
        let center = (lower + upper) / 2
        let halfSpan = max((upper - lower) / (2 * yAxisZoom), 0.0001)
        let cost = converted(viewModel.totalCost)
        return (
            center: center,
            halfSpan: halfSpan,
            minBound: min(minValue, cost),
            maxBound: max(maxValue, cost)
        )
    }

    private var xDomain: ClosedRange<Date> {
        guard let first = chartSlots.first?.displayStart else {
            let now = Date()
            return now.addingTimeInterval(-60)...now
        }
        let last = chartSlots.last?.displayStart ?? first
        let padding = max(displaySlotDuration * 0.62, 1)
        return first.addingTimeInterval(-padding)...last.addingTimeInterval(padding)
    }

    private func xAxisTickValues(for slots: [TrendChartSlot]) -> [Date] {
        guard let first = slots.first?.displayStart else { return [] }
        let last = slots.last?.displayStart ?? first
        let middle = first.addingTimeInterval(last.timeIntervalSince(first) / 2)
        return uniqueTickValues([first, middle, last])
    }

    private var clampedDisplayEndIndex: Int {
        min(max(displayEndIndex ?? cachedCandles.count, 1), cachedCandles.count)
    }

    private var isShowingLatestWindow: Bool {
        clampedDisplayEndIndex >= cachedCandles.count
    }

    private var isChartViewportAdjusted: Bool {
        !isShowingLatestWindow || abs(yAxisZoom - 1) > 0.001 || abs(yAxisOffset) > 0.000001
    }

    private var chartSubtitle: String {
        let sessionScope = viewModel.assetTrendSessionScope.title
        let windowScope = interval.chartWindowSubtitle
        if isMarketClosedNow {
            return "\(interval.subtitle) · \(windowScope) · \(viewModel.assetTrendSessionScope.closedTitle)，显示最近有效采样"
        }
        switch interval {
        case .fiveSeconds, .oneMinute, .fiveMinutes:
            return "\(interval.subtitle) · \(windowScope) · \(sessionScope)"
        default:
            return "\(interval.subtitle) · \(windowScope) · \(sessionScope)"
        }
    }

    private var isMarketClosedNow: Bool {
        !viewModel.assetTrendSessionScope.contains(Date())
    }

    private func chartStyle(for interval: AssetTrendInterval) -> AssetTrendChartStyle {
        interval == .fiveSeconds ? .line : chartStyles[interval, default: .candle]
    }

    private func updateChartStyle(_ style: AssetTrendChartStyle, for interval: AssetTrendInterval) {
        guard interval != .fiveSeconds else { return }
        chartStyles[interval] = style
        selectedSlotID = nil
        rebuildRenderSnapshot()
    }

    private var candleDuration: TimeInterval {
        renderSnapshot.candleDuration
    }

    private var selectedSlot: TrendChartSlot? {
        guard let selectedSlotID else { return nil }
        return chartSlots.first { $0.id == selectedSlotID }
    }

    private var peakCandle: AssetTrendCandle? {
        renderSnapshot.peak
    }

    private var valleyCandle: AssetTrendCandle? {
        renderSnapshot.valley
    }

    private var visiblePeriodChangePct: Double? {
        guard let first = chartCandles.first,
              let last = chartCandles.last,
              first.open.isFinite,
              last.close.isFinite,
              abs(first.open) > 0.000001 else { return nil }
        return (last.close - first.open) / abs(first.open) * 100
    }

    private var maximumCandlePixelWidth: CGFloat {
        switch interval {
        case .fiveSeconds: return 2
        case .oneMinute: return 7
        case .fiveMinutes: return 8
        case .thirtyMinutes: return 8
        case .oneHour: return 8
        case .fullDay, .fiveDays: return 7
        case .day, .week, .month: return 9
        }
    }

    private func candlePixelWidth(plotFrame: CGRect, slotCount: Int) -> CGFloat {
        let slotSpacing = slotCount > 1 ? plotFrame.width / CGFloat(slotCount - 1) : plotFrame.width
        return max(1.6, min(maximumCandlePixelWidth, slotSpacing * 0.64))
    }

    private var displaySlotDuration: TimeInterval {
        interval.chartSlotDisplayDuration
    }

    private var readableDisplayLimit: Int {
        visibleSlotCount
    }

    private var xAxisFormat: Date.FormatStyle {
        switch interval {
        case .day, .week, .month, .fiveDays:
            return .dateTime.month().day()
        default:
            return .dateTime.hour().minute()
        }
    }

    private func xAxisRightBound(from first: Date) -> Date {
        let window = max(displaySlotDuration * Double(max(visibleSlotCount - 1, 1)), displaySlotDuration)
        return first.addingTimeInterval(window)
    }

    private func uniqueTickValues(_ values: [Date]) -> [Date] {
        var result: [Date] = []
        for value in values {
            if !result.contains(where: { abs($0.timeIntervalSince(value)) < 1 }) {
                result.append(value)
            }
        }
        return result
    }

    private func xAxisLabel(for date: Date, first: Date?) -> String {
        guard let first else {
            return date.formatted(xAxisFormat)
        }
        let right = xAxisRightBound(from: first)
        let effectiveLeft: Date
        let effectiveRight: Date
        let labelDate: Date
        effectiveLeft = first
        effectiveRight = right
        labelDate = nearestSlot(toDisplayDate: date)?.start ?? date
        let label = labelDate.formatted(xAxisFormat)
        if abs(date.timeIntervalSince(effectiveLeft)) < 1 {
            return "起 \(label)"
        }
        if abs(date.timeIntervalSince(effectiveRight)) < 1 {
            return "止 \(label)"
        }
        return label
    }

    private func candleTint(_ candle: AssetTrendCandle) -> Color {
        movementColor(candle.close - candle.open, scheme: viewModel.marketColorScheme)
    }

    private func pointTint(_ candle: AssetTrendCandle, peakID: Date?, valleyID: Date?) -> Color {
        if candle.id == peakID { return movementColor(1, scheme: viewModel.marketColorScheme) }
        if candle.id == valleyID { return movementColor(-1, scheme: viewModel.marketColorScheme) }
        return .cyan
    }

    private func pointSymbolSize(_ candle: AssetTrendCandle, peakID: Date?, valleyID: Date?) -> CGFloat {
        candle.id == peakID || candle.id == valleyID ? 74 : 28
    }

    private func clampedYAxisZoom(_ value: Double) -> Double {
        min(80, max(0.35, value))
    }

    private func updateYAxisZoom(_ value: Double, minimumRelativeChange: Double) {
        let next = clampedYAxisZoom(value)
        guard minimumRelativeChange == 0 || abs(next / yAxisZoom - 1) >= minimumRelativeChange else { return }
        yAxisZoom = next
        yAxisOffset = clampedYAxisOffset(yAxisOffset)
    }

    private func panVisibleWindow(toTranslation translationWidth: CGFloat) {
        guard !cachedCandles.isEmpty else { return }
        let baseEnd = panGestureBaseEndIndex ?? clampedDisplayEndIndex
        panGestureBaseEndIndex = baseEnd
        setVisibleWindowEnd(baseEnd + Int((-translationWidth / 28).rounded()))
    }

    private func setVisibleWindowEnd(_ proposedEnd: Int) {
        let minimumEnd = min(readableDisplayLimit, cachedCandles.count)
        let nextEnd = min(max(proposedEnd, minimumEnd), cachedCandles.count)
        guard nextEnd != clampedDisplayEndIndex else { return }
        showChartScaleLoadingOverlay(autoHideAfter: 220_000_000)
        displayEndIndex = nextEnd
        selectedSlotID = nil
        rebuildRenderSnapshot()
    }

    private func resetChartViewport() {
        displayEndIndex = nil
        selectedSlotID = nil
        yAxisZoom = 1
        gestureStartYAxisZoom = 1
        resetYAxisWindow()
        rebuildRenderSnapshot()
    }

    private func finishPanGesture() {
        panGestureBaseEndIndex = nil
        panGestureBaseYAxisOffset = nil
    }

    private func panYAxisWindow(toTranslation translationHeight: CGFloat) {
        guard let metrics = yDomainMetrics else { return }
        let baseOffset = panGestureBaseYAxisOffset ?? yAxisOffset
        panGestureBaseYAxisOffset = baseOffset
        let visibleSpan = metrics.halfSpan * 2
        let nextOffset = baseOffset + Double(translationHeight / 180) * visibleSpan
        yAxisOffset = clampedYAxisOffset(nextOffset, metrics: metrics)
    }

    private func clampedYAxisOffset(_ proposedOffset: Double) -> Double {
        guard let metrics = yDomainMetrics else { return 0 }
        return clampedYAxisOffset(proposedOffset, metrics: metrics)
    }

    private func clampedYAxisOffset(_ proposedOffset: Double, metrics: (center: Double, halfSpan: Double, minBound: Double, maxBound: Double)) -> Double {
        let minOffset = metrics.minBound - metrics.center - metrics.halfSpan * 0.55
        let maxOffset = metrics.maxBound - metrics.center + metrics.halfSpan * 0.55
        guard minOffset <= maxOffset else { return 0 }
        return min(max(proposedOffset, minOffset), maxOffset)
    }

	    private func resetYAxisWindow() {
	        yAxisOffset = 0
	        panGestureBaseYAxisOffset = nil
	    }

    private func markChartInteractionActive(settleAfter nanoseconds: UInt64 = 520_000_000) {
        if !isChartInteractionActive {
            isChartInteractionActive = true
        }
        scheduleChartInteractionSettle(after: nanoseconds)
    }

    private func scheduleChartInteractionSettle(after nanoseconds: UInt64) {
        interactionSettleTask?.cancel()
        interactionSettleTask = Task {
            do {
                try await Task.sleep(nanoseconds: nanoseconds)
            } catch {
                return
            }
            await MainActor.run {
                finishChartInteraction()
            }
        }
    }

    private func finishChartInteraction() {
        interactionSettleTask = nil
        guard isChartInteractionActive else { return }
        isChartInteractionActive = false
        flushDeferredChartRefresh()
    }

    private func flushDeferredChartRefresh() {
        guard deferredChartRefresh else { return }
        deferredChartRefresh = false
        if !applyCachedCandlesForCurrentInterval() {
            prebuildCandleCaches(applyCurrentWhenDone: true)
        }
    }

    @discardableResult
    private func applyCachedCandlesRespectingInteraction() -> Bool {
        if isChartInteractionActive {
            deferredChartRefresh = true
            finishChartScaleLoadingSoon()
            return true
        } else {
            return applyCachedCandlesForCurrentInterval()
        }
    }

    private func updateHoverSelection(location: CGPoint, plotFrame: CGRect, xDomain: ClosedRange<Date>) {
        guard plotFrame.contains(location) else {
            selectedSlotID = nil
            return
        }
        let ratio = min(max((location.x - plotFrame.minX) / max(plotFrame.width, 1), 0), 1)
        let hoveredDate = xDomain.lowerBound.addingTimeInterval(xDomain.upperBound.timeIntervalSince(xDomain.lowerBound) * Double(ratio))
        guard let nearest = chartSlots.filter({ $0.candle != nil }).min(by: {
            abs($0.displayStart.timeIntervalSince(hoveredDate)) < abs($1.displayStart.timeIntervalSince(hoveredDate))
        }) else {
            selectedSlotID = nil
            return
        }
        selectedSlotID = nearest.id
        selectedTooltipX = min(max(location.x + 12, 8), max(8, plotFrame.maxX - 188))
    }

    private func rebuildRenderSnapshot() {
        guard !cachedCandles.isEmpty else {
            renderSnapshot = .empty
            return
        }
        let end = clampedDisplayEndIndex
        guard end > 0, cachedCandles.indices.contains(end - 1) else {
            renderSnapshot = .empty
            return
        }

        let sourceCandles = cachedCandles
        let visibleCandlesForSlots = interval.chartWindowCandles(
            from: sourceCandles, endingAt: end, slotCount: visibleSlotCount,
            sessionScope: viewModel.assetTrendSessionScope
        )
        guard let anchorCandle = visibleCandlesForSlots.last,
              let firstVisibleCandle = visibleCandlesForSlots.first else {
            renderSnapshot = .empty
            return
        }
        let slotStarts = interval.usesSessionWindow ? visibleCandlesForSlots.map(\.start) : interval.chartSlotStarts(
            from: firstVisibleCandle.start,
            endingAt: anchorCandle.start,
            count: visibleSlotCount,
            sessionScope: viewModel.assetTrendSessionScope
        )
        let displayDuration = displaySlotDuration
        let candleLookupSource: [AssetTrendCandle]
        switch interval {
        case .day, .week, .month, .fullDay, .fiveDays:
            candleLookupSource = visibleCandlesForSlots
        case .fiveSeconds, .oneMinute, .fiveMinutes, .thirtyMinutes, .oneHour:
            candleLookupSource = visibleIntradayCandles(from: sourceCandles, slotStarts: slotStarts, endingAt: end)
        }
        let candlesByStart = Dictionary(candleLookupSource.map { ($0.start, $0) }, uniquingKeysWith: { _, latest in latest })
        let displayAnchor = slotStarts.first ?? anchorCandle.start
        let slots = slotStarts.enumerated().map { offset, start in
            TrendChartSlot(
                index: offset,
                start: start,
                candle: candlesByStart[start],
                displayStart: displayAnchor.addingTimeInterval(displayDuration * Double(offset))
            )
        }
        let visibleCandles = slots.compactMap(\.candle)
        guard !visibleCandles.isEmpty else {
            renderSnapshot = .empty
            return
        }

        var peak = visibleCandles.first
        var valley = visibleCandles.first
        for candle in visibleCandles {
            if let currentPeak = peak, candle.high > currentPeak.high {
                peak = candle
            }
            if let currentValley = valley, candle.low < currentValley.low {
                valley = candle
            }
        }

        renderSnapshot = TrendRenderSnapshot(
            candles: visibleCandles,
            slots: slots,
            peak: peak,
            valley: valley,
            latest: visibleCandles.last,
            candleDuration: displayDuration
        )
    }

    private func visibleIntradayCandles(from sourceCandles: [AssetTrendCandle], slotStarts: [Date], endingAt end: Int) -> [AssetTrendCandle] {
        guard let lowerBound = slotStarts.first,
              let upperBound = slotStarts.last,
              end > 0 else {
            return []
        }
        let startIndex = firstCandleIndex(endingAfter: lowerBound, upperBound: end)
        return sourceCandles[startIndex..<end].filter { candle in
            candle.start >= lowerBound && candle.start <= upperBound
        }
    }

    private func hasBlankSlots(between previous: TrendChartSlot, and current: TrendChartSlot) -> Bool {
        current.index - previous.index > 1
    }

    private func nearestSlot(toDisplayDate date: Date) -> TrendChartSlot? {
        chartSlots.min {
            abs($0.displayStart.timeIntervalSince(date)) < abs($1.displayStart.timeIntervalSince(date))
        }
    }

    private func firstCandleIndex(endingAfter lowerBound: Date, upperBound: Int) -> Int {
        var low = 0
        var high = upperBound
        while low < high {
            let mid = (low + high) / 2
            if cachedCandles[mid].end <= lowerBound {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }

    private func switchTrendIntervalWithCachedPreview() {
        deferredChartRefresh = false
        showChartScaleLoadingOverlay(autoHideAfter: chartScaleLoadingFallbackNanoseconds)
        if applyCachedCandlesForCurrentInterval() || catchUpAndApplyCachedCandlesForCurrentInterval() {
            return
        }

        let hasPreview = applyMostRecentCachedCandlesForCurrentInterval()
        guard !viewModel.assetTrend.isEmpty else {
            finishChartScaleLoadingSoon()
            return
        }

        if !hasPreview {
            if !scheduleLivePreviewCandlesFromRecentSamples(), cachedCandles.isEmpty {
                clearChartForAsyncRebuild()
            }
        }
        prebuildCandleCaches(applyCurrentWhenDone: true)
    }

    private func showChartScaleLoadingOverlay(autoHideAfter nanoseconds: UInt64?) {
        chartScaleLoadingTask?.cancel()
        chartScaleLoadingTask = nil
        if !isChartScaleLoading {
            isChartScaleLoading = true
        }
        if let nanoseconds {
            finishChartScaleLoadingSoon(after: nanoseconds)
        }
    }

    private func finishChartScaleLoadingSoon(after nanoseconds: UInt64 = 180_000_000) {
        guard isChartScaleLoading else { return }
        chartScaleLoadingTask?.cancel()
        chartScaleLoadingTask = Task {
            do {
                try await Task.sleep(nanoseconds: nanoseconds)
            } catch {
                return
            }
            await MainActor.run {
                isChartScaleLoading = false
                chartScaleLoadingTask = nil
            }
        }
    }

    private func hideChartScaleLoading() {
        chartScaleLoadingTask?.cancel()
        chartScaleLoadingTask = nil
        isChartScaleLoading = false
    }

    private func clearChartForAsyncRebuild() {
        cachedCandles = []
        renderSnapshot = .empty
        selectedSlotID = nil
        displayEndIndex = nil
    }

    private func scheduleTrendDataRefresh() {
        selectedSlotID = nil
        trendDataRefreshTask?.cancel()
        trendDataRefreshTask = Task {
            do {
                try await Task.sleep(nanoseconds: trendDataRefreshDebounceNanoseconds)
            } catch {
                return
            }
            await MainActor.run {
                trendDataRefreshTask = nil
                rebuildCandles()
            }
        }
    }

    private func rebuildCandles(force: Bool = false) {
        let includeExtendedHours = viewModel.assetTrendIncludesExtendedHours
        let latestTimestamp = viewModel.assetTrend.last?.timestamp
        let sampleCount = viewModel.assetTrend.count

        if force {
            guard viewModel.assetTrend.last != nil else {
                cachedCandles = []
                renderSnapshot = .empty
                candleCache = [:]
                candleCacheLatestTimestamp = nil
                candleCacheSampleCount = 0
                candleCacheIncludesExtendedHours = includeExtendedHours
                lastBackgroundCandleBuildSampleCount = 0
                cancelLivePreviewBuild()
                hideChartScaleLoading()
                return
            }
            if applyCachedCandlesForCurrentInterval() || catchUpAndApplyCachedCandlesForCurrentInterval() {
                finishChartScaleLoadingSoon()
                return
            }
            showChartScaleLoadingOverlay(autoHideAfter: chartScaleLoadingFallbackNanoseconds)
            if !applyMostRecentCachedCandlesForCurrentInterval() {
                if !scheduleLivePreviewCandlesFromRecentSamples(), cachedCandles.isEmpty {
                    clearChartForAsyncRebuild()
                }
            }
            prebuildCandleCaches(applyCurrentWhenDone: true)
            return
        }

        guard viewModel.assetTrend.last != nil else {
            cachedCandles = []
            renderSnapshot = .empty
            candleCache = [:]
            candleCacheLatestTimestamp = nil
            candleCacheSampleCount = 0
            candleCacheIncludesExtendedHours = includeExtendedHours
            candleBuildTask?.cancel()
            pendingCandleBuildLatestTimestamp = nil
            pendingCandleBuildSampleCount = -1
            pendingCandleBuildIncludesExtendedHours = nil
            pendingCandleBuildShouldApply = false
            lastBackgroundCandleBuildSampleCount = 0
            lastBuiltTrendTimestamp = nil
            lastBuiltInterval = interval
            lastBuiltIncludesExtendedHours = includeExtendedHours
            cancelLivePreviewBuild()
            hideChartScaleLoading()
            return
        }

	        if appendPendingSamplesToCandleCaches(includeExtendedHours: includeExtendedHours, sampleCount: sampleCount) {
	            if !applyCachedCandlesRespectingInteraction() {
	                finishChartScaleLoadingSoon()
	            }
	            return
	        }

	        if !isChartInteractionActive,
	           !force,
	           lastBuiltInterval == interval,
	           lastBuiltIncludesExtendedHours == includeExtendedHours,
	           lastBuiltTrendTimestamp != nil,
           latestTimestamp != lastBuiltTrendTimestamp,
           let latestSample = viewModel.assetTrend.last,
           appendLatestCandle(from: latestSample, includeExtendedHours: includeExtendedHours) {
            lastBuiltTrendTimestamp = latestSample.timestamp
            if shouldRefreshBackgroundCandleCache(sampleCount: sampleCount) {
                prebuildCandleCaches(applyCurrentWhenDone: false)
            }
	            return
	        }

	        if isChartInteractionActive {
	            deferredChartRefresh = true
	        }
	        prebuildCandleCaches(applyCurrentWhenDone: true)
	    }

    @discardableResult
    private func applyCachedCandlesForCurrentInterval() -> Bool {
        let includeExtendedHours = viewModel.assetTrendIncludesExtendedHours
        if !isLocalCandleCacheCurrent(includeExtendedHours: includeExtendedHours) {
            restoreSharedCandleCacheIfAvailable(includeExtendedHours: includeExtendedHours)
        }
        guard candleCacheIncludesExtendedHours == includeExtendedHours,
              candleCacheLatestTimestamp == viewModel.assetTrend.last?.timestamp,
              candleCacheSampleCount == viewModel.assetTrend.count,
              let candles = candleCache[interval] else {
            return false
        }
        let wasFollowingLatest = displayEndIndex == nil || displayEndIndex == cachedCandles.count
        cachedCandles = candles
        lastBuiltTrendTimestamp = viewModel.assetTrend.last?.timestamp
        lastBuiltInterval = interval
        lastBuiltIncludesExtendedHours = includeExtendedHours
        if wasFollowingLatest || cachedCandles.isEmpty {
            displayEndIndex = nil
        } else if let displayEndIndex {
            self.displayEndIndex = min(max(displayEndIndex, min(readableDisplayLimit, cachedCandles.count)), cachedCandles.count)
        }
        rebuildRenderSnapshot()
        finishChartScaleLoadingSoon()
        return true
    }

    @discardableResult
    private func catchUpAndApplyCachedCandlesForCurrentInterval() -> Bool {
        let includeExtendedHours = viewModel.assetTrendIncludesExtendedHours
        if candleCacheIncludesExtendedHours != includeExtendedHours ||
            candleCache.isEmpty ||
            candleCacheSampleCount > viewModel.assetTrend.count {
            restoreCatchUpableSharedCandleCacheIfAvailable(includeExtendedHours: includeExtendedHours)
        }
        guard appendPendingSamplesToCandleCaches(
            includeExtendedHours: includeExtendedHours,
            sampleCount: viewModel.assetTrend.count
        ) else {
            return false
        }
        return applyCachedCandlesForCurrentInterval()
    }

    private func isLocalCandleCacheCurrent(includeExtendedHours: Bool) -> Bool {
        candleCacheIncludesExtendedHours == includeExtendedHours &&
        candleCacheLatestTimestamp == viewModel.assetTrend.last?.timestamp &&
        candleCacheSampleCount == viewModel.assetTrend.count
    }

    private func restoreSharedCandleCacheIfAvailable(includeExtendedHours: Bool) {
        guard let payload = TrendCandleCacheStore.shared.payload(
            includeExtendedHours: includeExtendedHours,
            latestTimestamp: viewModel.assetTrend.last?.timestamp,
            sampleCount: viewModel.assetTrend.count
        ) else { return }
        candleCache = payload.candlesByInterval
        candleCacheLatestTimestamp = payload.latestTimestamp
        candleCacheSampleCount = payload.sampleCount
        candleCacheIncludesExtendedHours = payload.includeExtendedHours
    }

    @discardableResult
    private func restoreCatchUpableSharedCandleCacheIfAvailable(includeExtendedHours: Bool) -> Bool {
        let currentSampleCount = viewModel.assetTrend.count
        guard let payload = TrendCandleCacheStore.shared.mostRecentPayload(includeExtendedHours: includeExtendedHours),
              payload.sampleCount > 0,
              payload.sampleCount <= currentSampleCount,
              !payload.candlesByInterval.isEmpty else {
            return false
        }

        if let payloadLatestTimestamp = payload.latestTimestamp {
            guard let currentLatestTimestamp = viewModel.assetTrend.last?.timestamp,
                  payloadLatestTimestamp <= currentLatestTimestamp,
                  viewModel.assetTrend.lastIndex(where: { $0.timestamp <= payloadLatestTimestamp }) != nil else {
                return false
            }
        } else if viewModel.assetTrend.last != nil {
            return false
        }

        if candleCacheIncludesExtendedHours == includeExtendedHours,
           !candleCache.isEmpty,
           candleCacheSampleCount >= payload.sampleCount {
            return false
        }

        candleCache = payload.candlesByInterval
        candleCacheLatestTimestamp = payload.latestTimestamp
        candleCacheSampleCount = payload.sampleCount
        candleCacheIncludesExtendedHours = payload.includeExtendedHours
        lastBackgroundCandleBuildSampleCount = max(lastBackgroundCandleBuildSampleCount, payload.sampleCount)
        return true
    }

    @discardableResult
    private func applyMostRecentCachedCandlesForCurrentInterval() -> Bool {
        let includeExtendedHours = viewModel.assetTrendIncludesExtendedHours
        guard let payload = TrendCandleCacheStore.shared.mostRecentPayload(includeExtendedHours: includeExtendedHours),
              let candles = payload.candlesByInterval[interval],
              !candles.isEmpty else {
            return false
        }

        let wasFollowingLatest = displayEndIndex == nil || displayEndIndex == cachedCandles.count
        candleCache = payload.candlesByInterval
        candleCacheLatestTimestamp = payload.latestTimestamp
        candleCacheSampleCount = payload.sampleCount
        candleCacheIncludesExtendedHours = payload.includeExtendedHours
        cachedCandles = candles
        lastBuiltTrendTimestamp = payload.latestTimestamp
        lastBuiltInterval = interval
        lastBuiltIncludesExtendedHours = includeExtendedHours
        if wasFollowingLatest {
            displayEndIndex = nil
        } else if let displayEndIndex {
            self.displayEndIndex = min(max(displayEndIndex, min(readableDisplayLimit, cachedCandles.count)), cachedCandles.count)
        }
        rebuildRenderSnapshot()
        finishChartScaleLoadingSoon()
        return true
    }

    private func cancelLivePreviewBuild() {
        livePreviewBuildTask?.cancel()
        livePreviewBuildTask = nil
    }

    @discardableResult
    private func scheduleLivePreviewCandlesFromRecentSamples() -> Bool {
        let includeExtendedHours = viewModel.assetTrendIncludesExtendedHours
        let sessionScope = viewModel.assetTrendSessionScope
        let previewInterval = interval
        let samples = Array(viewModel.assetTrend.suffix(livePreviewSampleLimit))
        guard let latestTimestamp = samples.last?.timestamp else {
            return false
        }

        cancelLivePreviewBuild()
        livePreviewBuildTask = Task.detached(priority: .userInitiated) {
            let previewCandles = PortfolioViewModel.assetTrendCandles(
                from: samples,
                interval: previewInterval,
                includeExtendedHours: includeExtendedHours,
                sessionScope: sessionScope
            )
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard !Task.isCancelled,
                      interval == previewInterval,
                      viewModel.assetTrendSessionScope == sessionScope,
                      viewModel.assetTrendIncludesExtendedHours == includeExtendedHours,
                      viewModel.assetTrend.last?.timestamp == latestTimestamp else { return }
                defer {
                    livePreviewBuildTask = nil
                }
                guard !previewCandles.isEmpty else {
                    if cachedCandles.isEmpty || lastBuiltInterval != previewInterval {
                        clearChartForAsyncRebuild()
                    }
                    finishChartScaleLoadingSoon()
                    return
                }

                let wasFollowingLatest = displayEndIndex == nil || displayEndIndex == cachedCandles.count
                cachedCandles = previewCandles
                lastBuiltTrendTimestamp = latestTimestamp
                lastBuiltInterval = previewInterval
                lastBuiltIncludesExtendedHours = includeExtendedHours
                if wasFollowingLatest {
                    displayEndIndex = nil
                } else if let displayEndIndex {
                    self.displayEndIndex = min(max(displayEndIndex, min(readableDisplayLimit, cachedCandles.count)), cachedCandles.count)
                }
                rebuildRenderSnapshot()
                finishChartScaleLoadingSoon()
            }
        }
        return true
    }

    private func prebuildCandleCaches(applyCurrentWhenDone: Bool) {
        let samples = viewModel.assetTrend
        let includeExtendedHours = viewModel.assetTrendIncludesExtendedHours
        let sessionScope = viewModel.assetTrendSessionScope
        let intervals = availableIntervals
        let latestTimestamp = samples.last?.timestamp
        let sampleCount = samples.count

        if let candleBuildTask, !candleBuildTask.isCancelled {
            if pendingCandleBuildIncludesExtendedHours == includeExtendedHours {
                pendingCandleBuildShouldApply = pendingCandleBuildShouldApply || applyCurrentWhenDone || cachedCandles.isEmpty
                return
            }
            candleBuildTask.cancel()
            self.candleBuildTask = nil
        }

        if pendingCandleBuildLatestTimestamp == latestTimestamp,
           pendingCandleBuildSampleCount == sampleCount,
           pendingCandleBuildIncludesExtendedHours == includeExtendedHours {
            pendingCandleBuildShouldApply = pendingCandleBuildShouldApply || applyCurrentWhenDone || cachedCandles.isEmpty
            return
        }

        candleBuildTask?.cancel()
        pendingCandleBuildLatestTimestamp = latestTimestamp
        pendingCandleBuildSampleCount = sampleCount
        pendingCandleBuildIncludesExtendedHours = includeExtendedHours
        pendingCandleBuildShouldApply = applyCurrentWhenDone || cachedCandles.isEmpty
        candleBuildTask = Task.detached(priority: .utility) {
            let finishedBuild = PortfolioViewModel.assetTrendCandlesByInterval(
                from: samples,
                intervals: intervals,
                includeExtendedHours: includeExtendedHours,
                sessionScope: sessionScope
            )
            guard !Task.isCancelled else { return }
            await MainActor.run {
                defer {
                    candleBuildTask = nil
                }
                guard !Task.isCancelled,
                      viewModel.assetTrendSessionScope == sessionScope,
                      viewModel.assetTrendIncludesExtendedHours == includeExtendedHours,
                      viewModel.assetTrend.count >= sampleCount else { return }
                let isPendingBuild = pendingCandleBuildLatestTimestamp == latestTimestamp &&
                    pendingCandleBuildSampleCount == sampleCount &&
                    pendingCandleBuildIncludesExtendedHours == includeExtendedHours
                let shouldApply = pendingCandleBuildShouldApply || applyCurrentWhenDone || cachedCandles.isEmpty
                TrendCandleCacheStore.shared.store(
                    candlesByInterval: finishedBuild,
                    includeExtendedHours: includeExtendedHours,
                    latestTimestamp: latestTimestamp,
                    sampleCount: sampleCount
                )
                candleCache = finishedBuild
                candleCacheLatestTimestamp = latestTimestamp
                candleCacheSampleCount = sampleCount
                candleCacheIncludesExtendedHours = includeExtendedHours
                lastBackgroundCandleBuildSampleCount = sampleCount
                if viewModel.assetTrend.count > sampleCount {
                    _ = appendPendingSamplesToCandleCaches(
                        includeExtendedHours: includeExtendedHours,
                        sampleCount: viewModel.assetTrend.count
                    )
                }
                if isPendingBuild {
                    pendingCandleBuildLatestTimestamp = nil
                    pendingCandleBuildSampleCount = -1
                    pendingCandleBuildIncludesExtendedHours = nil
                    pendingCandleBuildShouldApply = false
                }
	                if shouldApply {
	                    if !applyCachedCandlesRespectingInteraction() {
	                        finishChartScaleLoadingSoon()
	                    }
	                } else if isChartScaleLoading {
	                    finishChartScaleLoadingSoon()
	                }
	            }
	        }
    }

    private func shouldRefreshBackgroundCandleCache(sampleCount: Int) -> Bool {
        guard candleBuildTask == nil else { return false }
        return sampleCount - lastBackgroundCandleBuildSampleCount >= minSamplesBetweenBackgroundCandleBuilds
    }

    private func appendPendingSamplesToCandleCaches(includeExtendedHours: Bool, sampleCount: Int) -> Bool {
        guard candleCacheIncludesExtendedHours == includeExtendedHours,
              candleCacheSampleCount > 0,
              sampleCount >= candleCacheSampleCount,
              sampleCount - candleCacheSampleCount <= maxIncrementalCandleCatchUpSamples,
              let cacheLatestTimestamp = candleCacheLatestTimestamp,
              !candleCache.isEmpty else {
            return false
        }
        let samples = viewModel.assetTrend
        guard let latestSample = samples.last,
              cacheLatestTimestamp < latestSample.timestamp,
              let cacheLatestIndex = samples.lastIndex(where: { $0.timestamp <= cacheLatestTimestamp }) else {
            return false
        }

        let pendingSamples = samples[samples.index(after: cacheLatestIndex)..<samples.endIndex]
        guard !pendingSamples.isEmpty,
              pendingSamples.count == sampleCount - candleCacheSampleCount else {
            return false
        }

        var updatedCache = candleCache
        let sessionScope = viewModel.assetTrendSessionScope
        for sample in pendingSamples {
            for interval in availableIntervals {
                guard var candles = updatedCache[interval],
                      Self.append(
                        sample,
                        to: &candles,
                        interval: interval,
                        includeExtendedHours: includeExtendedHours,
                        sessionScope: sessionScope
                      ) else {
                    return false
                }
                updatedCache[interval] = candles
            }
        }

        candleCache = updatedCache
        candleCacheLatestTimestamp = latestSample.timestamp
        candleCacheSampleCount = sampleCount
        candleCacheIncludesExtendedHours = includeExtendedHours
        lastBackgroundCandleBuildSampleCount = max(lastBackgroundCandleBuildSampleCount, sampleCount)
        TrendCandleCacheStore.shared.store(
            candlesByInterval: updatedCache,
            includeExtendedHours: includeExtendedHours,
            latestTimestamp: latestSample.timestamp,
            sampleCount: sampleCount
        )
        return true
    }

    private static func append(
        _ sample: AssetTrendSample,
        to candles: inout [AssetTrendCandle],
        interval: AssetTrendInterval,
        includeExtendedHours: Bool,
        sessionScope: AssetTrendSessionScope
    ) -> Bool {
        let latest = PortfolioViewModel.assetTrendCandles(
            from: [sample],
            interval: interval,
            includeExtendedHours: includeExtendedHours,
            sessionScope: sessionScope
        )

        guard let latestCandle = latest.first else {
            return true
        }

        if let lastIndex = candles.indices.last,
           candles[lastIndex].start == latestCandle.start {
            let existing = candles[lastIndex]
            candles[lastIndex] = AssetTrendCandle(
                start: existing.start,
                end: existing.end,
                open: existing.open,
                high: max(existing.high, latestCandle.high),
                low: min(existing.low, latestCandle.low),
                close: latestCandle.close,
                sampleCount: existing.sampleCount + latestCandle.sampleCount
            )
            return true
        }

        if candles.last.map({ latestCandle.start > $0.start }) ?? true {
            candles.append(latestCandle)
            return true
        }

        return false
    }

    private func appendLatestCandle(from sample: AssetTrendSample, includeExtendedHours: Bool) -> Bool {
        let wasFollowingLatest = displayEndIndex == nil || displayEndIndex == cachedCandles.count
        let latest = PortfolioViewModel.assetTrendCandles(
            from: [sample],
            interval: interval,
            includeExtendedHours: includeExtendedHours,
            sessionScope: viewModel.assetTrendSessionScope
        )

        guard let latestCandle = latest.first else {
            return true
        }

        if let lastIndex = cachedCandles.indices.last,
           cachedCandles[lastIndex].start == latestCandle.start {
            let existing = cachedCandles[lastIndex]
            cachedCandles[lastIndex] = AssetTrendCandle(
                start: existing.start,
                end: existing.end,
                open: existing.open,
                high: max(existing.high, latestCandle.high),
                low: min(existing.low, latestCandle.low),
                close: latestCandle.close,
                sampleCount: existing.sampleCount + latestCandle.sampleCount
            )
        } else if cachedCandles.last.map({ latestCandle.start > $0.start }) ?? true {
            cachedCandles.append(latestCandle)
        } else {
            return false
        }

        if wasFollowingLatest {
            displayEndIndex = nil
        } else if let displayEndIndex {
            self.displayEndIndex = min(max(displayEndIndex, min(readableDisplayLimit, cachedCandles.count)), cachedCandles.count)
        }
        rebuildRenderSnapshot()
        return true
    }
}

private struct TrendDrawingOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.white.opacity(0.14))

            HStack(spacing: 10) {
                if reduceMotion {
                    Image(systemName: "chart.xyaxis.line")
                        .foregroundStyle(.cyan.opacity(0.92))
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.cyan.opacity(0.92))
                }
                Text("理财师正在努力绘制中")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.black.opacity(0.42), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(.white.opacity(0.14), lineWidth: 1)
            )
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("总资产走势正在绘制")
    }
}

private struct LatestPointGlow: View {
    @State private var isPulsing = false

    var body: some View {
        ZStack {
            Circle()
                .fill(.cyan.opacity(isPulsing ? 0.22 : 0.10))
                .frame(width: isPulsing ? 36 : 20, height: isPulsing ? 36 : 20)
                .blur(radius: 4)

            Circle()
                .stroke(.cyan.opacity(isPulsing ? 0.70 : 0.42), lineWidth: 1.2)
                .frame(width: isPulsing ? 13 : 9, height: isPulsing ? 13 : 9)
        }
        .allowsHitTesting(false)
        .frame(width: 42, height: 42)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.05).repeatForever(autoreverses: true)) {
                isPulsing = true
            }
        }
    }

}

private struct TrendChartSlot: Identifiable {
    var id: Date { start }
    let index: Int
    let start: Date
    let candle: AssetTrendCandle?
    let displayStart: Date
}

private struct TrendRenderSnapshot {
    static let empty = TrendRenderSnapshot(
        candles: [],
        slots: [],
        peak: nil,
        valley: nil,
        latest: nil,
        candleDuration: 86_400
    )

    let candles: [AssetTrendCandle]
    let slots: [TrendChartSlot]
    let peak: AssetTrendCandle?
    let valley: AssetTrendCandle?
    let latest: AssetTrendCandle?
    let candleDuration: TimeInterval
}

@MainActor
private final class TrendCandleCacheStore {
    static let shared = TrendCandleCacheStore()
    private var latestPayload: TrendCandleCachePayload?

    func clear() {
        latestPayload = nil
    }

    func payload(includeExtendedHours: Bool, latestTimestamp: Date?, sampleCount: Int) -> TrendCandleCachePayload? {
        guard let payload = latestPayload,
              payload.includeExtendedHours == includeExtendedHours,
              payload.latestTimestamp == latestTimestamp,
              payload.sampleCount == sampleCount else {
            return nil
        }
        return payload
    }

    func mostRecentPayload(includeExtendedHours: Bool) -> TrendCandleCachePayload? {
        guard let payload = latestPayload,
              payload.includeExtendedHours == includeExtendedHours else {
            return nil
        }
        return payload
    }

    func store(candlesByInterval: [AssetTrendInterval: [AssetTrendCandle]], includeExtendedHours: Bool, latestTimestamp: Date?, sampleCount: Int) {
        if let payload = latestPayload,
           payload.includeExtendedHours == includeExtendedHours,
           payload.sampleCount > sampleCount {
            return
        }
        if let payload = latestPayload,
           payload.includeExtendedHours == includeExtendedHours,
           payload.sampleCount == sampleCount,
           let existingTimestamp = payload.latestTimestamp,
           let incomingTimestamp = latestTimestamp,
           existingTimestamp > incomingTimestamp {
            return
        }
        latestPayload = TrendCandleCachePayload(
            includeExtendedHours: includeExtendedHours,
            latestTimestamp: latestTimestamp,
            sampleCount: sampleCount,
            candlesByInterval: candlesByInterval
        )
    }
}

private struct TrendCandleCachePayload {
    let includeExtendedHours: Bool
    let latestTimestamp: Date?
    let sampleCount: Int
    let candlesByInterval: [AssetTrendInterval: [AssetTrendCandle]]
}

private struct TrendTooltip: View {
    let slot: TrendChartSlot
    let chartStyle: AssetTrendChartStyle
    let amount: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(timeText)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.9))

            if let candle = slot.candle {
                if chartStyle == .line {
                    Text("总资产 \(amount(candle.close))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.cyan)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("开 \(amount(candle.open))  收 \(amount(candle.close))")
                        Text("高 \(amount(candle.high))  低 \(amount(candle.low))")
                        Text("样本 \(candle.sampleCount)")
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.82))
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: 176, alignment: .leading)
        .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(.white.opacity(0.12), lineWidth: 1)
        )
        .allowsHitTesting(false)
    }

    private var timeText: String {
        slot.start.formatted(.dateTime.month().day().hour().minute())
    }
}

private struct HoldingsCard: View {
    var viewModel: PortfolioViewModel
    @AppStorage("myHoldingsCompact") private var compact = true
    @AppStorage("myHoldingsCompactShowsChange") private var showsChange = false
    @State private var selectedHolding: Holding?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                CardTitle(systemName: "briefcase", title: "MyHoldings Watchlist", subtitle: "\(viewModel.holdings.count) 个标的")
                Spacer()
                if !viewModel.holdings.isEmpty {
                    Button { compact.toggle() } label: {
                        Image(systemName: compact ? "rectangle.grid.1x2" : "list.bullet")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(compact ? "切换持仓详情卡片" : "切换持仓紧凑表格")
                    HoldingsProfitCollageButton(viewModel: viewModel)
                }
            }

            if viewModel.holdings.isEmpty {
                ContentUnavailableView(
                    "暂无持仓",
                    systemImage: "briefcase",
                    description: Text("记录入金和买入后，持仓会显示在这里。")
                )
                .frame(maxWidth: .infinity, minHeight: 110)
            } else if compact {
                HStack {
                    Text("标的")
                    Spacer()
                    Text("分时走势")
                    Spacer()
                    Button {
                        showsChange.toggle()
                    } label: {
                        Label(showsChange ? "现价 / 涨跌" : "现价 / 盈亏", systemImage: "arrow.left.arrow.right")
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("在最新涨跌与持仓盈亏之间切换")
                }
                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
            let holdings = viewModel.holdingsByPositionSize
            LazyVStack(spacing: compact ? 0 : 12) {
                ForEach(holdings) { holding in
                    if compact {
                        Button { selectedHolding = holding } label: { compactRow(holding) }
                            .buttonStyle(.plain)
                    } else {
                        holdingDetails(holding, showsChartButton: true)
                    }
                    if holding.id != holdings.last?.id { Divider() }
                }
            }
        }
        .padding(16)
        .glassCard()
        .sheet(item: $selectedHolding) { original in
            let holding = viewModel.holdings.first { $0.code == original.code } ?? original
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(holdingDisplayName(holding)).font(.headline)
                    Spacer()
                    Button("完成") { selectedHolding = nil }.keyboardShortcut(.cancelAction)
                }
                holdingDetails(holding)
                MarketSecurityHistoryChart(
                    subject: .stock(holding.code, vendor: viewModel.displayQuote(for: holding.code)?.vendorSymbol),
                    color: .cyan, paused: viewModel.isQuoteFetchingPaused, cost: holding.cost,
                    colorScheme: viewModel.marketColorScheme,
                    referenceQuote: viewModel.quote(for: holding.code)
                )
            }
            .padding(20)
            .frame(minWidth: 590)
        }
    }

    private func holdingDetails(_ holding: Holding, showsChartButton: Bool = false) -> some View {
        let quote = viewModel.displayQuote(for: holding.code)
        let row = HoldingRow(
            holding: holding, quote: quote,
            isWeekendReference: viewModel.isWeekendReferenceQuote(quote, for: holding.code),
            weekendRegularSnapshot: viewModel.weekendRegularSnapshot(for: holding.code),
            displayName: holdingDisplayName(holding), fullName: holdingFullName(holding), displayCode: holdingDisplayCode(holding.code),
            weight: viewModel.weight(for: holding), priceAmount: { viewModel.displayHoldingAmount($0, for: holding) },
            positionAmount: { viewModel.displayPositionAmount($0, currency: holding.currency) }, percent: viewModel.displayPercent,
            ratio: viewModel.displayRatio, colorScheme: viewModel.marketColorScheme, showShareAmounts: viewModel.shareCardsShowAmounts,
            holdingDays: viewModel.holdingElapsedDays(for: holding.code),
            onShowChart: showsChartButton ? { selectedHolding = holding } : nil
        )
        return VStack(alignment: .leading, spacing: 8) {
            row
            if showsChartButton {
                Text("分时走势")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                WatchlistSparkline(
                    symbol: holding.code,
                    cost: holding.cost,
                    referenceQuote: viewModel.quote(for: holding.code),
                    paused: viewModel.isQuoteFetchingPaused,
                    height: 56
                )
            }
        }
    }

    private func compactRow(_ holding: Holding) -> some View {
        let quote = viewModel.displayQuote(for: holding.code)
        let reference = viewModel.isWeekendReferenceQuote(quote, for: holding.code)
        let measurement = QuoteChangeMeasurementResolver.resolve(quote: quote, market: holding.market, isWeekendReference: reference)
        let values = HoldingRowQuoteValueResolver.resolve(holding: holding, quote: quote, currentPositionWeight: viewModel.weight(for: holding),
                                                           mode: .selectedQuote, phase: measurement.phase)
        let change: Double? = measurement.phase.isWeekend
            ? QuoteChangeMeasurementResolver.weekendChangePct(for: quote, isReference: reference)
            : quote.flatMap { $0.availability != .stale && $0.changeBasis != .unknown ? values.dailyChangePct : nil }
        let metric = showsChange ? change : (holding.costBasis > 0 ? values.pnlPct : nil)
        let ink = metric.map { movementColor($0, scheme: viewModel.marketColorScheme) } ?? .secondary
        return HStack(spacing: 8) {
            HeatmapLogo(symbol: holding.code).frame(width: 27, height: 27)
            VStack(alignment: .leading, spacing: 3) {
                Text(holdingDisplayName(holding)).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text("\(holdingDisplayCode(holding.code)) · \(measurement.badgeTitle)")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(minWidth: 108, alignment: .leading)
            Spacer(minLength: 5)
            WatchlistSparkline(
                symbol: holding.code, cost: holding.cost,
                referenceQuote: viewModel.quote(for: holding.code),
                paused: viewModel.isQuoteFetchingPaused
            )
                .frame(minWidth: 45, idealWidth: 110, maxWidth: 170)
            Spacer(minLength: 5)
            VStack(alignment: .trailing, spacing: 3) {
                Text(viewModel.displayHoldingAmount(values.price, for: holding)).font(.subheadline.monospacedDigit().weight(.semibold))
                Text(metric.map(viewModel.displayPercent) ?? "—")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(ink)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(ink.opacity(0.12), in: Capsule())
            }
            .frame(minWidth: 104, alignment: .trailing)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .help(quote.map { "\($0.source) · \($0.sourceTime.formatted(date: .omitted, time: .shortened))" } ?? "等待行情")
    }

    private func holdingDisplayName(_ holding: Holding) -> String {
        let name = holding.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name != holding.code {
            return name
        }
        return viewModel.tokenDisplayName(for: holding.code)
    }

    private func holdingDisplayCode(_ code: String) -> String {
        if code.hasPrefix("HK") {
            return String(code.dropFirst(2))
        }
        return code
    }

    private func holdingFullName(_ holding: Holding) -> String? {
        guard let fullName = viewModel.tokenFullName(for: holding.code)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !fullName.isEmpty,
              fullName.caseInsensitiveCompare(holdingDisplayName(holding)) != .orderedSame else {
            return nil
        }
        return fullName
    }
}

private struct TencentDataEnhancementCard: View {
    var viewModel: PortfolioViewModel
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)
    @State private var selectedSection: TencentEnhancementSection?

    private var enrichedHoldingCount: Int {
        viewModel.holdings.filter { holding in
            guard let profile = viewModel.securityProfiles[holding.code] else { return false }
            return profile.metadataUpdatedAt != nil && profile.source.hasPrefix("腾讯")
        }.count
    }

    private var disclosedETFCount: Int {
        viewModel.activeETFExposures.count
    }

    private var iopvCount: Int {
        viewModel.holdings.filter { viewModel.quote(for: $0.code)?.indicativeNAV != nil }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            CardTitle(
                systemName: "checkmark.icloud",
                title: "数据增强",
                subtitle: "腾讯行情与本地关联数据 · 点击条目查看来源、明细与可用操作"
            )

            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                TencentEnhancementEntryButton(
                    section: .companyProfiles,
                    value: "\(enrichedHoldingCount)/\(viewModel.holdings.count)",
                    tint: .cyan
                ) { selectedSection = .companyProfiles }
                TencentEnhancementEntryButton(
                    section: .etfDisclosure,
                    value: disclosedETFCount == 0 ? "等待披露" : "\(disclosedETFCount)只已载入",
                    tint: .purple
                ) { selectedSection = .etfDisclosure }
                TencentEnhancementEntryButton(
                    section: .intradayReference,
                    value: iopvCount == 0 ? "按需启用" : "\(iopvCount)只IOPV",
                    tint: .orange
                ) { selectedSection = .intradayReference }
                TencentEnhancementEntryButton(
                    section: .newsKeywords,
                    value: "\(viewModel.newsFilterKeywords.count)个有效词",
                    tint: .green
                ) { selectedSection = .newsKeywords }
            }
            .frame(maxWidth: .infinity)

            Text("公司、ETF 与盘中参考均为只读数据；新闻白名单支持增加与删除，手动词会在用户主动调用理财师或刷新评分时作为语义关联提示，但不会直接决定利好或利空。")
                .font(.caption2)
                .foregroundStyle(Color.primary.opacity(0.58))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
        .sheet(item: $selectedSection) { section in
            TencentEnhancementDetailSheet(section: section, viewModel: viewModel)
        }
    }
}

private enum TencentEnhancementSection: String, Identifiable {
    case companyProfiles
    case etfDisclosure
    case intradayReference
    case newsKeywords

    var id: String { rawValue }

    var title: String {
        switch self {
        case .companyProfiles: return "公司资料"
        case .etfDisclosure: return "ETF 披露"
        case .intradayReference: return "盘中参考"
        case .newsKeywords: return "新闻白名单"
        }
    }

    var subtitle: String {
        switch self {
        case .companyProfiles: return "腾讯行情补全的名称、行业与证券类型"
        case .etfDisclosure: return "腾讯与本机已保存的 ETF 成分披露"
        case .intradayReference: return "IOPV、基金净值与折溢价口径"
        case .newsKeywords: return "管理新闻筛选词与 AI 语义关联提示"
        }
    }

    var systemName: String {
        switch self {
        case .companyProfiles: return "building.2"
        case .etfDisclosure: return "square.stack.3d.up"
        case .intradayReference: return "waveform.path.ecg"
        case .newsKeywords: return "text.badge.checkmark"
        }
    }
}

private struct TencentEnhancementEntryButton: View {
    let section: TencentEnhancementSection
    let value: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: section.systemName)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                    .frame(width: 27, height: 27)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))

                VStack(alignment: .leading, spacing: 3) {
                    Text(section.title)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.primary.opacity(0.48))
                    Text(value)
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(Color.primary.opacity(0.88))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.primary.opacity(0.34))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(tint.opacity(0.16), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .help("打开\(section.title)二级菜单")
        .accessibilityLabel("\(section.title)，\(value)，打开详情")
    }
}

private struct TencentEnhancementDetailSheet: View {
    let section: TencentEnhancementSection
    var viewModel: PortfolioViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color(red: 0.025, green: 0.032, blue: 0.052).ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: section.systemName)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.cyan)
                        .frame(width: 38, height: 38)
                        .background(.cyan.opacity(0.11), in: RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(section.title)
                            .font(.title3.weight(.bold))
                        Text(section.subtitle)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .frame(width: 28, height: 28)
                            .background(.white.opacity(0.07), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭\(section.title)")
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)

                Divider().overlay(.white.opacity(0.08))

                Group {
                    switch section {
                    case .companyProfiles:
                        TencentCompanyProfilesDetail(viewModel: viewModel)
                    case .etfDisclosure:
                        TencentETFDisclosureDetail(viewModel: viewModel)
                    case .intradayReference:
                        TencentIntradayReferenceDetail(viewModel: viewModel)
                    case .newsKeywords:
                        TencentNewsKeywordsDetail(viewModel: viewModel)
                    }
                }
            }
        }
        .frame(minWidth: 720, idealWidth: 800, minHeight: 560, idealHeight: 680)
    }
}

private struct TencentCompanyProfilesDetail: View {
    var viewModel: PortfolioViewModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                FormattedMessageText(markdown: """
                ### 数据说明
                公司名称、行业、证券类型与腾讯代码来自腾讯行情元数据；页面只展示已经落入本地缓存的结果，**不会改动持仓代码或交易流水**。
                """)
                .padding(12)
                .background(.cyan.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))

                ForEach(viewModel.holdingsByPositionSize) { holding in
                    let profile = viewModel.securityProfiles[holding.code]
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text(profile?.name ?? holding.name)
                                .font(.subheadline.weight(.bold))
                            Text(holding.code)
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.cyan.opacity(0.8))
                            Spacer()
                            Text(profile?.source ?? "本地资料")
                                .font(.caption2)
                                .foregroundStyle(Color.primary.opacity(0.42))
                        }
                        HStack(spacing: 8) {
                            StatusPill(title: "行业", value: profile?.sector ?? holding.sector, tint: .purple)
                            StatusPill(title: "市场", value: holding.market.title, tint: .cyan)
                            if let vendorSymbol = profile?.vendorSymbol {
                                StatusPill(title: "腾讯代码", value: vendorSymbol, tint: .orange)
                            }
                        }
                        if let fullName = profile?.fullName, !fullName.isEmpty {
                            Text(fullName)
                                .font(.caption2)
                                .foregroundStyle(Color.primary.opacity(0.56))
                        }
                    }
                    .padding(12)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.06), lineWidth: 1))
                }
            }
            .padding(18)
        }
    }
}

private struct TencentETFDisclosureDetail: View {
    var viewModel: PortfolioViewModel

    private var exposures: [ETFExposure] {
        viewModel.activeETFExposures
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                FormattedMessageText(markdown: """
                ### 阅读口径
                - 同时展示腾讯基金披露与本机已保存的 ETF 成分资料，包括 **SMH** 和 **QQQM**。
                - 成分与行业配置来自基金定期披露或本机资料，**不是实时持仓**。
                - 报告期、披露比例和来源会随基金资料更新；未披露部分不会被推测补齐。
                """)
                .padding(12)
                .background(.purple.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))

                if exposures.isEmpty {
                    ContentUnavailableView("暂无 ETF 披露", systemImage: "square.stack.3d.up", description: Text("识别到腾讯基金披露或本机 ETF 资料后，会在这里统一展示。"))
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    ForEach(exposures) { exposure in
                        DisclosureGroup {
                            FormattedMessageText(markdown: markdown(for: exposure))
                                .padding(.top, 10)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(exposure.name)
                                        .font(.subheadline.weight(.bold))
                                    Text("\(exposure.code) · \(exposure.reportDate ?? "报告期未知")")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.white.opacity(0.48))
                                }
                                Spacer()
                                Text("\(exposure.holdings.count) 项成分")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.purple.opacity(0.9))
                            }
                        }
                        .padding(13)
                        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 11))
                        .overlay(RoundedRectangle(cornerRadius: 11).stroke(.purple.opacity(0.16), lineWidth: 1))
                    }
                }
            }
            .padding(18)
        }
    }

    private func markdown(for exposure: ETFExposure) -> String {
        let rows = exposure.holdings.prefix(20).map {
            "| \($0.rank) | \($0.name) | \($0.ticker) | \($0.sector) | \($0.weight.formatted(.number.precision(.fractionLength(2))))% |"
        }.joined(separator: "\n")
        return """
        **数据来源：** \(exposure.source)  
        **股票配置：** \(exposure.stockAllocationPct?.formatted(.number.precision(.fractionLength(2))) ?? "—")% · **已披露股票：** \(exposure.disclosedStockPct?.formatted(.number.precision(.fractionLength(2))) ?? "—")%

        | 排名 | 公司 | 代码 | 行业 | 权重 |
        | --- | --- | --- | --- | --- |
        \(rows)
        """
    }
}

private struct TencentIntradayReferenceDetail: View {
    var viewModel: PortfolioViewModel

    private var holdingsWithReferences: [Holding] {
        viewModel.holdings.filter { holding in
            guard let quote = viewModel.quote(for: holding.code) else { return false }
            return quote.indicativeNAV != nil || quote.fundNAV != nil || quote.premiumDiscountPct != nil
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                FormattedMessageText(markdown: """
                ### 指标说明
                - **IOPV**：交易时段内的基金份额参考净值，用来辅助观察场内价格与参考价值的偏离。
                - **基金净值**：基金公司披露口径，通常不是逐笔实时值。
                - **折溢价**：正值表示场内价格相对参考值溢价，负值表示折价；数据缺失时不做推算。
                """)
                .padding(12)
                .background(.orange.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))

                if holdingsWithReferences.isEmpty {
                    ContentUnavailableView("暂无盘中参考", systemImage: "waveform.path.ecg", description: Text("腾讯行情返回可验证的 IOPV、净值或折溢价后会在这里显示。"))
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    ForEach(holdingsWithReferences) { holding in
                        if let quote = viewModel.quote(for: holding.code) {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(viewModel.tokenDisplayName(for: holding.code))
                                        .font(.subheadline.weight(.bold))
                                    Text("\(holding.code) · \(quote.sourceTime.formatted(.dateTime.month().day().hour().minute().second()))")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.white.opacity(0.46))
                                }
                                Spacer()
                                StatusPill(title: "IOPV", value: quote.indicativeNAV?.formatted(.number.precision(.fractionLength(4))) ?? "—", tint: .orange)
                                StatusPill(title: "净值", value: quote.fundNAV?.formatted(.number.precision(.fractionLength(4))) ?? "—", tint: .cyan)
                                StatusPill(title: "折溢价", value: quote.premiumDiscountPct.map { "\($0.formatted(.number.precision(.fractionLength(2))))%" } ?? "—", tint: .purple)
                            }
                            .padding(12)
                            .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
            }
            .padding(18)
        }
    }
}

private struct TencentNewsKeywordsDetail: View {
    private enum KeywordField: Hashable {
        case newKeyword
        case search
    }

    var viewModel: PortfolioViewModel
    @State private var newKeyword = ""
    @State private var query = ""
    @State private var validationMessage: String?
    @FocusState private var focusedField: KeywordField?

    private var normalizedNewKeyword: String {
        newKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canAddKeyword: Bool {
        (2...40).contains(normalizedNewKeyword.count)
    }

    private var filteredKeywords: [String] {
        let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines).localizedLowercase
        guard !normalized.isEmpty else { return viewModel.newsFilterKeywords }
        return viewModel.newsFilterKeywords.filter { $0.localizedLowercase.contains(normalized) }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                FormattedMessageText(markdown: """
                ### 使用边界
                - 全部有效词都用于“持仓相关新闻”的本地筛选。
                - **用户手动增加的词**会在你主动提问理财师 Bot 或点击“刷新评分”时，一并发给当前所选大模型，作为公司别名、业务主题或相关性线索。
                - 这些词**不是利好/利空词典，不会单独成为证据或直接加减分**；消息面评分仍必须回查近 48 小时原始新闻与持仓代码。
                """)

                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 9) {
                        Image(systemName: "text.badge.plus")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.green)
                            .frame(width: 28, height: 28)
                            .background(.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))

                        VStack(alignment: .leading, spacing: 2) {
                            Text("录入新闻关注词")
                                .font(.subheadline.weight(.bold))
                            Text("公司简称、证券代码或业务主题")
                                .font(.caption2)
                                .foregroundStyle(Color.primary.opacity(0.46))
                        }

                        Spacer()

                        Text("仅作语义关联")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.cyan.opacity(0.82))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(.cyan.opacity(0.09), in: Capsule())
                            .overlay(Capsule().stroke(.cyan.opacity(0.16), lineWidth: 1))
                    }

                    HStack(spacing: 10) {
                        HStack(spacing: 9) {
                            Image(systemName: "tag")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.primary.opacity(0.42))
                            TextField("例如：台积电、TSM、先进封装", text: $newKeyword)
                                .textFieldStyle(.plain)
                                .focused($focusedField, equals: .newKeyword)
                                .onSubmit(addKeyword)
                            Text("\(normalizedNewKeyword.count)/40")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(normalizedNewKeyword.count > 40 ? .red : Color.primary.opacity(0.34))
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 42)
                        .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(
                                    focusedField == .newKeyword ? Color.green.opacity(0.64) : .white.opacity(0.08),
                                    lineWidth: focusedField == .newKeyword ? 1.5 : 1
                                )
                        )

                        Button(action: addKeyword) {
                            Label("添加关注词", systemImage: "plus")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(canAddKeyword ? Color.primary : Color.primary.opacity(0.34))
                                .padding(.horizontal, 15)
                                .frame(height: 42)
                                .background(
                                    canAddKeyword ? Color.green.opacity(0.78) : .white.opacity(0.055),
                                    in: RoundedRectangle(cornerRadius: 10)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(canAddKeyword ? Color.green.opacity(0.58) : .white.opacity(0.07), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(!canAddKeyword)
                        .keyboardShortcut(.return, modifiers: [.command])
                        .accessibilityHint("也可在输入框中按回车添加")
                    }

                    HStack(spacing: 10) {
                        HStack(spacing: 9) {
                            Image(systemName: "magnifyingglass")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.primary.opacity(0.42))
                            TextField("搜索当前白名单", text: $query)
                                .textFieldStyle(.plain)
                                .focused($focusedField, equals: .search)

                            if !query.isEmpty {
                                Button {
                                    query = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(Color.primary.opacity(0.38))
                                }
                                .buttonStyle(.plain)
                                .help("清空搜索")
                                .accessibilityLabel("清空白名单搜索")
                            }
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 38)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9)
                                .stroke(focusedField == .search ? Color.cyan.opacity(0.5) : .white.opacity(0.07), lineWidth: 1)
                        )

                        Text("显示 \(filteredKeywords.count) / 共 \(viewModel.newsFilterKeywords.count)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(Color.primary.opacity(0.58))
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(Color.primary.opacity(0.055), in: Capsule())

                        if !viewModel.suppressedAutomaticNewsFilterKeywords.isEmpty {
                            Button {
                                viewModel.restoreAutomaticNewsFilterKeywords()
                            } label: {
                                Label("恢复自动词 \(viewModel.suppressedAutomaticNewsFilterKeywords.count)", systemImage: "arrow.uturn.backward")
                                    .font(.caption2.weight(.semibold))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(.cyan)
                        }
                    }
                }
                .padding(14)
                .background(
                    LinearGradient(
                        colors: [.green.opacity(0.055), .cyan.opacity(0.025), .white.opacity(0.025)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 13)
                )
                .overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.primary.opacity(0.075), lineWidth: 1))
                .animation(.easeOut(duration: 0.16), value: focusedField)
                .onChange(of: newKeyword) { _, _ in
                    validationMessage = nil
                }

                if let validationMessage {
                    Label(validationMessage, systemImage: "exclamationmark.circle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                }
            }
            .padding(18)

            Divider().overlay(Color.primary.opacity(0.08))

            ScrollView {
                LazyVStack(spacing: 7) {
                    ForEach(filteredKeywords, id: \.self) { keyword in
                        HStack(spacing: 10) {
                            Image(systemName: viewModel.isCustomNewsFilterKeyword(keyword) ? "person.crop.circle.badge.plus" : "arrow.triangle.2.circlepath")
                                .foregroundStyle(viewModel.isCustomNewsFilterKeyword(keyword) ? .green : .cyan)
                                .frame(width: 22)
                            Text(keyword)
                                .font(.subheadline.weight(.medium))
                                .textSelection(.enabled)
                            Spacer()
                            Text(viewModel.isCustomNewsFilterKeyword(keyword) ? "手动" : "持仓自动")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.primary.opacity(0.42))
                            Button(role: .destructive) {
                                withAnimation(.snappy) {
                                    viewModel.removeNewsFilterKeyword(keyword)
                                }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption.weight(.semibold))
                                    .frame(width: 28, height: 28)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.red.opacity(0.85))
                            .help("删除筛选词 \(keyword)")
                            .accessibilityLabel("删除筛选词 \(keyword)")
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(Color.primary.opacity(0.038), in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.primary.opacity(0.055), lineWidth: 1))
                    }
                }
                .padding(18)
            }
        }
    }

    private func addKeyword() {
        let keyword = newKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard keyword.count >= 2, keyword.count <= 40 else {
            validationMessage = "请输入 2 到 40 个字符。"
            return
        }
        guard viewModel.addNewsFilterKeyword(keyword) else {
            validationMessage = "该筛选词已经存在。"
            return
        }
        newKeyword = ""
        validationMessage = nil
    }
}

private struct PieSlice: Identifiable, Hashable {
    enum ID: Hashable {
        case security(String)
        case cash, otherStock, nonStock, other
    }

    let id: ID
    let label: String
    let value: Double
    let tint: Color
}

private struct PieChartCard: View {
    let title: String
    let subtitle: String
    let slices: [PieSlice]
    let progress: Double
    var showsAllSlices = false

    private func weightText(_ value: Double) -> String {
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(2))
        let minimumDisplayedWeight = 0.01
        guard value.isFinite else { return "—" }
        if showsAllSlices, value > 0, value < minimumDisplayedWeight {
            return "<\(minimumDisplayedWeight.formatted(format))%"
        }
        return "\(value.formatted(format))%"
    }

    var body: some View {
        let chartSlices = slices.filter { $0.value.isFinite && $0.value > (showsAllSlices ? 0 : 0.000_1) }
        let legendSlices = showsAllSlices ? slices : chartSlices.filter { $0.value > 0.1 }

        VStack(alignment: .leading, spacing: 14) {
            CardTitle(systemName: "chart.pie", title: title, subtitle: subtitle)

            if chartSlices.isEmpty {
                ContentUnavailableView(
                    "暂无可绘制数据",
                    systemImage: "chart.pie",
                    description: Text("等待有效资产或披露数据后再生成占比图。")
                )
                .frame(maxWidth: .infinity, minHeight: 220)
            } else {
                Chart(chartSlices) { slice in
                    SectorMark(
                        angle: .value("占比", slice.value * progress),
                        innerRadius: .ratio(0.58),
                        angularInset: 1.6
                    )
                    .foregroundStyle(slice.tint.gradient)
                    .cornerRadius(4)
                }
                .frame(height: 220)
                .accessibilityLabel(title)
                .accessibilityValue(chartSlices.map { "\($0.label) \(weightText($0.value))" }.joined(separator: "，"))
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(legendSlices) { slice in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(slice.tint)
                            .frame(width: 9, height: 9)
                        Text(slice.label)
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(showsAllSlices ? nil : 1)
                        Spacer()
                        Text(weightText(slice.value))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.66))
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
            }
        }
        .padding(16)
        .glassCard()
    }
}

private struct ETFHoldingList: View {
    let exposure: ETFExposure
    var viewModel: PortfolioViewModel
    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        let holding = viewModel.holdings.first { $0.code == exposure.code }
        let nativeCurrency = TradingMarket.inferred(from: exposure.code).currency
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(viewModel.detailTitle(for: exposure.code, fallbackName: exposure.name))
                    .font(.headline.weight(.bold))
                    .foregroundStyle(portfolioTint(for: exposure.code))
                Text(exposure.code)
                    .font(.caption.monospaced())
                    .foregroundStyle(Color.primary.opacity(0.66))
                    .lineLimit(1)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(holding.map { viewModel.displayPositionAmount($0.marketValue, currency: $0.currency) }
                         ?? viewModel.displayRawAmount(0))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.primary)
                    let etfQuote = viewModel.quote(for: exposure.code)
                    Text(viewModel.displayQuoteChange(etfQuote))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(viewModel.isLiveQuote(etfQuote) ? (movementColor(etfQuote?.changePct ?? 0, scheme: viewModel.marketColorScheme)) : Color.primary.opacity(0.58))
                }
            }

            if let reportDate = exposure.reportDate, !reportDate.isEmpty {
                Label("持仓报告期 \(reportDate) · \(exposure.source)", systemImage: "calendar.badge.clock")
                    .font(.caption2)
                    .foregroundStyle(Color.primary.opacity(0.58))
            }

            if let quote = viewModel.quote(for: exposure.code),
               let indicativeNAV = quote.indicativeNAV {
                HStack(spacing: 8) {
                    Label("IOPV \(holding.map { viewModel.displayHoldingAmount(indicativeNAV, for: $0) } ?? viewModel.displayNativeAmount(indicativeNAV, currency: nativeCurrency))", systemImage: "waveform.path.ecg")
                    if let premium = quote.premiumDiscountPct {
                        Text("\(premium >= 0 ? "溢价" : "折价") \(abs(premium).formatted(.number.precision(.fractionLength(2))))%")
                            .foregroundStyle(premiumRiskColor(premium))
                    }
                    Text("盘中参考 · \(quote.sourceTime.formatted(.dateTime.hour().minute().second()))")
                        .foregroundStyle(Color.primary.opacity(0.5))
                }
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.cyan.opacity(0.82))
                .help("IOPV 与折溢价来自腾讯行情字段，仅作盘中参考；跨境 ETF 底层市场休市时可能滞后。")
            }

            if !exposure.assetAllocation.isEmpty {
                ETFAllocationStrip(title: "资产结构", items: exposure.assetAllocation)
            }
            if !exposure.industryAllocation.isEmpty {
                ETFAllocationStrip(title: "行业披露", items: exposure.industryAllocation)
            }

            if exposure.holdings.isEmpty {
                ContentUnavailableView("暂无披露持仓", systemImage: "tray", description: Text("该 ETF 当前没有可验证的成分数据。"))
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(exposure.holdings) { item in
                        ETFHoldingTile(
                            item: item,
                            quote: viewModel.quote(for: item.ticker),
                            impliedValue: viewModel.impliedValue(for: item, in: exposure),
                            currency: nativeCurrency,
                            viewModel: viewModel
                        )
                    }
                }
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
    }

    private func premiumRiskColor(_ premium: Double) -> Color {
        switch abs(premium) {
        case 0..<1: return .green
        case 1..<3: return .yellow
        default: return .orange
        }
    }
}

private struct ETFAllocationStrip: View {
    let title: String
    let items: [ETFAllocation]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.primary.opacity(0.56))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 7) { allocationCapsules }
                VStack(alignment: .leading, spacing: 7) { allocationCapsules }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(items.prefix(6).map { "\($0.name) \($0.weight.formatted(.number.precision(.fractionLength(2))))%" }.joined(separator: "，"))
    }

    @ViewBuilder
    private var allocationCapsules: some View {
        ForEach(
            items
                .filter { $0.weight.isFinite && $0.weight > 0 }
                .sorted { lhs, rhs in
                    if abs(lhs.weight - rhs.weight) > 0.000_001 {
                        return lhs.weight > rhs.weight
                    }
                    return lhs.name < rhs.name
                }
                .prefix(6)
        ) { item in
            Text("\(item.name) \(item.weight.formatted(.number.precision(.fractionLength(2))))%")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(Color.primary.opacity(0.76))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.055), in: Capsule())
        }
    }
}

private struct ETFHoldingTile: View {
    let item: ETFConstituent
    let quote: Quote?
    let impliedValue: Double
    let currency: Currency
    var viewModel: PortfolioViewModel

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("#\(item.rank)")
                .font(.caption.monospaced())
                .foregroundStyle(Color.primary.opacity(0.62))
                .frame(width: 32, alignment: .leading)

            VStack(alignment: .leading, spacing: 3) {
                Text(viewModel.detailTitle(for: item.ticker, fallbackName: item.name))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(portfolioTint(for: item.ticker, sector: item.sector))
                if TradingMarket.inferred(from: item.ticker) == .chinaA {
                    Text(item.ticker)
                        .font(.caption2.monospaced())
                        .foregroundStyle(Color.primary.opacity(0.5))
                }
                Text(item.sector)
                    .font(.caption2)
                    .foregroundStyle(Color.primary.opacity(0.58))
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            VStack(alignment: .trailing, spacing: 3) {
                Text(viewModel.displayNativeAmount(viewModel.valueFromBaseCurrency(impliedValue, to: currency), currency: currency))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.74)
                Text("\(item.weight.formatted(.number.precision(.fractionLength(2))))% · \(quote.map(viewModel.displayQuoteAmount) ?? "等待行情")")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.primary.opacity(0.58))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                if quote != nil {
                    Text(viewModel.displayQuoteChange(quote))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(viewModel.isLiveQuote(quote) ? (movementColor(quote?.changePct ?? 0, scheme: viewModel.marketColorScheme)) : Color.primary.opacity(0.58))
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }
}

private struct PenetratedHoldingSummaryCard: View {
    var viewModel: PortfolioViewModel
    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(systemName: "tablecells", title: "穿透持仓汇总", subtitle: summarySubtitle)

            if rows.isEmpty {
                ContentUnavailableView("暂无可穿透 ETF", systemImage: "tablecells", description: Text("导入并成功识别 ETF 后，这里会按组合实际市值合并底层股票。"))
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(rows) { row in
                        PenetratedHoldingSummaryTile(
                            row: row,
                            quote: viewModel.quote(for: row.ticker),
                            viewModel: viewModel
                        )
                    }
                }
            }
        }
        .padding(16)
        .glassCard()
    }

    private var rows: [PenetratedHoldingSummaryRow] {
        var map: [String: PenetratedHoldingSummaryRow] = [:]

        for exposure in viewModel.activeETFExposures {
            for item in exposure.holdings {
                let value = viewModel.impliedValue(for: item, in: exposure)

                if var existing = map[item.ticker] {
                    existing.value += value
                    map[item.ticker] = existing
                } else {
                    map[item.ticker] = PenetratedHoldingSummaryRow(
                        ticker: item.ticker,
                        name: item.name,
                        sector: item.sector,
                        value: value,
                        weight: 0
                    )
                }
            }
        }

        let totalAssets = max(0, viewModel.totalAssets)
        if totalAssets > 0 {
            for key in Array(map.keys) {
                let value = map[key]?.value ?? 0
                map[key]?.weight = max(0, value) / totalAssets * 100
            }
        }

        return map.values.sorted { lhs, rhs in
            if lhs.value == rhs.value {
                return lhs.ticker < rhs.ticker
            }
            return lhs.value > rhs.value
        }
    }

    private var summarySubtitle: String {
        let codes = viewModel.activeETFExposures.map(\.code).joined(separator: " / ")
        return codes.isEmpty ? "按组合实际市值合并底层股票" : "\(codes) · 占总资产权重"
    }
}

private struct PenetratedHoldingSummaryTile: View {
    let row: PenetratedHoldingSummaryRow
    let quote: Quote?
    var viewModel: PortfolioViewModel

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(viewModel.detailTitle(for: row.ticker, fallbackName: row.name))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(portfolioTint(for: row.ticker, sector: row.sector))
                if TradingMarket.inferred(from: row.ticker) == .chinaA {
                    Text(row.ticker)
                        .font(.caption2.monospaced())
                        .foregroundStyle(Color.primary.opacity(0.5))
                }
                Text(row.sector)
                    .font(.caption2)
                    .foregroundStyle(Color.primary.opacity(0.58))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 3) {
                Text(viewModel.displayAmount(row.value))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.74)
                Text(row.weight.formatted(.number.precision(.fractionLength(2))) + "% 总资产")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.primary.opacity(0.58))
                Text(viewModel.displayQuoteChange(quote))
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(viewModel.isLiveQuote(quote) ? (movementColor(quote?.changePct ?? 0, scheme: viewModel.marketColorScheme)) : Color.primary.opacity(0.58))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }
}

private struct PenetratedHoldingSummaryRow: Identifiable, Hashable {
    var id: String { ticker }
    let ticker: String
    let name: String
    let sector: String
    var value: Double
    var weight: Double
}

private struct MarketWeatherCard: View {
    var viewModel: PortfolioViewModel
    @State private var showsWeatherIndexSelection = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            WeatherSummaryCard(
                viewModel: viewModel,
                weather: viewModel.marketWeather(),
                title: "市场气温及天气",
                subtitle: "指数方向、广度、尾部风险与分化评分",
                averageTitle: "指数均值",
                worstTitle: "最弱指数",
                relativePerformance: nil,
                comparisonWeather: nil
            )
            Button {
                showsWeatherIndexSelection = true
            } label: {
                Label("天气样本 · \(viewModel.selectedMarketWeatherIndexCodes.count) 个指数", systemImage: "slider.horizontal.3")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .popover(isPresented: $showsWeatherIndexSelection, arrowEdge: .top) {
                MarketWeatherIndexSelectionPopover(viewModel: viewModel)
            }
            .accessibilityHint("单独选择参与市场天气计算的指数，不影响关注指数列表")
        }
    }
}

private struct MarketWeatherIndexSelectionPopover: View {
    var viewModel: PortfolioViewModel
    private let regions = ["美洲", "欧洲", "亚洲", "大洋洲", "其他"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "thermometer.medium")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.cyan.opacity(0.88))
                    .frame(width: 32, height: 32)
                    .background(.cyan.opacity(0.09), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("配置天气指数").font(.headline.weight(.semibold))
                    Text("只影响市场天气样本，不改变市场指数列表")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text("\(viewModel.selectedMarketWeatherIndexCodes.count) / \(viewModel.marketWeatherSelectionItems.count)")
                    .font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(.secondary)
            }

            Label("休市现货不参与天气；股指期货仍可计入。", systemImage: "info.circle")
                .font(.caption2).foregroundStyle(.secondary)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    ForEach(regions, id: \.self) { region in
                        VStack(alignment: .leading, spacing: 7) {
                            Text(region).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            ForEach(options(in: region)) { item in
                                Toggle(isOn: selectionBinding(for: item)) {
                                    HStack(spacing: 8) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.name).font(.subheadline.weight(.medium))
                                            Text("\(item.symbol) · \(item.country)")
                                                .font(.caption2.monospaced()).foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 8)
                                        Text(item.isIndexFutures ? "期货参考" : item.stateTitle)
                                            .font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                                    }
                                }
                                .toggleStyle(.checkbox)
                                .help(item.source)
                            }
                        }
                    }
                }
                .padding(.trailing, 4)
            }

            Divider()
            HStack {
                Button("恢复三大美股") { viewModel.resetMarketWeatherIndexSelection() }
                    .buttonStyle(.bordered).controlSize(.small)
                Spacer()
                Button {
                    Task { await viewModel.refreshGlobalIndexQuotes(force: true, manual: true) }
                } label: {
                    if viewModel.isGlobalIndexFetching {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("刷新行情", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderedProminent).controlSize(.small)
                .disabled(viewModel.isGlobalIndexFetching)
            }
        }
        .padding(15)
        .frame(width: 430, height: 540, alignment: .topLeading)
        .task { await viewModel.refreshGlobalIndexQuotes() }
    }

    private func options(in region: String) -> [MarketIndexDisplayItem] {
        viewModel.marketWeatherSelectionItems.filter { $0.region == region }
    }

    private func selectionBinding(for item: MarketIndexDisplayItem) -> Binding<Bool> {
        Binding(
            get: { viewModel.selectedMarketWeatherIndexCodes.contains(item.id) },
            set: { viewModel.setMarketWeatherIndexSelection(item.id, isSelected: $0) }
        )
    }
}

private struct HoldingsWeatherCard: View {
    var viewModel: PortfolioViewModel

    var body: some View {
        let holdingsWeather = viewModel.holdingsWeather()
        let marketWeather = viewModel.marketWeather()
        WeatherSummaryCard(
            viewModel: viewModel,
            weather: holdingsWeather,
            title: "持仓气温及天气",
            subtitle: "仓位加权、上涨广度、尾部与集中度评分",
            averageTitle: "加权涨跌",
            worstTitle: "最弱持仓",
            relativePerformance: MarketWeatherScoring.holdingRelativePerformance(
                holdings: holdingsWeather,
                market: marketWeather
            ),
            comparisonWeather: marketWeather
        )
    }
}

private struct WeatherSummaryCard: View {
    var viewModel: PortfolioViewModel
    let weather: MarketWeather
    let title: String
    let subtitle: String
    let averageTitle: String
    let worstTitle: String
    let relativePerformance: WeatherRelativePerformance?
    let comparisonWeather: MarketWeather?

    var body: some View {
        ZStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    CardTitle(systemName: "thermometer.medium", title: title, subtitle: subtitle)

                    Spacer(minLength: 12)

                    WeatherScoreEntry(
                        weather: weather,
                        title: title,
                        averageTitle: averageTitle,
                        worstTitle: worstTitle,
                        tint: weatherColor,
                        colorScheme: viewModel.marketColorScheme
                    )
                }

                Spacer(minLength: 0)

                HStack(spacing: 10) {
                    CompactStat(title: averageTitle, value: viewModel.displayPercent(weather.averageChangePct), tint: movementColor(weather.averageChangePct, scheme: viewModel.marketColorScheme))
                    CompactStat(title: worstTitle, value: viewModel.displayPercent(weather.worstChangePct), tint: movementColor(weather.worstChangePct, scheme: viewModel.marketColorScheme))
                    CompactStat(title: "分化", value: "σ " + weather.dispersion.formatted(.number.precision(.fractionLength(2))), tint: .orange)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            HStack(alignment: .center, spacing: 14) {
                WeatherConditionTile(weather: weather, tint: weatherColor)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        Text(weather.title)
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .foregroundStyle(.primary)

                        Spacer(minLength: 12)

                        if let relativePerformance {
                            VStack(alignment: .trailing, spacing: 6) {
                                WeatherRelativePerformanceBadge(performance: relativePerformance)

                                if let comparisonWeather {
                                    PortfolioWeatherSnapshotShareButton(
                                        holdingsWeather: weather,
                                        marketWeather: comparisonWeather,
                                        relativePerformance: relativePerformance,
                                        colorScheme: viewModel.marketColorScheme
                                    )
                                }
                            }
                        }
                    }
                    Text(weather.detail)
                        .font(.callout)
                        .foregroundStyle(Color.primary.opacity(0.68))
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 6) {
                        Text("天气体感")
                            .foregroundStyle(Color.primary.opacity(0.46))
                        Text(weather.weather)
                            .foregroundStyle(weatherColor.opacity(0.88))
                    }
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("天气体感 \(weather.weather)")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 128)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 272, maxHeight: 272, alignment: .topLeading)
        .glassCard()
    }

    private var weatherColor: Color {
        marketWeatherTintColor(weather.tintName, scheme: viewModel.marketColorScheme)
    }
}

private struct WeatherRelativePerformanceBadge: View {
    let performance: WeatherRelativePerformance

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: iconName)
                .font(.system(size: 9, weight: .semibold))
            Text(label)
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(tint.opacity(0.075), in: Capsule())
        .overlay(Capsule().stroke(tint.opacity(0.16), lineWidth: 1))
        .help(helpText)
        .accessibilityLabel(helpText)
    }

    private var difference: Double {
        switch performance {
        case .ahead(let value), .behind(let value), .close(let value): return value
        }
    }

    private var iconName: String {
        switch performance {
        case .ahead: return "crown.fill"
        case .behind: return "arrow.down.right"
        case .close: return "equal"
        }
    }

    private var label: String {
        switch performance {
        case .ahead: return "跑赢市场"
        case .behind: return "暂未跑赢"
        case .close: return "与市场接近"
        }
    }

    private var tint: Color {
        switch performance {
        case .ahead: return .yellow.opacity(0.84)
        case .behind: return .white.opacity(0.48)
        case .close: return .cyan.opacity(0.68)
        }
    }

    private var helpText: String {
        let magnitude = String(format: "%.2f", abs(difference))
        switch performance {
        case .ahead:
            return "持仓加权日涨跌高于市场指数均值 \(magnitude) 个百分点"
        case .behind:
            return "持仓加权日涨跌低于市场指数均值 \(magnitude) 个百分点"
        case .close:
            return "持仓加权日涨跌与市场指数均值相差 \(magnitude) 个百分点"
        }
    }
}

private struct WeatherConditionTile: View {
    let weather: MarketWeather
    let tint: Color

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [tint.opacity(0.20), tint.opacity(0.055)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(tint.opacity(0.30), lineWidth: 1)

            VStack(spacing: 4) {
                MeteoconAnimatedView(
                    resourceName: weather.animationName,
                    fallbackSymbolName: weather.symbolName,
                    size: 62
                )
                .accessibilityLabel(weather.weather + "循环天气动画")

                Text("\(weather.temperature)°")
                    .font(.system(size: 31, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .padding(.vertical, 5)
        }
        .frame(width: 108, height: 128)
    }
}

private struct WeatherScoreEntry: View {
    let weather: MarketWeather
    let title: String
    let averageTitle: String
    let worstTitle: String
    let tint: Color
    let colorScheme: MarketColorScheme

    var body: some View {
        NavigationLink {
            WeatherScoringDetailView(
                weather: weather,
                title: title,
                averageTitle: averageTitle,
                worstTitle: worstTitle,
                colorScheme: colorScheme
            )
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "info.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint.opacity(0.92))
                Text("查看依据")
                    .font(.caption.weight(.semibold))
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white.opacity(0.38))
            }
            .foregroundStyle(.white.opacity(0.68))
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("查看这次天气判断使用的行情数据与口径")
        .accessibilityLabel("查看\(title)判断依据")
    }
}

private struct WeatherScoringDetailView: View {
    let weather: MarketWeather
    let title: String
    let averageTitle: String
    let worstTitle: String
    let colorScheme: MarketColorScheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 15) {
                    MeteoconAnimatedView(
                        resourceName: weather.animationName,
                        fallbackSymbolName: weather.symbolName,
                        size: 82
                    )
                    .accessibilityLabel(weather.weather + "循环天气动画")

                    VStack(alignment: .leading, spacing: 4) {
                        Text("为什么是「\(weather.weather)」")
                            .font(.title2.weight(.bold))
                        Text(weather.title)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(weatherColor)
                        Text("这是当前行情的可视化表达，不是对下一步涨跌的预测。")
                            .font(.caption)
                            .foregroundStyle(Color.primary.opacity(0.56))
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: -3) {
                        Text("\(weather.temperature)°")
                            .font(.system(size: 44, weight: .black, design: .rounded))
                        Text("当前体感")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.primary.opacity(0.48))
                    }
                }
                .padding(17)
                .glassCard()

                VStack(alignment: .leading, spacing: 12) {
                    Text("这次看到了什么")
                        .font(.headline.weight(.bold))
                    Text(weather.calculationBasis)
                        .font(.callout)
                        .foregroundStyle(Color.primary.opacity(0.60))

                    Divider().overlay(Color.primary.opacity(0.08))

                    ForEach(weather.observations) { observation in
                        WeatherObservationRow(observation: observation, colorScheme: colorScheme)
                    }
                }
                .padding(16)
                .glassCard()

                HStack(spacing: 10) {
                    CompactStat(title: averageTitle, value: formatPercent(weather.averageChangePct), tint: movementColor(weather.averageChangePct, scheme: colorScheme))
                    CompactStat(title: worstTitle, value: formatPercent(weather.worstChangePct), tint: movementColor(weather.worstChangePct, scheme: colorScheme))
                    CompactStat(title: "上涨广度", value: weather.positiveRatio.formatted(.percent.precision(.fractionLength(0))), tint: weatherColor)
                    CompactStat(title: "有效样本", value: "\(weather.sampleCount)", tint: .cyan)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("这次为什么落在这里")
                        .font(.headline.weight(.bold))
                    Text(weather.classificationRule)
                        .font(.callout)
                        .foregroundStyle(Color.primary.opacity(0.66))

                    Text("由冷到热的九种体感")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.primary.opacity(0.44))

                    MeteoconSpectrumAnimatedView(currentWeather: weather.weather)

                    Divider().overlay(Color.primary.opacity(0.08))

                    Text("温度和天气只是帮助快速阅读行情的视觉刻度，不代表真实气温、公司价值或买卖建议；行情刷新后会使用同一口径重新判断。")
                        .font(.caption)
                        .foregroundStyle(Color.primary.opacity(0.48))
                }
                .padding(16)
                .glassCard()
            }
            .padding(18)
        }
        .background(SpaceBackground())
        .navigationTitle("")
    }

    private var weatherColor: Color {
        marketWeatherTintColor(weather.tintName, scheme: colorScheme)
    }

}

private struct WeatherObservationRow: View {
    let observation: WeatherObservation
    let colorScheme: MarketColorScheme

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Circle()
                .fill(observationColor)
                .frame(width: 8, height: 8)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(observation.title)
                        .font(.subheadline.weight(.semibold))
                    Text(observation.value)
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(observationColor.opacity(0.90))
                }
                Text(observation.detail)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.48))
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
    }

    private var observationColor: Color {
        marketWeatherTintColor(observation.tintName, scheme: colorScheme)
    }
}

private struct FetchStatusCard: View {
    var viewModel: PortfolioViewModel
    @State private var showsDataStatus = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                CardTitle(systemName: "antenna.radiowaves.left.and.right", title: "行情同步", subtitle: "全局报价模式")
                Spacer()
                Button("数据状态", systemImage: "waveform.path.ecg") { showsDataStatus = true }
                if viewModel.isFetching {
                    ProgressView()
                        .tint(.cyan)
                }
            }

            HStack(spacing: 10) {
                Button {
                    Task { await viewModel.fetchLatestQuotes() }
                } label: {
                    Label("自动获取", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
                .disabled(viewModel.isQuoteFetchingPaused)

                Button {
                    withAnimation(.snappy) {
                        viewModel.toggleQuoteFetching()
                    }
                } label: {
                    Label(viewModel.isQuoteFetchingPaused ? "恢复刷新" : "暂停刷新", systemImage: viewModel.isQuoteFetchingPaused ? "play.fill" : "pause.fill")
                }
                .buttonStyle(.bordered)
                .tint(viewModel.isQuoteFetchingPaused ? .green : .red)

                Spacer(minLength: 4)

                if let time = viewModel.lastFetchTime {
                    Text("最近：\(time.formatted(.dateTime.hour().minute().second()))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.primary.opacity(0.66))
                } else {
                    Text("等待首次联网抓取")
                        .font(.caption)
                        .foregroundStyle(Color.primary.opacity(0.66))
                }
            }

            QuoteModeCards(viewModel: viewModel)

            Text("\(viewModel.quoteDataSourceMode.detail) 汇率来自腾讯外汇行情。")
                .font(.caption2)
                .foregroundStyle(Color.primary.opacity(0.66))
            if viewModel.isWeekendPerpWindow {
                let adoption = viewModel.weekendPerpAdoption
                HStack(spacing: 12) {
                    Text("周末行情采用")
                    ForEach(WeekendPerpProvider.allCases, id: \.self) { provider in
                        Text("\(provider.rawValue) · \(adoption[provider, default: 0]) 只")
                    }
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
        .sheet(isPresented: $showsDataStatus) { MarketDataStatusView(viewModel: viewModel) }
        .padding(16)
        .glassCard()
    }
}

private struct OverviewTokenPoolCard: View {
    var viewModel: PortfolioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Label("总览股票池", systemImage: "circle.grid.3x3.circle")
                    .font(.headline)
                Spacer(minLength: 0)
            }

            HStack(spacing: 10) {
                ForEach([TradingMarket.chinaA, .hongKong, .us]) { market in
                    MarketScopeButton(
                        market: market,
                        title: market.title,
                        isSelected: viewModel.trackedSecuritiesMarket == market
                    ) {
                        viewModel.setTrackedSecuritiesMarket(market)
                    }
                }
            }
        }
        .padding(16)
        .glassCard()
    }
}

private struct TokenPoolChip: View {
    let title: String
    let value: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.primary.opacity(isSelected ? 0.92 : 0.58))
                Text(value)
                    .font(.caption2)
                    .foregroundStyle(isSelected ? .cyan : Color.primary.opacity(0.44))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.primary.opacity(isSelected ? 0.10 : 0.045), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSelected ? .cyan.opacity(0.40) : .white.opacity(0.06), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct DisplayCurrencyPicker: View {
    @Bindable var viewModel: PortfolioViewModel

    var body: some View {
        Picker("计价", selection: $viewModel.currency) {
            ForEach(Currency.allCases) { currency in
                Text(currency.rawValue).tag(currency)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .frame(width: 138)
        .help("切换全局显示货币")
    }
}

private struct NewsStatusCard: View {
    var viewModel: PortfolioViewModel
    @AppStorage("newsDeskChannel") private var newsDeskChannel = FinanceNewsDesk.Channel.focus.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    NewsCenterTitle()
                    MarketClockStrip()
                }

                Spacer()

                NewsToolbar(viewModel: viewModel)

                if viewModel.isNewsFetching {
                    ProgressView()
                        .tint(.cyan)
                }
            }

            HStack(spacing: 12) {
                if let time = viewModel.lastNewsFetchTime {
                    Text("最近刷新：\(time.formatted(.dateTime.month().day().hour().minute()))")
                } else {
                    Text("等待刷新")
                }
                Spacer(minLength: 8)
                Text("已积累语料：\(viewModel.newsCorpusItems.count) 条")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(Color.primary.opacity(0.66))
            .lineLimit(1)

            if newsDeskChannel == FinanceNewsDesk.Channel.focus.rawValue {
                Text("关注频道：持仓关键词命中 \(viewModel.visibleHoldingNewsItemCount) 条")
                    .font(.caption2)
                    .foregroundStyle(Color.primary.opacity(0.56))
            }

            if let error = viewModel.newsErrorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .glassCard()
    }
}

private struct AINewsGuideCard: View {
    var viewModel: PortfolioViewModel
    @State private var speechPlayer = AdvisorSpeechPlayer()

    var body: some View {
        let guide = viewModel.aiNewsGuide
        let generatedAt = guide?.generatedAt ?? Date()
        let isPlaceholder = guide == nil
        let text = guide?.text ?? "暂无导读"

        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 14) {
                Rectangle()
                    .fill(Color(red: 0.68, green: 0.80, blue: 0.90).opacity(0.70))
                    .frame(width: 3, height: 52)

                VStack(alignment: .leading, spacing: 4) {
                    Text(aiNewsGuideDateText(generatedAt))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.primary.opacity(0.86))
                    Text(aiNewsGuideWeekdayText(generatedAt))
                        .font(.subheadline)
                        .foregroundStyle(Color.primary.opacity(0.56))
                }

                Spacer(minLength: 12)

                VStack(alignment: .trailing, spacing: 5) {
                    HStack(spacing: 8) {
                        Text("理财师新闻导读")
                            .font(.headline.weight(.bold))
                            .tracking(0.6)
                            .foregroundStyle(.cyan.opacity(0.86))

                        Button {
                            if viewModel.isNewsCorpusCompressing { viewModel.cancelNewsCorpusCompression() }
                            else { Task { await viewModel.compressNewsCorpusForAnalysis() } }
                        } label: {
                            Image(systemName: viewModel.isNewsCorpusCompressing ? "stop.fill" : "arrow.clockwise")
                                .font(.caption.weight(.bold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.cyan.opacity(viewModel.newsCorpusItems.isEmpty ? 0.38 : 0.88))
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.08), in: Circle())
                        .overlay(Circle().stroke(Color.primary.opacity(0.12), lineWidth: 1))
                        .disabled(viewModel.newsCorpusItems.isEmpty && !viewModel.isNewsCorpusCompressing)
                        .help(viewModel.isNewsCorpusCompressing ? "取消生成新闻摘要" : "刷新理财师新闻摘要")
                        .accessibilityLabel(viewModel.isNewsCorpusCompressing ? "取消生成新闻摘要" : "刷新理财师新闻摘要")

                        Button {
                            Task {
                                await speechPlayer.togglePlayback(text: newsGuideSpeechText(text), id: AdvisorSpeechPlayer.newsGuideSpeechID)
                            }
                        } label: {
                            if speechPlayer.loadingMessageID == AdvisorSpeechPlayer.newsGuideSpeechID {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.cyan)
                            } else {
                                Image(systemName: speechPlayer.playingMessageID == AdvisorSpeechPlayer.newsGuideSpeechID ? "speaker.wave.2.fill" : "speaker.wave.2")
                                    .font(.caption.weight(.bold))
                            }
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.cyan.opacity(isPlaceholder ? 0.38 : 0.88))
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.08), in: Circle())
                        .overlay(Circle().stroke(Color.primary.opacity(0.12), lineWidth: 1))
                        .disabled(isPlaceholder)
                        .help(speechPlayer.playingMessageID == AdvisorSpeechPlayer.newsGuideSpeechID ? "停止朗读导读" : "朗读理财师新闻导读")
                        .accessibilityLabel("朗读理财师新闻导读")

                        AdvisorContentSnapshotShareButton(
                            payload: AdvisorContentSnapshotPayload(
                                kind: .newsGuide(
                                    guide: guide,
                                    corpusCount: viewModel.newsCorpusItems.count
                                )
                            ),
                            compact: true
                        )
                    }

                    if viewModel.isNewsCorpusCompressing {
                        Text("生成中…")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.primary.opacity(0.48))
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("“")
                    .font(.system(size: 40, weight: .bold, design: .serif))
                    .foregroundStyle(Color(red: 0.42, green: 0.58, blue: 0.72).opacity(0.48))
                    .frame(height: 27, alignment: .topLeading)

                NewsGuideMarkdownText(
                    text: text,
                    isPlaceholder: isPlaceholder,
                    lineSpacing: isPlaceholder ? 3 : 6
                )
            }
            .padding(.bottom, 12)

            VStack(alignment: .leading, spacing: 11) {
                NewsGuideRule()

                if !isPlaceholder {
                    Label("更新于 \(aiNewsGuideTimeText(generatedAt))", systemImage: "clock")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.primary.opacity(0.58))
                }

                if let sources = viewModel.newsCorpusDigest?.sources, !sources.isEmpty {
                    DisclosureGroup("来源（\(sources.count)）") {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(sources) { source in
                                    if let url = URL(string: source.url) {
                                        Link(source.title, destination: url)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 6)
                        }
                        .frame(maxHeight: 148)
                    }
                    .font(.caption)
                }

                if let errorMessage = viewModel.newsCompressionErrorMessage {
                    Text(errorMessage)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let errorMessage = speechPlayer.errorMessage {
                    Text(errorMessage)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
        }
        .padding(.horizontal, 34)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: 250)
        .glassCard()
        .onDisappear {
            speechPlayer.stop()
        }
    }

    private func newsGuideSpeechText(_ body: String) -> String {
        """
        好的，请查收最新的持仓新闻导读，我是你的理财师，今天的新闻，需要您重点关注：
        \(body)
        如果您还有任何理财、资产配置相关的问题，可以在分析页和我对话哦！
        """
    }
}

private struct NewsImpactScoreSection: View {
    var viewModel: PortfolioViewModel
    var showsAlgorithmEntry = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                CardTitle(
                    systemName: "gauge.with.dots.needle.50percent",
                    title: "消息面打分",
                    subtitle: "近 48 小时"
                )

                Spacer(minLength: 12)

                Button {
                    Task { await viewModel.refreshNewsImpactScore() }
                } label: {
                    if viewModel.isNewsImpactReviewing {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.cyan)
                    } else {
                        Label("刷新评分", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.cyan)
                .disabled(viewModel.newsCorpusItems.isEmpty || viewModel.isNewsImpactReviewing)
                .help("审查新增新闻")

                AdvisorContentSnapshotShareButton(
                    payload: AdvisorContentSnapshotPayload(
                        kind: .newsImpact(
                            score: viewModel.newsImpactScore,
                            colorScheme: viewModel.marketColorScheme
                        )
                    ),
                    compact: true
                )
            }

            NewsImpactScoreCapsule(
                viewModel: viewModel,
                showsAlgorithmEntry: showsAlgorithmEntry
            )

            if let errorMessage = viewModel.newsImpactErrorMessage {
                Text(errorMessage)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

private enum NewsImpactOrbMotionStyle: Hashable {
    case steady
    case breathing
    case hot
    case elevated
}

private struct NewsImpactStaticScoreOrb: View {
    let value: Int
    let tint: Color

    var body: some View {
        ZStack {
            Circle()
                .fill(.black.opacity(0.22))
            Circle()
                .stroke(tint.opacity(0.30), lineWidth: 7)
            Circle()
                .trim(from: 0, to: CGFloat(value) / 100)
                .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))

            VStack(spacing: -5) {
                Text("\(value)")
                    .font(.system(size: 37, weight: .black, design: .rounded))
                Text("分")
                    .font(.caption2.weight(.bold))
                    .tracking(1)
            }
            .foregroundStyle(.white)
        }
        .frame(width: 78, height: 78)
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "pencil.and.scribble")
                .font(.caption2.weight(.bold))
                .foregroundStyle(tint)
                .padding(5)
                .background(.black.opacity(0.78), in: Circle())
                .overlay(Circle().stroke(tint.opacity(0.45), lineWidth: 1))
                .offset(x: 3, y: 2)
        }
        .frame(width: 84, height: 84)
    }
}

private final class NewsImpactScoreOrbHostView: NSView {
    private let animatedContainer = NSView(frame: .zero)
    private let hostingView: NSHostingView<NewsImpactStaticScoreOrb>
    private var renderedValue: Int
    private var renderedTint: NSColor
    private var renderedStyle: NewsImpactOrbMotionStyle?
    private var renderedPaused: Bool?

    init(value: Int, tint: NSColor) {
        renderedValue = value
        renderedTint = tint
        hostingView = NSHostingView(
            rootView: NewsImpactStaticScoreOrb(value: value, tint: Color(nsColor: tint))
        )
        super.init(frame: .zero)

        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        animatedContainer.wantsLayer = true
        animatedContainer.layer?.backgroundColor = NSColor.clear.cgColor
        animatedContainer.layer?.masksToBounds = false
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.layer?.masksToBounds = false
        addSubview(animatedContainer)
        animatedContainer.addSubview(hostingView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        animatedContainer.frame = bounds
        hostingView.frame = animatedContainer.bounds
        let diameter = min(bounds.width, bounds.height) - 6
        animatedContainer.layer?.shadowPath = CGPath(
            ellipseIn: CGRect(
                x: (bounds.width - diameter) / 2,
                y: (bounds.height - diameter) / 2,
                width: diameter,
                height: diameter
            ),
            transform: nil
        )
    }

    func update(
        value: Int,
        tint: NSColor,
        style: NewsImpactOrbMotionStyle,
        paused: Bool
    ) {
        if value != renderedValue || !tint.isEqual(renderedTint) {
            renderedValue = value
            renderedTint = tint
            hostingView.rootView = NewsImpactStaticScoreOrb(
                value: value,
                tint: Color(nsColor: tint)
            )
        }

        animatedContainer.layer?.shadowColor = tint.cgColor
        guard renderedStyle != style || renderedPaused != paused else { return }
        renderedStyle = style
        renderedPaused = paused
        installAnimation(style: style, paused: paused)
    }

    func stopAnimation() {
        animatedContainer.layer?.removeAnimation(forKey: "news-impact-orb")
    }

    private func installAnimation(style: NewsImpactOrbMotionStyle, paused: Bool) {
        guard let layer = animatedContainer.layer else { return }
        layer.removeAnimation(forKey: "news-impact-orb")
        layer.transform = CATransform3DIdentity
        layer.shadowOpacity = 0
        layer.shadowRadius = 8
        guard !paused, style != .steady else { return }

        let group: CAAnimationGroup
        switch style {
        case .breathing:
            group = smoothAnimation(
                duration: 2.4,
                scale: 1.018,
                x: 0.55,
                y: -1.05,
                rotation: 0.12,
                glowOpacity: 0.26,
                glowRadius: 18
            )
        case .elevated:
            group = smoothAnimation(
                duration: 2.1,
                scale: 1.026,
                x: 0.92,
                y: -1.8,
                rotation: 0.30,
                glowOpacity: 0.30,
                glowRadius: 22
            )
        case .hot:
            group = hotAnimation()
        case .steady:
            return
        }

        group.repeatCount = .greatestFiniteMagnitude
        group.isRemovedOnCompletion = false
        layer.add(group, forKey: "news-impact-orb")
    }

    private func smoothAnimation(
        duration: CFTimeInterval,
        scale: CGFloat,
        x: CGFloat,
        y: CGFloat,
        rotation: Double,
        glowOpacity: Float,
        glowRadius: CGFloat
    ) -> CAAnimationGroup {
        let animations = [
            basicAnimation(keyPath: "transform.scale", from: 1, to: scale),
            basicAnimation(keyPath: "transform.translation.x", from: 0, to: x),
            basicAnimation(keyPath: "transform.translation.y", from: 0, to: y),
            basicAnimation(keyPath: "transform.rotation.z", from: 0, to: rotation * .pi / 180),
            basicAnimation(keyPath: "shadowOpacity", from: 0.06, to: glowOpacity),
            basicAnimation(keyPath: "shadowRadius", from: 8, to: glowRadius)
        ]
        animations.forEach { $0.duration = duration }

        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = duration
        group.autoreverses = true
        group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        return group
    }

    private func hotAnimation() -> CAAnimationGroup {
        let keyTimes: [NSNumber] = [0, 0.025, 0.05, 0.075, 0.10, 0.125, 0.15, 1]
        let x = keyframeAnimation(
            keyPath: "transform.translation.x",
            values: [0, 1.4, -2.1, 2.1, -1.4, 1.0, 0, 0],
            keyTimes: keyTimes
        )
        let y = keyframeAnimation(
            keyPath: "transform.translation.y",
            values: [0, 0.4, 0.7, 0.5, 0.7, 0.3, 0, 0],
            keyTimes: keyTimes
        )
        let rotation = keyframeAnimation(
            keyPath: "transform.rotation.z",
            values: [0, 0.25, -0.52, 0.52, -0.35, 0.18, 0, 0].map { $0 * .pi / 180 },
            keyTimes: keyTimes
        )
        let scale = keyframeAnimation(
            keyPath: "transform.scale",
            values: [1, 1.002, 1.004, 1.004, 1.003, 1.001, 1, 1],
            keyTimes: keyTimes
        )
        let glow = keyframeAnimation(
            keyPath: "shadowOpacity",
            values: [0.08, 0.18, 0.28, 0.24, 0.22, 0.15, 0.08, 0.08],
            keyTimes: keyTimes
        )

        let group = CAAnimationGroup()
        group.animations = [x, y, rotation, scale, glow]
        group.duration = 3.1
        group.timingFunction = CAMediaTimingFunction(name: .linear)
        return group
    }

    private func basicAnimation(
        keyPath: String,
        from: Any,
        to: Any
    ) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        return animation
    }

    private func keyframeAnimation(
        keyPath: String,
        values: [Any],
        keyTimes: [NSNumber]
    ) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = keyTimes
        animation.calculationMode = .linear
        return animation
    }
}

private struct NewsImpactAnimatedScoreOrb: NSViewRepresentable {
    let value: Int
    let tint: Color
    let style: NewsImpactOrbMotionStyle
    let paused: Bool

    func makeNSView(context: Context) -> NewsImpactScoreOrbHostView {
        let resolvedTint = NSColor(tint).usingColorSpace(.deviceRGB) ?? NSColor(tint)
        let view = NewsImpactScoreOrbHostView(value: value, tint: resolvedTint)
        view.update(value: value, tint: resolvedTint, style: style, paused: paused)
        return view
    }

    func updateNSView(_ nsView: NewsImpactScoreOrbHostView, context: Context) {
        let resolvedTint = NSColor(tint).usingColorSpace(.deviceRGB) ?? NSColor(tint)
        nsView.update(value: value, tint: resolvedTint, style: style, paused: paused)
    }

    static func dismantleNSView(_ nsView: NewsImpactScoreOrbHostView, coordinator: ()) {
        nsView.stopAnimation()
    }
}

private struct NewsImpactScoreCapsule: View {
    private typealias MotionStyle = NewsImpactOrbMotionStyle

    private struct MotionState {
        let x: CGFloat
        let y: CGFloat
        let rotation: Double
        let scale: CGFloat
        let glowOpacity: Double
        let glowRadius: CGFloat

        static let identity = MotionState(
            x: 0,
            y: 0,
            rotation: 0,
            scale: 1,
            glowOpacity: 0,
            glowRadius: 0
        )
    }

    var viewModel: PortfolioViewModel
    var showsAlgorithmEntry = false
    @State private var selectedDirection: NewsImpactDirection?
    @State private var pulsePhase = false
    @State private var hotStep = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        capsuleContent
        .sheet(item: $selectedDirection) { direction in
            if let score {
                NewsImpactEvidenceSheet(
                    score: score,
                    initialDirection: direction,
                    colorScheme: viewModel.marketColorScheme
                )
            }
        }
    }

    private var capsuleContent: some View {
        HStack(spacing: 17) {
            animatedScoreOrb

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("组合消息面")
                        .font(.caption.weight(.bold))
                        .tracking(1.2)
                        .foregroundStyle(.white.opacity(0.62))

                    Text(score?.teacherGrade ?? "待审查")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(tint.opacity(0.12), in: Capsule())
                        .overlay(Capsule().stroke(tint.opacity(0.30), lineWidth: 1))

                }

                Text(score?.directionTitle ?? "等待手动评分")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white.opacity(0.94))

                HStack(spacing: 7) {
                    NewsImpactDirectionButton(
                        direction: .positive,
                        itemCount: score?.positiveItemCount ?? 0,
                        pressure: score.map { Double($0.positiveIntensityPercent) / 100 },
                        tint: movementColor(1, scheme: viewModel.marketColorScheme)
                    ) {
                        selectedDirection = .positive
                    }
                    NewsImpactDirectionButton(
                        direction: .negative,
                        itemCount: score?.negativeItemCount ?? 0,
                        pressure: score.map { Double($0.negativeIntensityPercent) / 100 },
                        tint: movementColor(-1, scheme: viewModel.marketColorScheme)
                    ) {
                        selectedDirection = .negative
                    }

                    if showsAlgorithmEntry {
                        NavigationLink {
                            NewsImpactAlgorithmDemoView(formalScoreSnapshot: viewModel.newsImpactScore)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "function")
                                Text("算法审计")
                                Text(score?.algorithmVersion ?? NewsImpactScoringPolicy.version)
                                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.46))
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.42))
                            }
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white.opacity(0.72))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(.white.opacity(0.055), in: Capsule())
                            .overlay(Capsule().stroke(.white.opacity(0.09), lineWidth: 1))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .help("查看与本次消息面打分同源的算法复盘、审计轨迹与参数沙盘")
                        .accessibilityLabel("查看消息面算法演示与审计")
                    }
                }

                Text(evidenceText)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.54))
                    .lineLimit(1)

            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 7) {
                ScoreEvidencePill(label: "基准", value: "60")
                ScoreEvidencePill(label: score?.isIncrementalMethod == true ? "新增 / 沿用" : "送审语料", value: submittedCountText)
                ScoreEvidencePill(label: "模型置信", value: score?.confidence ?? "待生成")
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(
                    LinearGradient(
                        colors: [
                            tint.opacity(0.10),
                            Color.white.opacity(0.035),
                            Color.white.opacity(0.020)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
        )
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(tint.opacity(0.18), lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    private var animatedScoreOrb: some View {
        NewsImpactAnimatedScoreOrb(
            value: displayValue,
            tint: tint,
            style: motionStyle,
            paused: isMotionPaused
        )
        .frame(width: 84, height: 84)
    }

    private func scoreOrb(motion: MotionState) -> some View {
        ZStack {
            Circle()
                .fill(tint)
                .blur(radius: 12)
                .scaleEffect(0.82 + motion.glowRadius / 70)
                .opacity(motion.glowOpacity)

            ZStack {
                Circle()
                    .fill(.black.opacity(0.22))
                Circle()
                    .stroke(tint.opacity(0.30), lineWidth: 7)
                Circle()
                    .trim(from: 0, to: CGFloat(displayValue) / 100)
                    .stroke(
                        tint,
                        style: StrokeStyle(lineWidth: 4, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))

                VStack(spacing: -5) {
                    Text("\(displayValue)")
                        .font(.system(size: 37, weight: .black, design: .rounded))
                    Text("分")
                        .font(.caption2.weight(.bold))
                        .tracking(1)
                }
                .foregroundStyle(.white)
            }
            .frame(width: 78, height: 78)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "pencil.and.scribble")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(tint)
                    .padding(5)
                    .background(.black.opacity(0.78), in: Circle())
                    .overlay(Circle().stroke(tint.opacity(0.45), lineWidth: 1))
                    .offset(x: 3, y: 2)
            }
        }
        .offset(x: motion.x, y: motion.y)
        .rotationEffect(.degrees(motion.rotation))
        .scaleEffect(motion.scale, anchor: .center)
        .compositingGroup()
    }

    private var motionStyle: MotionStyle {
        guard score != nil, !viewModel.isNewsImpactReviewing else { return .steady }
        if displayValue <= 30 { return .hot }
        if displayValue >= 85 { return .elevated }
        return .breathing
    }

    private var isMotionPaused: Bool {
        reduceMotion || scenePhase != .active || motionStyle == .steady
    }

    private var currentMotionState: MotionState {
        guard !isMotionPaused else { return .identity }
        switch motionStyle {
        case .steady:
            return .identity
        case .breathing:
            return pulsePhase
                ? MotionState(
                    x: 0.55,
                    y: -1.05,
                    rotation: 0.12,
                    scale: 1.018,
                    glowOpacity: 0.26,
                    glowRadius: 18
                )
                : .identity
        case .hot:
            let phase = CGFloat(hotStep) / 3
            let force = min(abs(phase), 1)
            return MotionState(
                x: phase * 2.1,
                y: force * 0.72,
                rotation: Double(phase) * 0.52,
                scale: 1 + force * 0.004,
                glowOpacity: 0.08 + Double(force) * 0.20,
                glowRadius: 10 + force * 10
            )
        case .elevated:
            return pulsePhase
                ? MotionState(
                    x: 0.92,
                    y: -1.8,
                    rotation: 0.30,
                    scale: 1.026,
                    glowOpacity: 0.30,
                    glowRadius: 22
                )
                : .identity
        }
    }

    private var pulseAnimation: Animation? {
        guard !isMotionPaused else { return nil }
        switch motionStyle {
        case .breathing:
            return .easeInOut(duration: 2.4).repeatForever(autoreverses: true)
        case .elevated:
            return .easeInOut(duration: 2.1).repeatForever(autoreverses: true)
        case .steady, .hot:
            return nil
        }
    }

    private var hotAnimationTaskID: String {
        "\(motionStyle)-\(isMotionPaused)"
    }

    private func restartPulse() {
        withAnimation(nil) {
            pulsePhase = false
            if motionStyle != .hot {
                hotStep = 0
            }
        }
        guard !isMotionPaused, motionStyle == .breathing || motionStyle == .elevated else {
            return
        }
        DispatchQueue.main.async {
            pulsePhase = true
        }
    }

    @MainActor
    private func runHotAnimationIfNeeded() async {
        guard !isMotionPaused, motionStyle == .hot else { return }

        let burst = [2, -3, 3, -2, 2, -1, 0]
        while !Task.isCancelled {
            for step in burst {
                guard !Task.isCancelled else { return }
                hotStep = step
                try? await Task.sleep(for: .milliseconds(65))
            }
            hotStep = 0
            try? await Task.sleep(for: .milliseconds(2_150))
        }
    }

    private var tint: Color {
        guard let score, score.delta != 0 else {
            return Color(red: 0.80, green: 0.68, blue: 0.42)
        }
        return movementColor(Double(score.delta), scheme: viewModel.marketColorScheme)
    }

    private var evidenceText: String {
        guard let score else {
            return "当前显示 60 分基准；点击刷新后才调用独立评分模型"
        }
        if score.isLegacyMethod {
            return "旧版评分记录 · 重新刷新后显示完整强度因子与原始语料"
        }
        if score.isIncrementalMethod {
            return "API 新增初审 \(score.incrementalItemCount) 条 · 本地沿用 \(score.retainedItemCount) 条 · 合并为 \(score.eventCount) 个独立事件"
        }
        return "已核验 \(score.relatedItemCount) 条原始语料 · 合并为 \(score.eventCount) 个独立事件 · \(score.generatedAt.formatted(.dateTime.month().day().hour().minute()))"
    }

    private var score: NewsImpactScore? {
        viewModel.newsImpactScore
    }

    private var displayValue: Int {
        score?.value ?? 60
    }

    private var submittedCountText: String {
        guard let score else { return "待生成" }
        if score.isIncrementalMethod {
            return "\(score.incrementalItemCount) / \(score.retainedItemCount)"
        }
        return "\(score.submittedItemCount)/\(score.windowItemCount)"
    }
}

private struct NewsImpactDirectionButton: View {
    let direction: NewsImpactDirection
    let itemCount: Int
    let pressure: Double?
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: direction.symbolName)
                    .font(.caption2.weight(.bold))
                Text("\(direction.title) \(itemCount)")
                if let pressure {
                    Text("· \(pressure.formatted(.percent.precision(.fractionLength(0))))")
                        .foregroundStyle(.white.opacity(0.58))
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white.opacity(0.42))
            }
            .font(.caption2.weight(.bold))
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(tint.opacity(0.11), in: Capsule())
            .overlay(Capsule().stroke(tint.opacity(0.28), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(pressure == nil)
        .opacity(pressure == nil ? 0.45 : 1)
        .help("查看\(direction.title)事件、原始新闻与评分因子")
        .accessibilityLabel("查看\(direction.title)证据，共 \(itemCount) 条新闻")
    }
}

private struct ScoreEvidencePill: View {
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .foregroundStyle(.white.opacity(0.46))
            Text(value)
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.86))
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(.white.opacity(0.055), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.07), lineWidth: 1))
    }
}

private enum NewsImpactEvidenceFilter: String, CaseIterable, Identifiable {
    case all
    case positive
    case negative

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .positive: return "利好"
        case .negative: return "利空"
        }
    }
}

private struct NewsImpactEvidenceSheet: View {
    let score: NewsImpactScore
    let colorScheme: MarketColorScheme
    @State private var filter: NewsImpactEvidenceFilter
    @Environment(\.dismiss) private var dismiss

    init(score: NewsImpactScore, initialDirection: NewsImpactDirection, colorScheme: MarketColorScheme) {
        self.score = score
        self.colorScheme = colorScheme
        _filter = State(initialValue: initialDirection == .positive ? .positive : .negative)
    }

    var body: some View {
        ZStack {
            Color(red: 0.025, green: 0.032, blue: 0.052).ignoresSafeArea()

            VStack(spacing: 0) {
                header
                Divider().overlay(.white.opacity(0.08))

                ZStack {
                    // Keep each native scroll view mounted so it retains its own position.
                    ForEach(NewsImpactEvidenceFilter.allCases) { pane in
                        let isSelected = pane == filter
                        evidencePane(pane)
                            .opacity(isSelected ? 1 : 0)
                            .zIndex(isSelected ? 1 : 0)
                            .allowsHitTesting(isSelected)
                            .disabled(!isSelected)
                            .accessibilityHidden(!isSelected)
                    }
                }
            }
        }
        .frame(minWidth: 760, idealWidth: 820, minHeight: 620, idealHeight: 720)
    }

    private func evidencePane(_ pane: NewsImpactEvidenceFilter) -> some View {
        let evidence = filteredEvidence(for: pane)

        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                summaryStrip

                if score.isLegacyMethod {
                    Label("这是旧版评分记录，仅保留了核验标题。点击主界面的“刷新评分”后，才会生成强度、相关性、时效、仓位暴露与贡献拆解。", systemImage: "clock.arrow.circlepath")
                        .font(.caption)
                        .foregroundStyle(.orange.opacity(0.92))
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.orange.opacity(0.2), lineWidth: 1))
                }

                if evidence.isEmpty {
                    ContentUnavailableView(
                        "暂无\(pane.title)证据",
                        systemImage: "doc.text.magnifyingglass",
                        description: Text("模型只会保留能回查到本次 48 小时原始语料、并能验证持仓传导关系的事件。")
                    )
                    .frame(maxWidth: .infinity, minHeight: 260)
                } else {
                    ForEach(evidence) { item in
                        NewsImpactEvidenceCard(
                            evidence: item,
                            isLegacy: score.isLegacyMethod,
                            colorScheme: colorScheme
                        )
                    }
                }

                NewsImpactMethodCard()
            }
            .padding(18)
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            VStack(spacing: -3) {
                Text("\(score.value)")
                    .font(.system(size: 30, weight: .black, design: .rounded))
                Text("消息面分")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.52))
            }
            .frame(width: 68, height: 60)
            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 13))

            VStack(alignment: .leading, spacing: 4) {
                Text("消息面影响审查")
                    .font(.title3.weight(.bold))
                Text("\(score.modelName) · \(score.algorithmVersion) · \(score.generatedAt.formatted(.dateTime.year().month().day().hour().minute())) · 只看近 \(score.windowHours) 小时")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.52))
                Text(score.auditRunID)
                    .font(.caption2.monospaced().weight(.semibold))
                    .foregroundStyle(.cyan.opacity(0.72))
            }

            Spacer()

            Picker("证据方向", selection: $filter) {
                ForEach(NewsImpactEvidenceFilter.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 220)

            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .frame(width: 28, height: 28)
                    .background(.white.opacity(0.07), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭消息面证据")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var summaryStrip: some View {
        HStack(spacing: 9) {
            NewsImpactSummaryMetric(title: "基准", value: "60", tint: .white)
            NewsImpactSummaryMetric(
                title: "净影响",
                value: score.delta == 0 ? "0 分" : String(format: "%+.0f 分", Double(score.delta)),
                tint: movementColor(Double(score.delta), scheme: colorScheme)
            )
            NewsImpactSummaryMetric(
                title: "利好强度",
                value: score.isLegacyMethod ? "待刷新" : "\(score.positiveIntensityPercent)%",
                tint: movementColor(1, scheme: colorScheme)
            )
            NewsImpactSummaryMetric(
                title: "利空强度",
                value: score.isLegacyMethod ? "待刷新" : "\(score.negativeIntensityPercent)%",
                tint: movementColor(-1, scheme: colorScheme)
            )
            NewsImpactSummaryMetric(
                title: score.isIncrementalMethod ? "新增 / 沿用" : "送审语料",
                value: score.isIncrementalMethod
                    ? "\(score.incrementalItemCount) / \(score.retainedItemCount)"
                    : "\(score.submittedItemCount)/\(score.windowItemCount)",
                tint: .cyan
            )
            NewsImpactSummaryMetric(title: "模型置信", value: score.confidence, tint: .purple)
        }
    }

    private func filteredEvidence(for pane: NewsImpactEvidenceFilter) -> [NewsImpactEvidence] {
        switch pane {
        case .all:
            return score.evidence.sorted { abs($0.scorePointContribution) > abs($1.scorePointContribution) }
        case .positive:
            return score.positiveEvidence
        case .negative:
            return score.negativeEvidence
        }
    }
}

private struct NewsImpactSummaryMetric: View {
    let title: String
    let value: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.46))
            Text(value)
                .font(.caption.monospacedDigit().weight(.bold))
                .foregroundStyle(tint.opacity(0.92))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(.white.opacity(0.065), lineWidth: 1))
    }
}

private struct NewsImpactEvidenceCard: View {
    let evidence: NewsImpactEvidence
    let isLegacy: Bool
    let colorScheme: MarketColorScheme

    private var tint: Color {
        movementColor(evidence.direction == .positive ? 1 : -1, scheme: colorScheme)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: evidence.direction.symbolName)
                    .font(.caption.weight(.black))
                    .foregroundStyle(tint)
                    .frame(width: 26, height: 26)
                    .background(tint.opacity(0.12), in: Circle())

                VStack(alignment: .leading, spacing: 5) {
                    Text(evidence.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white.opacity(0.94))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Text(evidence.origin.title)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(tint.opacity(0.88))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(tint.opacity(0.10), in: Capsule())
                            .overlay(Capsule().stroke(tint.opacity(0.20), lineWidth: 1))

                        Text("\(evidence.source) · \(evidence.publishedAt.formatted(.dateTime.month().day().hour().minute())) · \(evidence.newsCount) 条原始语料合并")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.48))
                    }
                }

                Spacer(minLength: 8)

                if !isLegacy {
                    Text(String(format: "%+.1f 分", evidence.scorePointContribution))
                        .font(.callout.monospacedDigit().weight(.black))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(tint.opacity(0.11), in: Capsule())
                }
            }

            if !evidence.rationale.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Text("模型判断")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(tint)
                    Text(evidence.rationale)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !evidence.affectedExposures.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text("影响持仓")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white.opacity(0.46))
                    Text(evidence.affectedExposures.map { exposure in
                        "\(exposure.name)（\(exposure.symbol)，\(exposure.weight.formatted(.percent.precision(.fractionLength(2))))）"
                    }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.76))
                }
            }

            if !isLegacy {
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 7) {
                    GridRow {
                        NewsImpactFactorCell(title: "事件强度", value: "\(evidence.impact)/5")
                        NewsImpactFactorCell(title: "持仓相关", value: evidence.relevance.formatted(.percent.precision(.fractionLength(0))))
                        NewsImpactFactorCell(title: "判断可信", value: evidence.modelConfidence.formatted(.percent.precision(.fractionLength(0))))
                        NewsImpactFactorCell(title: "信息新颖", value: evidence.novelty.formatted(.percent.precision(.fractionLength(0))))
                    }
                    GridRow {
                        NewsImpactFactorCell(title: "时效权重", value: evidence.recencyWeight.formatted(.percent.precision(.fractionLength(0))))
                        NewsImpactFactorCell(title: "仓位暴露", value: evidence.impactedExposure.formatted(.percent.precision(.fractionLength(2))))
                        NewsImpactFactorCell(title: "来源确认", value: String(format: "×%.2f", evidence.corroboration))
                        NewsImpactFactorCell(title: "传导 / 周期", value: "\(evidence.transmission.title) · \(evidence.horizon.title)")
                    }
                    let breakdown = NewsImpactScoringPolicy.eventBreakdown(for: evidence)
                    GridRow {
                        NewsImpactFactorCell(title: "来源先验", value: breakdown.sourceQuality.formatted(.percent.precision(.fractionLength(0))))
                        NewsImpactFactorCell(title: "加权语义核", value: breakdown.semanticScore.formatted(.percent.precision(.fractionLength(1))))
                        NewsImpactFactorCell(title: "暴露因子", value: String(format: "×%.3f", breakdown.exposureFactor))
                        NewsImpactFactorCell(title: "传导折扣", value: String(format: "×%.2f", breakdown.transmissionMultiplier))
                    }
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("对应原始新闻")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.5))
                ForEach(evidence.articles) { article in
                    NewsImpactRawArticleRow(article: article)
                }
            }
        }
        .padding(14)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(tint.opacity(0.18), lineWidth: 1))
    }
}

private struct NewsImpactFactorCell: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.42))
            Text(value)
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white.opacity(0.82))
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct NewsImpactRawArticleRow: View {
    let article: NewsImpactArticle
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            guard article.url.scheme == "http" || article.url.scheme == "https" else { return }
            openURL(article.url)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(article.source)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.cyan.opacity(0.86))
                    Text(article.publishedAt.formatted(.dateTime.month().day().hour().minute()))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.38))
                    Spacer()
                    if article.url.scheme == "http" || article.url.scheme == "https" {
                        Image(systemName: "arrow.up.right.square")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.42))
                    }
                }
                Text(article.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.86))
                    .fixedSize(horizontal: false, vertical: true)
                if let summary = article.summary, !summary.isEmpty {
                    Text(summary)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.58))
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.black.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(.white.opacity(0.055), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(article.url.scheme != "http" && article.url.scheme != "https")
        .textSelection(.enabled)
    }
}

private struct NewsImpactMethodCard: View {
    var body: some View {
        DisclosureGroup {
            FormattedMessageText(markdown: """
            ### \(NewsImpactScoringPolicy.version) 评分路径
            1. 大模型只做近 **48 小时**原始语料的金融语义审查，把重复报道聚合成独立事件；不得直接输出总分。
            2. App 本地先验证新闻编号、持仓代码和质量门控，再计算语义核：**事件强度 30% + 持仓相关 25% + 判断可信 20% + 信息新颖 15% + 来源先验 10%**。
            3. 语义核继续乘以按事件周期设置的指数时间衰减、仓位暴露、传导折扣与多源确认；单事件贡献上限为 **0.85**。
            4. 同方向压力使用 `1 − exp(−1.25 × Σ事件贡献)` 饱和，避免新闻越多就无限堆分；利好与利空先抵消，再从 **60 分基准**映射到 0–100。上行区间 40 分、下行区间 60 分，体现风险优先。

            > 分数反映消息面对当前组合的相对影响，不代表未来收益，也不是买卖建议。
            """)
            .padding(.top, 10)
        } label: {
            Label("评分方法与边界", systemImage: "function")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white.opacity(0.72))
        }
        .padding(14)
        .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(.white.opacity(0.06), lineWidth: 1))
    }
}

private struct NewsGuideMarkdownText: View {
    let text: String
    let isPlaceholder: Bool
    let lineSpacing: CGFloat

    var body: some View {
        NewsGuideAppKitText(
            attributedText: Self.attributedText(
                text,
                isPlaceholder: isPlaceholder,
                pointSize: isPlaceholder ? 15 : 22,
                lineSpacing: lineSpacing
            )
        )
            .equatable()
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            .padding(.trailing, 10)
    }

    static func attributedText(
        _ source: String,
        isPlaceholder: Bool,
        pointSize: CGFloat,
        lineSpacing: CGFloat
    ) -> NSAttributedString {
        let displayText = Self.leftAlignedParagraphText(source)
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .left
        paragraphStyle.lineSpacing = lineSpacing
        paragraphStyle.lineBreakMode = .byWordWrapping

        var attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont(name: "STSongti-SC-Regular", size: pointSize)
                ?? NSFont.systemFont(ofSize: pointSize),
            .foregroundColor: NSColor.white.withAlphaComponent(isPlaceholder ? 0.54 : 0.90),
            .paragraphStyle: paragraphStyle
        ]
        if !isPlaceholder {
            // 2.1.7 used a -0.08 block shear. Applying the matching magnitude as
            // per-glyph obliqueness preserves its visual angle without line drift.
            attributes[.obliqueness] = 0.08
        }

        return NSAttributedString(
            string: Self.plainTextFallback(displayText),
            attributes: attributes
        )
    }

    private static func leftAlignedParagraphText(_ source: String) -> String {
        let firstLineIndent = "\u{3000}\u{3000}"

        return source
            .components(separatedBy: .newlines)
            .map { line in
                let paragraph = line.trimmingCharacters(in: .whitespaces)
                return paragraph.isEmpty ? "" : firstLineIndent + paragraph
            }
            .joined(separator: "\n")
    }

    private static func plainTextFallback(_ source: String) -> String {
        source
            .replacingOccurrences(of: #"(?m)^#{1,6}\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?m)^>\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\*\*(.*?)\*\*"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"__(.*?)__"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"`([^`]*)`"#, with: "$1", options: .regularExpression)
    }
}

private struct NewsGuideAppKitText: NSViewRepresentable, Equatable {
    let attributedText: NSAttributedString

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.attributedText.isEqual(to: rhs.attributedText)
    }

    func makeNSView(context: Context) -> NSTextView {
        let textView = NSTextView(frame: .zero)
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.wantsLayer = true
        textView.layer?.masksToBounds = true
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        apply(attributedText, to: textView)
        return textView
    }

    func updateNSView(_ textView: NSTextView, context: Context) {
        guard !textView.attributedString().isEqual(to: attributedText) else { return }
        apply(attributedText, to: textView)
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView textView: NSTextView,
        context: Context
    ) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        let measuredRect = attributedText.boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return CGSize(width: width, height: ceil(measuredRect.height))
    }

    private func apply(_ attributedText: NSAttributedString, to textView: NSTextView) {
        textView.textStorage?.setAttributedString(attributedText)
        textView.invalidateIntrinsicContentSize()
        textView.needsLayout = true
        textView.needsDisplay = true
    }
}

private struct NewsGuideRule: View {
    var body: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(Color(red: 0.70, green: 0.82, blue: 0.92).opacity(0.44))
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(maxWidth: 120)
        }
        .frame(height: 1)
    }
}

private func aiNewsGuideDateText(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.dateFormat = "yyyy年M月d日"
    return formatter.string(from: date)
}

private func aiNewsGuideWeekdayText(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.dateFormat = "EEEE"
    return formatter.string(from: date)
}

private func aiNewsGuideTimeText(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: date)
}

private struct NewsCenterTitle: View {
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.cyan)

            VStack(alignment: .leading, spacing: 3) {
                Text("新闻中心")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.primary)
                Text("捕捉全球消息面最新动向")
                    .font(.caption)
                    .foregroundStyle(Color.primary.opacity(0.66))
            }
        }
    }
}

private struct NewsToolbar: View {
    var viewModel: PortfolioViewModel
    @State private var isShowingAISummary = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 9) {
            HStack(spacing: 10) {
                Button {
                    Task { await viewModel.fetchLatestNews() }
                } label: {
                    Label("刷新新闻", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
                .disabled(viewModel.isNewsFetching)
            }

            Button {
                isShowingAISummary.toggle()
            } label: {
                Label("AI新闻摘要", systemImage: "sparkles")
            }
            .buttonStyle(.bordered)
            .tint(.cyan)
            .popover(isPresented: $isShowingAISummary, arrowEdge: .bottom) {
                AINewsSummaryPopover(viewModel: viewModel)
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .frame(maxWidth: 330, alignment: .trailing)
    }
}

private struct AINewsSummaryPopover: View {
    var viewModel: PortfolioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("AI 新闻摘要", systemImage: "sparkles").font(.headline)
                Spacer()
                Button {
                    Task { await viewModel.compressNewsCorpusForAnalysis() }
                } label: {
                    if viewModel.isNewsCorpusCompressing {
                        Label("生成中", systemImage: "hourglass")
                    } else {
                        Label("重新生成", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
                .disabled(viewModel.newsCorpusItems.isEmpty || viewModel.isNewsCorpusCompressing)
            }

            if let error = viewModel.newsCompressionErrorMessage {
                Text(error).font(.caption).foregroundStyle(.orange)
            }

            if let digest = viewModel.newsCorpusDigest {
                Text("\(digest.createdAt.formatted(.dateTime.month().day().hour().minute())) · \(digest.sourceItemCount) 条语料")
                    .font(.caption2)
                    .foregroundStyle(.cyan.opacity(0.72))

                ScrollView {
                    FormattedMessageText(markdown: digest.summary.limited(to: 8_000))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 410)
            } else {
                Text("暂无摘要")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.82))
                    .frame(maxWidth: .infinity, minHeight: 180, alignment: .center)
            }
        }
        .padding(16)
        .frame(width: 620, height: 540, alignment: .topLeading)
        .background(.black.opacity(0.88))
    }
}

private struct MarketClockStrip: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 8) {
                ClockBadge(title: "北京", timeZoneID: "Asia/Shanghai", date: context.date)
                ClockBadge(title: "美东", timeZoneID: "America/New_York", date: context.date)
            }
        }
    }
}

private struct ClockBadge: View {
    let title: String
    let timeZoneID: String
    let date: Date

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.62))
            Text(timeString)
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white.opacity(0.88))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(.white.opacity(0.07), lineWidth: 1)
        )
    }

    private var timeString: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: timeZoneID)
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }
}

private struct NewsHistoryEntryCard: View {
    var viewModel: PortfolioViewModel
    @State private var isShowingHistory = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("历史新闻语料库")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("全量留存 \(viewModel.newsCorpusItems.count) 条，持仓相关新闻独立留存 \(viewModel.holdingNewsItems.count)/100 条")
                    .font(.caption)
                    .foregroundStyle(Color.primary.opacity(0.60))
            }

            Spacer()

            Button {
                isShowingHistory.toggle()
            } label: {
                Label("查看历史", systemImage: "archivebox")
            }
            .buttonStyle(.borderedProminent)
            .tint(.cyan)
            .popover(isPresented: $isShowingHistory, arrowEdge: .bottom) {
                NewsHistoryPopover(viewModel: viewModel)
            }
        }
        .padding(16)
        .glassCard()
    }
}

private struct NewsHistoryPopover: View {
    var viewModel: PortfolioViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var isShowingDigest = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                CardTitle(systemName: "archivebox", title: "历史新闻", subtitle: "本地语料库")
                Spacer()
                Text("\(viewModel.newsCorpusItems.count) 条")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(Color.primary.opacity(0.62))

                Button("完成") { dismiss() }

                Button {
                    Task { await viewModel.compressNewsCorpusForAnalysis() }
                } label: {
                    if viewModel.isNewsCorpusCompressing {
                        Label("压缩中", systemImage: "hourglass")
                    } else {
                        Label("自压缩", systemImage: "sparkles")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
                .disabled(viewModel.newsCorpusItems.isEmpty || viewModel.isNewsCorpusCompressing)
                .help("调用当前大模型审阅并压缩新闻语料，仅供分析使用")

                Button {
                    isShowingDigest.toggle()
                } label: {
                    Label("查看压缩", systemImage: "doc.text.magnifyingglass")
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.newsCorpusDigest == nil)
                .help("查看分析工具当前读取的压缩语料")
                .popover(isPresented: $isShowingDigest, arrowEdge: .bottom) {
                    NewsCorpusDigestPopover(digest: viewModel.newsCorpusDigest)
                }

                Button {
                    withAnimation(.snappy) {
                        viewModel.deleteAllNewsCorpusItems()
                    }
                } label: {
                    Label("一键删除", systemImage: "trash.fill")
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .disabled(viewModel.newsCorpusItems.isEmpty)
                .help("删除全部历史新闻语料")
            }

            if let error = viewModel.newsCompressionErrorMessage {
                Text(error).font(.caption).foregroundStyle(.orange)
            }

            if let digest = viewModel.newsCorpusDigest {
                Text("已压缩 \(digest.sourceItemCount) 条 · \(digest.createdAt.formatted(.dateTime.month().day().hour().minute()))")
                    .font(.caption2)
                    .foregroundStyle(.cyan.opacity(0.72))
            }

            if viewModel.newsCorpusItems.isEmpty {
                Text("暂无历史新闻语料。")
                    .font(.callout)
                    .foregroundStyle(Color.primary.opacity(0.70))
                    .frame(maxWidth: .infinity, minHeight: 180, alignment: .center)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(viewModel.newsCorpusItems) { item in
                            HistoricalNewsRow(item: item, viewModel: viewModel)
                            if item.id != viewModel.newsCorpusItems.last?.id {
                                Divider().overlay(Color.primary.opacity(0.07))
                            }
                        }
                    }
                }
                .frame(height: 470)
            }
        }
        .padding(16)
        .frame(width: 640, height: 560, alignment: .topLeading)
        .background(.black.opacity(0.86))
    }
}

private struct NewsCorpusDigestPopover: View {
    let digest: NewsCorpusDigest?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                CardTitle(systemName: "doc.text.magnifyingglass", title: "压缩语料", subtitle: "分析工具读取的摘要")
                Spacer()
                if let digest {
                    Text("\(digest.sourceItemCount) 条")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Color.primary.opacity(0.62))
                }
            }

            if let digest {
                Text("生成于 \(digest.createdAt.formatted(.dateTime.year().month().day().hour().minute()))。仅影响分析上下文，不影响新闻列表。")
                    .font(.caption2)
                    .foregroundStyle(.cyan.opacity(0.72))

                ScrollView {
                    FormattedMessageText(markdown: digest.summary.limited(to: 8_000))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 410)
            } else {
                Text("尚未生成压缩语料。")
                    .font(.callout)
                    .foregroundStyle(Color.primary.opacity(0.70))
                    .frame(maxWidth: .infinity, minHeight: 180, alignment: .center)
            }
        }
        .padding(16)
        .frame(width: 600, height: 520, alignment: .topLeading)
        .background(.black.opacity(0.88))
    }
}

private struct HistoricalNewsRow: View {
    let item: MarketNewsItem
    var viewModel: PortfolioViewModel

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Link(destination: item.url) {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.cyan)
                    .frame(width: 26, height: 26)
                    .background(.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .help("打开原文")

            VStack(alignment: .leading, spacing: 6) {
                Text(item.title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 8) {
                    Text(item.publishedAt.formatted(.dateTime.year().month().day().hour().minute()))
                    Text(item.source.rawValue)
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(Color.primary.opacity(0.56))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                withAnimation(.snappy) {
                    viewModel.deleteNewsCorpusItem(item)
                }
            } label: {
                Image(systemName: "trash.fill")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.primary.opacity(0.56))
            .help("删除这条历史新闻")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 11)
    }
}

private struct NewsRow: View {
    let item: MarketNewsItem
    var matchedKeywords: [String] = []

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Link(destination: item.url) {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.cyan)
                    .frame(width: 26, height: 26)
                    .background(.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .help("打开原文")

            VStack(alignment: .leading, spacing: 6) {
                if matchedKeywords.isEmpty {
                    Text(item.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(highlightedTitle)
                        .font(.callout.weight(.semibold))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                HStack(spacing: 8) {
                    Text(item.publishedAt.formatted(.dateTime.month().day().hour().minute()))
                    Text(item.source.rawValue)
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(Color.primary.opacity(0.56))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 11)
    }

    private var highlightedTitle: AttributedString {
        let attributed = NSMutableAttributedString(
            string: item.title,
            attributes: [
                .foregroundColor: NSColor.white
            ]
        )
        for keyword in matchedKeywords {
            let escaped = NSRegularExpression.escapedPattern(for: keyword)
            guard let regex = try? NSRegularExpression(pattern: escaped, options: [.caseInsensitive]) else { continue }
            let range = NSRange(location: 0, length: (item.title as NSString).length)
            regex.matches(in: item.title, range: range).forEach { match in
                attributed.addAttributes(
                    [
                        .foregroundColor: NSColor(calibratedRed: 0.62, green: 0.86, blue: 0.92, alpha: 1),
                        .backgroundColor: NSColor(calibratedRed: 0.10, green: 0.32, blue: 0.38, alpha: 0.28),
                        .underlineStyle: NSUnderlineStyle.single.rawValue,
                        .underlineColor: NSColor(calibratedRed: 0.45, green: 0.78, blue: 0.84, alpha: 0.46)
                    ],
                    range: match.range
                )
            }
        }
        return AttributedString(attributed)
    }
}

private struct DataLogCard: View {
    var viewModel: PortfolioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(systemName: "clock.arrow.circlepath", title: "行情日志", subtitle: "数据来源时间")

            ForEach(viewModel.logs) { log in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(log.source)
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundStyle(.cyan)
                        Spacer()
                        Text(log.time.formatted(.dateTime.month().day().hour().minute().second()))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.primary.opacity(0.66))
                    }
                    Text(log.summary)
                        .font(.caption)
                        .foregroundStyle(Color.primary.opacity(0.82))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 7)
                Divider().overlay(Color.primary.opacity(0.06))
            }
        }
        .padding(16)
        .glassCard()
    }
}

private struct TransactionEntryCard: View {
    var viewModel: PortfolioViewModel
    var initialSymbol: String?
    var onInitialSymbolWillDisplay: () -> Void
    var onInitialSymbolConsumed: () -> Void
    @State private var showingVoiceLedger = false
    @State private var kind: PortfolioTransactionKind = .buy
    @State private var symbol = ""
    @State private var name = ""
    @State private var shares = ""
    @State private var price = ""
    @State private var amount = ""
    @State private var note = ""
    @State private var transactionCurrency: Currency = .usd
    @State private var date = Date()
    @State private var shouldFocusSymbol = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                CardTitle(systemName: "square.and.pencil", title: "交易录入", subtitle: "入金 / 出金 / 买入 / 卖出")
                Spacer(minLength: 12)
                Button { showingVoiceLedger = true } label: {
                    Label("语音智能记账", systemImage: "mic.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.cyan)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .help("用语音生成记账草稿，核对后手动确认")
                .popover(isPresented: $showingVoiceLedger, arrowEdge: .top) {
                    VoiceLedgerSheet(viewModel: viewModel)
                }
            }

            TransactionInputFields(kind: $kind, symbol: $symbol, name: $name,
                shares: $shares, price: $price, amount: $amount, note: $note,
                currency: $transactionCurrency,
                focusSymbolOnAppear: shouldFocusSymbol)
            DatePicker("发生时间", selection: $date, displayedComponents: [.date, .hourAndMinute])

            HStack {
                Text(entryHint)
                    .font(.caption2)
                    .foregroundStyle(Color.primary.opacity(0.62))
                Spacer()
                Button {
                    withAnimation(.snappy) {
                        submit()
                    }
                } label: {
                    Label("记一笔", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
                .disabled(!canSubmit)
            }
        }
        .padding(16)
        .glassCard()
        .onChange(of: symbol) { _, _ in
            viewModel.clearTransactionError()
            if kind == .buy || kind == .sell {
                transactionCurrency = resolvedTransactionCurrency
            }
        }
        .onChange(of: kind) { _, newValue in
            viewModel.clearTransactionError()
            if newValue == .buy || newValue == .sell {
                transactionCurrency = resolvedTransactionCurrency
            }
        }
        .onChange(of: shares) { _, _ in viewModel.clearTransactionError() }
        .onChange(of: price) { _, _ in viewModel.clearTransactionError() }
        .onChange(of: amount) { _, _ in viewModel.clearTransactionError() }
        .onAppear {
            guard let initialSymbol, !initialSymbol.isEmpty else { return }
            onInitialSymbolWillDisplay()
            symbol = initialSymbol
            shouldFocusSymbol = true
            onInitialSymbolConsumed()
        }
    }

    private var entryHint: String {
        if let error = viewModel.transactionErrorMessage {
            return error
        }
        if kind == .buy {
            let total = decimal(shares) * decimal(price)
            let balance = viewModel.cashBalance(for: resolvedTransactionCurrency) - total
            if total.isFinite, total > 0, balance < 0 {
                return "记账后 \(resolvedTransactionCurrency.rawValue) 融资余额为 \(viewModel.displayNativeAmount(balance, currency: resolvedTransactionCurrency))。"
            }
            return "买入新代码后会自动加入行情池，例如 SPCX 会尝试抓取 usSPCX。"
        }
        if kind == .sell {
            let normalizedSymbol = TradingMarket.normalizedSymbol(symbol)
            let availableShares = viewModel.holdings.first(where: { $0.code == normalizedSymbol })?.shares ?? 0
            if decimal(shares) > availableShares + 0.000001 {
                return "卖出股数超过当前可用持仓（\(availableShares.formatted(.number.precision(.fractionLength(4)))) 股）。"
            }
            return "卖出会按当前平均成本扣减持仓成本。"
        }
        return "现金变动会直接影响总资产和现金占比。"
    }

    private var canSubmit: Bool {
        switch kind {
        case .deposit, .withdrawal:
            return decimal(amount) > 0
        case .buy:
            let total = decimal(shares) * decimal(price)
            return total.isFinite
                && !symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && decimal(shares) > 0
                && decimal(price) > 0
        case .sell:
            let normalizedSymbol = TradingMarket.normalizedSymbol(symbol)
            let availableShares = viewModel.holdings.first(where: { $0.code == normalizedSymbol })?.shares ?? 0
            return !normalizedSymbol.isEmpty
                && decimal(shares) > 0
                && decimal(shares) <= availableShares + 0.000001
                && decimal(price) > 0
        }
    }

    private var resolvedTransactionCurrency: Currency {
        if kind == .deposit || kind == .withdrawal {
            return transactionCurrency
        }
        return TradingMarket.inferred(from: symbol).currency
    }

    private func submit() {
        let didAdd = viewModel.addTransaction(
            kind: kind,
            symbol: symbol,
            name: name,
            shares: decimal(shares),
            price: decimal(price),
            amount: decimal(amount),
            note: note,
            currency: resolvedTransactionCurrency,
            date: date,
            preciseValues: PortfolioTransaction.CSVDecimals(
                shares: shares.trimmingCharacters(in: .whitespacesAndNewlines),
                price: price.trimmingCharacters(in: .whitespacesAndNewlines),
                amount: amount.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        )
        guard didAdd else { return }

        symbol = ""
        name = ""
        shares = ""
        price = ""
        amount = ""
        note = ""
        date = Date()
    }

    private func decimal(_ value: String) -> Double {
        guard let parsed = Double(value.trimmingCharacters(in: .whitespacesAndNewlines)), parsed.isFinite else {
            return 0
        }
        return parsed
    }
}

private struct ShareAmountSettingsCard: View {
    @Bindable var viewModel: PortfolioViewModel

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            CardTitle(systemName: "square.and.arrow.up", title: "分享卡片是否展示金额",
                      subtitle: "在时段收益、总收益、个股和已实现收益分享图中展示金额。周末的时段收益显示为周末变动。")
            Spacer(minLength: 12)
            Toggle("分享卡片是否展示金额", isOn: $viewModel.shareCardsShowAmounts)
                .toggleStyle(.switch).labelsHidden()
        }
        .padding(16)
        .glassCard()
    }
}

private struct MarketColorSettingsCard: View {
    @Bindable var viewModel: PortfolioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                CardTitle(systemName: "paintpalette", title: "涨跌颜色", subtitle: "行情、持仓、环球地图")
                Spacer(minLength: 12)
                Picker("涨跌颜色", selection: $viewModel.marketColorScheme) {
                    ForEach(MarketColorScheme.allCases) { scheme in
                        Text(scheme.title).tag(scheme)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 164)
            }

            MarketColorPreviewBoard(scheme: viewModel.marketColorScheme)
        }
        .padding(16)
        .glassCard()
    }
}

private struct MarketColorPreviewBoard: View {
    let scheme: MarketColorScheme

    var body: some View {
        VStack(spacing: 8) {
            MarketColorPreviewRow(
                symbol: "SPX",
                name: "标普500",
                value: "6,124.38",
                change: "+0.82%",
                color: movementColor(1, scheme: scheme),
                systemName: "arrow.up.right"
            )
            MarketColorPreviewRow(
                symbol: "IXIC",
                name: "纳斯达克",
                value: "19,870.20",
                change: "-0.46%",
                color: movementColor(-1, scheme: scheme),
                systemName: "arrow.down.right"
            )
        }
        .padding(10)
        .background(.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(.white.opacity(0.08), lineWidth: 1)
        )
    }
}

private struct MarketColorPreviewRow: View {
    let symbol: String
    let name: String
    let value: String
    let change: String
    let color: Color
    let systemName: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 24, height: 24)
                .background(color.opacity(0.14), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(symbol)
                    .font(.caption.monospaced().weight(.bold))
                    .foregroundStyle(.primary)
                Text(name)
                    .font(.caption2)
                    .foregroundStyle(Color.primary.opacity(0.58))
            }

            Spacer(minLength: 8)

            Text(value)
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(Color.primary.opacity(0.86))

            Text(change)
                .font(.caption.monospacedDigit().weight(.bold))
                .foregroundStyle(color)
                .frame(width: 68, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(color.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct CustomerNameSettingsCard: View {
    var viewModel: PortfolioViewModel
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(systemName: "person.crop.circle", title: "客户称呼", subtitle: "用于本地问候文案")

            HStack(spacing: 10) {
                PortfolioTextField(title: "当前称呼", text: $name, placeholder: "user")

                Button("保存") {
                    viewModel.updateCustomerName(name)
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
                .padding(.top, 20)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .glassCard()
        .onAppear {
            name = viewModel.customerName
        }
    }
}

private struct TransactionHistoryCard: View {
    var viewModel: PortfolioViewModel
    @State private var transactionPendingPermanentDeletion: PortfolioTransaction?
    @State private var filter = LedgerFilter.all

    private enum LedgerFilter: String, CaseIterable {
        case all = "全部", buy = "买入", sell = "卖出", cash = "出入金"

        func includes(_ kind: PortfolioTransactionKind) -> Bool {
            switch self {
            case .all: return true
            case .buy: return kind == .buy
            case .sell: return kind == .sell
            case .cash: return kind == .deposit || kind == .withdrawal
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(systemName: "list.bullet.clipboard", title: "交易流水", subtitle: "\(viewModel.transactions.count) 条")
            Picker("流水类型", selection: $filter) {
                ForEach(LedgerFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            if let error = viewModel.transactionErrorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            let entries = viewModel.transactions.filter { filter.includes($0.kind) }
            if entries.isEmpty {
                Text(viewModel.transactions.isEmpty ? "暂无流水记录" : "该分类下暂无流水")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                ForEach(entries) { transaction in
                    TransactionHistoryRow(
                        viewModel: viewModel,
                        transaction: transaction,
                        onRequestPermanentDeletion: {
                            transactionPendingPermanentDeletion = transaction
                        }
                    )
                }
            }
        }
        .padding(16)
        .glassCard()
        .alert(
            "彻底删除这条流水？",
            isPresented: deletionAlertIsPresented,
            presenting: transactionPendingPermanentDeletion
        ) { transaction in
            Button("取消", role: .cancel) {
                transactionPendingPermanentDeletion = nil
            }
            Button("彻底删除", role: .destructive) {
                withAnimation(.snappy) {
                    _ = viewModel.permanentlyDeleteTransaction(transaction)
                }
                transactionPendingPermanentDeletion = nil
            }
        } message: { _ in
            Text("删除后无法恢复，账户资产会按剩余流水重新计算。")
        }
    }

    private var deletionAlertIsPresented: Binding<Bool> {
        Binding(
            get: { transactionPendingPermanentDeletion != nil },
            set: { isPresented in
                if !isPresented {
                    transactionPendingPermanentDeletion = nil
                }
            }
        )
    }
}

private struct TransactionHistoryRow: View {
    var viewModel: PortfolioViewModel
    let transaction: PortfolioTransaction
    let onRequestPermanentDeletion: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(transaction.kind.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(kindColor(transaction.kind))
                .frame(width: 42, alignment: .leading)

            transactionDescription
            Spacer()
            transactionActions
        }
        .padding(10)
        .background(
            transaction.isVoided ? Color.red.opacity(0.05) : Color.white.opacity(0.04),
            in: RoundedRectangle(cornerRadius: 8)
        )
    }

    private var transactionDescription: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .strikethrough(transaction.isVoided, color: .white.opacity(0.7))
            if let subtitle {
                Text(subtitle)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.primary.opacity(0.62))
                    .strikethrough(transaction.isVoided, color: .white.opacity(0.7))
            }
            Text(transaction.date.formatted(.dateTime.year().month().day().hour().minute()))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(Color.primary.opacity(0.58))
        }
        .opacity(transaction.isVoided ? 0.48 : 1)
    }

    private var transactionActions: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(amount)
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.primary)
                .strikethrough(transaction.isVoided, color: .white.opacity(0.7))
            HStack(spacing: 8) {
                if transaction.isVoided {
                    Button {
                        withAnimation(.snappy) {
                            _ = viewModel.restoreTransaction(transaction)
                        }
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .help("恢复这条流水")
                    .accessibilityLabel("恢复这条流水")
                }

                Button {
                    withAnimation(.snappy) {
                        if transaction.isVoided {
                            onRequestPermanentDeletion()
                        } else {
                            _ = viewModel.voidTransaction(transaction)
                        }
                    }
                } label: {
                    Image(systemName: transaction.isVoided ? "trash.fill" : "minus.circle")
                }
                .help(transaction.isVoided ? "彻底删除这条流水" : "作废这条流水")
                .accessibilityLabel(transaction.isVoided ? "彻底删除这条流水" : "作废这条流水")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.white.opacity(0.56))
        }
    }

    private var title: String {
        switch transaction.kind {
        case .deposit, .withdrawal:
            return transaction.note.isEmpty ? "现金变动" : transaction.note
        case .buy, .sell:
            let resolvedName = transaction.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = resolvedName.isEmpty ? viewModel.tokenDisplayName(for: transaction.symbol) : resolvedName
            return displayName == transaction.symbol ? viewModel.tokenDisplayName(for: transaction.symbol) : displayName
        }
    }

    private var subtitle: String? {
        switch transaction.kind {
        case .deposit, .withdrawal:
            return nil
        case .buy, .sell:
            let price = viewModel.displayAmount(viewModel.valueInBaseCurrency(transaction.price, currency: transaction.currency))
            return "\(displayCode(for: transaction.symbol)) · \(transaction.shares.formatted(.number.precision(.fractionLength(4)))) 股 @ \(price)"
        }
    }

    private func displayCode(for symbol: String) -> String {
        if symbol.hasPrefix("HK") {
            return String(symbol.dropFirst(2))
        }
        return symbol
    }

    private var amount: String {
        switch transaction.kind {
        case .deposit, .withdrawal:
            return viewModel.displayAmount(viewModel.valueInBaseCurrency(transaction.amount, currency: transaction.currency))
        case .buy, .sell:
            return viewModel.displayAmount(viewModel.valueInBaseCurrency(transaction.shares * transaction.price, currency: transaction.currency))
        }
    }

    private func kindColor(_ kind: PortfolioTransactionKind) -> Color {
        switch kind {
        case .deposit, .sell: return .green
        case .withdrawal, .buy: return .red
        }
    }
}

private struct ManualPriceCard: View {
    var viewModel: PortfolioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            CardTitle(systemName: "slider.horizontal.3", title: "手动价格", subtitle: "按输入价格临时估值")

            ForEach(viewModel.holdingsByPositionSize) { holding in
                PriceInputRow(
                    holding: holding,
                    displayName: holdingDisplayName(holding),
                    displayCode: holdingDisplayCode(holding.code),
                    onCommit: { text in
                        withAnimation(.snappy) {
                            viewModel.updatePrice(for: holding.code, text: text)
                        }
                    }
                )
            }

            Text("个别持仓缺少行情时可录入估值，取得该持仓的新报价后自动更新。")
                .font(.caption2)
                .foregroundStyle(Color.primary.opacity(0.62))
        }
        .padding(16)
        .glassCard()
    }

    private func holdingDisplayName(_ holding: Holding) -> String {
        let name = holding.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name != holding.code {
            return name
        }
        return viewModel.tokenDisplayName(for: holding.code)
    }

    private func holdingDisplayCode(_ code: String) -> String {
        if code.hasPrefix("HK") {
            return String(code.dropFirst(2))
        }
        return code
    }
}

private struct PortfolioTextField: View {
    let title: String
    @Binding var text: String
    let placeholder: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.62))
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(.white.opacity(0.08), lineWidth: 1)
                )
        }
        .frame(maxWidth: .infinity)
    }
}

private struct IndexCard: View {
    var viewModel: PortfolioViewModel
    @State private var showsIndexConfiguration = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                CardTitle(systemName: "building.columns", title: "市场指数", subtitle: viewModel.marketIndexSubtitle)

                Spacer(minLength: 8)

                if viewModel.isGlobalIndexFetching {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.top, 5)
                        .help("正在刷新腾讯环球指数")
                }

                Button {
                    showsIndexConfiguration.toggle()
                } label: {
                    Image(systemName: "wrench.and.screwdriver")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.primary.opacity(0.66))
                        .frame(width: 26, height: 26)
                        .background(Color.primary.opacity(0.055), in: Circle())
                        .overlay(Circle().stroke(Color.primary.opacity(0.09), lineWidth: 1))
                }
                .buttonStyle(HoldingMetadataButtonStyle())
                .padding(.top, 1)
                .help("配置市场指数与天气样本")
                .accessibilityLabel("配置市场指数")
                .popover(isPresented: $showsIndexConfiguration, arrowEdge: .bottom) {
                    MarketIndexConfigurationPopover(viewModel: viewModel)
                }
            }

            if viewModel.selectedMarketIndexItems.isEmpty {
                ContentUnavailableView(
                    "尚未选择市场指数",
                    systemImage: "wrench.and.screwdriver",
                    description: Text("点击右上角的扳手，从 \(MarketIndexSelectionOption.all.count) 个全球指数中选择关注标的。")
                )
                .frame(maxWidth: .infinity, minHeight: 100)
            } else if viewModel.selectedMarketIndexItems.count <= 3 {
                ForEach(viewModel.selectedMarketIndexItems) { item in
                    ConfiguredMarketIndexRow(item: item, viewModel: viewModel, isGridCell: false)
                }
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 300), spacing: 10)],
                    spacing: 10
                ) {
                    ForEach(viewModel.selectedMarketIndexItems) { item in
                        ConfiguredMarketIndexRow(item: item, viewModel: viewModel, isGridCell: true)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

private struct ConfiguredMarketIndexRow: View {
    let item: MarketIndexDisplayItem
    var viewModel: PortfolioViewModel
    let isGridCell: Bool
    @State private var showsHistory = false

    private var supportsHistory: Bool {
        IndexMinuteHistoryService.yahooSymbols[item.id] != nil ||
            IndexMinuteHistoryService.tencentIndex(item.id) != nil
    }

    var body: some View {
        Group {
            if supportsHistory {
                Button {
                    showsHistory = true
                } label: {
                    rowContent
                }
                .buttonStyle(.plain)
                .accessibilityHint("打开指数历史走势图")
            } else {
                rowContent
                    .accessibilityHint("该指数暂无历史走势图")
            }
        }
        .sheet(isPresented: $showsHistory) {
            ConfiguredMarketIndexHistorySheet(item: item, viewModel: viewModel)
        }
    }

    private var rowContent: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text("\(item.symbol) · \(item.country)")
                    .font(.caption.monospaced())
                    .foregroundStyle(Color.primary.opacity(0.62))
                    .lineLimit(1)

                Text(item.weatherStatusTitle)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Color.primary.opacity(item.isWeatherEligible ? 0.58 : 0.38))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 4) {
                Text(priceText)
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(changeText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(changeColor)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, isGridCell ? 10 : 0)
        .padding(.vertical, isGridCell ? 9 : 7)
        .background {
            if isGridCell {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.white.opacity(0.035))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Color.primary.opacity(0.055), lineWidth: 1)
                    )
            }
        }
        .help("\(item.source)；\(item.weatherStatusTitle)")
        .accessibilityElement(children: .combine)
        .contentShape(Rectangle())
    }

    private var priceText: String {
        item.price?.formatted(.number.precision(.fractionLength(2))) ?? "等待行情"
    }

    private var changeText: String {
        guard let changePct = item.changePct else { return "--" }
        return viewModel.displayPercent(changePct)
    }

    private var changeColor: Color {
        guard let changePct = item.changePct else { return .white.opacity(0.38) }
        return movementColor(changePct, scheme: viewModel.marketColorScheme)
    }
}

private struct MarketIndexConfigurationPopover: View {
    var viewModel: PortfolioViewModel
    private let regions = ["美洲", "欧洲", "亚洲", "大洋洲"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "wrench.and.screwdriver.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.cyan.opacity(0.88))
                    .frame(width: 32, height: 32)
                    .background(.cyan.opacity(0.09), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text("配置市场指数")
                        .font(.headline.weight(.semibold))
                    Text("这里控制关注指数；天气样本可在市场天气卡片中单独设置")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Text("\(viewModel.selectedMarketIndexCodes.count) / \(MarketIndexSelectionOption.all.count)")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Label(
                "休市现货仍会展示；三大美股指数沿用既有正指与股指期货来源。",
                systemImage: "thermometer.medium"
            )
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    ForEach(regions, id: \.self) { region in
                        VStack(alignment: .leading, spacing: 7) {
                            Text(region)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)

                            ForEach(options(in: region)) { option in
                                let item = displayItem(for: option)
                                Toggle(isOn: selectionBinding(for: option)) {
                                    HStack(spacing: 8) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.name)
                                                .font(.subheadline.weight(.medium))
                                            Text("\(option.symbol) · \(option.country)")
                                                .font(.caption2.monospaced())
                                                .foregroundStyle(.secondary)
                                        }

                                        Spacer(minLength: 8)

                                        Text(item.isIndexFutures ? "期货参考" : item.stateTitle)
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .toggleStyle(.checkbox)
                                .help(option.usesExistingUSSource ? "沿用既有美股指数与股指期货来源" : item.source)
                            }
                        }
                    }
                }
                .padding(.trailing, 4)
            }

            Divider()

            HStack(spacing: 9) {
                Button("恢复三大美股") {
                    viewModel.resetMarketIndexSelection()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("全选 \(MarketIndexSelectionOption.all.count) 个") {
                    viewModel.selectAllMarketIndices()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button {
                    Task { await viewModel.refreshGlobalIndexQuotes(force: true) }
                } label: {
                    if viewModel.isGlobalIndexFetching {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("刷新行情", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(.cyan.opacity(0.82))
                .disabled(viewModel.isGlobalIndexFetching)
            }
        }
        .padding(15)
        .frame(width: 430, height: 560, alignment: .topLeading)
        .task {
            await viewModel.refreshGlobalIndexQuotes()
        }
    }

    private func options(in region: String) -> [MarketIndexSelectionOption] {
        MarketIndexSelectionOption.all.filter { $0.region == region }
    }

    private func displayItem(for option: MarketIndexSelectionOption) -> MarketIndexDisplayItem {
        viewModel.allMarketIndexDisplayItems.first(where: { $0.id == option.id })
            ?? MarketIndexDisplayItem(
                id: option.id,
                name: option.name,
                symbol: option.symbol,
                region: option.region,
                country: option.country,
                price: nil,
                changePct: nil,
                source: option.usesExistingUSSource ? "既有美股指数源" : "腾讯环球指数",
                stateTitle: "等待行情",
                isWeatherEligible: false,
                isIndexFutures: false
            )
    }

    private func selectionBinding(for option: MarketIndexSelectionOption) -> Binding<Bool> {
        Binding(
            get: { viewModel.selectedMarketIndexCodes.contains(option.id) },
            set: { viewModel.setMarketIndexSelection(option.id, isSelected: $0) }
        )
    }
}

private struct ConfiguredMarketIndexHistorySheet: View {
    let item: MarketIndexDisplayItem
    var viewModel: PortfolioViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .font(.title3.weight(.semibold))
                    Text("\(item.symbol) · \(item.country) · \(item.weatherStatusTitle)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 8) {
                Text(item.price?.formatted(.number.precision(.fractionLength(2))) ?? "等待行情")
                    .font(.title2.monospacedDigit().weight(.bold))
                if let changePct = item.changePct {
                    Text(viewModel.displayPercent(changePct))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(movementColor(changePct, scheme: viewModel.marketColorScheme))
                }
                Spacer()
                Text(item.source)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            MarketSecurityHistoryChart(
                subject: .index(item.id),
                color: movementColor(item.changePct ?? 0, scheme: viewModel.marketColorScheme),
                paused: viewModel.isQuoteFetchingPaused,
                height: 205,
                colorScheme: viewModel.marketColorScheme
            )
        }
        .padding(20)
        .frame(width: 570, alignment: .leading)
    }
}

private struct HoldingRow: View {
    let holding: Holding
    let quote: Quote?
    let isWeekendReference: Bool
    let weekendRegularSnapshot: Quote?
    let displayName: String
    let fullName: String?
    let displayCode: String
    let weight: Double
    let priceAmount: (Double) -> String
    let positionAmount: (Double) -> String
    let percent: (Double) -> String
    let ratio: (Double) -> String
    let colorScheme: MarketColorScheme
    var showShareAmounts = false
    var holdingDays: Int?
    var onShowChart: (() -> Void)? = nil
    @State private var showsRegularSessionOnly = false

    var body: some View {
        let displayMode: QuoteChangeMeasurementMode = showsRegularSessionOnly ? .regularSessionOnly : .selectedQuote
        let cardQuote = showsRegularSessionOnly ? (weekendRegularSnapshot ?? quote) : quote
        let measurement = QuoteChangeMeasurementResolver.resolve(
            quote: cardQuote, market: holding.market, mode: displayMode, isWeekendReference: isWeekendReference
        )
        let regularPrice = cardQuote?.regularSessionPrice
        let hasDisplayPrice = !showsRegularSessionOnly || (regularPrice?.isFinite == true && (regularPrice ?? 0) > 0)
        let displayValues = HoldingRowQuoteValueResolver.resolve(
            holding: holding,
            quote: cardQuote,
            currentPositionWeight: weight,
            mode: displayMode,
            phase: measurement.phase
        )
        let latestPrice = hasDisplayPrice ? priceAmount(displayValues.price) : "—"
        let unitCost = priceAmount(holding.cost)
        let changeTitle = measurement.phase.isWeekend ? "周末涨跌幅" : (showsRegularSessionOnly ? "常规时段涨跌幅" : "当日涨跌幅")
        let changePct: Double? = {
            if showsRegularSessionOnly { return hasDisplayPrice ? cardQuote?.regularSessionChangePct : nil }
            if measurement.phase.isWeekend {
                return QuoteChangeMeasurementResolver.weekendChangePct(for: quote, isReference: isWeekendReference)
            }
            return quote?.availability == .stale || quote?.changeBasis == .unknown ? nil : displayValues.dailyChangePct
        }()
        let changeText = changePct.map(percent) ?? "—"
        let shareSession = MarketSessionPresentation.forQuote(
            market: holding.market,
            phase: measurement.phase,
            isWeekendReference: isWeekendReference,
            at: Date()
        )

        VStack(spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(displayName)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(tint)
                            .lineLimit(1)
                        MarketTradingStatusCapsule(market: holding.market)
                        QuoteChangeMeasurementCapsule(
                            measurement: measurement,
                            isShowingRegularSessionOnly: showsRegularSessionOnly
                        ) {
                            showsRegularSessionOnly.toggle()
                        }
                        HoldingMetadataCapsule {
                            Image(systemName: "square.grid.2x2")
                            Text(holding.sector)
                                .lineLimit(1)
                        }
                        .help("所属行业：\(holding.sector)")
                        .accessibilityLabel("所属行业 \(holding.sector)")
                    }

                    Text(displayCode)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.primary.opacity(0.66))
                        .lineLimit(1)

                    if let fullName {
                        Text(fullName)
                            .font(.caption2)
                            .foregroundStyle(Color.primary.opacity(0.48))
                            .lineLimit(1)
                            .help(fullName)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    HoldingLatestPriceLabel(amount: latestPrice)
                        .foregroundStyle(.primary)
                        .accessibilityLabel("最新价 \(latestPrice)")
                        .help("最新价 · \(measurement.badgeTitle)")
                    Text(changeText)
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(changePct.map { movementColor($0, scheme: colorScheme) } ?? .secondary)
                        .accessibilityLabel(!showsRegularSessionOnly && quote?.availability == .stale ? "历史夜盘缓存，不计今日涨跌" : "\(changeTitle) \(changeText)")
                        .help("\(changeTitle) · \(measurement.badgeTitle)")
                }
            }

            HStack {
                MiniMetric(title: "持仓金额", value: hasDisplayPrice ? positionAmount(displayValues.marketValue) : "—")
                MiniMetric(title: "仓位占比", value: hasDisplayPrice ? ratio(displayValues.positionWeight) : "—")
                MiniMetric(title: "成本", value: unitCost)
                MiniMetric(
                    title: "未实现盈亏",
                    value: hasDisplayPrice ? positionAmount(displayValues.pnl) : "—",
                    tint: movementColor(displayValues.pnl, scheme: colorScheme)
                )
                MiniMetric(
                    title: "盈亏比例", value: hasDisplayPrice ? percent(displayValues.pnlPct) : "—",
                    tint: movementColor(displayValues.pnl, scheme: colorScheme),
                    sharePayload: holding.costBasis > 0 ? HoldingProfitSharePayload(
                        symbol: holding.code,
                        name: displayName,
                        unrealizedReturnPct: holding.pnlPct,
                        generatedAt: Date(),
                        costText: unitCost,
                        currentPriceText: priceAmount(holding.price),
                        pnlAmountText: showShareAmounts ? PortfolioStatusBarStyle.signedAmount(holding.pnl, currency: holding.currency) : nil,
                        holdingDays: holdingDays,
                        sessionLabel: shareSession?.title,
                        sessionIcon: shareSession?.icon
                    ) : nil
                )
            }
            if let onShowChart {
                Button(action: onShowChart) {
                    Label("查看个股走势", systemImage: "chart.xyaxis.line")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.borderless)
                .help("打开持仓走势与成本参考")
            }
        }
        .padding(.vertical, 8)
    }

    private var tint: Color {
        portfolioTint(for: holding.code, sector: holding.sector)
    }
}

private struct HoldingLatestPriceLabel: View {
    let amount: String

    var body: some View {
        let separator = Locale.current.decimalSeparator ?? "."
        let split = amount.range(of: separator, options: .backwards)
        let integer = split.map { String(amount[..<$0.lowerBound]) } ?? amount
        let fraction = split.map { String(amount[$0.lowerBound...]) } ?? ""
        (
            Text(integer)
                .font(.system(size: 26, weight: .semibold, design: .rounded).monospacedDigit())
            + Text(fraction)
                .font(.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit())
        )
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

private struct MarketTradingStatusCapsule: View {
    let market: TradingMarket
    @State private var showsTradingClock = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let phase = MarketTradingStatus.phase(for: market, at: context.date)
            let presentation = MarketSessionPresentation.current(market: market, phase: phase, at: context.date)
            Button {
                showsTradingClock.toggle()
            } label: {
                HoldingMetadataCapsule {
                    MarketSessionGlyph(kind: presentation.icon, size: 14)
                    Text(presentation.title)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7, weight: .semibold))
                        .opacity(0.56)
                }
            }
            .buttonStyle(HoldingMetadataButtonStyle())
            .help(MarketTradingStatus.detail(for: market, phase: phase, at: context.date))
            .accessibilityLabel("\(market.title)交易状态")
            .accessibilityValue(presentation.title)
            .accessibilityHint("点击查看开休市倒计时")
            .popover(isPresented: $showsTradingClock, arrowEdge: .bottom) {
                MarketTradingClockPopover(market: market)
            }
        }
    }

}

private struct HoldingMetadataCapsule<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 5) {
            content
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(Color.primary.opacity(0.70))
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(Color.primary.opacity(0.055), in: Capsule())
        .overlay(
            Capsule()
                .stroke(Color.primary.opacity(0.10), lineWidth: 1)
        )
        .contentShape(Capsule())
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct HoldingMetadataButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.68 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

private struct MarketTradingClockPopover: View {
    let market: TradingMarket

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let phase = MarketTradingStatus.phase(for: market, at: context.date)
            let presentation = MarketSessionPresentation.current(market: market, phase: phase, at: context.date)
            let transition = MarketTradingStatus.nextTransition(for: market, after: context.date)
            let tint = tint(for: phase)

            VStack(alignment: .leading, spacing: 13) {
                HStack(spacing: 10) {
                    MarketSessionGlyph(kind: presentation.icon, size: 19)
                        .frame(width: 34, height: 34)
                        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(market.title)交易时钟")
                            .font(.subheadline.weight(.semibold))
                        Text(MarketTradingStatus.timeZoneTitle(for: market))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 10)

                    Text(presentation.title)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(tint.opacity(0.10), in: Capsule())
                        .overlay(Capsule().stroke(tint.opacity(0.20), lineWidth: 1))
                }

                Divider()

                if let transition {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: transition.systemImage)
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(tint)
                            .frame(width: 30)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(transition.eventTitle)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(countdownClock(to: transition.date, from: context.date))
                                .font(.system(size: 27, weight: .bold, design: .rounded).monospacedDigit())
                                .contentTransition(.numericText(countsDown: true))
                            Text(transition.sentencePrefix + naturalCountdown(to: transition.date, from: context.date) + transition.sentenceSuffix)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Label(localDateText(transition.date), systemImage: "calendar.badge.clock")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                    Label("暂时无法计算下一个交易节点", systemImage: "clock.badge.questionmark")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                Divider()

                VStack(alignment: .leading, spacing: 7) {
                    Text(MarketTradingStatus.detail(for: market, phase: phase, at: context.date))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 6) {
                        Circle()
                            .fill(.green)
                            .frame(width: 5, height: 5)
                        Text("每秒自动更新")
                        Spacer()
                        Text("按当地市场时间")
                    }
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary.opacity(0.78))
                }
            }
            .padding(15)
            .frame(width: 300, alignment: .leading)
        }
    }

    private func countdownClock(to target: Date, from now: Date) -> String {
        let remaining = max(0, Int(target.timeIntervalSince(now)))
        let days = remaining / 86_400
        let hours = (remaining % 86_400) / 3_600
        let minutes = (remaining % 3_600) / 60
        let seconds = remaining % 60
        if days > 0 {
            return String(format: "%d天 %02d:%02d:%02d", days, hours, minutes, seconds)
        }
        return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
    }

    private func naturalCountdown(to target: Date, from now: Date) -> String {
        let remaining = max(0, Int(target.timeIntervalSince(now)))
        let days = remaining / 86_400
        let hours = (remaining % 86_400) / 3_600
        let minutes = (remaining % 3_600) / 60
        if days > 0 { return "\(days) 天 \(hours) 小时" }
        if hours > 0 { return "\(hours) 小时 \(minutes) 分" }
        if minutes > 0 { return "\(minutes) 分钟" }
        return "不到 1 分钟"
    }

    private func localDateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = MarketTradingStatus.timeZone(for: market)
        formatter.dateFormat = "M 月 d 日 EEE HH:mm"
        return formatter.string(from: date) + " · " + MarketTradingStatus.timeZoneTitle(for: market)
    }

    private func tint(for phase: MarketTradingPhase) -> Color {
        switch phase {
        case .overnight: return .indigo
        case .premarket: return .cyan
        case .regular: return .green
        case .middayBreak: return .yellow
        case .postmarket: return .orange
        case .closed: return .gray
        }
    }
}

private struct PriceInputRow: View {
    let holding: Holding
    let displayName: String
    let displayCode: String
    let onCommit: (String) -> Bool
    @State private var text: String
    @State private var isSyncingFromHolding = false
    @State private var showsValidationError = false
    @FocusState private var isFocused: Bool

    init(holding: Holding, displayName: String, displayCode: String, onCommit: @escaping (String) -> Bool) {
        self.holding = holding
        self.displayName = displayName
        self.displayCode = displayCode
        self.onCommit = onCommit
        _text = State(initialValue: holding.price.formatted(.number.precision(.fractionLength(2))))
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(displayName)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
                Text(displayCode)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.primary.opacity(0.66))
                    .lineLimit(1)
            }

            Spacer()

            HStack(spacing: 6) {
                TextField("价格", text: $text)
                    .portfolioNumberKeyboard()
                    .multilineTextAlignment(.trailing)
                    .font(.title3.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(width: 122)
                    .background(.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(showsValidationError ? Color.red.opacity(0.85) : .white.opacity(0.08), lineWidth: 1)
                    )
                    .focused($isFocused)
                    .onSubmit(commitDraft)

                Button(action: commitDraft) {
                    Image(systemName: showsValidationError ? "exclamationmark" : "checkmark")
                        .font(.caption.weight(.bold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .foregroundStyle(showsValidationError ? .red : Color.primary.opacity(0.82))
                .background(Color.primary.opacity(0.07), in: Circle())
                .help(showsValidationError ? "请输入大于 0 的有效价格" : "应用价格")
                .accessibilityLabel(showsValidationError ? "价格无效" : "应用价格")
            }
                .onChange(of: isFocused) { oldValue, newValue in
                    if oldValue, !newValue {
                        commitDraft()
                    }
                }
                .onChange(of: holding.price) { _, newValue in
                    guard !isFocused else { return }
                    let formatted = newValue.formatted(.number.precision(.fractionLength(2)))
                    if formatted != text {
                        isSyncingFromHolding = true
                        text = formatted
                        Task { @MainActor in
                            isSyncingFromHolding = false
                        }
                    }
                }
        }
        .padding(12)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
    }

    private func commitDraft() {
        guard !isSyncingFromHolding else { return }
        let succeeded = onCommit(text.trimmingCharacters(in: .whitespacesAndNewlines))
        showsValidationError = !succeeded
        if succeeded {
            text = holding.price.formatted(.number.precision(.fractionLength(2)))
        }
    }
}

private struct CardTitle: View {
    let systemName: String
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemName)
                .foregroundStyle(DashboardPalette(colorScheme: colorScheme).accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @Environment(\.colorScheme) private var colorScheme
}

private struct MarketClosedBadge: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "pause.circle.fill")
                .imageScale(.small)
            Text("休市")
                .fontWeight(.semibold)
        }
        .font(.caption2)
        .foregroundStyle(.orange.opacity(0.95))
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.orange.opacity(0.13), in: Capsule())
        .overlay(
            Capsule()
                .stroke(.orange.opacity(0.28), lineWidth: 1)
        )
    }
}

private struct MetricPill: View {
    let title: String
    let value: String
    let footnote: String
    let tint: Color
    var sharePayload: HoldingProfitSharePayload? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(Color.primary.opacity(0.66))
                Spacer(minLength: 2)
                if let sharePayload {
                    HoldingProfitShareButton(payload: sharePayload, tint: tint, usesTintedBackground: true)
                }
            }
            .frame(height: 18)
            Text(value)
                .font(.subheadline.monospacedDigit().weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.68)
            Text(footnote)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(tint.opacity(0.22), lineWidth: 1)
        )
    }
}

private struct CompactStat: View {
    let title: String
    let value: String
    let tint: Color

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(tint)
                .frame(width: 8, height: 8)
            Text(title)
                .font(.caption)
                .foregroundStyle(Color.primary.opacity(0.66))
            Text(value)
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.045), in: Capsule())
    }
}

private struct MiniMetric: View {
    let title: String
    let value: String
    var tint: Color?
    var sharePayload: HoldingProfitSharePayload? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 3) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(Color.primary.opacity(0.66))
                if let sharePayload {
                    HoldingProfitShareButton(payload: sharePayload)
                }
            }
            Text(value)
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(tint ?? Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.66)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct QuoteChangeMeasurementCapsule: View {
    let measurement: QuoteChangeMeasurement
    let isShowingRegularSessionOnly: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) { badgeLabel }
            .buttonStyle(HoldingMetadataButtonStyle())
            .help(toggleHelp)
            .accessibilityLabel(measurement.badgeTitle)
            .accessibilityValue("起点 \(measurement.startTitle)，终点 \(measurement.endTitle)")
            .accessibilityHint(toggleHint)
    }

    private var badgeLabel: some View {
        HoldingMetadataCapsule {
            Image(systemName: "chart.xyaxis.line")
            Text(measurement.badgeTitle)
                .lineLimit(1)
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 7, weight: .semibold))
                .opacity(0.56)
        }
    }

    private var toggleHelp: String {
        measurement.detail + " " + toggleHint + "。"
    }

    private var toggleHint: String {
        isShowingRegularSessionOnly ? "仅此持仓卡片恢复默认报价时段" : "仅此持仓卡片切换为只看盘中"
    }

}

private struct StatusPill: View {
    let title: String
    let value: String
    let tint: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(tint)
                .frame(width: 7, height: 7)
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.primary.opacity(0.68))
            Text(value)
                .font(.caption2.monospaced().weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.055), in: Capsule())
    }
}

private extension View {
    @ViewBuilder
    func portfolioNumberKeyboard() -> some View {
        #if os(iOS)
        self.keyboardType(.decimalPad)
        #else
        self
        #endif
    }
}

private func portfolioTint(for symbol: String, sector: String? = nil) -> Color {
    let components = portfolioSymbolColorComponents(for: symbol, sector: sector)
    return Color(
        hue: components.hue,
        saturation: components.saturation,
        brightness: components.brightness
    )
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView()
    }
}
