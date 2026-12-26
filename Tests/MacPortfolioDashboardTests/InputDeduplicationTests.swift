import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("Persistent input deduplication")
struct InputDeduplicationTests {
    @Test("ETF persistence keeps the newest record for a duplicate code")
    func deduplicatesETFExposureCodes() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let older = ETFExposure(code: "512400", name: "旧", holdings: [], fetchedAt: Date(timeIntervalSince1970: 100))
        let newer = ETFExposure(code: "512400", name: "新", holdings: [], fetchedAt: Date(timeIntervalSince1970: 200))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode([older, newer]).write(to: directory.appendingPathComponent("cache.json"))

        let loaded = ETFExposureStore(filename: "cache.json", directoryURL: directory).load()
        #expect(loaded.count == 1)
        #expect(loaded["512400"]?.name == "新")

        try encoder.encode([newer, older]).write(to: directory.appendingPathComponent("reversed-cache.json"))
        let reversedLoaded = ETFExposureStore(filename: "reversed-cache.json", directoryURL: directory).load()
        #expect(reversedLoaded["512400"]?.name == "新")

        let noTimestamp = ETFExposure(code: "512400", name: "无时间", holdings: [])
        try encoder.encode([newer, noTimestamp]).write(to: directory.appendingPathComponent("missing-timestamp-cache.json"))
        let missingTimestampLoaded = ETFExposureStore(filename: "missing-timestamp-cache.json", directoryURL: directory).load()
        #expect(missingTimestampLoaded["512400"]?.name == "新")

        try encoder.encode([noTimestamp, newer]).write(to: directory.appendingPathComponent("timestamp-after-missing-cache.json"))
        let timestampAfterMissing = ETFExposureStore(filename: "timestamp-after-missing-cache.json", directoryURL: directory).load()
        #expect(timestampAfterMissing["512400"]?.name == "新")

        let tied = ETFExposure(code: "512400", name: "同时间后者", holdings: [], fetchedAt: newer.fetchedAt)
        try encoder.encode([newer, tied]).write(to: directory.appendingPathComponent("tied-cache.json"))
        let tiedLoaded = ETFExposureStore(filename: "tied-cache.json", directoryURL: directory).load()
        #expect(tiedLoaded["512400"]?.name == "同时间后者")

        let nilOlder = ETFExposure(code: "159915", name: "旧", holdings: [])
        let nilLatest = ETFExposure(code: "159915", name: "新", holdings: [])
        try encoder.encode([nilOlder, nilLatest]).write(to: directory.appendingPathComponent("nil-cache.json"))
        let nilLoaded = ETFExposureStore(filename: "nil-cache.json", directoryURL: directory).load()
        #expect(nilLoaded["159915"]?.name == "新")
    }

    @Test("recording tolerates duplicate historical reviewed IDs and keeps the latest")
    func deduplicatesHistoricalReviewedItems() throws {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let old = NewsImpactReviewedItem(id: "review-1", publishedAt: now.addingTimeInterval(-100), reviewedAt: now.addingTimeInterval(-50))
        let latest = NewsImpactReviewedItem(id: "review-1", publishedAt: now.addingTimeInterval(-20), reviewedAt: now.addingTimeInterval(-10))
        let state = NewsImpactReviewState(reviewedItems: [old, latest])
        let result = state.recording([], observed: [], reviewedAt: now, contextFingerprint: "ctx")

        #expect(result.reviewedItems.count == 1)
        #expect(result.reviewedItems.first?.publishedAt == latest.publishedAt)

        let reversed = NewsImpactReviewState(reviewedItems: [latest, old])
            .recording([], observed: [], reviewedAt: now, contextFingerprint: "ctx")
        #expect(reversed.reviewedItems.count == 1)
        #expect(reversed.reviewedItems.first?.publishedAt == latest.publishedAt)
    }

    @Test("recording deduplicates repeated observed news and preserves normal records")
    func deduplicatesObservedNews() throws {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let first = MarketNewsItem(title: "同一条", publishedAt: now.addingTimeInterval(-100), source: .ths, url: URL(string: "https://example.test/news/1")!, summary: nil)
        let latest = MarketNewsItem(title: "同一条", publishedAt: now.addingTimeInterval(-20), source: .ths, url: URL(string: "https://example.test/news/1")!, summary: nil)
        let normal = MarketNewsItem(title: "另一条", publishedAt: now.addingTimeInterval(-30), source: .jin10, url: URL(string: "https://example.test/news/2")!, summary: nil)
        let result = NewsImpactReviewState().recording([], observed: [first, latest, normal], reviewedAt: now, contextFingerprint: "ctx")

        #expect(result.observedItems.count == 2)
        #expect(result.observedItems.first?.id == latest.id)
        #expect(result.observedItems.contains { $0.id == first.id && $0.publishedAt == latest.publishedAt })
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("InputDeduplicationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
