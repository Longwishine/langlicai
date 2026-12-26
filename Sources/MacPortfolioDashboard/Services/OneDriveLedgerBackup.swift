import CommonCrypto
import CryptoKit
import Foundation
import Security

enum OneDriveLedgerBackup {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static let maximumArchiveSize = 55 * 1_024 * 1_024
    private static let maximumCSVSize = 50 * 1_024 * 1_024
    private static let magic = Data("LANGLICAI\u{01}".utf8)
    private static let saltLength = 16
    private static let noncePrefixLength = 8
    private static let headerLength = magic.count + saltLength + noncePrefixLength
    private static let chunkLength = 64 * 1_024
    private static let tagLength = 16
    private static let maximumRecords = 920

    // v2 = magic + SHA-256 of the exact UTF-8 CSV + CSV. Access is controlled by OneDrive.
    private static let currentMagic = Data("LANGLICAI\u{02}".utf8)
    static func supported(_ name: String) -> Bool {
        name.hasSuffix(".llbackup") || name.hasSuffix(".llcloud")
    }

    static func make(_ transactions: [PortfolioTransaction], forUpload: Bool) throws -> Data {
        if forUpload { try validateAndroidLedger(transactions) }
        let csv = PortfolioLedgerCSV.encode(transactions)
        guard !transactions.isEmpty else { throw Failure(message: "账本为空，无法创建流水备份。") }
        guard csv.count <= maximumCSVSize else { throw Failure(message: "流水超过 50 MB 恢复上限。") }
        _ = try PortfolioLedgerCSV.decode(csv)
        return currentMagic + Data(SHA256.hash(data: csv)) + csv
    }

    static func restore(_ archive: Data) throws -> [PortfolioTransaction] {
        let prefix = currentMagic.count + SHA256.Digest.byteCount
        guard archive.starts(with: currentMagic), archive.count > prefix,
              archive.count - prefix <= maximumCSVSize else {
            throw Failure(message: "备份格式无效或文件过大。")
        }
        let csv = archive.dropFirst(prefix)
        guard archive.dropFirst(currentMagic.count).prefix(SHA256.Digest.byteCount).elementsEqual(SHA256.hash(data: csv)) else {
            throw Failure(message: "备份不完整或已损坏，请选择其他备份。")
        }
        return try PortfolioLedgerCSV.decode(csv)
    }

    static func restore(_ archive: Data, password: String) throws -> [PortfolioTransaction] {
        try PortfolioLedgerCSV.decode(decrypt(archive, password: password))
    }

    // .llcloud v1. A zero-length authenticated record terminates the stream.
    static func encrypt(_ csv: Data, password: String) throws -> Data {
        guard csv.count <= maximumCSVSize else { throw Failure(message: "流水超过 50 MB 恢复上限。") }
        let header = magic + (try randomBytes(count: saltLength + noncePrefixLength))
        let key = try deriveKey(password: password, header: header)
        var archive = header
        var offset = 0
        var index: UInt32 = 0
        while offset < csv.count {
            try Task.checkCancellation()
            let end = min(offset + chunkLength, csv.count)
            try appendRecord(csv.subdata(in: offset..<end), index: index, header: header, key: key, to: &archive)
            offset = end
            index += 1
        }
        try appendRecord(Data(), index: index, header: header, key: key, to: &archive)
        return archive
    }

    static func decrypt(_ archive: Data, password: String) throws -> Data {
        guard archive.count <= maximumArchiveSize else { throw Failure(message: "备份文件超过 55 MB 上限。") }
        guard archive.count >= headerLength, archive.starts(with: magic) else {
            throw Failure(message: "此备份格式或版本不受支持。")
        }
        let header = Data(archive.prefix(headerLength))
        let key = try deriveKey(password: password, header: header)
        var offset = archive.startIndex + headerLength
        var csv = Data()
        for index in 0..<maximumRecords {
            try Task.checkCancellation()
            guard archive.endIndex - offset >= 4 else { throw Failure(message: "备份文件不完整。") }
            let length = archive[offset..<(offset + 4)].reduce(0) { ($0 << 8) | Int($1) }
            offset += 4
            guard length <= chunkLength, length <= maximumCSVSize - csv.count else {
                throw Failure(message: "备份数据长度无效。")
            }
            guard archive.endIndex - offset >= length + tagLength else {
                throw Failure(message: "备份文件不完整。")
            }
            let record = recordFields(index: UInt32(index), length: length, header: header)
            let plaintext: Data
            do {
                let box = try AES.GCM.SealedBox(
                    nonce: AES.GCM.Nonce(data: record.nonce),
                    ciphertext: archive[offset..<(offset + length)],
                    tag: archive[(offset + length)..<(offset + length + tagLength)]
                )
                plaintext = try AES.GCM.open(box, using: key, authenticating: record.aad)
            } catch {
                throw Failure(message: "备份密码不正确，或文件已损坏。")
            }
            offset += length + tagLength
            if length == 0 {
                guard offset == archive.endIndex else { throw Failure(message: "备份包含多余数据。") }
                return csv
            }
            csv.append(plaintext)
        }
        throw Failure(message: "备份文件超过记录上限。")
    }

