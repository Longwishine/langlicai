import AppKit
import SwiftUI
import Testing
@testable import MacPortfolioDashboard

@Suite("美股热力图", .serialized)
@MainActor struct MarketHeatmapTests {
    @Test("安装版只读取应用内的热力图资源，缺失时正常退出自检")
    func installedCatalogDoesNotFallBackToBuildDirectory() throws {
        // Run in a fresh process each time because the catalog is cached on first access.
        let files = FileManager.default
        let name = "MacPortfolioDashboard"
        let configuredExecutable = ProcessInfo.processInfo.environment["LANGLICAI_DASHBOARD_EXECUTABLE"]
            .map { URL(fileURLWithPath: $0) }
        let resources = PortfolioResources.bundle.bundleURL
        let executableCandidates = [
            configuredExecutable,
            resources.deletingLastPathComponent().appendingPathComponent(name)
        ].compactMap { $0 }
        let sourceExecutable = try #require(
            executableCandidates.first { files.isExecutableFile(atPath: $0.path) },
            "Could not locate the built MacPortfolioDashboard executable"
        )
        let app = files.temporaryDirectory.appendingPathComponent("\(UUID()).app")
        let contents = app.appendingPathComponent("Contents")
        let installedExecutable = contents.appendingPathComponent("MacOS/\(name)")
        try files.createDirectory(at: installedExecutable.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? files.removeItem(at: app) }
        try files.copyItem(at: sourceExecutable, to: installedExecutable)
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleExecutable": name, "CFBundlePackageType": "APPL"],
            format: .xml, options: 0)
        try plist.write(to: contents.appendingPathComponent("Info.plist"))

        func verify(expected: Int32) throws {
            let process = Process()
            process.executableURL = installedExecutable
            process.arguments = ["--verify-heatmap-resources"]
            process.standardOutput = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            #expect(process.terminationReason == .exit)
            #expect(process.terminationStatus == expected)
        }

        try verify(expected: 1)
        let installed = contents.appendingPathComponent("Resources/\(resources.lastPathComponent)")
        try files.createDirectory(at: installed, withIntermediateDirectories: true)
        let filename = "market-heatmap-universe.json"
        let catalog = installed.appendingPathComponent(filename)
        try Data("{}".utf8).write(to: catalog)
        try verify(expected: 1)
        let sourceCatalog = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/MacPortfolioDashboard/Resources")
            .appendingPathComponent(filename)
        try Data(contentsOf: sourceCatalog).write(to: catalog)
        try verify(expected: 0)
    }

    @Test func indexMembershipIsStableAcrossThreeLevels() throws {
        let catalog = HeatmapCatalog.bundled
        #expect(catalog.stocks.count == 500)
        #expect(catalog.one.count == 11)
        #expect(catalog.two.count == 25)
        #expect(catalog.three.count == 128)
        for scope in HeatmapScope.allCases {
            let universe = catalog.symbols(in: scope)
            for level in [catalog.one, catalog.two, catalog.three] {
                let members = level.flatMap(\.tickers).filter(universe.contains)
                #expect(members.count == universe.count)
                #expect(Set(members) == universe)
            }
        }
        for group in catalog.one + catalog.two {
            let members = catalog.children(of: group).flatMap(\.tickers)
            #expect(group.tickers.count == members.count)
            #expect(Set(group.tickers) == Set(members))
        }
        let software = try #require(catalog.industry("45103020"))
        #expect(catalog.path(to: software).map(\.code) == ["45", "4510", "45103020"])
        #expect(software.tickers.contains("MSFT"))
        #expect(catalog.children(of: software).isEmpty)
    }

    @Test func badgeCoverageAndContrast() throws {
        for symbol in HeatmapCatalog.bundled.stocks.keys.sorted() {
            let badge = try #require(HeatmapArtwork.badge(for: symbol), "Missing \(symbol)")
            #expect(badge.image.size.width > 0 && badge.image.size.height > 0)
            #expect(badge.scale > 0 && badge.scale <= 0.85)
        }
        #expect(HeatmapArtwork.badge(for: "IBM")?.lightInk == true)
        #expect(HeatmapArtwork.badge(for: "AMZN")?.needsContrast == true)
        #expect(HeatmapArtwork.badge(for: "MSFT")?.lightInk == false)
    }

    @Test func sessionFollowsUSClock() throws {
        let date = ISO8601DateFormatter()
        let cases = [
            ("2026-12-04T14:29:59Z", "盘前"), ("2026-12-04T14:30:00Z", "盘中"),
            ("2026-12-04T21:00:00Z", "盘后"), ("2026-12-05T01:00:00Z", "周末"),
            ("2026-12-07T01:00:00Z", "夜盘"), ("2026-12-24T23:00:00Z", "休市"),
            ("2026-06-01T13:30:00Z", "盘中")
        ]
        for (stamp, expected) in cases {
            let instant = try #require(date.date(from: stamp))
            #expect(HeatmapSession.title(at: instant) == expected)
        }
    }

    @Test func fillWindowUsesAllContentAndRestoresNativeLayout() {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1240, height: 800),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: true)
        let layout = window.contentLayoutRect
        let mask = window.styleMask
        let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        let hidden = buttons.map { window.standardWindowButton($0)?.isHidden }
        let display = HeatmapPresentation()
        display.columns = .all
        display.expand(in: window, mode: .window)
        #expect(window.styleMask.contains(.fullSizeContentView))
        #expect(window.titlebarAppearsTransparent)
        let anchor = HeatmapWindowLayer.Anchor()
        window.contentView?.addSubview(anchor)
        #expect(anchor.panel.superview === window.contentView)
        #expect(anchor.panel.frame == window.contentView?.bounds)
        #expect(anchor.panel.safeAreaRegions.isEmpty)
        anchor.removeFromSuperview()
        #expect(anchor.panel.superview == nil)
        display.restore()
        #expect(buttons.map { window.standardWindowButton($0)?.isHidden } == hidden)
        #expect(display.mode == .normal && display.columns == .all)
        #expect(window.styleMask == mask && window.contentLayoutRect == layout)
    }

    @Test func fullscreenRestoresEachSidebarConfiguration() {
        let display = HeatmapPresentation()
        for initial in [NavigationSplitViewVisibility.all, .automatic, .detailOnly] {
            display.columns = initial
            display.expand(in: nil)
            display.expand(in: nil)
            #expect(display.expanded)
            #expect(display.columns == .detailOnly)
            display.restore()
            display.restore()
            #expect(!display.expanded)
            #expect(display.columns == initial)
        }
    }

    @Test func portfolioOnlyIncludesOpenPositionsAndWindowModeIsIndependent() {
        let display = HeatmapPresentation()
        display.expand(in: nil, mode: .window)
        #expect(display.mode == .window && display.columns == .detailOnly)
        display.expand(in: nil, mode: .screen)
        #expect(display.mode == .screen)
        display.restore()
        #expect(display.mode == .normal && display.columns == .automatic)
        let positions = [("QQQM", 2.5), ("HK00700", 1.0), ("X", 0.0)].map {
            Holding(code: $0.0, name: $0.0, shares: $0.1, cost: 10, price: 100, priceChange: 0, priceChangePct: 0, sector: "")
        }
        #expect(HeatmapScope.allCases == [.all, .holdings])
        #expect(HeatmapCatalog.bundled.symbols(in: .holdings, holdings: positions) == ["QQQM", "HK00700"])
    }

    @Test("二级板块始终位于所属一级行业内，开关详情不改变行列")
    func sectorLayoutPreservesHierarchy() throws {
        let catalog = HeatmapCatalog.bundled
        let symbols = Set(catalog.stocks.keys)
        let sample = Dictionary(uniqueKeysWithValues: symbols.sorted().enumerated().map { ($1, Double($0 + 1)) })
        for prices in [[:], sample] {
            let weights = HeatmapTreemap.weights(for: symbols) { prices[$0] }
            #expect(weights.count == symbols.count)
            for size in [CGSize(width: 900, height: 530), CGSize(width: 1440, height: 900)] {
                let box = CGRect(origin: .zero, size: size)
                let majors = HeatmapTreemap.sectors(catalog.one, weights: weights, in: box)
                let minors = HeatmapTreemap.sectors(catalog.two, weights: weights, in: box)
                #expect(majors.count == 11 && minors.count == 25)
                for parent in majors {
                    let children = minors.filter { $0.id.hasPrefix(parent.id) }
                    #expect(!children.isEmpty)
                    let area = children.reduce(CGFloat.zero) { $0 + $1.frame.width * $1.frame.height }
                    #expect(abs(area - parent.frame.width * parent.frame.height) < 0.001)
                    for scale in [1.0, (size.width - 324) / size.width] {
                        let bounds = parent.projected(widthScale: scale).frame.insetBy(dx: -0.001, dy: -0.001)
                        for child in children {
                            let frame = child.projected(widthScale: scale).frame
                            #expect(bounds.contains(frame))
                            #expect(frame.minY == child.frame.minY && frame.height == child.frame.height)
                        }
                    }
                }
            }
        }
    }

    @Test("缺行情时按成分股分配占位，不让小行业和大行业等面积")
    func missingWeightIsPerSecurity() {
        let empty = HeatmapTreemap.weights(for: ["A", "B", "C"]) { _ in nil }
        #expect(empty == ["A": 1, "B": 1, "C": 1])
        let sample = ["A": 20.0, "B": 8, "C": .nan, "D": -1]
        let partial = HeatmapTreemap.weights(for: ["A", "B", "C", "D", "E"]) { sample[$0] }
        #expect(partial == ["A": 20, "B": 8, "C": 2, "D": 2, "E": 2])
    }

    @Test("地图单击切换或关闭，右栏逐级返回，换股清空旧历史")
    func inspectorNavigation() {
        var selection = HeatmapSelection()
        selection.pick(.industry("45"))
        selection.follow(.stock("NVDA"))
        selection.follow(.movement("NVDA"))
        #expect(selection.highlights(.stock("NVDA")))
        selection.back()
        #expect(selection.current == .stock("NVDA"))
        selection.back()
        #expect(selection.current == .industry("45") && !selection.canGoBack)
        selection.pick(.industry("45"))
        #expect(selection.current == nil)
        selection.open(.movement("NVDA"))
        #expect(selection.canGoBack)
        selection.pick(.stock("MSFT"))
        #expect(selection.current == .stock("MSFT") && !selection.canGoBack)
        selection.pick(.stock("MSFT"))
        #expect(selection.current == nil)
    }

    @Test func layoutPreservesVisibleBounds() {
        let symbols = HeatmapCatalog.bundled.stocks.keys.sorted()
        let samples: [(id: String, value: Double?)] = symbols.enumerated().map { ($1, Double($0 + 1)) }
        for size in [CGSize(width: 516, height: 546), CGSize(width: 881, height: 524),
                     CGSize(width: 1512, height: 945), CGSize(width: 2560, height: 1440)] {
            let box = CGRect(origin: .zero, size: size)
            let tiles = HeatmapTreemap.layout(samples, in: box)
            #expect(tiles.count == symbols.count)
            #expect(tiles.contains { $0.frame.origin == .zero })
            #expect(tiles.allSatisfy { box.insetBy(dx: -0.001, dy: -0.001).contains($0.frame) })
            let filled = tiles.reduce(CGFloat.zero) { $0 + $1.frame.width * $1.frame.height }
            #expect(abs(filled - box.width * box.height) < 0.001)
        }
    }
}
