import AppKit
import SwiftUI
import Testing
@testable import MacPortfolioDashboard

@Suite("浪理财外观")
@MainActor
struct DashboardAppearanceTests {
    @Test("支持系统、浅色和深色三种外观")
    func appearanceSelections() {
        #expect(DashboardAppearanceMode.system.colorScheme == nil)
        #expect(DashboardAppearanceMode.light.colorScheme == .light)
        #expect(DashboardAppearanceMode.dark.colorScheme == .dark)
    }

    @Test("SwiftPM 资源可读取深浅两款点阵图标")
    func bundledIcons() throws {
        for name in ["AppIcon-Light", "AppIcon-Dark"] {
            let url = try #require(PortfolioResources.bundle.url(forResource: name, withExtension: "icns"))
            let icon = try #require(NSImage(contentsOf: url))
            #expect(icon.isValid)
            #expect(icon.size.width > 0 && icon.size.height > 0)
        }
    }
}
