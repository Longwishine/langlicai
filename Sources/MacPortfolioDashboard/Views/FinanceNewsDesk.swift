import AppKit
import SwiftUI
#if canImport(Translation)
import Translation
#endif

@MainActor
struct FinanceNewsDesk: View {
    enum Channel: String, CaseIterable {
        case focus = "关注", flash = "快讯", press = "外媒", forum = "论坛", saved = "收藏"

        var kind: FinanceFeedKind? {
            switch self {
            case .flash: .flash
            case .press: .press
            case .forum: .forum
            case .focus, .saved: nil
            }
        }

        var emptyMessage: String {
            switch self {
            case .focus: "暂无符合关注关键词的新闻"
            case .flash: "暂无快讯"
            case .press: "暂无外媒资讯"
            case .forum: "暂无持仓论坛讨论"
            case .saved: "还没有收藏的资讯"
            }
        }
    }

    var viewModel: PortfolioViewModel
    @Binding var pendingNewsSymbol: String?
    var onRecordTrade: (String) -> Void
    var onOpenHeatmap: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("newsDeskChannel") private var channel = Channel.focus
    @AppStorage("newsDeskTranslateTitles") private var translatesTitles = true
    @AppStorage("newsDeskBlockedTerms") private var blockedTerms = ""
    @AppStorage("newsDeskBlockedOutlets") private var blockedOutlets = ""
    @State private var search = ""
    @State private var rows: [ArchivedFinanceFeedItem] = []
    @State private var limit = 30
    @State private var lastLoaded: [FinanceFeedKind: Date] = [:]
    @State private var lastForumSymbols: [String] = []
    @State private var activeLoads: Set<FinanceFeedKind> = []
    @State private var updatedAt: Date?
    @State private var loadID = UUID()
    @State private var lastFlashImport: String?
    @State private var error: String?
    @State private var sourceWarning: String?
    @State private var showFilters = false
    @State private var customKeyword = ""
    @State private var sourceTitles: Set<String> = []
    @State private var translating: Set<String> = []
    @State private var failedTranslations: Set<String> = []
    @State private var offlineItem: FinanceFeedItem?
    @State private var confirmingArchiveClear = false
    @State private var actionError: String?
    @State private var copiedShare = false
    @State private var selectedSecurity: TrackedSecurity?
    private let archivePageSize = 30

    private var archive: FinanceFeedArchive { viewModel.financeFeedArchive }

    private var selection: QuerySelection {
        QuerySelection(channel: channel, search: search, limit: limit,
                       keywords: channel == .focus ? viewModel.newsFilterKeywords : [],
                       symbols: channel == .forum ? viewModel.holdings.map(\.code).sorted() : [],
                       blockedTerms: blockedTerms, blockedOutlets: blockedOutlets)
    }

