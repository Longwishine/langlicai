import AppKit
import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("分享图片剪贴板", .serialized)
@MainActor
struct ShareClipboardTests {
    @Test("PNG 和兼容 TIFF 图片可直接从剪贴板读取")
    func imageIsAvailableToOtherApplications() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("LangLiCaiShareTests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let payload = HoldingProfitSharePayload(symbol: "512400", name: "南方中证申万有色金属ETF", unrealizedReturnPct: -4.5, generatedAt: Date(), costText: "¥2.265", currentPriceText: "¥2.163")
        let data = try HoldingProfitShareExporter.pngData(for: payload)
        try ShareClipboard.copyPNG(data, to: pasteboard)
        #expect(pasteboard.data(forType: .png) == data)
        #expect(pasteboard.data(forType: .tiff) != nil)
        #expect(pasteboard.canReadObject(forClasses: [NSImage.self], options: nil))
    }

    @Test("无效图片不会清空已有剪贴板内容")
    func invalidImagePreservesClipboard() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("LangLiCaiShareTests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString("保留原内容", forType: .string)
        #expect(throws: ShareClipboard.CopyError.self) {
            try ShareClipboard.copyPNG(Data("invalid".utf8), to: pasteboard)
        }
        #expect(pasteboard.string(forType: .string) == "保留原内容")
    }
}
