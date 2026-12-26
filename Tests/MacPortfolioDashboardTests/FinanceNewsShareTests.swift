import AppKit
import Foundation
import Testing
import Vision
@testable import MacPortfolioDashboard

@MainActor
struct FinanceNewsShareTests {
    @Test func newsSnapshotContainsAScannableSourceLink() throws {
        let url = URL(string: "https://example.com/market-story")!
        let date = Date(timeIntervalSince1970: 1_780_936_200)
        let item = FinanceFeedItem(
            id: "share-fixture", kind: .press, title: "A public market headline",
            summary: "This is a synthetic headline for testing layout.", outlet: "样例媒体",
            url: url, publishedAt: date, symbol: "TEST"
        )
        let data = try FinanceNewsShare.pngData(item: item, title: "公开行情样例", symbols: ["TEST"], colorScheme: .dark)
        let bitmap = try #require(NSBitmapImageRep(data: data))
        #expect(bitmap.pixelsWide == 1_080)
        #expect(bitmap.pixelsHigh > 400)
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(data: data).perform([request])
        #expect(request.results?.contains { $0.payloadStringValue == url.absoluteString } == true)
    }
}