    static func randomBytes(count: Int) throws -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
        guard status == errSecSuccess else { throw Failure(message: "无法生成安全随机数，请重试。") }
        return data
    }

    private static func deriveKey(password: String, header: Data) throws -> SymmetricKey {
        guard (12...256).contains(password.utf16.count) else {
            throw Failure(message: "备份密码须为 12 至 256 个字符。")
        }
        let salt = Array(header[magic.count..<(magic.count + saltLength)])
        var key = Data(count: 32)
        defer { key.resetBytes(in: key.startIndex..<key.endIndex) }
        let status = key.withUnsafeMutableBytes { destination in
            password.withCString { bytes in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), bytes, password.utf8.count,
                                      salt, saltLength, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                                      600_000, destination.bindMemory(to: UInt8.self).baseAddress, 32)
            }
        }
        guard status == kCCSuccess else { throw Failure(message: "无法派生备份密钥。") }
        return SymmetricKey(data: key)
    }

    private static func bigEndian(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }

    private static func recordFields(index: UInt32, length: Int, header: Data) -> (nonce: Data, aad: Data) {
        let counter = bigEndian(index)
        return (Data(header.suffix(noncePrefixLength)) + counter, header + counter + bigEndian(UInt32(length)))
    }

    private static func appendRecord(_ plaintext: Data, index: UInt32, header: Data, key: SymmetricKey, to archive: inout Data) throws {
        let record = recordFields(index: index, length: plaintext.count, header: header)
        let box = try AES.GCM.seal(plaintext, using: key, nonce: AES.GCM.Nonce(data: record.nonce), authenticating: record.aad)
        archive.append(bigEndian(UInt32(plaintext.count)))
        archive.append(box.ciphertext)
        archive.append(box.tag)
    }

    // Android's decimal replay rejects even a fractional overdraft that the Mac ledger tolerates.
    private static func validateAndroidLedger(_ transactions: [PortfolioTransaction]) throws {
        let locale = Locale(identifier: "en_US_POSIX")
        var cash: [Currency: Decimal] = [:]
        var shares: [String: Decimal] = [:]
        for entry in transactions.sorted(by: { $0.sequence < $1.sequence }) {
            let error = Failure(message: "第 \(entry.sequence) 条流水超出 Android 可恢复的格式或精度范围。")
            let values = PortfolioLedgerCSV.decimals(for: entry)
            guard let amount = Decimal(string: values.amount, locale: locale), amount > 0,
                  let quantity = Decimal(string: values.shares, locale: locale), quantity >= 0,
                  let price = Decimal(string: values.price, locale: locale), price >= 0 else { throw error }
            if entry.kind == .buy || entry.kind == .sell {
                let androidMarket: TradingMarket = entry.symbol.range(of: #"^HK[0-9]+$"#, options: .regularExpression) != nil
                    ? .hongKong : entry.symbol.range(of: #"^[0-9]{6}$"#, options: .regularExpression) != nil ? .chinaA : .us
                let product = quantity * price
                guard entry.symbol.range(of: #"^[A-Z0-9.\-]{1,20}$"#, options: .regularExpression) != nil,
                      entry.market == androidMarket, entry.currency == androidMarket.currency,
                      quantity > 0, price > 0, !product.isNaN,
                      abs(product - amount) <= max(Decimal(string: "0.000001")!, product / 100_000_000) else { throw error }
            }
            guard !entry.isVoided else { continue }
            switch entry.kind {
            case .deposit:
                cash[entry.currency, default: 0] += amount
            case .withdrawal:
                cash[entry.currency, default: 0] -= amount
            case .buy:
                cash[entry.currency, default: 0] -= amount
                shares[entry.symbol, default: 0] += quantity
            case .sell:
                cash[entry.currency, default: 0] += amount
                shares[entry.symbol, default: 0] -= quantity
            }
            guard cash[entry.currency, default: 0] >= 0, shares[entry.symbol, default: 0] >= 0 else {
                throw Failure(message: "第 \(entry.sequence) 条流水按 Android 精确计算会导致现金或持仓不足，请核对金额和数量。")
            }
        }
    }
}
