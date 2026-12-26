import XCTest
import CryptoKit
@testable import UpdateCore
final class UpdateReleaseTests: XCTestCase {
    func testRejectsUnsignedManifest() {
        XCTAssertThrowsError(try UpdateRelease.verify(manifest: Data("{}".utf8), signature: Data(repeating: 0, count: 64)))
    }
    func testArchiveIntegrity() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let data = Data("sample".utf8)
        try data.write(to: url)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let release = UpdateRelease(schema: 1, version: "3.0.12", build: 2026122601,
                                    archiveSHA256: digest, archiveBytes: data.count, minimumOS: "14.0")
        XCTAssertNoThrow(try release.verifyArchive(at: url))
        try Data("tamper".utf8).write(to: url)
        XCTAssertThrowsError(try release.verifyArchive(at: url))
    }
}
