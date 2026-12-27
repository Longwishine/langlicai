import AppKit
import SwiftUI

struct MarketHeatmapView: View {
    var portfolio: PortfolioViewModel? = nil
    @State private var store = MarketHeatmapStore()
    @AppStorage("marketHeatmap.smartExplanationShown.v1") private var seenSmartExplanation = false
    @State private var scope: HeatmapScope = .all
    @State private var grouping: HeatmapGrouping = .minor
    @State private var weight: HeatmapWeight = .capitalization
    @State private var period: HeatmapPeriod = .day
    @State private var precise = true
    @State private var smart = false
    @State private var highlightWatch = false
    @State private var route: String?
    @State private var selection = HeatmapSelection()
    @State private var showSmartExplanation = false
    @State private var hovered: String?
    @State private var hoverTask: Task<Void, Never>?
    @State private var pendingHover: String?
    @State private var isSearching = false
    @State private var searchText = ""
    @State private var shareCopied = false
    @State private var shareError: String?
    @State private var mapMagnification: CGFloat = 1
    @State private var magnificationStart: CGFloat = 1
    @State private var mapPanOffset: CGSize = .zero
    @State private var panStart: CGSize?
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme

    private let panelWidth: CGFloat = 312
    private let panelGap: CGFloat = 12

    private var watchlist: Set<String> { Set(portfolio?.trackedSecurities.map(\.symbol) ?? []) }
    private var scheme: MarketColorScheme { portfolio?.marketColorScheme ?? .american }
    private var pauseQuotes: Bool { portfolio?.isQuoteFetchingPaused == true }
    private var personal: Bool { scope == .holdings }
    private var overview: Bool { !personal && route == nil }
    private var mapCanZoom: Bool {
        guard !filteredSymbols.isEmpty else { return false }
        if personal { return !positionValues.isEmpty }
        return filteredSymbols.contains {
            store.mark($0, smartMode: useSmart) != nil || store.percent($0, period: period, smartMode: useSmart) != nil
        }
    }
    private var smartEnabled: Bool { (personal || precise || grouping == .flat || leaf) && period == .day }
    private var positions: [Holding] { portfolio?.holdings.filter { $0.shares > 0 } ?? [] }
    private var positionValues: [String: Double] {
        guard personal, let portfolio else { return [:] }
        return Dictionary(uniqueKeysWithValues: positions.compactMap { item -> (String, Double)? in
            let value = portfolio.valueInBaseCurrency(item.marketValue, currency: item.currency)
            return value.isFinite && value > 0 ? (item.code, value) : nil
        })
    }
    private var useSmart: Bool { smart && smartEnabled }
    private var industry: HeatmapCatalog.Industry? { personal ? nil : route.flatMap(store.catalog.industry) }
    private var leaf: Bool { (industry?.code.count ?? 0) > 4 }
    private var scopeSymbols: Set<String> { store.catalog.symbols(in: scope, holdings: positions) }
    private var filteredSymbols: [String] {
        if let industry { return industry.tickers.filter { scopeSymbols.contains($0) } }
        return personal ? scopeSymbols.sorted() : store.catalog.orderedSymbols
    }

    private var regularSymbols: [String] {
        guard industry != nil else { return filteredSymbols }
        let focused = Set(filteredSymbols)
        return filteredSymbols + store.catalog.orderedSymbols.filter { !focused.contains($0) }
    }

    @Environment(HeatmapPresentation.self) private var presentation
    @State private var refreshID = 0

    private var mapContent: some View {
        ZStack {
            SpaceBackground()
            VStack(spacing: 12) {
                if !presentation.expanded {
                    toolbar
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .glassCard()
                }
                HStack(alignment: .top, spacing: panelGap) {
                    mapPanel
                    if let inspector = selection.current {
                        MarketHeatmapInspector(
                            selection: inspector, store: store, portfolio: portfolio, scopeSymbols: scopeSymbols,
                            personal: personal, smart: useSmart, period: period, scheme: scheme, weight: weight,
                            canGoBack: selection.canGoBack, back: { selection.back() }, close: closePanel,
                            zoom: route == inspector.industryCode ? nil : navigate, showStock: { selection.follow(.stock($0)) },
                            showMovement: { selection.follow(.movement($0)) }
                        )
                        .frame(width: panelWidth)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .glassCard()
                    }
                }
            }
            .padding(.horizontal, presentation.expanded ? 0 : 16)
            .padding(.top, presentation.expanded ? 0 : 12)
            .padding(.bottom, presentation.expanded ? 0 : 16)
        }
    }

