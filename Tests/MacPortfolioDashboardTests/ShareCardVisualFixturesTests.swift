import AppKit
import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("分享卡片视觉样张", .serialized)
@MainActor struct ShareCardVisualFixturesTests {
    @Test("固定持仓、日和总收益样张可重复渲染")
    func renderBaselineCompatibleCards() throws {
        let date = ISO8601DateFormatter().date(from: "2026-11-19T16:00:00Z")!
        let cases: [(String, HoldingProfitSharePayload)] = [
            ("holding-off", HoldingProfitSharePayload(symbol: "MSFT", name: "微软", unrealizedReturnPct: 12.34, generatedAt: date, costText: "$100.00", currentPriceText: "$112.34")),
            ("holding-dark-session", HoldingProfitSharePayload(symbol: "MSFT", name: "微软", unrealizedReturnPct: 12.34, generatedAt: date, costText: "$100.00", currentPriceText: "$112.34", sessionLabel: "盘后", sessionIcon: .postmarket, prefersDarkAppearance: true)),
            ("daily-off", HoldingProfitSharePayload(symbol: "今日收益", name: "今日收益", unrealizedReturnPct: -1.25, generatedAt: date, scope: .daily, subtitle: "相对常规收盘")),
            ("total-off", HoldingProfitSharePayload(symbol: "总收益", name: "总收益", unrealizedReturnPct: 23.45, generatedAt: date, scope: .total, subtitle: "账户浮动盈亏"))
        ]
        for (name, payload) in cases {
            let png = try HoldingProfitShareExporter.pngData(for: payload)
            let bitmap = try #require(NSBitmapImageRep(data: png))
            #expect(bitmap.pixelsWide == 1080 && bitmap.pixelsHigh == Int(HoldingProfitShareExporter.canvasHeight(for: payload)))
            if let folder = ProcessInfo.processInfo.environment["LANGLICAI_SHARE_QA_DIR"] {
                let dir=URL(fileURLWithPath:folder,isDirectory:true)
                try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
                try png.write(to:dir.appendingPathComponent(name+".png"))
            }
        }
    }
}