    private var loading: Bool {
        switch channel {
        case .focus: !activeLoads.isDisjoint(with: [.flash, .press])
        case .saved: false
        default: channel.kind.map { activeLoads.contains($0) } ?? false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            masthead
            channelStrip
            if channel == .press || channel == .forum {
                Text(channel == .press
                     ? "31 家外媒 · 简体中文标题与原文"
                     : "当前持仓的股吧讨论 · 内容为网友观点")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
            }
            feedRows
        }
        .glassCard()
        .task(id: selection) {
            do {
                try await Task.sleep(for: .milliseconds(160))
                await loadRows()
            } catch {}
        }
        .task(id: channel) {
            sourceWarning = nil
            await reload(force: false)
        }
        .task(id: flashSignature) {
            await importFlash()
            await loadRows()
        }
        .task(id: selection.symbols) {
            guard channel == .forum else { return }
            await reload(force: false)
        }
        .background {
            #if canImport(Translation)
            if #available(macOS 15.0, *), let offlineItem {
                FinanceLocalTranslationHost(item: offlineItem) { translation in
                    completeOfflineTranslation(translation, for: offlineItem)
                }
                .id(offlineItem.id)
                .frame(width: 1, height: 1)
                .accessibilityHidden(true)
            }
            #endif
        }
        .confirmationDialog("清除本频道归档？", isPresented: $confirmingArchiveClear, titleVisibility: .visible) {
            Button("清除未收藏条目", role: .destructive) {
                guard let kind = channel.kind else { return }
                Task {
                    await perform {
                        try await archive.deleteUnsaved(kind: kind)
                    }
                }
            }
        }
        .alert("资讯操作未完成", isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        )) {
            Button("好", role: .cancel) { actionError = nil }
        } message: {
            Text(actionError ?? "")
        }
        .popover(isPresented: $copiedShare) { ShareCopyConfirmationPopover() }
        .sheet(item: $selectedSecurity) { item in
            WatchlistSecurityDetail(item: item, viewModel: viewModel, actions: tickerActions)
        }
        .onAppear { consumePendingNewsSymbol() }
        .onChange(of: pendingNewsSymbol) { _, _ in consumePendingNewsSymbol() }
    }

    private var flashSignature: String {
        "\(viewModel.newsCorpusItems.count)|\(viewModel.newsCorpusItems.first?.id ?? "")"
    }

    private var tickerActions: TickerDetailActions {
        TickerDetailActions(
            recordTrade: onRecordTrade,
            relatedNews: { symbol in openRelatedNews(symbol) },
            openHeatmap: { _ in onOpenHeatmap() }
        )
    }

    private func openRelatedNews(_ symbol: String) {
        channel = .flash
        search = symbol
        limit = archivePageSize
        rows = []
    }

    private func consumePendingNewsSymbol() {
        guard let symbol = pendingNewsSymbol else { return }
        pendingNewsSymbol = nil
        openRelatedNews(symbol)
    }

    private var masthead: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                heading
                Spacer()
                tools
            }
            VStack(alignment: .leading, spacing: 10) {
                heading
                tools
            }
        }
        .padding(16)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("市场消息").font(.title2.bold())
            if let updatedAt {
                Text("更新于 \(updatedAt.formatted(.dateTime.month().day().hour().minute()))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var tools: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索标题、来源或代码", text: $search)
                    .textFieldStyle(.plain)
                    .frame(minWidth: 100, idealWidth: 170, maxWidth: 230)
                    .onChange(of: search) { _, _ in limit = archivePageSize }
                if !search.isEmpty {
                    icon("xmark.circle.fill", label: "清除搜索") { search = "" }
                }
            }
            .padding(7)
            .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
            icon("line.3.horizontal.decrease.circle", label: "资讯筛选") { showFilters.toggle() }
                .popover(isPresented: $showFilters, arrowEdge: .bottom) { filters }
            icon("arrow.clockwise", label: "刷新\(channel.rawValue)") {
                Task { await reload(force: true) }
            }
            .disabled(loading || channel == .saved)
        }
    }

    private var channelStrip: some View {
        HStack(spacing: 0) {
            ForEach(Channel.allCases, id: \.self) { tab in
                Button {
                    guard tab != channel else { return }
                    limit = archivePageSize
                    rows = []
                    channel = tab
                } label: {
                    VStack(spacing: 8) {
                        Text(tab.rawValue)
                            .font(.subheadline.weight(tab == channel ? .semibold : .regular))
                            .foregroundStyle(tab == channel ? Color.cyan : Color.secondary)
                        Rectangle()
                            .fill(tab == channel ? Color.cyan : Color.primary.opacity(0.09))
                            .frame(height: 2)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == channel ? [.isSelected] : [])
            }
        }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 11) {
            Toggle("自动翻译外媒标题", isOn: $translatesTitles)
                .onChange(of: translatesTitles) { _, enabled in
                    if !enabled { sourceTitles.removeAll() }
                    else { failedTranslations.removeAll() }
                }
            TextField("屏蔽关键词（逗号间隔）", text: $blockedTerms)
            TextField("屏蔽来源（逗号间隔）", text: $blockedOutlets)
            Divider()
            Text("关注关键词").font(.headline)
            HStack {
                TextField("名称、代码或关键词", text: $customKeyword).onSubmit(addKeyword)
                Button("添加", action: addKeyword).disabled(customKeyword.isEmpty)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(viewModel.newsFilterKeywords, id: \.self) { keyword in
                        HStack {
                            Text(keyword)
                            Spacer()
                            icon("minus.circle", label: "移除 \(keyword)") { viewModel.removeNewsFilterKeyword(keyword) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 142)
            Button("恢复自动关注关键词") { viewModel.restoreAutomaticNewsFilterKeywords() }
            if channel == .press || channel == .forum {
                Divider()
                Button("清除本频道归档…", role: .destructive) {
                    showFilters = false
                    confirmingArchiveClear = true
                }
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private var feedRows: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if loading || viewModel.isNewsFetching && channel == .flash {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在更新\(channel.rawValue)").foregroundStyle(.secondary)
                }
                .font(.caption)
                .padding(.vertical, 10)
            }
            if let error = error ?? sourceWarning {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.vertical, 10)
            }
            if rows.isEmpty && !loading {
                Text(search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? channel.emptyMessage : "没有符合搜索条件的资讯")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 100)
            }
            ForEach(Array(rows.prefix(limit))) { row in
                Divider()
                articleRow(row)
                    .task(id: translatesTitles) {
                        guard translatesTitles, row.translatedTitle == nil, !failedTranslations.contains(row.id) else { return }
                        await translate(row, userRequested: false)
                    }
            }
            if rows.count > limit {
                Button("加载更多") { limit += archivePageSize }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private func articleRow(_ row: ArchivedFinanceFeedItem) -> some View {
        let item = row.item
        let title = displayedTitle(row)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(item.outlet).font(.caption.weight(.semibold)).foregroundStyle(.cyan)
                if let symbol = item.symbol {
                    Button {
                        let normalized = TradingMarket.normalizedSymbol(symbol)
                        selectedSecurity = TrackedSecurity(
                            symbol: normalized,
                            name: viewModel.displayQuote(for: normalized)?.name ?? normalized,
                            market: TradingMarket.inferred(from: normalized),
                            instrumentKind: .stock
                        )
                    } label: {
                        Text(symbol).font(.caption.monospaced().weight(.medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("查看 \(symbol) 标的走势")
                    .accessibilityLabel("查看 \(symbol) 标的走势")
                }
                Spacer()
                Text(item.publishedAt.formatted(.dateTime.month().day().hour().minute()))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Button {
                NSWorkspace.shared.open(item.url)
                Task { await perform { try await archive.markRead(item) } }
            } label: {
                Text(title)
                    .font(.callout.weight(row.isRead ? .regular : .semibold))
                    .foregroundStyle(row.isRead ? Color.secondary : Color.primary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .help("打开原文")
            if let summary = item.summary, summary != item.title {
                Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            HStack(spacing: 13) {
                icon(row.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup", label: row.isLiked ? "取消点赞" : "点赞并收藏") {
                    Task { await perform { try await archive.toggleLiked(item) } }
                }
                icon(row.isSaved ? "bookmark.fill" : "bookmark", label: row.isSaved ? "取消收藏" : "收藏") {
                    Task { await perform { try await archive.toggleSaved(item) } }
                }
                ShareLink(item: item.url, subject: Text(title)) {
                    Image(systemName: "square.and.arrow.up").font(.caption)
                }
                .buttonStyle(.plain)
                .help("分享原文链接")
                if item.kind == .press, item.hasEnglishHeadline {
                    Button {
                        if row.translatedTitle != nil {
                            if !sourceTitles.insert(row.id).inserted { sourceTitles.remove(row.id) }
                        } else {
                            Task { await translate(row, userRequested: true) }
                        }
                    } label: {
                        Text(translating.contains(row.id) ? "翻译中" : title == item.title ? "查看译文" : "查看原文标题")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .disabled(translating.contains(row.id))
                }
                Spacer()
                Menu {
                    Button("复制快讯分享卡") { copyShare(row) }
                    Button("删除这条资讯", role: .destructive) {
                        Task { await perform { try await archive.hide(item) } }
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.caption)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("资讯操作")
            }
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 12)
    }

    private func icon(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.callout)
                .frame(minWidth: 22, minHeight: 22)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private func addKeyword() {
        if viewModel.addNewsFilterKeyword(customKeyword) { customKeyword = "" }
    }

    private func copyShare(_ row: ArchivedFinanceFeedItem) {
        let item = row.item
        let contents = [item.title, item.summary ?? "", item.symbol ?? ""].joined(separator: " ")
        let symbols = viewModel.holdings.compactMap { holding -> String? in
            let match = holding.code == item.symbol ||
                !HoldingNewsKeywordWhitelist.matchingKeywords(in: contents, keywords: [holding.code, holding.name]).isEmpty
            return match ? holding.code : nil
        }
        var included = Set<String>()
        let related = ([item.symbol].compactMap { $0 } + symbols).filter { included.insert($0).inserted }
        do {
            let data = try FinanceNewsShare.pngData(item: item, title: displayedTitle(row), symbols: related, colorScheme: colorScheme)
            try ShareClipboard.copyPNG(data)
            copiedShare = true
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func displayedTitle(_ row: ArchivedFinanceFeedItem) -> String {
        let shouldTranslate = translatesTitles ? !sourceTitles.contains(row.id) : sourceTitles.contains(row.id)
        return shouldTranslate ? row.translatedTitle ?? row.item.title : row.item.title
    }

    private func importFlash() async {
        let signature = flashSignature
        guard lastFlashImport != signature else { return }
        let items = viewModel.financeFeedFlashItems
        do {
            try await archive.append(items)
            lastFlashImport = signature
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func loadRows() async {
        let request = UUID()
        loadID = request
        let selection = selection
        do {
            let incoming = try await archive.list(
                kind: selection.channel.kind, savedOnly: selection.channel == .saved,
                query: selection.search, limit: selection.limit + 1,
                filter: { selection.includes($0) }
            )
            guard loadID == request, self.selection == selection, !Task.isCancelled else { return }
            rows = incoming
            error = nil
        } catch {
            guard loadID == request else { return }
            self.error = error.localizedDescription
        }
    }

    private func reload(force: Bool) async {
        switch channel {
        case .focus:
            async let flash: Void = refresh(.flash, force: force)
            async let press: Void = refresh(.press, force: force)
            _ = await (flash, press)
        case .flash: await refresh(.flash, force: force)
        case .press: await refresh(.press, force: force)
        case .forum: await refresh(.forum, force: force)
        case .saved: break
        }
        await loadRows()
    }

    private func refresh(_ kind: FinanceFeedKind, force: Bool) async {
        let forumSymbols = kind == .forum ? viewModel.holdings.map(\.code).sorted() : []
        let changedForumSymbols = kind == .forum && lastForumSymbols != forumSymbols
        guard !activeLoads.contains(kind),
              force || changedForumSymbols || (lastLoaded[kind].map { Date().timeIntervalSince($0) >= 600 } ?? true) else { return }
        activeLoads.insert(kind)
        defer { activeLoads.remove(kind) }
        if kind == .flash {
            async let tencent = viewModel.refreshTencentHoldingNews()
            if force { await viewModel.fetchLatestNews() }
            else { await viewModel.fetchLatestNewsIfNeeded() }
            await importFlash()
            do { try await archive.append(await tencent) }
            catch { self.error = error.localizedDescription }
            updatedAt = viewModel.lastNewsFetchTime ?? updatedAt
            if let time = viewModel.lastNewsFetchTime { lastLoaded[kind] = time }
            return
        }

        do {
            let archive = archive
            let persist: @Sendable ([FinanceFeedItem]) async -> Void = { items in
                do {
                    try await archive.append(items)
                    await self.loadRows()
                } catch {
                    await self.reportArchiveError(error.localizedDescription)
                }
            }
            let successes: Int
            if kind == .press {
                successes = try await InternationalNewsService.bundled().fetch(onBatch: persist)
            } else {
                guard !viewModel.holdings.isEmpty else { return }
                successes = await viewModel.refreshHoldingForum(onBatch: persist)
            }
            guard !Task.isCancelled else { return }
            if successes > 0 {
                lastLoaded[kind] = .now
                if kind == .forum { lastForumSymbols = forumSymbols }
                updatedAt = .now
                sourceWarning = nil
            } else if channel.kind == kind {
                sourceWarning = kind == .press ? "外媒暂时无法更新，当前显示本机归档。" : "股吧暂时无法更新，当前显示本机归档。"
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func reportArchiveError(_ message: String) { error = message }

    private func perform(_ action: () async throws -> Void) async {
        do {
            try await action()
            await loadRows()
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func translate(_ row: ArchivedFinanceFeedItem, userRequested: Bool) async {
        guard row.item.kind == .press, row.item.hasEnglishHeadline, translating.insert(row.id).inserted else { return }
        defer { translating.remove(row.id) }
        guard let translated = await FinanceHeadlineTranslator().translate(row.item) else {
            guard !Task.isCancelled else { return }
            failedTranslations.insert(row.id)
            if userRequested {
                #if canImport(Translation)
                if #available(macOS 15.0, *) {
                    offlineItem = row.item
                    return
                }
                #endif
                actionError = "目前无法获取译文，可以稍后重试。"
            }
            return
        }
        if userRequested {
            if translatesTitles { sourceTitles.remove(row.id) } else { sourceTitles.insert(row.id) }
        }
        await perform { try await archive.setTranslation(translated, for: row.id) }
    }

    private func completeOfflineTranslation(_ translation: String?, for item: FinanceFeedItem) {
        guard offlineItem?.id == item.id else { return }
        offlineItem = nil
        guard let translation, translation.range(of: #"\p{Han}"#, options: .regularExpression) != nil else {
            actionError = "目前无法获取译文，可以稍后重试。"
            return
        }
        if translatesTitles { sourceTitles.remove(item.id) } else { sourceTitles.insert(item.id) }
        Task {
            await MarketFeedActivity.shared.record(.translator, .data)
            await perform { try await archive.setTranslation(translation, for: item.id) }
        }
    }

    private struct QuerySelection: Hashable, Sendable {
        let channel: Channel
        let search: String
        let limit: Int
        let keywords: [String]
        let symbols: [String]
        let blockedTerms: String
        let blockedOutlets: String

        private func terms(_ text: String) -> [String] {
            text.split { ",，、\n".contains($0) }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
        }

        func includes(_ row: ArchivedFinanceFeedItem) -> Bool {
            let item = row.item
            let contents = [item.title, item.summary ?? "", row.translatedTitle ?? ""].joined(separator: " ")
            let lowercased = contents.lowercased()
            guard !terms(blockedTerms).contains(where: lowercased.contains),
                  !terms(blockedOutlets).contains(where: item.outlet.lowercased().contains) else { return false }

            switch channel {
            case .focus:
                return item.kind != .forum && !keywords.isEmpty &&
                    !HoldingNewsKeywordWhitelist.matchingKeywords(
                        in: contents + " " + (item.symbol ?? ""), keywords: keywords
                    ).isEmpty
            case .forum:
                return item.symbol.map(symbols.contains) ?? false
            default:
                return true
            }
        }
    }
}

#if canImport(Translation)
@available(macOS 15.0, *)
private struct FinanceLocalTranslationHost: View {
    let item: FinanceFeedItem
    let complete: @MainActor (String?) -> Void

    @State private var configuration: TranslationSession.Configuration?

    var body: some View {
        Color.clear
            .task(id: item.id) {
                configuration = TranslationSession.Configuration(
                    source: Locale.Language(identifier: "en"),
                    target: Locale.Language(identifier: "zh-Hans")
                )
            }
            .translationTask(configuration) { session in
                let result = try? await session.translate(item.title)
                await complete(result?.targetText)
            }
    }
}
#endif
