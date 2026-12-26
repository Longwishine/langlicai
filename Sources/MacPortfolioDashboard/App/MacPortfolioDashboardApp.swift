import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var wakeObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    private var backgroundActivity: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Bundle.main.bundleURL.pathExtension == "app" {
            Task { @MainActor in
                await AppUpdateService.shared.checkAndPresent(automatic: true)
            }
        }
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
            ?? PortfolioResources.bundle.url(forResource: "AppIcon-Dark", withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = icon
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        backgroundActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "浪理财需要在后台持续刷新行情并记录资产走势"
        )
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { _ in
            NSLog("LangLiCai will sleep; sampling will resume immediately after wake.")
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { _ in
            NSLog("LangLiCai did wake; background refresh remains active.")
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver)
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        if let backgroundActivity {
            ProcessInfo.processInfo.endActivity(backgroundActivity)
            self.backgroundActivity = nil
        }
    }
}

@main
struct MacPortfolioDashboardApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        if CommandLine.arguments.contains("--verify-heatmap-resources") {
            let catalog = MarketHeatmapStore().catalog
            guard !catalog.stocks.isEmpty, !catalog.one.isEmpty, !catalog.two.isEmpty, !catalog.three.isEmpty else {
                print("FAIL 无法加载热力图行业和股票目录")
                exit(1)
            }
            print("PASS 热力图 \(catalog.stocks.count) 只股票，\(catalog.one.count) 个一级行业，\(catalog.two.count) 个二级行业，\(catalog.three.count) 个三级行业")
            exit(0)
        }
        if let flag = CommandLine.arguments.firstIndex(of: "--verify-speech-audio"),
           CommandLine.arguments.indices.contains(flag + 1) {
            let speech = RecordedSpeechRecognizer()
            speech.contextualStrings = ["入金", "出金", "买入", "卖出", "人民币", "美元"]
            speech.verifyAudioFile(URL(fileURLWithPath: CommandLine.arguments[flag + 1]))
            let deadline = Date().addingTimeInterval(18)
            while speech.completion == nil, Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            if let result = speech.completion, result.failure == nil {
                print("PASS local recorded speech verification: \(result.text)")
                if let draft = try? VoiceLedgerParser.parse(result.text, securities: [], defaultCurrency: .usd) {
                    print("DRAFT kind=\(draft.kind.rawValue) symbol=\(draft.symbol) shares=\(draft.shares) price=\(draft.price) amount=\(draft.amount) currency=\(draft.currency.rawValue)")
                }
                speech.stop()
                exit(0)
            }
            print("FAIL local recorded speech verification: \(speech.completion?.failure ?? "verification deadline exceeded")")
            speech.stop()
            exit(1)
        }
        if CommandLine.arguments.contains("--verify-minute-backfill-live") {
            let semaphore = DispatchSemaphore(value: 0)
            var exitCode: Int32 = 1

            Task.detached {
                do {
                    let histories = try await TencentMinuteHistoryService().fetch(
                        symbols: ["510300", "AAPL"]
                    )
                    let china = histories["510300"] ?? []
                    let us = histories["AAPL"] ?? []
                    let chinaIsClean = !china.isEmpty && china.allSatisfy { point in
                        let phase = MarketTradingStatus.phase(for: .chinaA, at: point.timestamp)
                        var calendar = Calendar(identifier: .gregorian)
                        calendar.timeZone = MarketTradingStatus.timeZone(for: .chinaA)
                        let components = calendar.dateComponents([.hour, .minute], from: point.timestamp)
                        let minutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)
                        return phase == .regular || minutes == 11 * 60 + 30 || minutes == 15 * 60
                    }
                    let usIsClean = !us.isEmpty && us.allSatisfy { point in
                        MarketTradingStatus.phase(for: .us, at: point.timestamp) == .regular
                            || USMarketCalendar.minutesSinceStartOfDay(point.timestamp)
                                == USMarketCalendar.regularCloseMinutes(on: point.timestamp)
                    }
                    guard chinaIsClean, usIsClean else {
                        print("FAIL minute backfill live verification: invalid session rows")
                        semaphore.signal()
                        return
                    }

                    print("PASS minute backfill live verification: 510300=\(china.count) rows, AAPL=\(us.count) rows")
                    if let first = china.first, let last = china.last {
                        print("A range: \(first.timestamp) ... \(last.timestamp)")
                    }
                    if let first = us.first, let last = us.last {
                        print("US range: \(first.timestamp) ... \(last.timestamp)")
                    }
                    exitCode = 0
                } catch {
                    print("FAIL minute backfill live verification: \(error.localizedDescription)")
                }
                semaphore.signal()
            }

            semaphore.wait()
            exit(exitCode)
        }

        if CommandLine.arguments.contains("--test-tencent-symbol-search") {
            let semaphore = DispatchSemaphore(value: 0)
            var exitCode: Int32 = 1

            Task.detached {
                let cases: [(market: TradingMarket, input: String, expectedKinds: Set<SecurityInstrumentKind>)] = [
                    (.chinaA, "600519", [.stock]),
                    (.chinaA, "510300", [.etf]),
                    (.hongKong, "00700", [.stock]),
                    (.hongKong, "02800", [.etf, .fund]),
                    (.us, "AAPL", [.stock]),
                    (.us, "SPY", [.etf]),
                    (.us, "USB", [.stock])
                ]
                let symbols = cases.compactMap { TencentQuoteService.lookupSymbol(from: $0.input, market: $0.market) }
                var allPassed = symbols.count == cases.count

                do {
                    let quotes = try await TencentQuoteService().fetch(symbols: symbols)
                    let quoteMap = Dictionary(uniqueKeysWithValues: quotes.map { ($0.symbol, $0) })
                    for item in cases {
                        guard let symbol = TencentQuoteService.lookupSymbol(from: item.input, market: item.market),
                              let quote = quoteMap[symbol],
                              quote.price.isFinite,
                              quote.price > 0,
                              !quote.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                              item.expectedKinds.contains(quote.instrumentKind),
                              quote.source == "腾讯行情" else {
                            print("FAIL Tencent symbol search: \(item.market.title) \(item.input)")
                            allPassed = false
                            continue
                        }
                        print("PASS Tencent symbol search: \(item.market.title) \(quote.symbol) | \(quote.name) | \(quote.price) | \(quote.changePct)% | \(quote.sourceTime) | \(quote.instrumentKind.rawValue)")
                    }
                } catch {
                    print("FAIL Tencent symbol search request: \(error.localizedDescription)")
                    allPassed = false
                }

                exitCode = allPassed ? 0 : 1
                semaphore.signal()
            }

            semaphore.wait()
            exit(exitCode)
        }

        if CommandLine.arguments.contains("--verify-trend") {
            do {
                try MainActor.assumeIsolated {
                    try TrendVerification.run()
                }
                print("PASS trend verification: regular-session sampling, 5-second guard, old-time guard, non-regular guard, complete-holdings guard, hourly candles, chart windows")
                exit(0)
            } catch {
                print("FAIL trend verification: \(error)")
                exit(1)
            }
        }

        if CommandLine.arguments.contains("--test-bing-search") {
            let semaphore = DispatchSemaphore(value: 0)
            var exitCode: Int32 = 1

            Task.detached {
                let searchService = SearchService(provider: BingSearchProvider())
                let directQueries = ["DeepSeek latest news"]
                var allPassed = true

                for query in directQueries {
                    let payload = await searchService.searchWeb(
                        options: WebSearchOptions(
                            query: query,
                            count: 3,
                            freshness: .any,
                            language: .zhCN
                        )
                    )

                    if payload.results.isEmpty {
                        print("FAIL Bing search: \(query) | \(payload.error ?? "empty results")")
                        allPassed = false
                    } else {
                        print("PASS Bing search: \(query) | \(payload.results.count) sources")
                        for (index, result) in payload.results.enumerated() {
                            print("[\(index + 1)] \(result.title) \(result.url)")
                        }
                    }
                }

                let portfolioQueries = SearchQueryPlanner.queries(
                    toolQuery: "今日持仓消息面",
                    question: "请查询今日持仓消息面",
                    symbols: ["SMH", "QQQM", "NVDA"]
                )
                print("Planned portfolio Bing queries: \(portfolioQueries.joined(separator: " | "))")

                let portfolioPayload = await searchService.searchWebBatch(
                    queries: portfolioQueries,
                    count: 6,
                    freshness: .any,
                    language: .zhCN
                )

                if portfolioPayload.results.isEmpty {
                    print("FAIL Bing portfolio search: \(portfolioPayload.error ?? "empty results")")
                    allPassed = false
                } else {
                    print("PASS Bing portfolio search: \(portfolioPayload.results.count) sources")
                    for (index, result) in portfolioPayload.results.enumerated() {
                        print("[\(index + 1)] \(result.title) \(result.url)")
                    }
                }

                if allPassed {
                    exitCode = 0
                }
                semaphore.signal()
            }

            semaphore.wait()
            exit(exitCode)
        }

        if CommandLine.arguments.contains("--test-deepseek-web") {
            let semaphore = DispatchSemaphore(value: 0)
            var exitCode: Int32 = 1

            Task.detached {
                do {
                    let response = try await DeepSeekAnalysisService().analyze(
                        question: "请联网搜索今日 SMH、QQQM、NVDA 的持仓消息面，并用中文简要总结。",
                        context: "这是一个以美股科技和半导体为主的组合。",
                        symbols: ["SMH", "QQQM", "NVDA"]
                    )

                    print("DeepSeek usedSearch: \(response.usedSearch)")
                    print("DeepSeek sources: \(response.sources.count)")
                    for (index, source) in response.sources.prefix(6).enumerated() {
                        print("[\(index + 1)] \(source.title) \(source.url)")
                    }
                    print("Answer preview: \(response.answer.limited(to: 500))")
                    exitCode = response.usedSearch && !response.sources.isEmpty ? 0 : 1
                } catch {
                    print("FAIL DeepSeek web search: \(error.localizedDescription)")
                }
                semaphore.signal()
            }

            semaphore.wait()
            exit(exitCode)
        }

        if CommandLine.arguments.contains("--test-eastmoney-live-context")
            || CommandLine.arguments.contains("--test-eastmoney-live-answer")
            || CommandLine.arguments.contains("--test-eastmoney-live-quote") {
            let semaphore = DispatchSemaphore(value: 0)
            var exitCode: Int32 = 1

            Task.detached {
                do {
                    let quoteOnlyDiagnostic = CommandLine.arguments.contains("--test-eastmoney-live-quote")
                    let question = quoteOnlyDiagnostic
                        ? "招商蛇口呢？"
                        : "最近中际旭创为什么下跌，股吧讨论氛围和最新公告如何"
                    let expectedCode = quoteOnlyDiagnostic ? "001979" : "300308"
                    let plan = try await DeepSeekAnalysisService().planLiveSearchQueries(
                        question: question,
                        securityHints: quoteOnlyDiagnostic
                            ? "非持仓查询目标：001979 招商蛇口"
                            : "非持仓查询目标：300308 中际旭创"
                    )
                    let result = await EastmoneyLiveContextService().fetch(
                        plan: plan,
                        question: question,
                        holdings: [],
                        trackedSecurities: []
                    )

                    print("DeepSeek search plan origin: \(plan.origin)")
                    print("DeepSeek shouldSearch: \(plan.shouldSearch), includeQuotes: \(plan.includeQuotes)")
                    for query in plan.queries {
                        print("QUERY [\(query.channels.map(\.rawValue).joined(separator: ","))] \(query.query)")
                    }
                    print("Eastmoney matched codes: \(result.matchedCodes.joined(separator: ","))")
                    print("Eastmoney sources: \(result.sources.count)")
                    print("Eastmoney warning: \(result.warning ?? "none")")
                    print("Eastmoney context characters: \(result.context.count)")
                    print(result.context.limited(to: 1_200))
                    var passed = plan.queries.count >= (quoteOnlyDiagnostic ? 1 : 2)
                        && result.matchedCodes.contains(expectedCode)
                        && result.context.contains(quoteOnlyDiagnostic ? "招商蛇口" : "中际旭创")
                    if CommandLine.arguments.contains("--test-eastmoney-live-answer") {
                        let response = try await DeepSeekAnalysisService().analyze(
                            question: question,
                            context: """
                            【诊断用本地组合快照】
                            本次验证只注入东方财富实时检索语料，正式 App 运行时这里会由 PortfolioAnalyst.context 同时拼入完整持仓、行情、新闻摘要、消息面评分和理财师 Skill。

                            \(result.context)
                            """,
                            symbols: result.matchedCodes,
                            model: .deepSeekFlash,
                            usedSearch: true,
                            searchProvider: "东方财富（DeepSeek关键词规划）",
                            sources: result.sources
                        )
                        print("Final DeepSeek usedSearch: \(response.usedSearch)")
                        print("Final DeepSeek sources: \(response.sources.count)")
                        print("Final DeepSeek answer:")
                        print(response.answer)
                        passed = passed && !response.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    }
                    exitCode = passed ? 0 : 1
                } catch {
                    print("FAIL Eastmoney live context: \(error.localizedDescription)")
                }
                semaphore.signal()
            }

            semaphore.wait()
            exit(exitCode)
        }

        if CommandLine.arguments.contains("--test-search-quality") {
            let semaphore = DispatchSemaphore(value: 0)
            var exitCode: Int32 = 1

            Task.detached {
                let queries = SearchQueryPlanner.queries(
                    toolQuery: "标普 最新消息",
                    question: "标普今天怎么样？",
                    symbols: []
                )
                let payload = await SearchService(provider: BingSearchProvider()).searchWebBatch(
                    queries: queries,
                    count: 6,
                    freshness: .any,
                    language: .zhCN
                )
                print("Planned SP500 queries: \(queries.joined(separator: " | "))")

                let weakSourceKeywords = ["baike.baidu.com", "百度百科", "百科"]
                let hasWeakSource = payload.results.contains { result in
                    weakSourceKeywords.contains { keyword in
                        result.url.localizedCaseInsensitiveContains(keyword)
                            || result.title.localizedCaseInsensitiveContains(keyword)
                    }
                }

                if payload.results.isEmpty || hasWeakSource {
                    print("FAIL SP500 search quality: \(payload.error ?? "weak or empty sources")")
                } else {
                    print("PASS SP500 search quality: \(payload.results.count) sources")
                    for (index, result) in payload.results.enumerated() {
                        print("[\(index + 1)] \(result.title) \(result.url)")
                    }
                    exitCode = 0
                }
                semaphore.signal()
            }

            semaphore.wait()
            exit(exitCode)
        }
    }

    var body: some Scene {
        Window("浪理财", id: "main") {
            ContentView()
                .frame(minWidth: 1180, minHeight: 760)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("检查更新…") {
                    Task { await AppUpdateService.shared.checkAndPresent() }
                }
            }
        }

        Settings {
            SettingsView()
        }
    }
}

private struct SettingsView: View {
    @State private var keys: [String: String] = [:]
    @State private var keyStatus = ""
    var body: some View {
        Form {
            UpdateSettingsView()
            Divider()
            Text("AI 服务密钥").font(.headline)
            ForEach(APIKeyStore.names, id: \.self) { name in
                SecureField(APIKeyStore.label(name), text: Binding(
                    get: { keys[name] ?? "" },
                    set: { keys[name] = $0 }
                ))
            }
            Button("保存密钥") {
                let results = APIKeyStore.names.map { APIKeyStore.save(keys[$0] ?? "", name: $0) }
                keyStatus = results.allSatisfy { $0 == errSecSuccess || $0 == errSecItemNotFound }
                    ? "已保存到钥匙串" : "钥匙串保存失败"
            }
            if !keyStatus.isEmpty { Text(keyStatus).foregroundStyle(.secondary) }
            Text("默认模式按交易时段更新。美股周末优先参考股票 PERP 标记价，其余沿用最近盘后价。点持仓明细的报价图标，可只看该股的常规时段行情。")
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 420)
        .onAppear {
            keys = Dictionary(uniqueKeysWithValues: APIKeyStore.names.map { ($0, APIKeyStore.read($0)) })
        }
    }
}
