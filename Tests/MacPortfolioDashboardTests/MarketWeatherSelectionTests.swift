import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("市场天气指数独立选择")
@MainActor
struct MarketWeatherSelectionTests {
    @Test("默认天气样本为三大美股指数且关注列表变更不会改变天气选择")
    func defaultsAndMarketListAreIndependent() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.model

        #expect(model.selectedMarketWeatherIndexCodes == Set(["s_usINX", "s_usIXIC", "s_usDJI"]))
        model.setMarketIndexSelection("sh000001", isSelected: true)
        #expect(model.selectedMarketIndexCodes.contains("sh000001"))
        #expect(model.selectedMarketWeatherIndexCodes == Set(["s_usINX", "s_usIXIC", "s_usDJI"]))
        model.setMarketWeatherIndexSelection("ftXIN9", isSelected: true)
        #expect(!model.selectedMarketWeatherIndexCodes.contains("ftXIN9"))
        #expect(!MarketIndexSelectionOption.weatherSelectable.contains { $0.id == "ftXIN9" })
    }

    @Test("天气样本单独持久化并在重启后恢复")
    func weatherSelectionPersistsIndependently() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        fixture.model.setMarketWeatherIndexSelection("s_usINX", isSelected: false)
        fixture.model.setMarketWeatherIndexSelection("sh000001", isSelected: true)

        #expect(fixture.model.selectedMarketWeatherIndexCodes == Set(["s_usIXIC", "s_usDJI", "sh000001"]))
        #expect(fixture.model.selectedMarketIndexCodes == Set(["s_usINX", "s_usIXIC", "s_usDJI"]))
        #expect(fixture.preferences.stringArray(forKey: "market.weather.selectedQuoteCodes.v1")?.sorted() == ["s_usDJI", "s_usIXIC", "sh000001"])

        let reloaded = try fixture.makeModel()
        #expect(reloaded.selectedMarketWeatherIndexCodes == Set(["s_usIXIC", "s_usDJI", "sh000001"]))
        #expect(reloaded.selectedMarketIndexCodes == Set(["s_usINX", "s_usIXIC", "s_usDJI"]))
    }

    @Test("市场天气仅采样独立选择的指数")
    func marketWeatherUsesWeatherSelection() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.model
        model.globalIndexQuotes = [
            Self.quote(code: "s_usINX", changePct: -7),
            Self.quote(code: "sh000001", changePct: 2)
        ]
        model.setMarketIndexSelection("s_usINX", isSelected: true)
        model.setMarketWeatherIndexSelection("s_usINX", isSelected: false)
        model.setMarketWeatherIndexSelection("sh000001", isSelected: true)

        let weather = model.marketWeather()
        #expect(weather.sampleCount == 1)
        #expect(weather.averageChangePct == 2)
    }

    @Test("未知 rank 指数仅作为天气选项，短暂缺报价不清除保存选择")
    func dynamicWeatherIndexIsWeatherOnlyAndSelectionSurvivesMissingQuote() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.model
        let dynamic = Self.quote(code: "qxDynamic", changePct: 3)
        model.weatherOnlyGlobalIndexQuotes = [dynamic]
        model.weatherOnlyGlobalIndexFetchedAt = model.quoteRefreshNow()

        #expect(model.marketWeatherSelectionItems.contains { $0.id == "qxDynamic" })
        #expect(!model.allMarketIndexDisplayItems.contains { $0.id == "qxDynamic" })
        model.setMarketWeatherIndexSelection("qxDynamic", isSelected: true)
        #expect(model.marketWeather().sampleCount == 1)

        let reloaded = try fixture.makeModel()
        #expect(reloaded.selectedMarketWeatherIndexCodes.contains("qxDynamic"))
        reloaded.weatherOnlyGlobalIndexQuotes = []
        #expect(reloaded.selectedMarketWeatherIndexCodes.contains("qxDynamic"))
        #expect(!reloaded.marketWeatherSelectionItems.contains { $0.id == "qxDynamic" })
    }

    @Test("天气动态 rank parser 接受有效未知代码并拒绝 ftXIN9")
    func dynamicRankParserIsWeatherScoped() throws {
        let valid = GlobalIndexQuote.fromWeatherOnlyRankItem(
            GlobalIndexRankItem(qtcode: "qxDynamic", name: "动态指数", location: "新市场", zxj: "101", zde: "1", zdf: "1", state: "open", time: "2027-01-01 10:00"),
            category: "other"
        )
        let excluded = GlobalIndexQuote.fromWeatherOnlyRankItem(
            GlobalIndexRankItem(qtcode: "ftXIN9", name: "富时中国A50", location: "新加坡", zxj: "101", zde: "1", zdf: "1", state: "open", time: "2027-01-01 10:00"),
            category: "other"
        )
        let nameless = GlobalIndexQuote.fromWeatherOnlyRankItem(
            GlobalIndexRankItem(qtcode: "qxNameless", name: "  ", location: "未知", zxj: "101", zde: "1", zdf: "1", state: "open", time: "2027-01-01 10:00"),
            category: "other"
        )
        #expect(valid?.quoteCode == "qxDynamic")
        #expect(valid?.region == "其他")
        #expect(excluded == nil)
        #expect(nameless == nil)
    }

    private static func quote(code: String, changePct: Double) -> GlobalIndexQuote {
        GlobalIndexQuote(
            region: code == "sh000001" ? "亚洲" : "美洲",
            country: code == "sh000001" ? "中国" : "美国",
            name: code,
            quoteCode: code,
            location: "测试",
            latitude: 0,
            longitude: 0,
            price: 100,
            change: changePct,
            changePct: changePct,
            updatedAt: "2027-01-01 09:30",
            source: "测试行情",
            marketState: "open"
        )
    }

    @MainActor
    private final class Fixture {
        let suiteName = "MarketWeatherSelection-\(UUID().uuidString)"
        let storage = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarketWeatherSelection-\(UUID().uuidString)", isDirectory: true)
        let preferences: UserDefaults
        let model: PortfolioViewModel

        init() throws {
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defaults.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
            try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
            preferences = defaults
            model = PortfolioViewModel(
                snapshot: Self.emptySnapshot,
                storageDirectory: storage,
                preferences: defaults
            )
        }

        func cleanup() {
            preferences.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: storage)
        }

        func makeModel() throws -> PortfolioViewModel {
            PortfolioViewModel(
                snapshot: Self.emptySnapshot,
                storageDirectory: storage.appendingPathComponent("reloaded-model", isDirectory: true),
                preferences: preferences
            )
        }

        private static let emptySnapshot = PortfolioSnapshot(
                cash: 0,
                holdings: [],
                historyDates: [],
                priceHistory: [:],
                indices: [],
                etfExposures: [],
                usdCnyRate: 7,
                dataDate: ""
            )
    }
}
