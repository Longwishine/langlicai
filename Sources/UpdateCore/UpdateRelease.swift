import Foundation
import CryptoKit

public enum UpdateTrust {
    public static let publicKey = "WM41UwJkzAwssbhu5/iizkOuaPXDj1QDgrdI4/R4q0M="
}

public struct UpdateRelease: Codable, Equatable, Sendable {
    public let schema: Int
    public let version: String
    public let build: Int
    public let archiveSHA256: String
    public let archiveBytes: Int
    public let minimumOS: String

    public var tag: String { "mac-v" + version }
    public var archiveName: String { "langlicai-macos-" + version + ".zip" }
    public var releaseURL: URL { URL(string: "https://github.com/Longwishine/langlicai/releases/tag/" + tag)! }
    public var archiveURL: URL { URL(string: "https://github.com/Longwishine/langlicai/releases/download/" + tag + "/" + archiveName)! }

    public static func verify(manifest: Data, signature: Data) throws -> Self {
        guard let keyData = Data(base64Encoded: UpdateTrust.publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              key.isValidSignature(signature, for: manifest) else { throw UpdateFailure.invalidSignature }
        let release = try JSONDecoder().decode(Self.self, from: manifest)
        guard release.schema == 1, release.build > 0,
              release.version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil,
              release.archiveSHA256.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil,
              release.archiveBytes > 0, release.archiveBytes < 1_000_000_000,
              release.minimumOS.range(of: #"^[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil else {
            throw UpdateFailure.invalidManifest
        }
        return release
    }

    public func verifyArchive(at url: URL) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard (attributes[.size] as? NSNumber)?.intValue == archiveBytes else { throw UpdateFailure.invalidArchive }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty { hash.update(data: chunk) }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == archiveSHA256 else { throw UpdateFailure.invalidArchive }
    }
}

public enum UpdateFailure: LocalizedError {
    case invalidSignature, invalidManifest, invalidArchive, wrongRelease, invalidBundle, installFailed
    public var errorDescription: String? {
        switch self {
        case .invalidSignature: return "更新签名验证失败。"
        case .invalidManifest: return "更新信息格式无效。"
        case .invalidArchive: return "更新包完整性验证失败。"
        case .wrongRelease: return "发布标签与更新信息不一致。"
        case .invalidBundle: return "更新包中的应用身份或版本不匹配。"
        case .installFailed: return "无法替换应用，请检查应用目录权限。"
        }
    }
}
