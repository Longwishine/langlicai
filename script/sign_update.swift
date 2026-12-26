import Foundation
import CryptoKit
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
guard let encoded = ProcessInfo.processInfo.environment["MAC_UPDATE_SIGNING_KEY"],
      let raw = Data(base64Encoded: encoded),
      let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw),
      key.publicKey.rawRepresentation.base64EncodedString() == UpdateTrust.publicKey else {
    fatalError("Missing or mismatched update signing key")
}
let manifest = try Data(contentsOf: directory.appendingPathComponent("manifest.json"))
let signature = try key.signature(for: manifest)
let release = try UpdateRelease.verify(manifest: manifest, signature: signature)
try release.verifyArchive(at: directory.appendingPathComponent(release.archiveName))
try signature.write(to: directory.appendingPathComponent("manifest.sig"), options: .atomic)
