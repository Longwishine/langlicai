import AppKit
import Testing
@testable import MacPortfolioDashboard

@Suite("minibar 多显示器布局稳定") struct StatusBarDisplayStabilityTests {
    @Test("宽度跟随当前文字加少量留白，大数变小后及时收缩")
    func stableWidth() {
        let grown = PortfolioStatusBarLayout.stableWidth(current: nil, required: 298.2, compact: false)
        #expect(grown == 309)
        #expect(PortfolioStatusBarLayout.stableWidth(current: grown, required: 100, compact: false) == 110)
        #expect(PortfolioStatusBarLayout.stableWidth(current: grown, required: 100, compact: true) == 110)
        for title in ["今日收益：+$123,456,789.00 (+1.25%)", "今日收益：-HK$12.00 (-0.03%)", "收益 +¥1.00", "今日收益：等待行情", "收益 等待行情"] {
            let text = NSAttributedString(string: title, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)])
            let width = PortfolioStatusBarLayout.stableWidth(current: grown, required: text.size().width, compact: false)
            #expect(width >= text.size().width + 10)
            #expect(width < text.size().width + 11)
        }
    }
    @Test("连接/主副屏次序及缩放改变不重开浮窗；仅移除锚定显示器时关闭")
    func displayChanges() {
        #expect(!PortfolioStatusBarLayout.shouldClosePopover(anchorDisplayID: 2, activeDisplayIDs: [1,2]))
        #expect(!PortfolioStatusBarLayout.shouldClosePopover(anchorDisplayID: 2, activeDisplayIDs: [2,1,3]))
        #expect(PortfolioStatusBarLayout.shouldClosePopover(anchorDisplayID: 2, activeDisplayIDs: [1,3]))
        #expect(!PortfolioStatusBarLayout.shouldClosePopover(anchorDisplayID: nil, activeDisplayIDs: [1]))
    }
}