    private var expandedContent: some View {
        mapContent
        .background {
            if presentation.expanded {
                HeatmapEscapeHandler { escape() }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if presentation.expanded && selection.current == nil {
                Button(action: exitMap) {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(.black.opacity(0.75), in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.35)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(8)
                .help("退出热力图全屏（Esc）")
                .accessibilityLabel("退出热力图全屏")
                .accessibilityIdentifier("marketHeatmap.exitFullscreen")
            }
        }
        .environment(presentation)
        .environment(\.colorScheme, colorScheme)
    }

    var body: some View {
        Group {
            if presentation.expanded {
                HeatmapWindowLayer(content: AnyView(expandedContent))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                NavigationStack {
                    mapContent
                    .navigationTitle("热力图")
                    .portfolioNavigationChrome()
                    .toolbar {
                        if !presentation.expanded {
                            ToolbarItemGroup(placement: .primaryAction) {
                                Button {
                                    refreshID += 1
                                } label: {
                                    Label("刷新热力图", systemImage: "arrow.clockwise")
                                }
                                .disabled(pauseQuotes)
                                .help("刷新热力图行情")
                                Button {
                                    searchText = ""
                                    isSearching = true
                                } label: {
                                    Label("搜索成分股", systemImage: "list.bullet.rectangle")
                                }
                                .help("搜索当前范围内的成分股")
                                Button(action: copyShareCard) {
                                    Label("分享热力图", systemImage: "square.and.arrow.up")
                                }
                                .disabled(filteredSymbols.isEmpty || personal && positionValues.isEmpty)
                                Button {
                                    presentation.expand(in: NSApp.mainWindow, mode: .window)
                                } label: {
                                    Label("窗口铺满", systemImage: "rectangle.inset.filled")
                                }
                                .help("铺满当前窗口，按 Esc 恢复")
                                .accessibilityIdentifier("marketHeatmap.fillWindow")
                                Button {
                                    presentation.expand(in: NSApp.mainWindow, mode: .screen)
                                } label: {
                                    Label("系统全屏", systemImage: "arrow.up.left.and.arrow.down.right")
                                }
                                .help("全屏显示热力图，按 Esc 退出")
                                .accessibilityIdentifier("marketHeatmap.fullscreen")
                            }
                        }
                    }
                }
            }
        }
        .onChange(of: presentation.expanded) { _, expanded in
            clearHover()
            if expanded { selection.close() }
        }
        .background {
            if !presentation.expanded && (selection.current != nil || route != nil || hovered != nil) {
                HeatmapEscapeHandler { escape() }
            }
        }
        .task(id: RefreshKey(symbols: regularSymbols, enabled: !pauseQuotes, revision: refreshID)) {
            guard !pauseQuotes else { return }
            var cycle = 0
            while !Task.isCancelled {
                let symbols: [String]
                if personal || cycle.isMultiple(of: 3) {
                    symbols = regularSymbols
                } else if overview {
                    symbols = Array(store.prioritizedSymbols(filteredSymbols, overview: true, starred: watchlist).prefix(180))
                } else {
                    symbols = filteredSymbols
                }
                await store.refreshRegular(symbols: symbols)
                cycle += 1
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
            }
        }
        .task(id: RefreshKey(symbols: filteredSymbols, enabled: useSmart && !pauseQuotes, revision: refreshID)) {
            guard useSmart && !pauseQuotes else { return }
            while !Task.isCancelled {
                await store.refreshSmart(for: store.prioritizedSymbols(filteredSymbols, overview: overview, starred: watchlist))
                do { try await Task.sleep(for: .seconds(24)) } catch { return }
            }
        }
        .task(id: HistoryKey(period: period, symbols: filteredSymbols, paused: pauseQuotes, revision: refreshID)) {
            guard !pauseQuotes else { return }
            while !Task.isCancelled {
                let symbols = store.prioritizedSymbols(filteredSymbols, overview: overview, starred: watchlist)
                await store.refreshHistory(period, symbols: symbols)
                guard period != .day else { return }
                do { try await Task.sleep(for: .seconds(period == .fiveMinutes ? 45 : 120)) } catch { return }
            }
        }
        .onChange(of: scope) { navigate(nil) }
        .onChange(of: grouping) {
            navigate(nil)
            if grouping == .flat { precise = true }
        }
        .onChange(of: precise) {
            if !precise { smart = false }
            closePanel()
        }
        .onChange(of: period) { clearHover() }
        .onChange(of: portfolio?.marketNetworkRegion) { _, region in
            if region?.prefersRegularQuotes == true {
                smart = false
                clearHover()
            }
        }
        .onChange(of: weight) { clearHover() }
        .onDisappear { clearHover() }
        .sheet(isPresented: $isSearching) { stockSearch }
        .popover(isPresented: $shareCopied) { ShareCopyConfirmationPopover() }
        .alert("热力图分享未完成", isPresented: Binding(
            get: { shareError != nil },
            set: { if !$0 { shareError = nil } }
        )) {
            Button("好", role: .cancel) { shareError = nil }
        } message: {
            Text(shareError ?? "")
        }
        .alert("智能时段", isPresented: $showSmartExplanation) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("盘前、盘后及夜盘优先使用百度股市通，缺价时使用腾讯自选股。周末按 Trade.xyz、Binance TradFi、Polymarket 的顺序采用有效标记价，涨跌相对最近常规收盘。")
        }
        .accessibilityIdentifier("marketHeatmap")
    }

    private struct RefreshKey: Equatable { let symbols: [String]; let enabled: Bool; let revision: Int }
    private struct HistoryKey: Equatable { let period: HeatmapPeriod; let symbols: [String]; let paused: Bool; let revision: Int }

    private var mapPanel: some View {
        VStack(spacing: 0) {
            if let industry {
                breadcrumb(industry)
                    .padding(.bottom, 9)
            }
            GeometryReader { proxy in
                mapViewport(size: proxy.size)
            }
            .overlayPreferenceValue(HeatmapHoverAnchor.self) { anchor in
                if let anchor, let hovered, selection.current == nil {
                    GeometryReader { proxy in
                        let tile = proxy[anchor]
                        let width = min(272, proxy.size.width)
                        let x = tile.midX < proxy.size.width / 2
                            ? min(tile.maxX + 8, proxy.size.width - width)
                            : max(0, tile.minX - width - 8)
                        hoverCard(hovered, name: stockName(hovered))
                            .frame(width: width)
                            .offset(x: x, y: max(0, min(tile.midY - 110, proxy.size.height - 278)))
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .accessibilityIdentifier("marketHeatmap.map")
            .help("双指捏合放大热力图；放大后拖动平移，复位在显示设置中")
            if !presentation.expanded { footer.padding(.top, 9) }
        }
        .padding(presentation.expanded ? 0 : 10)
        .background {
            if !presentation.expanded { Color.clear.glassCard() }
        }
    }

    private var toolbar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                scopeControls
                groupControls
                Spacer(minLength: 0)
                periodControls
                sessionControls
                mapSettings
            }
            VStack(spacing: 8) {
                HStack {
                    scopeControls
                    groupControls
                    Spacer()
                    mapSettings
                }
                HStack { periodControls; Spacer(); sessionControls }
            }
        }
        .controlSize(.regular)
    }

    private var mapSettings: some View {
        Menu {
            if mapMagnification > 1.01 {
                Button("复位热力图缩放", systemImage: "arrow.up.left.and.arrow.down.right", action: resetMapViewport)
                Divider()
            }
            if !personal {
                Picker("面积", selection: $weight) {
                    ForEach(HeatmapWeight.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.inline)
                Divider()
                Toggle("精确到个股", isOn: $precise).disabled(grouping == .flat || leaf)
            }
            Toggle("高亮自选", isOn: $highlightWatch)
        } label: {
            Image(systemName: "slider.horizontal.3")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("热力图显示设置")
        .accessibilityLabel("热力图显示设置")
    }

    private var scopeControls: some View {
        HStack(spacing: 8) {
            Image(systemName: "square.grid.3x3.topleft.filled")
                .foregroundStyle(.cyan)
                .accessibilityHidden(true)
            Picker("显示范围", selection: $scope) {
                ForEach(HeatmapScope.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu).labelsHidden().frame(width: 126)
            .help("选择全部美股或我的持仓")
            Text(personal ? "按持仓市值" : weight.rawValue)
                .font(.caption).foregroundStyle(.secondary)
                .help(weight == .turnover && useSmart && !personal ? "面积按最近盘中成交额" : "方块面积")
            if highlightWatch { Image(systemName: "star.fill").foregroundStyle(.yellow) }
        }
        .fixedSize()
    }

    @ViewBuilder private var groupControls: some View {
        if !personal { HStack(spacing: 12) {
            Picker("行业分组", selection: $grouping) {
                ForEach(HeatmapGrouping.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
        }
        .fixedSize()
        }
    }

    private var periodControls: some View {
        Picker("涨跌幅周期", selection: $period) {
            ForEach(HeatmapPeriod.allCases) { Text($0.rawValue).tag($0) }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .fixedSize()
    }

    private var sessionControls: some View {
        HStack(spacing: 8) {
            Picker("交易时段", selection: Binding(
                get: { useSmart },
                set: { enabled in
                    if enabled { enableSmartSession() } else { smart = false; clearHover() }
                }
            )) {
                Text("盘中").tag(false)
                Text("智能时段").tag(true).accessibilityIdentifier("marketHeatmap.smart")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(!smartEnabled)
            .help(smartEnabled ? "选择报价时段" : "智能时段适用于 1D 个股行情")
            if useSmart {
                TimelineView(.everyMinute) { tick in
                    Label(HeatmapSession.title(at: tick.date), systemImage: "clock")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.cyan)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(.cyan.opacity(0.1), in: Capsule())
                        .accessibilityIdentifier("marketHeatmap.session")
                }
            }
        }
        .fixedSize()
    }

    private func enableSmartSession() {
        guard !smart else { return }
        smart = true
        clearHover()
        if !seenSmartExplanation {
            seenSmartExplanation = true
            showSmartExplanation = true
        }
    }

    private func breadcrumb(_ current: HeatmapCatalog.Industry) -> some View {
        HStack(spacing: 8) {
            Button("全部") { navigate(nil) }.buttonStyle(.link)
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            ForEach(store.catalog.path(to: current).dropLast()) { parent in
                Button(parent.title) { navigate(parent.code) }.buttonStyle(.link)
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            Button(current.title) { pick(.industry(current.code)) }
                .buttonStyle(.plain).fontWeight(.semibold)
                .help("查看成分股与行业行情")
            if let percent = industryReturn(filteredSymbols) {
                Text(heatmapPercent(percent)).monospacedDigit().foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .font(.callout)
        .padding(.horizontal, 4).padding(.vertical, 3)
        .accessibilityIdentifier("marketHeatmap.breadcrumb")
    }

    @ViewBuilder
    private func map(size: CGSize, snapshot: Bool = false) -> some View {
        let fullWidth = size.width + (snapshot || selection.current == nil ? 0 : panelWidth + panelGap)
        let bounds = CGRect(x: 0, y: 0, width: fullWidth, height: size.height)
        let scale = size.width / max(1, fullWidth)
        if !personal && store.catalog.stocks.isEmpty {
            ContentUnavailableView("热力图资源无法读取", systemImage: "exclamationmark.triangle",
                                   description: Text("请重新安装浪理财。"))
        } else if filteredSymbols.isEmpty {
            ContentUnavailableView(personal ? "暂无持仓" : "没有匹配的个股", systemImage: "square.grid.3x3")
        } else if personal {
            let values = positionValues
            if values.isEmpty {
                ContentUnavailableView("等待持仓报价", systemImage: "chart.line.uptrend.xyaxis")
            } else {
                stocks(in: bounds, symbols: values.keys.sorted(), values: values, scale: scale)
            }
        } else {
            let symbols = filteredSymbols
            let values = HeatmapTreemap.weights(for: Set(symbols)) { store.weight($0, by: weight) }
            if leaf || grouping == .flat {
                stocks(in: bounds, symbols: symbols, values: values, scale: scale)
            } else {
                let groups = displayedGroups
                ZStack(alignment: .topLeading) {
                    ForEach(HeatmapTreemap.sectors(groups, weights: values, in: bounds)) { item in
                        if let group = groups.first(where: { $0.id == item.id }) {
                            groupCell(group, tile: item, values: values, scale: scale)
                        }
                    }
                }
            }
        }
    }

    private var stockSearch: some View {
        let term = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = filteredSymbols.filter {
            term.isEmpty || $0.localizedCaseInsensitiveContains(term) || stockName($0).localizedCaseInsensitiveContains(term)
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("搜索成分股").font(.headline)
                Spacer()
                Button("关闭") { isSearching = false }.keyboardShortcut(.cancelAction)
            }
            TextField("输入证券代码或名称", text: $searchText)
                .textFieldStyle(.roundedBorder)
            if matches.isEmpty {
                ContentUnavailableView.search(text: term)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(matches, id: \.self) { symbol in
                            Button {
                                isSearching = false
                                openPanel(.stock(symbol))
                            } label: {
                                HStack {
                                    HeatmapLogo(symbol: symbol).frame(width: 22, height: 22)
                                    Text(stockName(symbol)).lineLimit(1)
                                    Text(symbol).font(.caption.monospaced()).foregroundStyle(.secondary)
                                    if watchlist.contains(symbol) {
                                        Image(systemName: "star.fill").foregroundStyle(.yellow)
                                    }
                                    Spacer()
                                    Text(heatmapPercent(store.percent(symbol, period: period, smartMode: useSmart)))
                                        .monospacedDigit()
                                }
                                .padding(7)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Divider()
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 430, height: 490)
    }

    private func copyShareCard() {
        let symbols = personal ? positionValues.keys.sorted() : filteredSymbols
        let moves = symbols.compactMap { store.percent($0, period: period, smartMode: useSmart) }
        let up = moves.filter { $0 > 0 }.count
        let flat = moves.filter { $0 == 0 }.count
        let down = moves.filter { $0 < 0 }.count
        let palette = DashboardPalette(colorScheme: colorScheme)
        let time = store.refreshedAt ?? Date()
        let path = industry.map { store.catalog.path(to: $0).map(\.title) } ?? []
        let caption = ([scope.rawValue, period.rawValue, useSmart ? "智能时段" : "盘中"] + path + ["\(symbols.count) 只"])
            .joined(separator: " · ")
        let mapSize = CGSize(width: 492, height: 788)
        let card = VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if let brand = HoldingShareBrandArtwork.image {
                    Image(decorative: brand, scale: 1).resizable().frame(width: 32, height: 32)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                Text("市场热力图").font(.title2.bold())
                Spacer()
                Text(time.formatted(.dateTime.month().day().hour().minute())).font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            HStack {
                Text("上涨 \(up)").foregroundStyle(scheme == .american ? Color.green : Color.red)
                Text("持平 \(flat)").foregroundStyle(.secondary)
                Text("下跌 \(down)").foregroundStyle(scheme == .american ? Color.red : Color.green)
                if symbols.count > moves.count {
                    Text("待报价 \(symbols.count - moves.count)").foregroundStyle(.secondary)
                }
            }
            .font(.caption.monospacedDigit())
            map(size: mapSize, snapshot: true)
                .frame(width: mapSize.width, height: mapSize.height, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: 7))
            HStack {
                Text("浪理财 Langlicai").font(.caption.weight(.semibold))
                Spacer()
                Text(personal ? "面积按持仓市值" : weight.rawValue).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(24)
        .frame(width: 540, height: 960, alignment: .top)
        .background(palette.window)
        .environment(\.colorScheme, colorScheme)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2
        do {
            guard let image = renderer.cgImage,
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                throw ShareClipboard.CopyError.invalidImage
            }
            try ShareClipboard.copyPNG(data)
            shareCopied = true
        } catch {
            shareError = error.localizedDescription
        }
    }

    private var displayedGroups: [HeatmapCatalog.Industry] {
        if let industry { return store.catalog.children(of: industry) }
        return grouping == .major ? store.catalog.one : store.catalog.two
    }

    @ViewBuilder
    private func groupCell(_ group: HeatmapCatalog.Industry, tile: HeatmapRect, values: [String: Double], scale: CGFloat) -> some View {
        let rect = tile.projected(widthScale: scale).frame
        let gap = min(presentation.expanded ? 1 : 1.5, min(rect.width, rect.height) * 0.15)
        if rect.width > 0, rect.height > 0 {
            let box = rect.insetBy(dx: gap, dy: gap)
            let percent = industryReturn(group.tickers)
            let selected = selection.highlights(.industry(group.code))
            let detailed = precise
            let header = detailed ? min(22, box.height * 0.27) : box.height
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Button { navigate(group.code) } label: {
                        if box.width < 16 || header < 10 {
                            Color.clear
                        } else if detailed {
                            HStack(spacing: 4) {
                                if grouping == .minor, route == nil, let parent = group.parentTitle,
                                   parent != group.title, box.width > 240 {
                                    Text(parent).foregroundStyle(.secondary)
                                    Image(systemName: "chevron.right").font(.system(size: 8))
                                }
                                Text(group.title).fontWeight(.semibold).layoutPriority(1)
                                Spacer(minLength: 0)
                                if box.width > 142, percent != nil {
                                    Text(heatmapPercent(percent)).monospacedDigit()
                                }
                            }
                            .font(.system(size: 11))
                            .padding(.horizontal, 5)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                        } else {
                            VStack(spacing: 4) {
                                Text(group.title).fontWeight(.semibold)
                                if box.height > 46 { Text(heatmapPercent(percent)).monospacedDigit() }
                            }
                            .padding(3)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                        }
                    }
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .accessibilityLabel("\(group.title)，\(group.tickers.count) 只成分股，点按下钻")
                    .help("\(group.title) · \(group.tickers.count) 只 · 查看成分股")
                    .accessibilityIdentifier("marketHeatmap.industry.\(group.code)")
                    if detailed && box.width >= 90 && header >= 12 {
                        Button { navigate(group.code) } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 10, weight: .medium))
                                .frame(width: 24, height: header)
                                .contentShape(Rectangle())
                        }
                        .help("放大\(group.title)")
                        .accessibilityLabel("放大\(group.title)")
                    }
                }
                .buttonStyle(.plain)
                .frame(width: box.width, height: header)
                .background(selected ? Color.cyan.opacity(0.34) : tint(percent))
                .contextMenu {
                    Button("行业行情", systemImage: "list.bullet") { openPanel(.industry(group.code)) }
                    Button("放大行业", systemImage: "arrow.up.left.and.arrow.down.right") { navigate(group.code) }
                    mapCommands
                }
                if detailed {
                    let canvas = CGRect(x: 0, y: 0, width: box.width / scale, height: box.height - header)
                    stocks(in: canvas, symbols: group.tickers, values: values, scale: box.width / canvas.width)
                        .frame(width: box.width, height: canvas.height, alignment: .topLeading)
                }
            }
            .frame(width: box.width, height: box.height)
            .clipped()
            .overlay { if selected { Rectangle().strokeBorder(.cyan, lineWidth: 2).allowsHitTesting(false) } }
            .offset(x: box.minX, y: box.minY)
        }
    }

    private func stocks(in bounds: CGRect, symbols: [String], values: [String: Double], scale: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(HeatmapTreemap.layout(symbols.map { ($0, values[$0]) }, in: bounds)) { tile in
                stock(tile.projected(widthScale: scale))
            }
        }
    }

    private func stockName(_ symbol: String) -> String {
        store.catalog.stocks[symbol]?.name ?? positions.first { $0.code == symbol }?.name ?? symbol
    }

    @ViewBuilder
    private func stock(_ tile: HeatmapRect) -> some View {
        let gap = min(presentation.expanded ? 0.35 : 0.65, min(tile.frame.width, tile.frame.height) * 0.16)
        let bounds = tile.frame.insetBy(dx: gap, dy: gap)
        let symbol = tile.id
        let name = stockName(symbol)
        let selected = selection.highlights(.stock(symbol))
        let percent = store.percent(symbol, period: period, smartMode: useSmart)
        let marked = highlightWatch && watchlist.contains(symbol)
        if tile.frame.width > 0, tile.frame.height > 0 {
            Button { pick(.stock(symbol)) } label: {
                VStack(spacing: 4) {
                    if bounds.width > 65 && bounds.height > 82 {
                        let side = min(42, min(bounds.width * 0.43, bounds.height - 54))
                        HeatmapLogo(symbol: symbol).frame(width: side, height: side)
                    }
                    if bounds.width >= 21 && bounds.height >= 15 {
                        let large = bounds.width > 68 && bounds.height > 60
                        ViewThatFits(in: .horizontal) {
                            if large { Text(name).fixedSize() }
                            Text(symbol)
                        }
                        .font(.system(size: large ? 13 : (bounds.width < 36 ? 9 : 10), weight: .semibold))
                    }
                    if bounds.width >= 34 && bounds.height > 34, let percent {
                        Text(heatmapPercent(percent))
                            .font(.system(size: bounds.height > 82 && bounds.width > 68 ? 17 : 11, weight: .semibold))
                            .monospacedDigit()
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.65)
                .padding(2)
                .frame(width: bounds.width, height: bounds.height)
                .background(tint(percent))
                .clipped()
                .overlay(alignment: .topTrailing) {
                    if marked && bounds.width > 24 {
                        Image(systemName: "star.fill").font(.system(size: 9))
                            .foregroundStyle(.yellow).padding(4)
                    }
                }
                .opacity(highlightWatch && !marked ? 0.46 : 1)
                .overlay { if marked { Rectangle().strokeBorder(.yellow.opacity(0.82), lineWidth: 1) } }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .overlay {
                if selected || hovered == symbol {
                    Rectangle().strokeBorder(selected ? Color.cyan : .white, lineWidth: selected ? 2 : 1)
                        .allowsHitTesting(false)
                }
            }
            .onHover { hover($0, symbol: symbol) }
            .anchorPreference(key: HeatmapHoverAnchor.self, value: .bounds) { hovered == symbol ? $0 : nil }
            .contextMenu {
                Button("个股详情", systemImage: "chart.xyaxis.line") { openPanel(.stock(symbol)) }
                if TradingMarket.inferred(from: symbol) == .us { Button("异动解读", systemImage: "bolt.horizontal.circle") { openPanel(.movement(symbol)) } }
                Button("打开报价", systemImage: "arrow.up.right.square") { openStockPage(symbol) }
                mapCommands
            }
            .accessibilityLabel("\(name) \(symbol)，\(heatmapPercent(percent))")
            .accessibilityIdentifier("marketHeatmap.stock.\(symbol)")
            .offset(x: bounds.minX, y: bounds.minY)
        }
    }

    @ViewBuilder
    private var mapCommands: some View {
        Divider()
        if !filteredSymbols.isEmpty, !personal || !positionValues.isEmpty {
            Button("分享热力图", systemImage: "square.and.arrow.up", action: copyShareCard)
        }
        if route != nil {
            Button("返回上一级", systemImage: "chevron.left", action: navigateToParent)
        }
        if presentation.mode == .window {
            Button("系统全屏", systemImage: "arrow.up.left.and.arrow.down.right") {
                presentation.expand(in: NSApp.mainWindow, mode: .screen)
            }
        }
        if presentation.expanded {
            Button("退出全屏", systemImage: "arrow.down.right.and.arrow.up.left", action: exitMap)
        } else {
            Button("窗口铺满", systemImage: "rectangle.inset.filled") {
                presentation.expand(in: NSApp.mainWindow, mode: .window)
            }
            Button("系统全屏", systemImage: "arrow.up.left.and.arrow.down.right") {
                presentation.expand(in: NSApp.mainWindow)
            }
        }
    }

    private func exitMap() {
        clearHover()
        presentation.restore()
    }

    private func navigateToParent() {
        navigate(industry.flatMap { store.catalog.path(to: $0).dropLast().last?.code })
    }

    private func hoverCard(_ symbol: String, name: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                HeatmapLogo(symbol: symbol).frame(width: 25, height: 25)
                Text(name).font(.headline).lineLimit(1)
                Text(symbol).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            HeatmapQuoteSummary(store: store, symbol: symbol, smart: useSmart, period: period, scheme: scheme, holding: personal ? positions.first { $0.code == symbol } : nil)
            if TradingMarket.inferred(from: symbol) == .us {
                Divider()
                Label("异动解读", systemImage: "bolt.horizontal.circle")
                    .font(.caption.weight(.semibold))
                HeatmapFinvizContent(store: store, symbol: symbol, compact: true)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DashboardPalette(colorScheme: colorScheme).card, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(DashboardPalette(colorScheme: colorScheme).stroke) }
        .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
    }

    private func hover(_ active: Bool, symbol: String) {
        guard selection.current == nil else { return }
        guard active else {
            if pendingHover == symbol { clearHover() }
            return
        }
        clearHover()
        pendingHover = symbol
        hoverTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            if pendingHover == symbol && selection.current == nil { hovered = symbol }
        }
    }

    private func mapViewport(size: CGSize) -> some View {
        map(size: size)
            .scaleEffect(mapCanZoom ? mapMagnification : 1, anchor: .center)
            .offset(mapCanZoom ? mapPanOffset : .zero)
            .frame(width: size.width, height: size.height, alignment: .center)
            .clipped()
            .contentShape(Rectangle())
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { amount in
                        guard mapCanZoom else { return }
                        mapMagnification = min(4, max(1, magnificationStart * amount))
                        if mapMagnification <= 1.01 {
                            mapPanOffset = .zero
                        } else {
                            mapPanOffset = boundedMapPan(mapPanOffset, size: size, magnification: mapMagnification)
                        }
                    }
                    .onEnded { _ in
                        magnificationStart = mapMagnification
                        if mapMagnification <= 1.01 {
                            resetMapViewport()
                        }
                    }
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        guard mapCanZoom, mapMagnification > 1.01 else { return }
                        if panStart == nil { panStart = mapPanOffset }
                        let origin = panStart ?? .zero
                        mapPanOffset = boundedMapPan(
                            CGSize(width: origin.width + value.translation.width,
                                   height: origin.height + value.translation.height),
                            size: size,
                            magnification: mapMagnification
                        )
                    }
                    .onEnded { _ in panStart = nil }
            )
            .onChange(of: size) { _, newSize in
                mapPanOffset = boundedMapPan(mapPanOffset, size: newSize, magnification: mapMagnification)
            }
            .onChange(of: mapCanZoom) { _, canZoom in
                if !canZoom { resetMapViewport() }
            }
    }

    private func boundedMapPan(_ offset: CGSize, size: CGSize, magnification: CGFloat) -> CGSize {
        let limitX = max(0, size.width * (magnification - 1) / 2)
        let limitY = max(0, size.height * (magnification - 1) / 2)
        return CGSize(width: min(limitX, max(-limitX, offset.width)),
                      height: min(limitY, max(-limitY, offset.height)))
    }

    private func resetMapViewport() {
        mapMagnification = 1
        magnificationStart = 1
        mapPanOffset = .zero
        panStart = nil
    }

    private func clearHover() {
        hoverTask?.cancel()
        hoverTask = nil
        pendingHover = nil
        hovered = nil
    }

    private func pick(_ item: HeatmapDetail) { clearHover(); selection.pick(item) }
    private func openPanel(_ item: HeatmapDetail) { clearHover(); selection.open(item) }
    private func closePanel() { clearHover(); selection.close() }
    private func navigate(_ code: String?) {
        closePanel()
        resetMapViewport()
        route = code
    }

    private func escape() {
        if hovered != nil { clearHover() }
        else if selection.current != nil { closePanel() }
        else if presentation.expanded { exitMap() }
        else if mapMagnification > 1.01 { resetMapViewport() }
        else { navigateToParent() }
    }

    private func openStockPage(_ symbol: String) {
        clearHover()
        if let url = TencentQuoteService.quotePageURL(for: symbol) { openURL(url) }
    }

    private func industryReturn(_ symbols: [String]) -> Double? {
        heatmapIndustryReturn(symbols, store: store, period: period, smart: useSmart)
    }

    private func tint(_ value: Double?) -> Color { heatmapColor(value, scheme: scheme) }

    private var footer: some View {
        HStack(spacing: 10) {
            if personal && positionValues.count < scopeSymbols.count { Text("部分持仓待报价") }
            else if pauseQuotes { Text("行情已暂停") }
            else if store.loadingHistory { ProgressView().controlSize(.small); Text("正在读取区间行情") }
            else if store.regularUnavailable { Text(store.refreshedAt == nil ? "腾讯行情暂不可用" : "已保留上次可用报价") }
            else if store.refreshedAt == nil { ProgressView().controlSize(.small); Text("正在同步行情") }
            else if let updated = store.refreshedAt {
                Label(updated.formatted(date: .omitted, time: .standard), systemImage: "clock.arrow.circlepath")
                    .monospacedDigit()
                    .help("最近同步时间。行业涨跌按成分股市值加权")
            }
            Spacer()
            HStack(spacing: 1) {
                ForEach(Array(zip(["<-3%", "-3%", "-2%", "-1%", "0%", "+1%", "+2%", "+3%", ">+3%"],
                                  [-4.0, -3, -2, -1, 0, 1, 2, 3, 4]).enumerated()), id: \.offset) { _, band in
                    Text(band.0).font(.system(size: 9, weight: .medium)).monospacedDigit()
                        .frame(width: 33, height: 17)
                        .background(tint(band.1))
                        .foregroundStyle(.white)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .accessibilityLabel("涨跌幅色阶")
        }
        .foregroundStyle(.secondary)
        .font(.caption)
        .padding(.horizontal, 3)
    }
}

private struct HeatmapHoverAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

@MainActor
func heatmapIndustryReturn(_ symbols: [String], store: MarketHeatmapStore, period: HeatmapPeriod, smart: Bool) -> Double? {
    let weighted = symbols.compactMap { symbol -> (Double, Double)? in
        guard let cap = store.regular[symbol]?.capitalization, cap > 0,
              let percent = store.percent(symbol, period: period, smartMode: smart), percent.isFinite else { return nil }
        return (cap, percent)
    }
    let cap = weighted.reduce(0) { $0 + $1.0 }
    return cap > 0 ? weighted.reduce(0) { $0 + $1.0 * $1.1 } / cap : nil
}

func heatmapPercent(_ value: Double?) -> String {
    guard let value, value.isFinite else { return "—" }
    return String(format: value == 0 ? "%.2f%%" : "%+.2f%%", value)
}

func heatmapColor(_ value: Double?, scheme: MarketColorScheme) -> Color {
    guard let value, value.isFinite, value != 0 else { return Color(red: 0.19, green: 0.22, blue: 0.26) }
    let green = (value > 0) == (scheme == .american)
    let magnitude = abs(value)
    let band = magnitude <= 1 ? 0 : magnitude <= 2 ? 1 : magnitude <= 3 ? 2 : 3
    let rising: [(Double, Double, Double)] = [(0.17, 0.27, 0.25), (0.12, 0.34, 0.29), (0.09, 0.40, 0.33), (0.06, 0.47, 0.37)]
    let falling: [(Double, Double, Double)] = [(0.30, 0.23, 0.28), (0.42, 0.24, 0.29), (0.52, 0.24, 0.29), (0.63, 0.25, 0.31)]
    let rgb = (green ? rising : falling)[band]
    return Color(red: rgb.0, green: rgb.1, blue: rgb.2)
}
