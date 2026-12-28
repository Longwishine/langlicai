import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MacPortfolioDashboard

@Suite("Lite parity native preview fixtures", .serialized)
@MainActor
struct ParityPreviewFixtureTests {
    @Test("writes full dashboard previews in both themes and target widths")
    func writeVisualFixtures() throws {
        guard let folder = ProcessInfo.processInfo.environment["LANGLICAI_PARITY_PREVIEW_DIR"],
              !folder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let output = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        let suiteName = "LanglicaiParityPreview-\(UUID().uuidString)"
        let preferences = try #require(UserDefaults(suiteName: suiteName))
        defer { preferences.removePersistentDomain(forName: suiteName) }
        preferences.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
        preferences.set(DashboardAppearanceMode.light.rawValue, forKey: DashboardAppearanceMode.preferenceKey)

        let storage = output.appendingPathComponent("synthetic-model", isDirectory: true)
        try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: storage) }
        let model = PortfolioViewModel(
            snapshot: .current,
            storageDirectory: storage,
            preferences: preferences
        )
        let addedAt = Date(timeIntervalSince1970: 1_798_767_000)
        model.trackedSecurities = model.holdings.prefix(8).map { holding in
            TrackedSecurity(
                symbol: holding.code,
                name: holding.name,
                market: holding.market,
                instrumentKind: .stock,
                isFavorite: holding.code == "NVDA",
                addedAt: addedAt
            )
        }
        let sections: [DashboardVisualFixtureRoute] = [
            .overview, .detail, .market, .global, .heatmap, .news, .analysis, .data
        ]
        let sizes: [(name: String, width: CGFloat, height: CGFloat)] = [
            ("wide", 1280, 900),
            ("compact", 1024, 768)
        ]
        for (themeName, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let appearance = DashboardAppearanceCard()
                .defaultAppStorage(preferences)
                .environment(\.colorScheme, scheme)
                .frame(width: 540)
            try writePNG(appearance, width: 540, height: nil, to: output.appendingPathComponent("appearance-picker-\(themeName).png"))

            let normalQuoteModes = QuoteModeCards(viewModel: model)
                .environment(\.colorScheme, scheme)
                .frame(width: 620)
            try writePNG(normalQuoteModes, width: 620, height: nil, to: output.appendingPathComponent("quote-mode-card-\(themeName).png"))

            let narrowQuoteModes = QuoteModeCards(viewModel: model)
                .environment(\.colorScheme, scheme)
                .frame(width: 500)
            try writePNG(narrowQuoteModes, width: 500, height: nil, to: output.appendingPathComponent("quote-mode-card-narrow-\(themeName).png"))

            for size in sizes {
                for section in sections {
                    preferences.set(true, forKey: "myPicksCompact")
                    let dashboard = DashboardVisualFixtureView(
                        route: section,
                        viewModel: model,
                        size: CGSize(width: size.width, height: size.height)
                    )
                    .defaultAppStorage(preferences)
                    .environment(\.colorScheme, scheme)
                    let filename = "dashboard-\(section.rawValue)-\(themeName)-\(size.name).png"
                    try writePNG(dashboard, width: size.width, height: size.height, to: output.appendingPathComponent(filename))

                    guard section == .overview else { continue }
                    preferences.set(false, forKey: "myPicksCompact")
                    let roomy = DashboardVisualFixtureView(
                        route: section,
                        viewModel: model,
                        size: CGSize(width: size.width, height: size.height)
                    )
                    .defaultAppStorage(preferences)
                    .environment(\.colorScheme, scheme)
                    try writePNG(roomy, width: size.width, height: size.height,
                                 to: output.appendingPathComponent("dashboard-overview-roomy-\(themeName)-\(size.name).png"))
                }
            }
        }
    }

    private func writePNG<Content: View>(_ content: Content, width: CGFloat, height: CGFloat?, to url: URL) throws {
        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(width: width, height: height)
        renderer.scale = 1
        let cgImage = try #require(renderer.cgImage)
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url, options: .atomic)
    }
}
