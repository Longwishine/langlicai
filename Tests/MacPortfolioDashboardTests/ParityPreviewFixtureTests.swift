import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MacPortfolioDashboard

@Suite("Lite parity native preview fixtures", .serialized)
@MainActor
struct ParityPreviewFixtureTests {
    @Test("writes picker and quote mode previews when explicitly requested")
    func writeVisualFixtures() throws {
        guard let folder = ProcessInfo.processInfo.environment["LANGLICAI_PARITY_PREVIEW_DIR"],
              !folder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let output = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        let suiteName = "LanglicaiParityPreview-\(UUID().uuidString)"
        let preferences = try #require(UserDefaults(suiteName: suiteName))
        defer { preferences.removePersistentDomain(forName: suiteName) }
        preferences.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
        preferences.set([String](), forKey: "trackedSecurities.v1")
        preferences.set(DashboardAppearanceMode.light.rawValue, forKey: DashboardAppearanceMode.preferenceKey)

        let storage = output.appendingPathComponent("synthetic-model", isDirectory: true)
        try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: storage) }
        let emptySnapshot = PortfolioSnapshot(
            cash: 0,
            holdings: [],
            historyDates: [],
            priceHistory: [:],
            indices: [],
            etfExposures: [],
            usdCnyRate: 7,
            dataDate: ""
        )
        let model = PortfolioViewModel(
            snapshot: emptySnapshot,
            storageDirectory: storage,
            preferences: preferences
        )

        for (name, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let appearance = DashboardAppearanceCard()
                .defaultAppStorage(preferences)
                .environment(\.colorScheme, scheme)
                .frame(width: 540)
            try writePNG(appearance, width: 540, to: output.appendingPathComponent("appearance-picker-\(name).png"))

            let normalQuoteModes = QuoteModeCards(viewModel: model)
                .environment(\.colorScheme, scheme)
                .frame(width: 620)
            try writePNG(normalQuoteModes, width: 620, to: output.appendingPathComponent("quote-mode-card-\(name).png"))

            let narrowQuoteModes = QuoteModeCards(viewModel: model)
                .environment(\.colorScheme, scheme)
                .frame(width: 500)
            try writePNG(narrowQuoteModes, width: 500, to: output.appendingPathComponent("quote-mode-card-narrow-\(name).png"))
        }
    }

    private func writePNG<Content: View>(_ content: Content, width: CGFloat, to url: URL) throws {
        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        renderer.scale = 2
        let cgImage = try #require(renderer.cgImage)
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url, options: .atomic)
    }
}
